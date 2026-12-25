/* EIP-1193 wallet connection and live QuantumRebalancerVault deposit / withdraw. */
(function () {
  const TESTNET = {
    chainId: 46630,
    chainIdHex: "0xb626",
    name: "Robinhood Chain Testnet",
    short: "Testnet 46630",
    rpc: "https://rpc.testnet.chain.robinhood.com",
    explorer: "https://explorer.testnet.chain.robinhood.com",
    vault: "0x2366888aB3f8c04F910c8477C9b52C1ADdD30390",
    usdg: "0xbC7768288fD7FDf8234116fE8F160B32AD146b63",
  };
  const MAINNET = {
    chainId: 4663,
    chainIdHex: "0x1237",
    name: "Robinhood Chain Mainnet",
    short: "Mainnet 4663",
    rpc: "https://rpc.mainnet.chain.robinhood.com",
    explorer: "https://robinhoodchain.blockscout.com",
    vault: "",
    usdg: "0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168",
  };
  const QUOTE_DECIMALS = 6;
  const SHARE_DECIMALS = 18;
  const SELECTOR = {
    totalAssets: "0x01e1d114",
    totalSupply: "0x18160ddd",
    convertToAssets: "0x07a2d13a",
    balanceOf: "0x70a08231",
    allowance: "0xdd62ed3e",
    approve: "0x095ea7b3",
    deposit: "0x6e553f65",
    withdraw: "0xb460af94",
    redeem: "0xba087652",
    redeemInKind: "0xa4bfc6b6",
    maxWithdraw: "0xce96cb77",
    previewDeposit: "0xef8b30f7",
    previewRedeem: "0x4cdad506",
  };

  const discovered = [];
  const wallet = {
    provider: null,
    account: "",
    chainId: null,
    connecting: false,
    vault: null,
    user: null,
    busy: false,
  };

  const els = {};

  function $(id) {
    return document.getElementById(id);
  }

  function escapeHtml(value) {
    return String(value)
      .replaceAll("&", "&amp;")
      .replaceAll("<", "&lt;")
      .replaceAll(">", "&gt;")
      .replaceAll('"', "&quot;");
  }

  function shortAddr(value) {
    if (!value || value.length < 12) return value || "—";
    return `${value.slice(0, 6)}…${value.slice(-4)}`;
  }

  function pad32(hex) {
    return hex.replace(/^0x/, "").toLowerCase().padStart(64, "0");
  }

  function encodeAddress(address) {
    return pad32(address);
  }

  function encodeUint(value) {
    return pad32(BigInt(value).toString(16));
  }

  function decodeUint(data) {
    if (!data || data === "0x") return 0n;
    return BigInt(data);
  }

  function parseUnits(value, decimals) {
    const trimmed = String(value || "").trim();
    if (!trimmed) throw new Error("Enter an amount");
    if (!/^\d+(\.\d+)?$/.test(trimmed)) throw new Error("Enter a valid decimal amount");
    const [whole, frac = ""] = trimmed.split(".");
    if (frac.length > decimals) throw new Error(`Use at most ${decimals} decimal places`);
    return BigInt(whole + frac.padEnd(decimals, "0"));
  }

  function formatUnits(value, decimals, digits) {
    const amount = BigInt(value);
    const base = 10n ** BigInt(decimals);
    const whole = amount / base;
    const frac = (amount % base).toString().padStart(decimals, "0").replace(/0+$/, "");
    const raw = frac ? `${whole}.${frac}` : whole.toString();
    const number = Number(raw);
    if (!Number.isFinite(number)) return raw;
    return number.toLocaleString("en-US", {
      minimumFractionDigits: digits ?? 2,
      maximumFractionDigits: digits ?? Math.min(decimals, 6),
    });
  }

  function formatUsdUnits(value) {
    return `$${formatUnits(value, QUOTE_DECIMALS, 2)}`;
  }

  function activeNetwork() {
    if (wallet.chainId === MAINNET.chainId) return MAINNET;
    return TESTNET;
  }

  function explorerTx(hash) {
    return `${activeNetwork().explorer}/tx/${hash}`;
  }

  function explorerAddress(address) {
    return `${TESTNET.explorer}/address/${address}`;
  }

  async function rpcRequest(rpc, method, params) {
    const response = await fetch(rpc, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params: params || [] }),
    });
    const body = await response.json();
    if (body.error) throw new Error(body.error.message || "RPC error");
    return body.result;
  }

  async function ethCall(to, data, provider) {
    if (provider) {
      return provider.request({
        method: "eth_call",
        params: [{ to, data }, "latest"],
      });
    }
    return rpcRequest(TESTNET.rpc, "eth_call", [{ to, data }, "latest"]);
  }

  function rememberProvider(detail) {
    if (!detail || !detail.provider) return;
    if (discovered.some((item) => item.info?.uuid === detail.info?.uuid)) return;
    discovered.push(detail);
    renderWalletChoices();
  }

  function preferredProvider() {
    if (wallet.provider) return wallet.provider;
    if (discovered.length) return discovered[0].provider;
    return window.ethereum || null;
  }

  function networkKind() {
    if (!wallet.account) return "idle";
    if (wallet.chainId === TESTNET.chainId) return "testnet";
    if (wallet.chainId === MAINNET.chainId) return "mainnet";
    return "wrong";
  }

  function setTxStatus(kind, text, hash) {
    if (!els.txStatus) return;
    els.txStatus.classList.remove("hidden", "ok", "bad", "pending");
    if (!text) {
      els.txStatus.classList.add("hidden");
      return;
    }
    els.txStatus.classList.add(kind || "pending");
    const link = hash
      ? ` <a href="${explorerTx(hash)}" target="_blank" rel="noopener noreferrer">${escapeHtml(shortAddr(hash))}</a>`
      : "";
    els.txStatus.innerHTML = `${escapeHtml(text)}${link}`;
  }

  function renderWalletChoices() {
    if (!els.walletChoices) return;
    if (!discovered.length) {
      els.walletChoices.innerHTML = "";
      return;
    }
    els.walletChoices.innerHTML = discovered
      .map(
        (item, index) =>
          `<button type="button" class="wallet-choice" data-wallet-index="${index}">${escapeHtml(item.info?.name || "Browser wallet")}</button>`
      )
      .join("");
  }

  function renderWalletChrome() {
    const connected = Boolean(wallet.account);
    const kind = networkKind();
    if (els.connectWallet) {
      els.connectWallet.textContent = connected ? shortAddr(wallet.account) : "Connect Wallet";
      els.connectWallet.classList.toggle("connected", connected);
    }
    if (els.networkBadge) {
      if (!connected) {
        els.networkBadge.textContent = "Read-only · 46630";
        els.networkBadge.className = "net-badge";
      } else if (kind === "testnet") {
        els.networkBadge.textContent = TESTNET.short;
        els.networkBadge.className = "net-badge ok";
      } else if (kind === "mainnet") {
        els.networkBadge.textContent = MAINNET.short;
        els.networkBadge.className = "net-badge warn";
      } else {
        els.networkBadge.textContent = "Wrong Network";
        els.networkBadge.className = "net-badge bad";
      }
    }
    if (els.walletMenu) {
      els.walletMenu.classList.toggle("hidden", !connected && !els.walletMenu.dataset.forceOpen);
    }
    if (els.disconnectWallet) els.disconnectWallet.classList.toggle("hidden", !connected);
    if (els.switchTestnet) els.switchTestnet.classList.toggle("hidden", kind === "testnet" || !connected);
    if (els.switchMainnet) els.switchMainnet.classList.toggle("hidden", kind === "mainnet" || !connected);
    if (els.walletHint) {
      if (!preferredProvider()) {
        els.walletHint.textContent =
          "No EVM wallet detected. Install MetaMask or another EIP-1193 wallet to deposit or withdraw. Live testnet vault metrics still load over RPC.";
      } else if (!connected) {
        els.walletHint.textContent =
          "Connect a wallet on Robinhood Chain Testnet to deposit USDG or redeem qRBL shares. Vault totals below are read live from chain 46630.";
      } else if (kind === "wrong") {
        els.walletHint.textContent =
          "This wallet is not on Robinhood Chain. Switch to Testnet 46630 to use the verified vault, or add Mainnet 4663.";
      } else if (kind === "mainnet") {
        els.walletHint.textContent =
          "Mainnet 4663 is connected. The verified QuantumRebalancerVault used by this dashboard is on Testnet 46630; switch networks to deposit or withdraw.";
      } else {
        els.walletHint.textContent = `Connected ${wallet.account} on ${TESTNET.name}.`;
      }
    }
    updateActionState();
  }

  function updateActionState() {
    const ready = Boolean(wallet.account) && wallet.chainId === TESTNET.chainId && !wallet.busy;
    ["approveDeposit", "depositUsdg", "withdrawUsdg", "redeemShares", "redeemInKind"].forEach((id) => {
      if (els[id]) els[id].disabled = !ready;
    });
  }

  function applyVaultStats(stats) {
    wallet.vault = stats;
    const nav = stats?.ok ? formatUsdUnits(stats.totalAssets) : "—";
    const supply = stats?.ok ? `${formatUnits(stats.totalSupply, SHARE_DECIMALS, 2)}` : "—";
    const price = stats?.ok ? formatUsdUnits(stats.sharePriceQuote) : "—";
    const idle = stats?.ok ? formatUsdUnits(stats.idleUsdg) : "—";
    if (els.vaultNav) els.vaultNav.textContent = stats?.ok ? nav : "$99,900.00";
    if (els.sharesOutstanding) {
      els.sharesOutstanding.innerHTML = stats?.ok
        ? `${formatUnits(stats.totalSupply, SHARE_DECIMALS, 0)}<sup>qRBL</sup>`
        : `100,000<sup>qRBL</sup>`;
    }
    if (els.vaultNavNote) {
      els.vaultNavNote.textContent = stats?.ok
        ? `Live oracle NAV · share ${price}`
        : "USDG · waiting for testnet vault";
    }
    if (els.statNav) els.statNav.textContent = nav;
    if (els.statSupply) els.statSupply.textContent = stats?.ok ? `${supply} qRBL` : "—";
    if (els.statPrice) els.statPrice.textContent = price;
    if (els.statIdle) els.statIdle.textContent = idle;
    if (els.idleNote) {
      if (!stats?.ok) {
        els.idleNote.textContent = stats?.error || "Could not read live vault metrics.";
      } else if (BigInt(stats.idleUsdg) < 10000n) {
        els.idleNote.textContent =
          "Idle USDG liquidity is currently too small for a standard withdraw after the latest rebalance. Use Redeem In-Kind to exit with a pro-rata basket slice.";
      } else {
        els.idleNote.textContent = `Idle USDG available for withdraw / redeem: ${idle}.`;
      }
    }
    window.dispatchEvent(new CustomEvent("vault:update", { detail: stats }));
  }

  function applyUserStats(user) {
    wallet.user = user;
    if (els.userUsdg) els.userUsdg.textContent = user ? `${formatUnits(user.usdg, QUOTE_DECIMALS, 2)} USDG` : "Connect wallet";
    if (els.userShares) els.userShares.textContent = user ? `${formatUnits(user.shares, SHARE_DECIMALS, 4)} qRBL` : "Connect wallet";
    if (els.userValue) els.userValue.textContent = user ? formatUsdUnits(user.value) : "Connect wallet";
    if (els.userAllowance) {
      els.userAllowance.textContent = user ? `${formatUnits(user.allowance, QUOTE_DECIMALS, 2)} USDG` : "—";
    }
  }

  async function loadVaultStats() {
    try {
      const [totalAssets, totalSupply, sharePrice, idle] = await Promise.all([
        ethCall(TESTNET.vault, SELECTOR.totalAssets),
        ethCall(TESTNET.vault, SELECTOR.totalSupply),
        ethCall(TESTNET.vault, SELECTOR.convertToAssets + encodeUint(10n ** 18n)),
        ethCall(TESTNET.usdg, SELECTOR.balanceOf + encodeAddress(TESTNET.vault)),
      ]);
      const stats = {
        ok: true,
        totalAssets: decodeUint(totalAssets).toString(),
        totalSupply: decodeUint(totalSupply).toString(),
        sharePriceQuote: decodeUint(sharePrice).toString(),
        idleUsdg: decodeUint(idle).toString(),
        totalAssetsFormatted: Number(decodeUint(totalAssets)) / 1e6,
        totalSupplyFormatted: Number(decodeUint(totalSupply)) / 1e18,
        sharePriceFormatted: Number(decodeUint(sharePrice)) / 1e6,
        idleUsdgFormatted: Number(decodeUint(idle)) / 1e6,
      };
      applyVaultStats(stats);
      return stats;
    } catch {
      /* fall through to the local dashboard API */
    }
    try {
      const response = await fetch("/api/vault");
      const payload = await response.json();
      if (payload && payload.ok) {
        applyVaultStats(payload);
        return payload;
      }
      applyVaultStats(payload || { ok: false, error: "Vault metrics unavailable" });
      return payload;
    } catch (error) {
      applyVaultStats({ ok: false, error: error.message });
      return null;
    }
  }

  async function loadUserStats() {
    if (!wallet.account || wallet.chainId !== TESTNET.chainId || !wallet.provider) {
      applyUserStats(null);
      return;
    }
    const owner = encodeAddress(wallet.account);
    const [usdg, shares, allowance, value] = await Promise.all([
      ethCall(TESTNET.usdg, SELECTOR.balanceOf + owner, wallet.provider),
      ethCall(TESTNET.vault, SELECTOR.balanceOf + owner, wallet.provider),
      ethCall(TESTNET.usdg, SELECTOR.allowance + owner + encodeAddress(TESTNET.vault), wallet.provider),
      ethCall(TESTNET.vault, SELECTOR.balanceOf + owner, wallet.provider).then(async (raw) => {
        const shareBal = decodeUint(raw);
        if (shareBal === 0n) return "0x0";
        return ethCall(TESTNET.vault, SELECTOR.convertToAssets + encodeUint(shareBal), wallet.provider);
      }),
    ]);
    applyUserStats({
      usdg: decodeUint(usdg),
      shares: decodeUint(shares),
      allowance: decodeUint(allowance),
      value: decodeUint(value),
    });
  }

  async function refreshAll() {
    await loadVaultStats();
    try {
      await loadUserStats();
    } catch (error) {
      applyUserStats(null);
      if (els.walletHint) els.walletHint.textContent = `Could not read wallet balances: ${error.message}`;
    }
    renderWalletChrome();
  }

  async function readChainId(provider) {
    const hex = await provider.request({ method: "eth_chainId" });
    return parseInt(hex, 16);
  }

  async function connect(provider) {
    const selected = provider || preferredProvider();
    if (!selected) {
      renderWalletChrome();
      if (els.walletPanel) els.walletPanel.scrollIntoView({ behavior: "smooth", block: "start" });
      return;
    }
    wallet.connecting = true;
    try {
      const accounts = await selected.request({ method: "eth_requestAccounts" });
      wallet.provider = selected;
      wallet.account = (accounts && accounts[0]) || "";
      wallet.chainId = await readChainId(selected);
      bindProviderEvents(selected);
      if (wallet.chainId !== TESTNET.chainId && wallet.chainId !== MAINNET.chainId) {
        await switchChain(TESTNET);
      }
      await refreshAll();
    } catch (error) {
      if (els.walletHint) els.walletHint.textContent = error.message || "Wallet connection was rejected.";
    } finally {
      wallet.connecting = false;
      renderWalletChrome();
    }
  }

  async function disconnect() {
    const provider = wallet.provider;
    wallet.account = "";
    wallet.user = null;
    applyUserStats(null);
    if (provider) {
      try {
        await provider.request({
          method: "wallet_revokePermissions",
          params: [{ eth_accounts: {} }],
        });
      } catch {
        /* optional wallet method */
      }
    }
    renderWalletChrome();
    if (els.walletMenu) els.walletMenu.classList.add("hidden");
  }

  async function addChain(network) {
    const provider = wallet.provider || preferredProvider();
    if (!provider) return;
    await provider.request({
      method: "wallet_addEthereumChain",
      params: [
        {
          chainId: network.chainIdHex,
          chainName: network.name,
          nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 },
          rpcUrls: [network.rpc],
          blockExplorerUrls: [network.explorer],
        },
      ],
    });
  }

  async function switchChain(network) {
    const provider = wallet.provider || preferredProvider();
    if (!provider) return;
    try {
      await provider.request({
        method: "wallet_switchEthereumChain",
        params: [{ chainId: network.chainIdHex }],
      });
    } catch (error) {
      if (error && (error.code === 4902 || /unrecognized chain|not added/i.test(error.message || ""))) {
        await addChain(network);
      } else {
        throw error;
      }
    }
    wallet.chainId = await readChainId(provider);
    await refreshAll();
  }

  function bindProviderEvents(provider) {
    if (!provider || provider.__quantumBound) return;
    provider.__quantumBound = true;
    if (provider.on) {
      provider.on("accountsChanged", (accounts) => {
        wallet.account = (accounts && accounts[0]) || "";
        refreshAll();
      });
      provider.on("chainChanged", (chainId) => {
        wallet.chainId = parseInt(chainId, 16);
        refreshAll();
      });
    }
  }

  async function waitForReceipt(hash) {
    const provider = wallet.provider;
    for (let i = 0; i < 60; i += 1) {
      const receipt = await provider.request({
        method: "eth_getTransactionReceipt",
        params: [hash],
      });
      if (receipt) return receipt;
      await new Promise((resolve) => setTimeout(resolve, 1500));
    }
    throw new Error("Timed out waiting for transaction confirmation");
  }

  async function sendTx(to, data, label) {
    if (!wallet.provider || !wallet.account) throw new Error("Connect a wallet first");
    if (wallet.chainId !== TESTNET.chainId) throw new Error("Switch to Robinhood Chain Testnet first");
    setTxStatus("pending", `${label} submitted…`);
    const hash = await wallet.provider.request({
      method: "eth_sendTransaction",
      params: [{ from: wallet.account, to, data }],
    });
    setTxStatus("pending", `${label} pending`, hash);
    const receipt = await waitForReceipt(hash);
    if (receipt.status && receipt.status !== "0x1" && receipt.status !== 1) {
      throw Object.assign(new Error(`${label} reverted`), { hash });
    }
    setTxStatus("ok", `${label} confirmed`, hash);
    return receipt;
  }

  async function withBusy(fn) {
    wallet.busy = true;
    updateActionState();
    try {
      await fn();
      await refreshAll();
    } catch (error) {
      setTxStatus("bad", error.message || "Transaction failed", error.hash);
    } finally {
      wallet.busy = false;
      updateActionState();
    }
  }

  async function approveIfNeeded(amount) {
    const allowance = wallet.user?.allowance ?? 0n;
    if (allowance >= amount) return;
    const data = SELECTOR.approve + encodeAddress(TESTNET.vault) + encodeUint(amount);
    await sendTx(TESTNET.usdg, data, "Approve USDG");
  }

  async function onApproveDeposit() {
    await withBusy(async () => {
      const amount = parseUnits(els.depositAmount.value, QUOTE_DECIMALS);
      if (amount <= 0n) throw new Error("Deposit amount must be greater than zero");
      await approveIfNeeded(amount);
      const data = SELECTOR.deposit + encodeUint(amount) + encodeAddress(wallet.account);
      await sendTx(TESTNET.vault, data, "Deposit");
    });
  }

  async function onDepositOnly() {
    await withBusy(async () => {
      const amount = parseUnits(els.depositAmount.value, QUOTE_DECIMALS);
      if (amount <= 0n) throw new Error("Deposit amount must be greater than zero");
      const allowance = wallet.user?.allowance ?? 0n;
      if (allowance < amount) throw new Error("Approve USDG before depositing");
      const data = SELECTOR.deposit + encodeUint(amount) + encodeAddress(wallet.account);
      await sendTx(TESTNET.vault, data, "Deposit");
    });
  }

  async function onWithdraw() {
    await withBusy(async () => {
      const amount = parseUnits(els.withdrawAmount.value, QUOTE_DECIMALS);
      if (amount <= 0n) throw new Error("Withdraw amount must be greater than zero");
      const idle = BigInt(wallet.vault?.idleUsdg || 0);
      if (idle < amount) {
        throw new Error("Idle USDG is insufficient. Redeem in-kind or wait for quote liquidity.");
      }
      const data =
        SELECTOR.withdraw + encodeUint(amount) + encodeAddress(wallet.account) + encodeAddress(wallet.account);
      await sendTx(TESTNET.vault, data, "Withdraw USDG");
    });
  }

  async function onRedeem() {
    await withBusy(async () => {
      const shares = parseUnits(els.redeemAmount.value, SHARE_DECIMALS);
      if (shares <= 0n) throw new Error("Redeem amount must be greater than zero");
      const data =
        SELECTOR.redeem + encodeUint(shares) + encodeAddress(wallet.account) + encodeAddress(wallet.account);
      await sendTx(TESTNET.vault, data, "Redeem USDG");
    });
  }

  async function onRedeemInKind() {
    await withBusy(async () => {
      const shares = parseUnits(els.redeemAmount.value, SHARE_DECIMALS);
      if (shares <= 0n) throw new Error("Redeem amount must be greater than zero");
      const data =
        SELECTOR.redeemInKind + encodeUint(shares) + encodeAddress(wallet.account) + encodeAddress(wallet.account);
      await sendTx(TESTNET.vault, data, "Redeem in-kind");
    });
  }

  function fillMaxDeposit() {
    if (!wallet.user) return;
    els.depositAmount.value = formatUnits(wallet.user.usdg, QUOTE_DECIMALS, QUOTE_DECIMALS).replaceAll(",", "");
  }

  function fillMaxWithdraw() {
    if (!wallet.user || !wallet.vault?.ok) return;
    const idle = BigInt(wallet.vault.idleUsdg);
    const value = wallet.user.value;
    const amount = value < idle ? value : idle;
    els.withdrawAmount.value = formatUnits(amount, QUOTE_DECIMALS, QUOTE_DECIMALS).replaceAll(",", "");
  }

  function fillMaxRedeem() {
    if (!wallet.user) return;
    els.redeemAmount.value = formatUnits(wallet.user.shares, SHARE_DECIMALS, 6).replaceAll(",", "");
  }

  function bindUi() {
    els.connectWallet = $("connectWallet");
    els.networkBadge = $("networkBadge");
    els.walletMenu = $("walletMenu");
    els.walletChoices = $("walletChoices");
    els.disconnectWallet = $("disconnectWallet");
    els.switchTestnet = $("switchTestnet");
    els.switchMainnet = $("switchMainnet");
    els.walletHint = $("walletHint");
    els.walletPanel = $("vault");
    els.txStatus = $("txStatus");
    els.vaultNav = $("vaultNav");
    els.vaultNavNote = $("vaultNavNote");
    els.sharesOutstanding = $("sharesOutstanding");
    els.statNav = $("statNav");
    els.statSupply = $("statSupply");
    els.statPrice = $("statPrice");
    els.statIdle = $("statIdle");
    els.idleNote = $("idleNote");
    els.userUsdg = $("userUsdg");
    els.userShares = $("userShares");
    els.userValue = $("userValue");
    els.userAllowance = $("userAllowance");
    els.depositAmount = $("depositAmount");
    els.withdrawAmount = $("withdrawAmount");
    els.redeemAmount = $("redeemAmount");
    els.approveDeposit = $("approveDeposit");
    els.depositUsdg = $("depositUsdg");
    els.withdrawUsdg = $("withdrawUsdg");
    els.redeemShares = $("redeemShares");
    els.redeemInKind = $("redeemInKind");

    els.connectWallet?.addEventListener("click", () => {
      if (wallet.account) {
        els.walletMenu?.classList.toggle("hidden");
      } else {
        connect();
      }
    });
    els.networkBadge?.addEventListener("click", () => {
      if (!wallet.account) return;
      if (wallet.chainId !== TESTNET.chainId) switchChain(TESTNET).catch((error) => setTxStatus("bad", error.message));
    });
    els.disconnectWallet?.addEventListener("click", disconnect);
    els.switchTestnet?.addEventListener("click", () => switchChain(TESTNET).catch((error) => setTxStatus("bad", error.message)));
    els.switchMainnet?.addEventListener("click", () => switchChain(MAINNET).catch((error) => setTxStatus("bad", error.message)));
    els.walletChoices?.addEventListener("click", (event) => {
      const button = event.target.closest("[data-wallet-index]");
      if (!button) return;
      const item = discovered[Number(button.dataset.walletIndex)];
      if (item) connect(item.provider);
    });
    $("maxDeposit")?.addEventListener("click", fillMaxDeposit);
    $("maxWithdraw")?.addEventListener("click", fillMaxWithdraw);
    $("maxRedeem")?.addEventListener("click", fillMaxRedeem);
    els.approveDeposit?.addEventListener("click", onApproveDeposit);
    els.depositUsdg?.addEventListener("click", onDepositOnly);
    els.withdrawUsdg?.addEventListener("click", onWithdraw);
    els.redeemShares?.addEventListener("click", onRedeem);
    els.redeemInKind?.addEventListener("click", onRedeemInKind);
    document.addEventListener("click", (event) => {
      if (!els.walletMenu || els.walletMenu.classList.contains("hidden")) return;
      if (event.target.closest("#walletBox")) return;
      els.walletMenu.classList.add("hidden");
    });
  }

  function init() {
    bindUi();
    window.addEventListener("eip6963:announceProvider", (event) => rememberProvider(event.detail));
    window.dispatchEvent(new Event("eip6963:requestProvider"));
    if (window.ethereum) bindProviderEvents(window.ethereum);
    renderWalletChrome();
    refreshAll();
    setInterval(loadVaultStats, 30000);
  }

  window.QuantumWallet = {
    init,
    refreshAll,
    parseUnits,
    formatUnits,
    SELECTOR,
    TESTNET,
    MAINNET,
    explorerAddress,
  };

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})();
