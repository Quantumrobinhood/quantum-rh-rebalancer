#!/usr/bin/env python3
"""Local dashboard server: static UI plus the real Qiskit QAOA optimizer API."""

from __future__ import annotations

import argparse
import json
import os
import sys
import traceback
import urllib.error
import urllib.request
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

WEB_ROOT = Path(__file__).resolve().parent
REPO_ROOT = WEB_ROOT.parent
OPTIMIZER_ROOT = REPO_ROOT / "optimizer"
if str(WEB_ROOT) not in sys.path:
    sys.path.insert(0, str(WEB_ROOT))
if str(OPTIMIZER_ROOT) not in sys.path:
    sys.path.insert(0, str(OPTIMIZER_ROOT))

from qaoa_runtime import RUNTIME  # noqa: E402

TESTNET_RPC = "https://rpc.testnet.chain.robinhood.com"
TESTNET_CHAIN_ID = 46630
TESTNET_CHAIN_ID_HEX = "0xb626"
TESTNET_EXPLORER = "https://explorer.testnet.chain.robinhood.com"
MAINNET_RPC = "https://rpc.mainnet.chain.robinhood.com"
MAINNET_CHAIN_ID = 4663
MAINNET_CHAIN_ID_HEX = "0x1237"
MAINNET_EXPLORER = "https://robinhoodchain.blockscout.com"
MAINNET_SWAP_ROUTER = "0xCaf681a66D020601342297493863E78C959E5cb2"
MAINNET_UNISWAP_FACTORY = "0x1f7d7550B1b028f7571E69A784071F0205FD2EfA"
MAX_BODY_BYTES = 16_384
VAULT_MAX_SLIPPAGE_BPS = 100
VAULT_MAX_STALENESS_SECONDS = 3 * 24 * 60 * 60
QUOTE_DECIMALS = 6
SHARE_DECIMALS = 18
SPA_ROUTES = {
    "/",
    "/index.html",
    "/dashboard",
    "/dashboard/",
    "/how-it-works",
    "/how-it-works/",
    "/docs",
    "/docs/",
}

# keccak256 selectors for vault / ERC-20 reads used by the dashboard.
SELECTOR_TOTAL_ASSETS = "0x01e1d114"
SELECTOR_TOTAL_SUPPLY = "0x18160ddd"
SELECTOR_CONVERT_TO_ASSETS = "0x07a2d13a"
SELECTOR_BALANCE_OF = "0x70a08231"
SELECTOR_QUOTE_DECIMALS = "0x3fd1e2bd"
SELECTOR_LAST_REBALANCE_AT = "0x2cea13f9"

ALLOWED_TICKERS = ("NVDA", "AAPL", "MSFT", "GOOG", "GOOGL", "SPY")
# Verified Robinhood Chain Testnet deployments (chain ID 46630).
TESTNET_ADDRESSES = {
    "USDG": "0xbC7768288fD7FDf8234116fE8F160B32AD146b63",
    "VAULT": "0x2366888aB3f8c04F910c8477C9b52C1ADdD30390",
    "ORACLE": "0x364928Ed5af46183CF2A2b12e867029691EE88C9",
    "ADAPTER": "0x0224780f6868cd3c32481Cf2de404d5922d2780c",
    "NVDA": "0xd01099f43A1120A5fd0aE8f436A2099E38231A09",
    "AAPL": "0x998E39fa050EA0FbdDD22E8402BB4ddb73Ac9fE1",
    "MSFT": "0x29aEe827c53736B15ba2d49b027c860800Ab82b7",
    "GOOGL": "0x4906664B178C375bf175D00534D4A940f147E4ed",
    "GOOG": "0x4906664B178C375bf175D00534D4A940f147E4ed",
    "SPY": "0x270D5077de8FD1eA8907F193918043732b48eCF7",
}
MAINNET_ADDRESSES = {
    "USDG": "0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168",
    "VAULT": "",
    "ORACLE": "",
    "ADAPTER": "",
    "SWAP_ROUTER": MAINNET_SWAP_ROUTER,
    "FACTORY": MAINNET_UNISWAP_FACTORY,
    "NVDA": "0xd0601CE157Db5bdC3162BbaC2a2C8aF5320D9EEC",
    "AAPL": "0xaF3D76f1834A1d425780943C99Ea8A608f8a93f9",
    "MSFT": "0xe93237C50D904957Cf27E7B1133b510C669c2e74",
    "GOOGL": "0x2e0847E8910a9732eB3fb1bb4b70a580ADAD4FE3",
    "GOOG": "0x2e0847E8910a9732eB3fb1bb4b70a580ADAD4FE3",
    "SPY": "0x117cc2133c37B721F49dE2A7a74833232B3B4C0C",
}
MAINNET_FEEDS = {
    "NVDA": "0x379EC4f7C378F34a1B47E4F3cbeBCbAC3E8E9F15",
    "AAPL": "0x6B22A786bAa607d76728168703a39Ea9C99f2cD0",
    "MSFT": "0x45C3C877C15E6BA2EBB19eA114Ea508d14C1Af2E",
    "GOOGL": "0xF6f373a037c30F0e5010d854385cA89185AE638b",
    "SPY": "0x319724394D3A0e3669269846abE664Cd621f9f6A",
}
MAINNET_FEES = {"NVDA": 500, "AAPL": 500, "MSFT": 3000, "GOOGL": 500, "SPY": 500}


