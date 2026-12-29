let EXPLORER = "https://explorer.testnet.chain.robinhood.com";
let VAULT_NAV = 99900;
const REBALANCE_TX = "0x965024cf963b59a46e157e369dbedd954236253bedf635d678b9b52a4d535e63";
let APP_CONFIG = {
  chainId: 46630,
  network: "Robinhood Chain Testnet",
  networkId: "testnet",
  rpc: "https://rpc.testnet.chain.robinhood.com",
  explorer: EXPLORER,
  contracts: {},
};

let CONTRACTS = [
  { id: "vault", name: "QuantumRebalancerVault", address: "0x2366888aB3f8c04F910c8477C9b52C1ADdD30390" },
  { id: "usdg", name: "Mock USDG", address: "0xbC7768288fD7FDf8234116fE8F160B32AD146b63" },
  { id: "oracle", name: "MockPriceOracle", address: "0x364928Ed5af46183CF2A2b12e867029691EE88C9" },
  { id: "adapter", name: "MockSwapAdapter", address: "0x0224780f6868cd3c32481Cf2de404d5922d2780c" },
  { id: "NVDA", name: "NVDA", address: "0xd01099f43A1120A5fd0aE8f436A2099E38231A09" },
  { id: "AAPL", name: "AAPL", address: "0x998E39fa050EA0FbdDD22E8402BB4ddb73Ac9fE1" },
  { id: "MSFT", name: "MSFT", address: "0x29aEe827c53736B15ba2d49b027c860800Ab82b7" },
  { id: "GOOGL", name: "GOOGL", address: "0x4906664B178C375bf175D00534D4A940f147E4ed" },
  { id: "SPY", name: "SPY", address: "0x270D5077de8FD1eA8907F193918043732b48eCF7" },
];

let TOKEN_ADDRESS = Object.fromEntries(CONTRACTS.filter((item) => item.address && ["NVDA", "AAPL", "MSFT", "GOOGL", "SPY"].includes(item.id)).map((item) => [item.id, item.address]));

const TOKENS = [
  { id: "NVDA", name: "NVIDIA", color: "#16140F", price: 140 },
  { id: "AAPL", name: "Apple", color: "#D9381E", price: 220 },
  { id: "MSFT", name: "Microsoft", color: "#1D4ED8", price: 420 },
  { id: "GOOGL", name: "Alphabet", color: "#8A5A12", price: 175 },
  { id: "SPY", name: "S&P 500 ETF", color: "#1F6B45", price: 580 },
];

const SAMPLE = {
  tickers: ["NVDA", "AAPL", "MSFT", "GOOGL", "SPY"],
  mu: [0.42, 0.18, 0.20, 0.16, 0.12],
  vol: [0.48, 0.28, 0.26, 0.30, 0.17],
  corr: [
    [1.00, 0.55, 0.58, 0.52, 0.62],
    [0.55, 1.00, 0.68, 0.64, 0.78],
    [0.58, 0.68, 1.00, 0.70, 0.80],
    [0.52, 0.64, 0.70, 1.00, 0.76],
    [0.62, 0.78, 0.80, 0.76, 1.00],
  ],
};

const NUMBER_WORDS = ["Zero", "One", "Two", "Three", "Four", "Five"];

const state = {
  selected: new Set(TOKENS.map((token) => token.id)),
  lastPayload: null,
  backendAvailable: false,
  networkOk: false,
};

