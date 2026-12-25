"""Lightweight tests for dashboard request validation and health payloads."""

from __future__ import annotations

import sys
from pathlib import Path

WEB_ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(WEB_ROOT))

from server import TESTNET_ADDRESSES, guardrail_report, health_payload, parse_optimize_request  # noqa: E402


def test_health_reports_qiskit():
    payload = health_payload()
    assert payload["ok"] is True
    assert payload["chainId"] == 46630
    assert "qiskit" in payload
    assert payload["contracts"]["VAULT"] == TESTNET_ADDRESSES["VAULT"]
    assert payload["explorer"].startswith("https://explorer.testnet.chain.robinhood.com")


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