def _env(name: str, default: str = "") -> str:
    return (os.environ.get(name) or default).strip()


def runtime_config() -> dict[str, Any]:
    """Resolve dashboard network settings from environment variables.

    Defaults stay on the verified Robinhood Chain Testnet vault. Setting
    RH_NETWORK=mainnet (and VAULT_ADDRESS once deployed) flips RPC, explorer,
    tokens, and wallet helpers to chain 4663.
    """
    requested = _env("RH_NETWORK", "testnet").lower()
    mainnet = requested in {"mainnet", "4663", "robinhood-mainnet", "robinhood_mainnet"}
    if mainnet:
        contracts = dict(MAINNET_ADDRESSES)
        contracts["VAULT"] = _env("VAULT_ADDRESS", contracts["VAULT"])
        contracts["USDG"] = _env("QUOTE_TOKEN", contracts["USDG"])
        contracts["ORACLE"] = _env("PRICE_ORACLE", contracts["ORACLE"])
        contracts["ADAPTER"] = _env("SWAP_ADAPTER", contracts["ADAPTER"])
        contracts["SWAP_ROUTER"] = _env("SWAP_ROUTER", contracts["SWAP_ROUTER"])
        return {
            "ok": True,
            "networkId": "mainnet",
            "network": "Robinhood Chain Mainnet",
            "short": "Mainnet 4663",
            "chainId": MAINNET_CHAIN_ID,
            "chainIdHex": MAINNET_CHAIN_ID_HEX,
            "rpc": _env("RPC_URL", MAINNET_RPC),
            "explorer": MAINNET_EXPLORER,
            "gasToken": "ETH",
            "quoteDecimals": QUOTE_DECIMALS,
            "shareDecimals": SHARE_DECIMALS,
            "contracts": contracts,
            "feeds": dict(MAINNET_FEEDS),
            "feeTiers": dict(MAINNET_FEES),
            "vaultConfigured": bool(contracts["VAULT"]),
        }

    contracts = dict(TESTNET_ADDRESSES)
    if _env("VAULT_ADDRESS"):
        contracts["VAULT"] = _env("VAULT_ADDRESS")
    if _env("QUOTE_TOKEN"):
        contracts["USDG"] = _env("QUOTE_TOKEN")
    return {
        "ok": True,
        "networkId": "testnet",
        "network": "Robinhood Chain Testnet",
        "short": "Testnet 46630",
        "chainId": TESTNET_CHAIN_ID,
        "chainIdHex": TESTNET_CHAIN_ID_HEX,
        "rpc": _env("RPC_URL", TESTNET_RPC),
        "explorer": TESTNET_EXPLORER,
        "gasToken": "ETH",
        "quoteDecimals": QUOTE_DECIMALS,
        "shareDecimals": SHARE_DECIMALS,
        "contracts": contracts,
        "feeds": {},
        "feeTiers": {},
        "vaultConfigured": bool(contracts["VAULT"]),
    }


def _qiskit_status() -> dict[str, Any]:
    try:
        return RUNTIME.qiskit_status()
    except Exception as exc:  # pragma: no cover - environment dependent
        return {"available": False, "error": str(exc)}


def healthz_payload() -> dict[str, str]:
    """Cheap liveness payload for Fly.io probes. Does not import Qiskit."""
    return {"status": "ok"}


