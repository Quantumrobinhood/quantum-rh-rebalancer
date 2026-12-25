import numpy as np

from quantum_rebalancer.pipeline import run_optimizer
from quantum_rebalancer.weights import optimize_selected_weights, weights_to_bps
from quantum_rebalancer.market_data import load_sample_market_data


def test_pipeline_respects_cardinality_and_max_weight():
    payload = run_optimizer(cardinality=3, max_weight_bps=4000, reps=1, shots=256, seed=7, maxiter=12)
    weights = payload["rebalance"]["targetWeightsBps"]
    selected = payload["optimizer"]["selected"]
    assert len(selected) == 3
    assert sum(1 for w in weights if w > 0) == 3
    assert max(weights) <= 4000
    assert sum(weights) == 10_000
    assert payload["rebalance"]["quboHash"].startswith("0x")
    assert len(payload["rebalance"]["quboHash"]) == 66
    assert payload["function"] == "rebalance"
    metrics = payload["optimizer"]["metrics"]
    assert metrics["expectedReturn"] > 0
    assert metrics["volatility"] > 0
    assert metrics["sharpe"] > 0


def test_pipeline_honors_selected_ticker_subset():
    payload = run_optimizer(
        tickers=["NVDA", "AAPL", "SPY"],
        cardinality=2,
        max_weight_bps=6000,
        reps=1,
        shots=256,
        seed=7,
        maxiter=10,
    )
    assert payload["optimizer"]["tickers"] == ["NVDA", "AAPL", "SPY"]
    assert len(payload["rebalance"]["tokens"]) == 3
    assert len(payload["optimizer"]["selected"]) == 2
    assert sum(payload["rebalance"]["targetWeightsBps"]) == 10_000


def test_weight_optimizer_and_bps_cap():
    market = load_sample_market_data()
    selected = np.array([1, 1, 1, 0, 0])
    weights = optimize_selected_weights(market.mu, market.cov, selected, risk_aversion=2.5, max_weight=0.4)
    assert abs(weights.sum() - 1.0) < 1e-8
    assert weights[3] == 0 and weights[4] == 0
    assert np.all(weights <= 0.4 + 1e-9)
    bps = weights_to_bps(weights, max_weight_bps=4000)
    assert int(bps.sum()) == 10_000
    assert int(bps.max()) <= 4000