const els = {
  tokenGrid: document.getElementById("tokenGrid"),
  riskAversion: document.getElementById("riskAversion"),
  cardinality: document.getElementById("cardinality"),
  maxWeight: document.getElementById("maxWeight"),
  slippage: document.getElementById("slippage"),
  riskValue: document.getElementById("riskValue"),
  cardinalityValue: document.getElementById("cardinalityValue"),
  weightValue: document.getElementById("weightValue"),
  slippageValue: document.getElementById("slippageValue"),
  runButton: document.getElementById("runButton"),
  controlHint: document.getElementById("controlHint"),
  backendPill: document.getElementById("backendPill"),
  networkPill: document.getElementById("networkPill"),
  modeBanner: document.getElementById("modeBanner"),
  donut: document.getElementById("donut"),
  legend: document.getElementById("legend"),
  ledgerBody: document.getElementById("ledgerBody"),
  metrics: document.getElementById("metrics"),
  quboHash: document.getElementById("quboHash"),
  qaoaHash: document.getElementById("qaoaHash"),
  guardrailList: document.getElementById("guardrailList"),
  guardSummary: document.getElementById("guardSummary"),
  networkDetail: document.getElementById("networkDetail"),
  payloadView: document.getElementById("payloadView"),
  copyPayload: document.getElementById("copyPayload"),
  payloadDetails: document.getElementById("payloadDetails"),
  heroKicker: document.getElementById("heroKicker"),
  heroTitle: document.getElementById("heroTitle"),
  heroCopy: document.getElementById("heroCopy"),
  heroReturn: document.getElementById("heroReturn"),
  heroSharpe: document.getElementById("heroSharpe"),
  donutVol: document.getElementById("donutVol"),
  donutRisk: document.getElementById("donutRisk"),
  donutMaxWeight: document.getElementById("donutMaxWeight"),
  ledgerTotalLabel: document.getElementById("ledgerTotalLabel"),
  ledgerTotalWeight: document.getElementById("ledgerTotalWeight"),
  ledgerTotalBps: document.getElementById("ledgerTotalBps"),
  ledgerTotalValue: document.getElementById("ledgerTotalValue"),
  ledgerTotalSelected: document.getElementById("ledgerTotalSelected"),
  footerQubo: document.getElementById("footerQubo"),
  footerQaoa: document.getElementById("footerQaoa"),
  footerSolver: document.getElementById("footerSolver"),
  contractGrid: document.getElementById("contractGrid"),
};

function selectedTickers() {
  return TOKENS.map((token) => token.id).filter((id) => state.selected.has(id));
}

function displayTicker(ticker) {
  return ticker === "GOOG" ? "GOOGL" : ticker;
}

function tokenMeta(ticker) {
  const id = displayTicker(ticker);
  return TOKENS.find((token) => token.id === id) || { id, name: id, color: "#CFC9BC", price: 1 };
}

function explorerAddress(address) {
  if (!address) return configuredExplorer();
  return `${configuredExplorer()}/address/${address}`;
}

function configuredExplorer() {
  return APP_CONFIG.explorer || EXPLORER;
}

function applyRuntimeConfig(config) {
  if (!config) return;
  APP_CONFIG = config;
  EXPLORER = config.explorer || EXPLORER;
  const contracts = config.contracts || {};
  const mainnet = config.networkId === "mainnet";
  CONTRACTS = [
    { id: "vault", name: "QuantumRebalancerVault", address: contracts.VAULT || "" },
    { id: "usdg", name: mainnet ? "USDG" : "Mock USDG", address: contracts.USDG || "" },
    { id: "oracle", name: mainnet ? "ChainlinkPriceOracle" : "MockPriceOracle", address: contracts.ORACLE || "" },
    { id: "adapter", name: mainnet ? "UniswapV3SwapAdapter" : "MockSwapAdapter", address: contracts.ADAPTER || contracts.SWAP_ROUTER || "" },
    { id: "NVDA", name: "NVDA", address: contracts.NVDA || "" },
    { id: "AAPL", name: "AAPL", address: contracts.AAPL || "" },
    { id: "MSFT", name: "MSFT", address: contracts.MSFT || "" },
    { id: "GOOGL", name: "GOOGL", address: contracts.GOOGL || "" },
    { id: "SPY", name: "SPY", address: contracts.SPY || "" },
  ].filter((item) => item.address);
  TOKEN_ADDRESS = Object.fromEntries(CONTRACTS.filter((item) => ["NVDA", "AAPL", "MSFT", "GOOGL", "SPY"].includes(item.id)).map((item) => [item.id, item.address]));
  const vaultLink = document.getElementById("vaultLink");
  if (vaultLink && contracts.VAULT) {
    vaultLink.href = explorerAddress(contracts.VAULT);
    vaultLink.textContent = `Vault ${contracts.VAULT.slice(0, 6)}…${contracts.VAULT.slice(-4)}`;
  }
  const contractsTitle = document.getElementById("contractsTitle");
  if (contractsTitle) contractsTitle.textContent = mainnet ? "Mainnet contracts" : "Testnet contracts";
  const payloadSub = document.querySelector(".payload-sub");
  if (payloadSub) payloadSub.textContent = `Ready for QuantumRebalancerVault on chain ${config.chainId}.`;
  renderContracts();
}