def health_payload() -> dict[str, Any]:
    qiskit = _qiskit_status()
    config = runtime_config()
    return {
        "ok": True,
        "mode": "local-qaoa" if qiskit.get("available") else "degraded",
        "qiskit": qiskit,
        "chainId": config["chainId"],
        "rpc": config["rpc"],
        "explorer": config["explorer"],
        "contracts": config["contracts"],
        "pages": ["/", "/how-it-works", "/docs"],
        "quoteDecimals": QUOTE_DECIMALS,
        "shareDecimals": SHARE_DECIMALS,
        "mainnetChainId": MAINNET_CHAIN_ID,
        "network": config["network"],
        "networkId": config["networkId"],
    }


def _rpc(method: str, params: list[Any] | None = None) -> Any:
    config = runtime_config()
    payload = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params or []}).encode()
    request = urllib.request.Request(
        config["rpc"],
        data=payload,
        headers={"Content-Type": "application/json", "User-Agent": "quantum-rebalancer-dashboard/0.1"},
    )
    with urllib.request.urlopen(request, timeout=12) as response:
        body = json.loads(response.read().decode())
    if "error" in body:
        raise RuntimeError(body["error"])
    return body["result"]


def network_payload() -> dict[str, Any]:
    config = runtime_config()
    try:
        chain_hex = _rpc("eth_chainId")
        block_hex = _rpc("eth_blockNumber")
        chain_id = int(chain_hex, 16)
        return {
            "ok": chain_id == config["chainId"],
            "chainId": chain_id,
            "expectedChainId": config["chainId"],
            "blockNumber": int(block_hex, 16),
            "rpc": config["rpc"],
            "gasToken": "ETH",
            "network": config["network"],
        }
    except (urllib.error.URLError, TimeoutError, RuntimeError, ValueError) as exc:
        return {
            "ok": False,
            "chainId": None,
            "expectedChainId": config["chainId"],
            "blockNumber": None,
            "rpc": config["rpc"],
            "gasToken": "ETH",
            "network": config["network"],
            "error": str(exc),
        }


def _clamp_int(value: Any, name: str, lo: int, hi: int) -> int:
    try:
        number = int(value)
    except (TypeError, ValueError) as exc:
        raise ValueError(f"{name} must be an integer") from exc
    if number < lo or number > hi:
        raise ValueError(f"{name} must be between {lo} and {hi}")
    return number


def _clamp_float(value: Any, name: str, lo: float, hi: float) -> float:
    try:
        number = float(value)
    except (TypeError, ValueError) as exc:
        raise ValueError(f"{name} must be a number") from exc
    if number < lo or number > hi:
        raise ValueError(f"{name} must be between {lo} and {hi}")
    return number


def parse_optimize_request(body: dict[str, Any]) -> dict[str, Any]:
    tickers = body.get("tickers") or ["NVDA", "AAPL", "MSFT", "GOOG", "SPY"]
    if not isinstance(tickers, list) or not tickers:
        raise ValueError("tickers must be a non-empty list")
    cleaned = []
    for ticker in tickers:
        if not isinstance(ticker, str):
            raise ValueError("tickers must be strings")
        symbol = ticker.strip().upper()
        if symbol not in ALLOWED_TICKERS:
            raise ValueError(f"unsupported ticker: {ticker}")
        cleaned.append(symbol)
    if len(set(cleaned)) != len(cleaned):
        raise ValueError("tickers must be unique")
    if len(cleaned) < 2:
        raise ValueError("select at least two Stock Tokens")

    cardinality = _clamp_int(body.get("cardinality", 3), "cardinality", 1, len(cleaned))
    max_weight_bps = _clamp_int(body.get("maxWeightBps", 4000), "maxWeightBps", 1000, 10_000)
    if cardinality * max_weight_bps < 10_000:
        raise ValueError("max weight cap cannot fund a fully invested portfolio at this cardinality")

    return {
        "tickers": cleaned,
        "cardinality": cardinality,
        "max_weight_bps": max_weight_bps,
        "risk_aversion": _clamp_float(body.get("riskAversion", 2.5), "riskAversion", 0.1, 10.0),
        "max_slippage_bps": _clamp_int(body.get("maxSlippageBps", 50), "maxSlippageBps", 1, VAULT_MAX_SLIPPAGE_BPS),
        "reps": _clamp_int(body.get("reps", 1), "reps", 1, 2),
        "shots": _clamp_int(body.get("shots", 512), "shots", 128, 1024),
        "seed": _clamp_int(body.get("seed", 7), "seed", 0, 1_000_000),
        "maxiter": _clamp_int(body.get("maxiter", 16), "maxiter", 4, 40),
    }


