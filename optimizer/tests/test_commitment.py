from quantum_rebalancer.commitment import keccak256_hex, qaoa_commitment, qubo_commitment
from quantum_rebalancer.pipeline import run_optimizer


def test_keccak_matches_known_empty_vector():
    # keccak256("") = c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470
    from eth_hash.auto import keccak

    assert keccak(b"").hex() == "c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470"


def test_commitment_is_deterministic_and_order_invariant():
    a = keccak256_hex({"b": 2, "a": 1})
    b = keccak256_hex({"a": 1, "b": 2})
    assert a == b
    assert a.startswith("0x") and len(a) == 66


def test_pipeline_hashes_are_stable_across_runs():
    first = run_optimizer(cardinality=3, max_weight_bps=4000, reps=1, shots=256, seed=7, maxiter=10)
    second = run_optimizer(cardinality=3, max_weight_bps=4000, reps=1, shots=256, seed=7, maxiter=10)
    assert first["rebalance"]["quboHash"] == second["rebalance"]["quboHash"]
    assert first["rebalance"]["qaoaRunHash"] == second["rebalance"]["qaoaRunHash"]
    assert first["rebalance"]["targetWeightsBps"] == second["rebalance"]["targetWeightsBps"]

    qubo_hash = qubo_commitment(first["optimizer"]["qubo"], first["optimizer"]["market"])
    qaoa_hash = qaoa_commitment(
        first["optimizer"]["qaoa"],
        first["rebalance"]["targetWeightsBps"],
        first["optimizer"]["tickers"],
    )
    assert qubo_hash == first["rebalance"]["quboHash"]
    assert qaoa_hash == first["rebalance"]["qaoaRunHash"]
