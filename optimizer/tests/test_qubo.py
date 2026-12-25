import numpy as np

from quantum_rebalancer.market_data import load_sample_market_data
from quantum_rebalancer.qubo import brute_force_selection, build_selection_qubo, qubo_to_ising


def _explicit_energy(bits, mu, cov, cardinality, risk_aversion, penalty):
    x = np.asarray(bits, dtype=float)
    return float(-mu @ x + risk_aversion * x @ cov @ x + penalty * (x.sum() - cardinality) ** 2)


def test_qubo_matches_explicit_markowitz_penalty():
    market = load_sample_market_data()
    qubo = build_selection_qubo(market.tickers, market.mu, market.cov, cardinality=3, risk_aversion=2.5)
    for mask in range(1 << qubo.n):
        bits = np.array([(mask >> i) & 1 for i in range(qubo.n)], dtype=int)
        expected = _explicit_energy(bits, market.mu, market.cov, 3, 2.5, qubo.penalty)
        assert abs(qubo.energy(bits) - expected) < 1e-9


def test_ising_energy_matches_qubo_for_all_states():
    market = load_sample_market_data()
    qubo = build_selection_qubo(market.tickers, market.mu, market.cov, cardinality=3, risk_aversion=2.5)
    ising = qubo_to_ising(qubo)
    for mask in range(1 << qubo.n):
        bits = np.array([(mask >> i) & 1 for i in range(qubo.n)], dtype=int)
        assert abs(qubo.energy(bits) - ising.energy(bits)) < 1e-8


def test_brute_force_respects_cardinality():
    market = load_sample_market_data()
    qubo = build_selection_qubo(market.tickers, market.mu, market.cov, cardinality=3, risk_aversion=2.5)
    bits, energy = brute_force_selection(qubo)
    assert int(bits.sum()) == 3
    assert energy == qubo.energy(bits)
