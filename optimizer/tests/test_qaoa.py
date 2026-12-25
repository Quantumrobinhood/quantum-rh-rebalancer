import numpy as np

from quantum_rebalancer.market_data import load_sample_market_data
from quantum_rebalancer.qaoa import bits_from_bitstring, solve_qaoa
from quantum_rebalancer.qubo import build_selection_qubo


def test_qaoa_returns_feasible_cardinality():
    market = load_sample_market_data()
    qubo = build_selection_qubo(market.tickers, market.mu, market.cov, cardinality=3, risk_aversion=2.5)
    result = solve_qaoa(qubo, market.mu, market.cov, reps=1, shots=256, seed=7, maxiter=12)
    assert result.feasible
    assert int(result.bits.sum()) == 3
    assert result.counts
    decoded = bits_from_bitstring(result.bitstring, qubo.n)
    np.testing.assert_array_equal(decoded, result.bits)


def test_qaoa_is_deterministic_for_fixed_seed():
    market = load_sample_market_data()
    qubo = build_selection_qubo(market.tickers, market.mu, market.cov, cardinality=3, risk_aversion=2.5)
    a = solve_qaoa(qubo, market.mu, market.cov, reps=1, shots=256, seed=11, maxiter=8)
    b = solve_qaoa(qubo, market.mu, market.cov, reps=1, shots=256, seed=11, maxiter=8)
    assert a.bitstring == b.bitstring
    assert a.bits.tolist() == b.bits.tolist()