async function loadRuntimeConfig() {
  try {
    const config = await readJson("/api/config");
    applyRuntimeConfig(config);
    return config;
  } catch {
    return APP_CONFIG;
  }
}

function shortHash(value) {
  if (!value || value.length < 14) return value || "—";
  return `${value.slice(0, 10)}…${value.slice(-6)}`;
}

function formatUsd(value) {
  return value.toLocaleString("en-US", { style: "currency", currency: "USD" });
}

function formatBps(value) {
  return `${Number(value).toLocaleString("en-US")} bps`;
}

function escapeHtml(value) {
  return String(value)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

function renderContracts() {
  els.contractGrid.innerHTML = CONTRACTS.map((item) => `
    <a href="${explorerAddress(item.address)}" target="_blank" rel="noopener noreferrer">
      <span class="lbl">${escapeHtml(item.id === "vault" ? "Vault" : item.id === "usdg" ? "Quote token" : item.id === "oracle" ? "Oracle" : item.id === "adapter" ? "Swap adapter" : "Stock Token")}</span>
      <b>${escapeHtml(item.name)}</b>
      <span>${escapeHtml(item.address)}</span>
    </a>
  `).join("");
}

function renderTokens() {
  els.tokenGrid.querySelectorAll(".token").forEach((node) => node.remove());
  for (const token of TOKENS) {
    const label = document.createElement("label");
    label.className = `token${state.selected.has(token.id) ? " active" : ""}`;
    label.innerHTML = `<input type="checkbox" ${state.selected.has(token.id) ? "checked" : ""} /><span><strong>${token.id}</strong><small>${token.name}</small></span>`;
    label.querySelector("input").addEventListener("change", (event) => {
      if (event.target.checked) state.selected.add(token.id);
      else state.selected.delete(token.id);
      syncControls();
      renderTokens();
    });
    els.tokenGrid.appendChild(label);
  }
}

function syncControls() {
  const selected = selectedTickers();
  const maxCard = Math.max(1, selected.length);
  els.cardinality.max = String(maxCard);
  if (Number(els.cardinality.value) > maxCard) els.cardinality.value = String(maxCard);
  els.riskValue.textContent = Number(els.riskAversion.value).toFixed(1);
  els.cardinalityValue.textContent = els.cardinality.value;
  els.weightValue.textContent = `${els.maxWeight.value} bps`;
  els.slippageValue.textContent = `${els.slippage.value} bps`;
  els.donutRisk.textContent = Number(els.riskAversion.value).toFixed(1);
  els.donutMaxWeight.textContent = `${Math.round(Number(els.maxWeight.value) / 100)}%`;
  els.metrics.querySelector('[data-metric="risk"]').textContent = Number(els.riskAversion.value).toFixed(1);
  els.metrics.querySelector('[data-metric="maxWeight"]').textContent = `${Math.round(Number(els.maxWeight.value) / 100)}%`;
  els.metrics.querySelector('[data-metric="slippage"]').textContent = `${els.slippage.value} bps`;
  const feasible = selected.length >= 2 && Number(els.cardinality.value) * Number(els.maxWeight.value) >= 10000;
  els.runButton.disabled = !feasible;
  els.controlHint.textContent = feasible
    ? `${selected.length} names selected. QAOA will keep at most ${els.cardinality.value} active.`
    : "Select at least two names and keep cardinality × max weight at or above 100%.";
  if (!state.lastPayload) {
    els.heroKicker.textContent = `Quarterly rebalance · QAOA optimal basket · cardinality ${els.cardinality.value} / ${selected.length || 5}`;
  }
}

function setPill(node, text, kind) {
  node.innerHTML = `<i class="sq"></i>${escapeHtml(text)}`;
  node.className = `pill ${kind || ""}`.trim();
}

async function readJson(url, options) {
  const response = await fetch(url, options);
  const data = await response.json().catch(() => ({}));
  if (!response.ok) {
    throw new Error(data.error || `${url} failed`);
  }
  return data;
}

async function refreshStatus() {
  try {
    const health = await readJson("/api/health");
    state.backendAvailable = Boolean(health.qiskit && health.qiskit.available);
    setPill(els.backendPill, state.backendAvailable ? `QAOA · Qiskit ${health.qiskit.version}` : "Optimizer degraded", state.backendAvailable ? "ok" : "warn");
  } catch {
    state.backendAvailable = false;
    setPill(els.backendPill, "Static · QAOA API unavailable", "warn");
    els.modeBanner.textContent = "The live Qiskit endpoint is not reachable. The dashboard will use a labeled classical fallback on sample data.";
    if ((document.body.dataset.view || "dashboard") === "dashboard") els.modeBanner.classList.remove("hidden");
  }

  try {
    const network = await readJson("/api/network").catch(() => fetchConfiguredNetwork());
    if (network.ok) {
      state.networkOk = true;
      setPill(els.networkPill, `Verified · Block ${network.blockNumber}`, "ok");
      els.networkDetail.textContent = `${network.network} · chain ID ${network.chainId} · block ${network.blockNumber} · gas ${network.gasToken}`;
    } else {
      state.networkOk = false;
      setPill(els.networkPill, `${APP_CONFIG.networkId === "mainnet" ? "Mainnet" : "Testnet"} RPC unreachable`, "warn");
      els.networkDetail.textContent = network.error || `Could not read ${APP_CONFIG.network} status.`;
    }
  } catch (error) {
    state.networkOk = false;
    setPill(els.networkPill, `${APP_CONFIG.networkId === "mainnet" ? "Mainnet" : "Testnet"} RPC unreachable`, "warn");
    els.networkDetail.textContent = error.message;
  }

  if (!state.lastPayload) renderGuardrails([]);
}

function applyLiveVault(stats) {
  if (!stats || !stats.ok) return;
  const nav = Number(stats.totalAssetsFormatted);
  if (Number.isFinite(nav) && nav > 0) {
    VAULT_NAV = nav;
    if (state.lastPayload) renderLedger(allocationRows(state.lastPayload));
    else renderLedger(allocationRows(null));
  }
}

async function fetchConfiguredNetwork() {
  const rpc = APP_CONFIG.rpc || "https://rpc.testnet.chain.robinhood.com";
  const post = async (method) => {
    const response = await fetch(rpc, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params: [] }),
    });
    const body = await response.json();
    return body.result;
  };
  const chainId = parseInt(await post("eth_chainId"), 16);
  const blockNumber = parseInt(await post("eth_blockNumber"), 16);
  return {
    ok: chainId === APP_CONFIG.chainId,
    chainId,
    blockNumber,
    network: APP_CONFIG.network,
    gasToken: "ETH",
  };
}

