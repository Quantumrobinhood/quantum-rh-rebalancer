"""Lightweight tests for dashboard request validation, health payloads, and SPA routes."""

from __future__ import annotations

import json
import subprocess
import sys
import threading
from http.server import ThreadingHTTPServer
from pathlib import Path
from urllib.request import urlopen

WEB_ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(WEB_ROOT))

from server import (  # noqa: E402
    TESTNET_ADDRESSES,
    DashboardHandler,
    guardrail_report,
    health_payload,
    healthz_payload,
    parse_optimize_request,
    vault_payload,
)


def test_healthz_is_cheap_ok():
    assert healthz_payload() == {"status": "ok"}


def test_health_reports_qiskit():
    payload = health_payload()
    assert payload["ok"] is True
    assert payload["chainId"] == 46630
    assert "qiskit" in payload
    assert payload["contracts"]["VAULT"] == TESTNET_ADDRESSES["VAULT"]
    assert payload["explorer"].startswith("https://explorer.testnet.chain.robinhood.com")
    assert payload["pages"] == ["/", "/how-it-works", "/docs"]
    assert payload["quoteDecimals"] == 6
    assert payload["shareDecimals"] == 18
    assert payload["mainnetChainId"] == 4663


def test_parse_optimize_request_accepts_goog_and_defaults():
    parsed = parse_optimize_request({"tickers": ["NVDA", "GOOG", "SPY"], "cardinality": 2, "maxWeightBps": 6000})
    assert parsed["tickers"] == ["NVDA", "GOOG", "SPY"]
    assert parsed["cardinality"] == 2
    assert parsed["max_weight_bps"] == 6000


def test_parse_optimize_request_rejects_infeasible_cap():
    try:
        parse_optimize_request({"tickers": ["NVDA", "AAPL"], "cardinality": 1, "maxWeightBps": 4000})
    except ValueError as exc:
        assert "max weight" in str(exc)
    else:
        raise AssertionError("expected infeasible cap to fail")


def test_guardrail_report_flags_clean_payload():
    payload = {
        "chainId": 46630,
        "rebalance": {
            "targetWeightsBps": [0, 2000, 4000, 0, 4000],
            "maxSlippageBps": 50,
            "deadline": 1_800_000_000,
        },
        "optimizer": {"selected": ["AAPL", "MSFT", "SPY"]},
    }
    report = guardrail_report(payload, {"max_weight_bps": 4000, "cardinality": 3})
    assert report["ok"] is True
    assert all(check["ok"] for check in report["checks"])
    assert len(report["checks"]) == 7


def test_testnet_addresses_cover_stock_tokens():
    for ticker in ("NVDA", "AAPL", "MSFT", "GOOGL", "SPY", "USDG", "VAULT"):
        assert TESTNET_ADDRESSES[ticker].startswith("0x")
        assert len(TESTNET_ADDRESSES[ticker]) == 42


def test_index_contains_wallet_docs_and_footer():
    html = (WEB_ROOT / "index.html").read_text()
    for needle in (
        "Connect Wallet",
        "How It Works",
        "Docs",
        "Approve &amp; Deposit",
        "Redeem In-Kind",
        "redeemInKind",
        "site-footer",
        "Testnet software for education and research",
        "https://github.com/Quantumrobinhood/quantum-rh-rebalancer",
        "0x2366888aB3f8c04F910c8477C9b52C1ADdD30390",
        "wallet.js",
        "/how-it-works",
        "/docs",
    ):
        assert needle in html, needle


def test_javascript_syntax():
    for name in ("app.js", "wallet.js"):
        subprocess.run(["node", "--check", str(WEB_ROOT / name)], check=True)


def test_vault_payload_reads_testnet_or_reports_error():
    payload = vault_payload()
    assert payload["chainId"] == 46630
    assert payload["vault"] == TESTNET_ADDRESSES["VAULT"]
    assert payload["quoteToken"] == TESTNET_ADDRESSES["USDG"]
    assert payload["quoteDecimals"] == 6
    assert payload["shareDecimals"] == 18
    if payload["ok"]:
        assert int(payload["totalAssets"]) >= 0
        assert int(payload["totalSupply"]) >= 0
        assert payload["sharePriceFormatted"] >= 0
    else:
        assert payload["error"]


def _get(url: str) -> tuple[int, str, str]:
    with urlopen(url, timeout=8) as response:
        return response.status, response.headers.get_content_type(), response.read().decode()


def test_spa_routes_and_vault_api():
    server = ThreadingHTTPServer(("127.0.0.1", 0), DashboardHandler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        host, port = server.server_address
        base = f"http://{host}:{port}"
        for path in ("/", "/dashboard", "/how-it-works", "/docs", "/docs/"):
            status, content_type, body = _get(base + path)
            assert status == 200, path
            assert content_type == "text/html"
            assert "Connect Wallet" in body
            assert "How It Works" in body
            assert "site-footer" in body
        status, content_type, body = _get(base + "/healthz")
        assert status == 200
        assert content_type == "application/json"
        assert json.loads(body) == {"status": "ok"}
        status, content_type, body = _get(base + "/api/health")
        assert status == 200
        health = json.loads(body)
        assert health["pages"] == ["/", "/how-it-works", "/docs"]
        status, _, body = _get(base + "/api/vault")
        assert status == 200
        vault = json.loads(body)
        assert vault["vault"] == TESTNET_ADDRESSES["VAULT"]
        status, content_type, body = _get(base + "/wallet.js")
        assert status == 200
        assert "wallet_switchEthereumChain" in body
        assert "redeemInKind" in body
        status, _, body = _get(base + "/styles.css")
        assert status == 200
        assert "site-footer" in body
    finally:
        server.shutdown()
        server.server_close()