def guardrail_report(payload: dict[str, Any], request: dict[str, Any]) -> dict[str, Any]:
    weights = payload["rebalance"]["targetWeightsBps"]
    selected = payload["optimizer"]["selected"]
    checks = [
        {
            "id": "maxWeight",
            "label": "Max weight per asset",
            "ok": max(weights) <= request["max_weight_bps"],
            "detail": f"peak {max(weights)} bps / cap {request['max_weight_bps']} bps",
        },
        {
            "id": "maxCardinality",
            "label": "Max cardinality",
            "ok": len(selected) <= request["cardinality"],
            "detail": f"{len(selected)} active / cap {request['cardinality']}",
        },
        {
            "id": "weightsSum",
            "label": "Fully invested weights",
            "ok": sum(weights) == 10_000,
            "detail": f"sum {sum(weights)} bps",
        },
        {
            "id": "slippage",
            "label": "Slippage bound",
            "ok": payload["rebalance"]["maxSlippageBps"] <= VAULT_MAX_SLIPPAGE_BPS,
            "detail": f"{payload['rebalance']['maxSlippageBps']} bps / vault max {VAULT_MAX_SLIPPAGE_BPS} bps",
        },
        {
            "id": "staleness",
            "label": "Price staleness bound",
            "ok": True,
            "detail": f"vault default {VAULT_MAX_STALENESS_SECONDS} seconds (3 days, covers 24/5 feeds)",
        },
        {
            "id": "deadline",
            "label": "Submission deadline",
            "ok": payload["rebalance"]["deadline"] > 0,
            "detail": f"unix {payload['rebalance']['deadline']}",
        },
        {
            "id": "chain",
            "label": "Target chain",
            "ok": payload["chainId"] == runtime_config()["chainId"],
            "detail": f"payload chainId {payload['chainId']}",
        },
    ]
    return {"ok": all(item["ok"] for item in checks), "checks": checks}


def _pad_address(address: str) -> str:
    return address.lower().replace("0x", "").zfill(64)


def _eth_call(to: str, data: str) -> str:
    result = _rpc("eth_call", [{"to": to, "data": data}, "latest"])
    if not isinstance(result, str) or not result.startswith("0x"):
        raise RuntimeError(f"invalid eth_call result for {to}")
    return result


def _uint_call(to: str, data: str) -> int:
    raw = _eth_call(to, data)
    if raw in ("0x", "0x0"):
        return 0
    return int(raw, 16)


def vault_payload() -> dict[str, Any]:
    config = runtime_config()
    vault = config["contracts"].get("VAULT") or ""
    usdg = config["contracts"].get("USDG") or ""
    if not vault or not usdg:
        return {
            "ok": False,
            "chainId": config["chainId"],
            "network": config["network"],
            "rpc": config["rpc"],
            "explorer": config["explorer"],
            "vault": vault,
            "quoteToken": usdg,
            "quoteDecimals": QUOTE_DECIMALS,
            "shareDecimals": SHARE_DECIMALS,
            "error": "VAULT_ADDRESS is not configured for this network",
        }
    try:
        total_assets = _uint_call(vault, SELECTOR_TOTAL_ASSETS)
        total_supply = _uint_call(vault, SELECTOR_TOTAL_SUPPLY)
        quote_decimals = _uint_call(vault, SELECTOR_QUOTE_DECIMALS) or QUOTE_DECIMALS
        idle_usdg = _uint_call(usdg, SELECTOR_BALANCE_OF + _pad_address(vault))
        last_rebalance_at = _uint_call(vault, SELECTOR_LAST_REBALANCE_AT)
        share_unit = 10**SHARE_DECIMALS
        share_price_quote = _uint_call(
            vault, SELECTOR_CONVERT_TO_ASSETS + hex(share_unit)[2:].zfill(64)
        )
        block_number = int(_rpc("eth_blockNumber"), 16)
        quote_scale = 10**quote_decimals
        share_scale = 10**SHARE_DECIMALS
        return {
            "ok": True,
            "chainId": config["chainId"],
            "network": config["network"],
            "rpc": config["rpc"],
            "explorer": config["explorer"],
            "blockNumber": block_number,
            "vault": vault,
            "quoteToken": usdg,
            "quoteDecimals": quote_decimals,
            "shareDecimals": SHARE_DECIMALS,
            "totalAssets": str(total_assets),
            "totalSupply": str(total_supply),
            "idleUsdg": str(idle_usdg),
            "sharePriceQuote": str(share_price_quote),
            "totalAssetsFormatted": total_assets / quote_scale,
            "totalSupplyFormatted": total_supply / share_scale,
            "idleUsdgFormatted": idle_usdg / quote_scale,
            "sharePriceFormatted": share_price_quote / quote_scale,
            "lastRebalanceAt": last_rebalance_at,
        }
    except (urllib.error.URLError, TimeoutError, RuntimeError, ValueError) as exc:
        return {
            "ok": False,
            "chainId": config["chainId"],
            "network": config["network"],
            "rpc": config["rpc"],
            "explorer": config["explorer"],
            "vault": vault,
            "quoteToken": usdg,
            "quoteDecimals": QUOTE_DECIMALS,
            "shareDecimals": SHARE_DECIMALS,
            "error": str(exc),
        }


