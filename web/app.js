const TOKENS = [
  { id: "NVDA", name: "NVIDIA", color: "#76b900" },
  { id: "AAPL", name: "Apple", color: "#c5ced6" },
  { id: "MSFT", name: "Microsoft", color: "#3aa0ff" },
  { id: "GOOG", name: "Alphabet", color: "#fbbc04" },
  { id: "SPY", name: "S&P 500 ETF", color: "#9b8cff" },
];

const SAMPLE = {
  tickers: ["NVDA", "AAPL", "MSFT", "GOOG", "SPY"],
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

const state = {
  selected: new Set(TOKENS.map((token) => token.id)),
  lastPayload: null,
  backendAvailable: false,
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
  resultSubtitle: document.getElementById("resultSubtitle"),
  donut: document.getElementById("donut"),
  bars: document.getElementById("bars"),
  metrics: document.getElementById("metrics"),
  quboHash: document.getElementById("quboHash"),
  qaoaHash: document.getElementById("qaoaHash"),
  guardrailList: document.getElementById("guardrailList"),
  networkDetail: document.getElementById("networkDetail"),
  payloadView: document.getElementById("payloadView"),
  copyPayload: document.getElementById("copyPayload"),
};

function selectedTickers() {
  return TOKENS.map((token) => token.id).filter((id) => state.selected.has(id));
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
  const feasible = selected.length >= 2 && Number(els.cardinality.value) * Number(els.maxWeight.value) >= 10000;
  els.runButton.disabled = !feasible;
  els.controlHint.textContent = feasible
    ? `${selected.length} names selected. QAOA will keep at most ${els.cardinality.value} active.`
    : "Select at least two names and keep cardinality × max weight at or above 100%.";
}

function setPill(node, text, kind) {
  node.textContent = text;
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
    setPill(els.backendPill, state.backendAvailable ? `QAOA backend · Qiskit ${health.qiskit.version}` : "Optimizer backend degraded", state.backendAvailable ? "ok" : "warn");
  } catch {
    state.backendAvailable = false;
    setPill(els.backendPill, "Static mode · QAOA API unavailable", "warn");
    els.modeBanner.textContent = "The live Qiskit endpoint is not reachable. The dashboard will use a labeled classical fallback on sample data.";
    els.modeBanner.classList.remove("hidden");
  }

  try {
    const network = state.backendAvailable || true
      ? await readJson("/api/network").catch(() => fetchTestnetDirect())
      : await fetchTestnetDirect();
    if (network.ok) {
      setPill(els.networkPill, `Testnet live · block ${network.blockNumber}`, "ok");
      els.networkDetail.textContent = `${network.network} · chain ID ${network.chainId} · block ${network.blockNumber} · gas ${network.gasToken}`;
    } else {
      setPill(els.networkPill, "Testnet RPC unreachable", "warn");
      els.networkDetail.textContent = network.error || "Could not read Robinhood Chain Testnet status.";
    }
  } catch (error) {
    setPill(els.networkPill, "Testnet RPC unreachable", "warn");
    els.networkDetail.textContent = error.message;
  }
}

async function fetchTestnetDirect() {
  const rpc = "https://rpc.testnet.chain.robinhood.com";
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
    ok: chainId === 46630,
    chainId,
    blockNumber,
    network: "Robinhood Chain Testnet",
    gasToken: "ETH",
  };
}

function covariance(indices) {
  return indices.map((i) => indices.map((j) => SAMPLE.vol[i] * SAMPLE.vol[j] * SAMPLE.corr[i][j]));
}

