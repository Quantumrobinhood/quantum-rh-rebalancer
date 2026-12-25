"""Deterministic keccak256 commitments matching Solidity bytes32."""

from __future__ import annotations

import json
from typing import Any

from eth_hash.auto import keccak


def canonical_dumps(payload: Any) -> str:
    return json.dumps(payload, sort_keys=True, separators=(",", ":"), ensure_ascii=True)


def keccak256_hex(payload: Any) -> str:
    digest = keccak(canonical_dumps(payload).encode("utf-8"))
    return "0x" + digest.hex()


def qubo_commitment(qubo_dict: dict, market_dict: dict) -> str:
    return keccak256_hex({"kind": "qubo", "market": market_dict, "qubo": qubo_dict})


def qaoa_commitment(qaoa_dict: dict, weights_bps: list[int], tickers: list[str]) -> str:
    # Hash discrete outputs only so the commitment stays stable across hosts.
    discrete = {
        "kind": "qaoa",
        "backend": qaoa_dict["backend"],
        "bitstring": qaoa_dict["bitstring"],
        "bits": qaoa_dict["bits"],
        "reps": qaoa_dict["reps"],
        "seed": qaoa_dict["seed"],
        "shots": qaoa_dict["shots"],
        "tickers": tickers,
        "weights_bps": weights_bps,
        "repaired": qaoa_dict["repaired"],
    }
    return keccak256_hex(discrete)