function covariance(indices) {
  return indices.map((i) => indices.map((j) => SAMPLE.vol[i] * SAMPLE.vol[j] * SAMPLE.corr[i][j]));
}

function classicalFallback(request) {
  const indices = request.tickers.map((ticker) => SAMPLE.tickers.indexOf(displayTicker(ticker)));
  const mu = indices.map((i) => SAMPLE.mu[i]);
  const cov = covariance(indices);
  const scores = mu.map((value, i) => value - request.riskAversion * cov[i][i]);
  const order = scores.map((score, i) => [score, i]).sort((a, b) => b[0] - a[0]);
  const chosen = order.slice(0, request.cardinality).map((entry) => entry[1]);
  const raw = request.tickers.map((_, i) => (chosen.includes(i) ? 1 / SAMPLE.vol[indices[i]] : 0));
  const capped = projectWeights(raw, request.maxWeightBps / 10000);
  const weightsBps = toBps(capped, request.maxWeightBps);
  const weights = weightsBps.map((bps) => bps / 10000);
  const expectedReturn = weights.reduce((sum, weight, i) => sum + weight * mu[i], 0);
  const variance = weights.reduce((sum, wi, i) => sum + weights.reduce((inner, wj, j) => inner + wi * cov[i][j] * wj, 0), 0);
  const volatility = Math.sqrt(Math.max(variance, 0));
  const selected = request.tickers.filter((_, i) => weightsBps[i] > 0).map(displayTicker);
  return {
    mode: "classical-fallback",
    chainId: APP_CONFIG.chainId,
    function: "rebalance",
    rebalance: {
      tokens: request.tickers.map((ticker) => TOKEN_ADDRESS[displayTicker(ticker)] || `0x${"00".repeat(20)}`),
      targetWeightsBps: weightsBps,
      quboHash: null,
      qaoaRunHash: null,
      deadline: Math.floor(Date.now() / 1000) + 3600,
      maxSlippageBps: request.maxSlippageBps,
      swaps: [],
    },
    optimizer: {
      tickers: request.tickers.map(displayTicker),
      selected,
      weightsBps: Object.fromEntries(request.tickers.map((ticker, i) => [displayTicker(ticker), weightsBps[i]])),
      metrics: {
        expectedReturn,
        volatility,
        sharpe: volatility > 0 ? expectedReturn / volatility : 0,
      },
    },
    guardrails: {
      ok: Math.max(...weightsBps) <= request.maxWeightBps && selected.length <= request.cardinality && weightsBps.reduce((sum, value) => sum + value, 0) === 10000,
      checks: [
        { label: "Max weight per asset", ok: Math.max(...weightsBps) <= request.maxWeightBps, detail: `peak ${Math.max(...weightsBps)} bps` },
        { label: "Max cardinality", ok: selected.length <= request.cardinality, detail: `${selected.length} active` },
        { label: "Fully invested weights", ok: weightsBps.reduce((sum, value) => sum + value, 0) === 10000, detail: `sum ${weightsBps.reduce((sum, value) => sum + value, 0)} bps` },
        { label: "Slippage bound", ok: request.maxSlippageBps <= 100, detail: `${request.maxSlippageBps} bps / vault max 100 bps` },
        { label: "Price staleness bound", ok: true, detail: "vault default 3 days" },
        { label: "Submission deadline", ok: true, detail: "local fallback deadline" },
        { label: "Target chain", ok: true, detail: `payload chainId ${APP_CONFIG.chainId}` },
      ],
    },
  };
}

