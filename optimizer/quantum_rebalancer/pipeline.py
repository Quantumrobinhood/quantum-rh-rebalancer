"""End-to-end optimizer pipeline used by the CLI and tests."""

from __future__ import annotations

import time
from pathlib import Path

import numpy as np

from .commitment import qaoa_commitment, qubo_commitment
from .market_data import MAINNET_ADDRESSES, MarketData, load_market_data, subset_market_data
from .qaoa import solve_qaoa
from .qubo import brute_force_selection, build_selection_qubo
from .weights import optimize_selected_weights, weights_to_bps


def run_optimizer(
    *,
    data_path: str | Path | None = None,
    cardinality: int = 3,
    max_weight_bps: int = 4_000,
    risk_aversion: float = 2.5,
    reps: int = 2,
    shots: int = 1024,
    seed: int = 7,
    maxiter: int = 40,
    chain_id: int = 46_630,
    deadline_seconds: int = 3_600,
    max_slippage_bps: int = 50,
    token_addresses: dict[str, str] | None = None,
    tickers: list[str] | tuple[str, ...] | None = None,
) -> dict:
    market: MarketData = subset_market_data(load_market_data(data_path), tickers)
    if cardinality > len(market.tickers):
        raise ValueError("cardinality exceeds basket size")
    if cardinality * max_weight_bps < 10_000:
        raise ValueError("max weight cap cannot fund a fully invested portfolio at this cardinality")

    qubo = build_selection_qubo(
        market.tickers,
        market.mu,
        market.cov,
        cardinality=cardinality,
        risk_aversion=risk_aversion,
    )
    qaoa = solve_qaoa(
        qubo,
        market.mu,
        market.cov,
        reps=reps,
        shots=shots,
        seed=seed,
        maxiter=maxiter,
    )

    weights = optimize_selected_weights(
        market.mu,
        market.cov,
        qaoa.bits,
        risk_aversion=risk_aversion,
        max_weight=max_weight_bps / 10_000,
    )
    weights_bps = weights_to_bps(weights, max_weight_bps=max_weight_bps)

    addresses = token_addresses or MAINNET_ADDRESSES
    tokens = [addresses.get(ticker, "0x" + "00" * 20) for ticker in market.tickers]

    qubo_hash = qubo_commitment(qubo.as_dict(), market.as_dict())
    qaoa_hash = qaoa_commitment(qaoa.as_dict(), [int(v) for v in weights_bps], list(market.tickers))

    classical_bits, classical_energy = brute_force_selection(qubo)

    deadline = int(time.time()) + int(deadline_seconds)
    selected = [ticker for ticker, bit in zip(market.tickers, qaoa.bits) if int(bit) == 1]
    expected_return = float(weights @ market.mu)
    volatility = float(np.sqrt(max(weights @ market.cov @ weights, 0.0)))
    sharpe = expected_return / volatility if volatility > 1e-12 else 0.0

    return {
        "chainId": chain_id,
        "function": "rebalance",
        "rebalance": {
            "tokens": tokens,
            "targetWeightsBps": [int(v) for v in weights_bps],
            "quboHash": qubo_hash,
            "qaoaRunHash": qaoa_hash,
            "deadline": deadline,
            "maxSlippageBps": int(max_slippage_bps),
            "swaps": [],
        },
        "optimizer": {
            "tickers": list(market.tickers),
            "selected": selected,
            "weights": {ticker: round(float(w), 8) for ticker, w in zip(market.tickers, weights)},
            "weightsBps": {ticker: int(v) for ticker, v in zip(market.tickers, weights_bps)},
            "cardinality": cardinality,
            "maxWeightBps": max_weight_bps,
            "riskAversion": risk_aversion,
            "metrics": {
                "expectedReturn": round(expected_return, 8),
                "volatility": round(volatility, 8),
                "sharpe": round(sharpe, 8),
                "riskFreeRate": 0.0,
            },
            "market": market.as_dict(),
            "qubo": qubo.as_dict(),
            "qaoa": qaoa.as_dict(),
            "classical": {
                "bits": [int(b) for b in classical_bits],
                "energy": round(float(classical_energy), 12),
                "selected": [ticker for ticker, bit in zip(market.tickers, classical_bits) if int(bit) == 1],
            },
        },
    }