function classicalFallback(request) {
  const indices = request.tickers.map((ticker) => SAMPLE.tickers.indexOf(ticker));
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
  const selected = request.tickers.filter((_, i) => weightsBps[i] > 0);
  return {
    mode: "classical-fallback",
    chainId: 46630,
    function: "rebalance",
    rebalance: {
      tokens: request.tickers.map(() => "0x" + "00".repeat(20)),
      targetWeightsBps: weightsBps,
      quboHash: null,
      qaoaRunHash: null,
      deadline: Math.floor(Date.now() / 1000) + 3600,
      maxSlippageBps: request.maxSlippageBps,
      swaps: [],
    },
    optimizer: {
      tickers: request.tickers,
      selected,
      weightsBps: Object.fromEntries(request.tickers.map((ticker, i) => [ticker, weightsBps[i]])),
      metrics: {
        expectedReturn,
        volatility,
        sharpe: volatility > 0 ? expectedReturn / volatility : 0,
      },
    },
    guardrails: {
      ok: Math.max(...weightsBps) <= request.maxWeightBps && selected.length <= request.cardinality,
      checks: [
        { label: "Max weight per asset", ok: Math.max(...weightsBps) <= request.maxWeightBps, detail: `peak ${Math.max(...weightsBps)} bps` },
        { label: "Max cardinality", ok: selected.length <= request.cardinality, detail: `${selected.length} active` },
        { label: "QAOA backend", ok: false, detail: "classical fallback; hashes unavailable" },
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

function displayTicker(ticker) {
  return ticker === "GOOGL" ? "GOOG" : ticker;
}

function renderResult(payload) {
  state.lastPayload = payload;
  const tickers = payload.optimizer.tickers.map(displayTicker);
  const weights = payload.rebalance.targetWeightsBps;
  const colors = tickers.map((ticker) => TOKENS.find((token) => token.id === ticker)?.color || "#6ea8ff");
  renderDonut(weights, colors);
  els.bars.innerHTML = tickers.map((ticker, i) => `
    <div class="bar-row">
      <strong>${ticker}</strong>
      <div class="track"><div class="fill" style="width:${weights[i] / 100}%;background:${colors[i]}"></div></div>
      <span>${(weights[i] / 100).toFixed(2)}% · ${weights[i]}</span>
    </div>
  `).join("");

  const metrics = payload.optimizer.metrics;
  const values = [
    `${(metrics.expectedReturn * 100).toFixed(2)}%`,
    `${(metrics.volatility * 100).toFixed(2)}%`,
    metrics.sharpe.toFixed(2),
  ];
  els.metrics.querySelectorAll("strong").forEach((node, i) => {
    node.textContent = values[i];
  });

  els.quboHash.textContent = payload.rebalance.quboHash || "Unavailable in static fallback";
  els.qaoaHash.textContent = payload.rebalance.qaoaRunHash || "Unavailable in static fallback";
  els.resultSubtitle.textContent = payload.mode === "local-qaoa"
    ? `QAOA selected ${payload.optimizer.selected.map(displayTicker).join(", ")}.`
    : `Classical fallback selected ${payload.optimizer.selected.map(displayTicker).join(", ")}.`;

  const checks = payload.guardrails?.checks || [];
  els.guardrailList.innerHTML = checks.map((check) => `
    <li><span>${check.label}<br /><small>${check.detail || ""}</small></span><strong class="${check.ok ? "ok" : "bad"}">${check.ok ? "Pass" : "Check"}</strong></li>
  `).join("");

  els.payloadView.textContent = JSON.stringify(payload.rebalance, null, 2);
  els.copyPayload.disabled = false;

  if (payload.mode !== "local-qaoa") {
    els.modeBanner.textContent = "Running in static/classical fallback mode. Start web/server.py to execute the real Qiskit QAOA optimizer and produce commitment hashes.";
    els.modeBanner.classList.remove("hidden");
  } else {
    els.modeBanner.classList.add("hidden");
  }
}

function renderDonut(weights, colors) {
  const radius = 42;
  const circ = 2 * Math.PI * radius;
  let offset = 0;
  const rings = weights.map((bps, i) => {
    const length = (bps / 10000) * circ;
    const circle = `<circle cx="60" cy="60" r="${radius}" fill="none" stroke="${colors[i]}" stroke-width="14" stroke-dasharray="${length} ${circ - length}" stroke-dashoffset="${-offset}" transform="rotate(-90 60 60)" />`;
    offset += length;
    return circle;
  }).join("");
  els.donut.innerHTML = `<circle cx="60" cy="60" r="${radius}" fill="none" stroke="#1b2532" stroke-width="14" />${rings}<text x="60" y="64" text-anchor="middle" fill="#e8eef6" font-size="12">100%</text>`;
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

els.riskAversion.addEventListener("input", syncControls);
els.cardinality.addEventListener("input", syncControls);
els.maxWeight.addEventListener("input", syncControls);
els.slippage.addEventListener("input", syncControls);
els.runButton.addEventListener("click", runRebalance);
els.copyPayload.addEventListener("click", async () => {
  if (!state.lastPayload) return;
  await navigator.clipboard.writeText(JSON.stringify(state.lastPayload.rebalance, null, 2));
  els.copyPayload.textContent = "Copied";
  setTimeout(() => { els.copyPayload.textContent = "Copy JSON"; }, 1200);
});

renderTokens();
syncControls();
renderDonut([0, 0, 0, 0, 0], TOKENS.map((token) => token.color));
refreshStatus();