function projectWeights(raw, maxWeight) {
  let weights = raw.map((value) => Math.max(0, value));
  const total = weights.reduce((sum, value) => sum + value, 0) || 1;
  weights = weights.map((value) => value / total);
  for (let n = 0; n < 12; n += 1) {
    weights = weights.map((value) => Math.min(value, maxWeight));
    const deficit = 1 - weights.reduce((sum, value) => sum + value, 0);
    const free = weights.map((value, i) => (value > 0 && value < maxWeight - 1e-9 ? i : -1)).filter((i) => i >= 0);
    if (Math.abs(deficit) < 1e-9 || free.length === 0) break;
    for (const i of free) weights[i] += deficit / free.length;
  }
  const sum = weights.reduce((acc, value) => acc + value, 0) || 1;
  return weights.map((value) => value / sum);
}

function toBps(weights, maxWeightBps) {
  const raw = weights.map((weight) => weight * 10000);
  const floored = raw.map((value) => Math.floor(value));
  let remainder = 10000 - floored.reduce((sum, value) => sum + value, 0);
  const order = raw.map((value, i) => [value - floored[i], i]).sort((a, b) => b[0] - a[0]);
  for (let i = 0; i < remainder; i += 1) floored[order[i % order.length][1]] += 1;
  for (let i = 0; i < floored.length; i += 1) {
    if (floored[i] > maxWeightBps) {
      const overflow = floored[i] - maxWeightBps;
      floored[i] = maxWeightBps;
      const receiver = floored.findIndex((value, idx) => idx !== i && value < maxWeightBps);
      if (receiver >= 0) floored[receiver] += overflow;
    }
  }
  return floored;
}

function allocationRows(payload) {
  const tickers = (payload?.optimizer?.tickers || TOKENS.map((token) => token.id)).map(displayTicker);
  const weights = payload?.rebalance?.targetWeightsBps || tickers.map(() => 0);
  return tickers.map((ticker, i) => {
    const meta = tokenMeta(ticker);
    const bps = Number(weights[i] || 0);
    const value = VAULT_NAV * (bps / 10000);
    return {
      ticker,
      name: meta.name,
      color: bps > 0 ? meta.color : "#CFC9BC",
      bps,
      pct: bps / 100,
      tokens: bps > 0 ? value / meta.price : 0,
      value,
      address: TOKEN_ADDRESS[ticker],
    };
  });
}