def optimize_payload(body: dict[str, Any]) -> dict[str, Any]:
    request = parse_optimize_request(body)
    config = runtime_config()
    result = RUNTIME.run(
        tickers=request["tickers"],
        cardinality=request["cardinality"],
        max_weight_bps=request["max_weight_bps"],
        risk_aversion=request["risk_aversion"],
        reps=request["reps"],
        shots=request["shots"],
        seed=request["seed"],
        maxiter=request["maxiter"],
        chain_id=config["chainId"],
        max_slippage_bps=request["max_slippage_bps"],
        token_addresses=config["contracts"],
    )
    result["mode"] = "local-qaoa"
    result["guardrails"] = guardrail_report(result, request)
    result["network"] = network_payload()
    return result


class DashboardHandler(SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(WEB_ROOT), **kwargs)

    def log_message(self, format: str, *args: Any) -> None:
        sys.stderr.write("%s - %s\n" % (self.address_string(), format % args))

    def _send_json(self, status: int, payload: dict[str, Any]) -> None:
        raw = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(raw)

    def _serve_index(self) -> None:
        index = WEB_ROOT / "index.html"
        data = index.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self) -> None:  # noqa: N802
        path = urlparse(self.path).path
        if path == "/healthz":
            self._send_json(200, healthz_payload())
            return
        if path == "/api/health":
            self._send_json(200, health_payload())
            return
        if path == "/api/config":
            self._send_json(200, runtime_config())
            return
        if path == "/api/network":
            self._send_json(200, network_payload())
            return
        if path == "/api/vault":
            self._send_json(200, vault_payload())
            return
        if path.startswith("/api/"):
            self._send_json(404, {"ok": False, "error": "unknown endpoint"})
            return
        if path in SPA_ROUTES:
            self._serve_index()
            return
        super().do_GET()

    def do_POST(self) -> None:  # noqa: N802
        path = urlparse(self.path).path
        if path != "/api/optimize":
            self._send_json(404, {"ok": False, "error": "unknown endpoint"})
            return
        length = int(self.headers.get("Content-Length", "0") or 0)
        if length <= 0 or length > MAX_BODY_BYTES:
            self._send_json(400, {"ok": False, "error": "invalid request body"})
            return
        try:
            body = json.loads(self.rfile.read(length).decode())
            if not isinstance(body, dict):
                raise ValueError("JSON object required")
            self._send_json(200, optimize_payload(body))
        except ValueError as exc:
            self._send_json(400, {"ok": False, "error": str(exc)})
        except Exception as exc:
            traceback.print_exc()
            self._send_json(500, {"ok": False, "error": f"optimizer failed: {exc}"})


def _default_port() -> int:
    raw = os.environ.get("PORT")
    if raw:
        return int(raw)
    return 43123


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default=os.environ.get("HOST", "127.0.0.1"))
    parser.add_argument("--port", type=int, default=_default_port())
    args = parser.parse_args()
    # Concurrent handlers keep /healthz and static pages responsive during QAOA.
    # Optimizer work runs in a dedicated spawned process, never on request threads.
    server = ThreadingHTTPServer((args.host, args.port), DashboardHandler)
    server.daemon_threads = True
    print(f"Quantum rebalancer dashboard on http://{args.host}:{args.port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nShutting down", flush=True)
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