function renderLegend(rows) {
  els.legend.innerHTML = rows.map((row) => `
    <div class="${row.bps ? "" : "off"}"><i style="background:${row.color}"></i><b>${escapeHtml(row.ticker)}</b><span>${Math.round(row.pct)}%</span></div>
  `).join("");
}

function renderLedger(rows) {
  els.ledgerBody.innerHTML = rows.map((row, i) => `
    <tr class="${row.bps ? "" : "off"}">
      <td>
        <div class="asset">
          <span class="idx">0${i + 1}</span>
          <a href="${explorerAddress(row.address)}" target="_blank" rel="noopener noreferrer"><b>${escapeHtml(row.ticker)}</b></a>
          <small>${escapeHtml(row.name)}</small>
        </div>
      </td>
      <td data-label="Weight"><span class="wbar"><i style="width:${row.pct}%;background:${row.color}"></i></span>${Math.round(row.pct)}%</td>
      <td data-label="Target">${formatBps(row.bps)}</td>
      <td data-label="Tokens">${row.bps ? row.tokens.toFixed(2) : "—"}</td>
      <td data-label="Value">${row.bps ? formatUsd(row.value) : "—"}</td>
      <td data-label="Status"><span class="sel ${row.bps ? "y" : "n"}">${row.bps ? "SELECTED" : "EXCLUDED"}</span></td>
    </tr>
  `).join("");
  const selected = rows.filter((row) => row.bps > 0);
  const totalBps = rows.reduce((sum, row) => sum + row.bps, 0);
  els.ledgerTotalLabel.textContent = `Total · ${rows.length} assets`;
  els.ledgerTotalWeight.textContent = totalBps ? `${Math.round(totalBps / 100)}%` : "—";
  els.ledgerTotalBps.textContent = totalBps ? formatBps(totalBps) : "—";
  els.ledgerTotalValue.textContent = totalBps ? formatUsd(VAULT_NAV) : "—";
  els.ledgerTotalSelected.textContent = `${selected.length} selected`;
}

function renderDonut(rows) {
  const cx = 115;
  const cy = 115;
  const r = 88;
  const sw = 30;
  const circ = 2 * Math.PI * r;
  const held = rows.filter((row) => row.bps > 0);
  let offset = 0;
  let svg = `<circle cx="${cx}" cy="${cy}" r="${r}" fill="none" stroke="#EFECE5" stroke-width="${sw}"/>`;
  held.forEach((row) => {
    const portion = row.bps / 10000;
    const len = Math.max(circ * portion - 3, 0);
    svg += `<circle cx="${cx}" cy="${cy}" r="${r}" fill="none" stroke="${row.color}" stroke-width="${sw}" stroke-dasharray="${len} ${circ - len}" stroke-dashoffset="${-offset}" transform="rotate(-90 ${cx} ${cy})"/>`;
    const mid = ((offset + circ * portion / 2) / circ) * 2 * Math.PI - Math.PI / 2;
    const lx = cx + Math.cos(mid) * r;
    const ly = cy + Math.sin(mid) * r;
    svg += `<text x="${lx}" y="${ly + 4}" text-anchor="middle" fill="#fff" font-family="DM Mono, monospace" font-size="11">${Math.round(row.pct)}</text>`;
    offset += circ * portion;
  });
  svg += `<circle cx="${cx}" cy="${cy}" r="${r + sw / 2 + 8}" fill="none" stroke="#E2DDD3"/>`;
  svg += `<text x="${cx}" y="${cy - 6}" text-anchor="middle" font-family="Instrument Serif, Georgia, serif" font-size="40" fill="#16140F">${held.length} / ${rows.length || 5}</text>`;
  svg += `<text x="${cx}" y="${cy + 16}" text-anchor="middle" font-family="DM Mono, monospace" font-size="10" letter-spacing="1.5" fill="#7A756B">ASSETS HELD</text>`;
  els.donut.innerHTML = svg;
}

function renderIdle() {
  const rows = allocationRows(null);
  renderDonut(rows);
  renderLegend(rows);
  renderLedger(rows);
  renderGuardrails([]);
}

function renderGuardrails(checks) {
  const items = checks.length
    ? checks
    : [
        { label: "Max weight per asset", ok: null, detail: "Run a rebalance to evaluate vault guardrails." },
        { label: "Max cardinality", ok: null, detail: "" },
        { label: "Fully invested weights", ok: null, detail: "" },
        { label: "Slippage bound", ok: null, detail: "" },
        { label: "Price staleness bound", ok: null, detail: "" },
        { label: "Submission deadline", ok: null, detail: "" },
        { label: "Target chain", ok: null, detail: "" },
      ];
  const passed = items.filter((check) => check.ok === true).length;
  els.guardSummary.textContent = checks.length ? `${passed} / ${checks.length} passed` : "Awaiting run";
  const verified = {
    label: "Verified on-chain",
    ok: state.networkOk,
    detail: state.networkOk ? `${APP_CONFIG.network} live` : `Waiting for ${APP_CONFIG.networkId} status`,
  };
  els.guardrailList.innerHTML = items.map((check) => {
    const mark = check.ok === true ? "✓" : check.ok === false ? "!" : "·";
    const klass = check.ok === false ? "bad" : "";
    return `<div class="${klass}"><i>${mark}</i><span>${escapeHtml(check.label)}${check.detail ? `<small>${escapeHtml(check.detail)}</small>` : ""}</span></div>`;
  }).join("") + `<div class="verified ${verified.ok ? "" : "bad"}"><i>${verified.ok ? "●" : "·"}</i><span>${escapeHtml(verified.label)}<small>${escapeHtml(verified.detail)}</small></span></div>`;
}

function renderResult(payload) {
  state.lastPayload = payload;
  const rows = allocationRows(payload);
  renderDonut(rows);
  renderLegend(rows);
  renderLedger(rows);

  const metrics = payload.optimizer.metrics;
  const expected = `${(metrics.expectedReturn * 100).toFixed(2)}%`;
  const vol = `${(metrics.volatility * 100).toFixed(2)}%`;
  const sharpe = metrics.sharpe.toFixed(2);
  els.metrics.querySelector('[data-metric="return"]').textContent = expected;
  els.metrics.querySelector('[data-metric="vol"]').textContent = vol;
  els.metrics.querySelector('[data-metric="sharpe"]').textContent = sharpe;
  els.heroReturn.textContent = expected;
  els.heroSharpe.textContent = sharpe;
  els.donutVol.textContent = vol;

  const selected = payload.optimizer.selected.map(displayTicker);
  const names = selected.join(", ");
  const count = selected.length;
  const word = NUMBER_WORDS[count] || String(count);
  els.heroKicker.textContent = `Quarterly rebalance · QAOA optimal basket · cardinality ${count} / ${rows.length}`;
  els.heroTitle.innerHTML = `${word} asset${count === 1 ? "" : "s"}, chosen<br />by a <em>quantum</em> optimiser.`;
  els.heroCopy.textContent = payload.mode === "local-qaoa"
    ? `A Qiskit Aer SamplerV2 QAOA run selected ${names}. The result is ready to commit on-chain.`
    : `Classical fallback selected ${names}. Start web/server.py to execute the live Qiskit QAOA optimiser and produce commitment hashes.`;

  const qubo = payload.rebalance.quboHash || "Unavailable in static fallback";
  const qaoa = payload.rebalance.qaoaRunHash || "Unavailable in static fallback";
  els.quboHash.textContent = qubo;
  els.qaoaHash.textContent = qaoa;
  els.footerQubo.textContent = payload.rebalance.quboHash ? shortHash(payload.rebalance.quboHash) : "unavailable";
  els.footerQaoa.textContent = payload.rebalance.qaoaRunHash ? shortHash(payload.rebalance.qaoaRunHash) : "unavailable";
  els.footerSolver.textContent = payload.mode === "local-qaoa"
    ? "Qiskit Aer SamplerV2 · QAOA"
    : "Classical fallback · sample moments";

  renderGuardrails(payload.guardrails?.checks || []);
  els.payloadView.textContent = JSON.stringify(payload.rebalance, null, 2);
  els.copyPayload.disabled = false;
  els.payloadDetails.open = true;

  if (payload.mode !== "local-qaoa") {
    els.modeBanner.textContent = "Running in static/classical fallback mode. Start web/server.py to execute the real Qiskit QAOA optimizer and produce commitment hashes.";
    if ((document.body.dataset.view || "dashboard") === "dashboard") els.modeBanner.classList.remove("hidden");
  } else {
    els.modeBanner.classList.add("hidden");
  }
}

async function runRebalance() {
  const request = {
    tickers: selectedTickers(),
    cardinality: Number(els.cardinality.value),
    maxWeightBps: Number(els.maxWeight.value),
    riskAversion: Number(els.riskAversion.value),
    maxSlippageBps: Number(els.slippage.value),
  };
  els.runButton.disabled = true;
  els.runButton.textContent = "Running QAOA…";
  try {
    const payload = await readJson("/api/optimize", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(request),
    });
    renderResult(payload);
  } catch (error) {
    renderResult(classicalFallback(request));
    els.controlHint.textContent = `Backend unavailable (${error.message}). Showing classical fallback.`;
  } finally {
    els.runButton.textContent = "Run QAOA Rebalance";
    syncControls();
  }
}

function currentRoute() {
  const path = (location.pathname || "/").replace(/\/+$/, "") || "/";
  if (path.endsWith("/how-it-works") || location.hash === "#how-it-works") return "how";
  if (path.endsWith("/docs") || location.hash === "#docs") return "docs";
  return "dashboard";
}

function routePath(route) {
  if (route === "how") return "/how-it-works";
  if (route === "docs") return "/docs";
  return "/";
}

function applyRoute(route, { push = false, hash = "" } = {}) {
  const view = route === "how" || route === "docs" ? route : "dashboard";
  document.querySelectorAll(".view").forEach((node) => {
    const active = node.dataset.view === view;
    node.classList.toggle("active", active);
    node.hidden = !active;
  });
  document.querySelectorAll("[data-route]").forEach((link) => {
    link.classList.toggle("on", link.dataset.route === view);
  });
  document.body.dataset.view = view;
  if (els.runButton) els.runButton.classList.toggle("hidden", view !== "dashboard");
  if (els.modeBanner && view !== "dashboard") els.modeBanner.classList.add("hidden");
  if (els.modeBanner && view === "dashboard" && state.lastPayload && state.lastPayload.mode !== "local-qaoa") {
    els.modeBanner.classList.remove("hidden");
  }
  const titles = {
    dashboard: "Quantum Rebalancer",
    how: "How It Works · Quantum Rebalancer",
    docs: "Docs · Quantum Rebalancer",
  };
  document.title = titles[view];
  const next = `${routePath(view)}${hash || ""}`;
  if (push && `${location.pathname}${location.hash}` !== next) {
    history.pushState({ route: view }, "", next);
  }
  if (hash) {
    const target = document.querySelector(hash);
    if (target) target.scrollIntoView({ behavior: "smooth", block: "start" });
  } else if (push) {
    window.scrollTo(0, 0);
  }
}

function bindNav() {
  document.addEventListener("click", (event) => {
    const link = event.target.closest("a[data-route], a[href^='/docs#'], a[href^='/how-it-works#']");
    if (!link || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    const url = new URL(link.href, location.origin);
    if (url.origin !== location.origin) return;
    event.preventDefault();
    const route = url.pathname.includes("how-it-works") ? "how" : url.pathname.includes("/docs") ? "docs" : "dashboard";
    applyRoute(route, { push: true, hash: url.hash });
  });
  window.addEventListener("popstate", () => applyRoute(currentRoute(), { hash: location.hash }));
  applyRoute(currentRoute(), { hash: location.hash });
}

els.riskAversion.addEventListener("input", syncControls);
els.cardinality.addEventListener("input", syncControls);
els.maxWeight.addEventListener("input", syncControls);
els.slippage.addEventListener("input", syncControls);
els.runButton.addEventListener("click", runRebalance);
els.copyPayload.addEventListener("click", async (event) => {
  event.preventDefault();
  event.stopPropagation();
  if (!state.lastPayload) return;
  await navigator.clipboard.writeText(JSON.stringify(state.lastPayload.rebalance, null, 2));
  els.copyPayload.textContent = "Copied";
  setTimeout(() => { els.copyPayload.textContent = "Copy JSON"; }, 1200);
});

renderContracts();
renderTokens();
syncControls();
renderIdle();
bindNav();
window.addEventListener("vault:update", (event) => applyLiveVault(event.detail));
loadRuntimeConfig().then(() => refreshStatus()).then(() => {
  if (!state.lastPayload) runRebalance();
});
