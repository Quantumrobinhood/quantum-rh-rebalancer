#!/usr/bin/env python3
"""CLI: run the QAOA portfolio optimizer and emit vault rebalance calldata JSON."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from quantum_rebalancer.pipeline import run_optimizer


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, default=None, help="Optional CSV or JSON price history / moments")
    parser.add_argument("--cardinality", type=int, default=3, help="Number of assets QAOA must select")
    parser.add_argument("--max-weight-bps", type=int, default=4000, help="Per-asset cap in basis points")
    parser.add_argument("--risk-aversion", type=float, default=2.5)
    parser.add_argument("--reps", type=int, default=2, help="QAOA depth p")
    parser.add_argument("--shots", type=int, default=1024)
    parser.add_argument("--seed", type=int, default=7)
    parser.add_argument("--maxiter", type=int, default=40, help="COBYLA iteration budget")
    parser.add_argument("--chain-id", type=int, default=46630, help="46630 testnet, 4663 mainnet")
    parser.add_argument("--deadline-seconds", type=int, default=3600)
    parser.add_argument("--max-slippage-bps", type=int, default=50)
    parser.add_argument("--out", type=Path, default=None, help="Write JSON payload to this path")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    payload = run_optimizer(
        data_path=args.data,
        cardinality=args.cardinality,
        max_weight_bps=args.max_weight_bps,
        risk_aversion=args.risk_aversion,
        reps=args.reps,
        shots=args.shots,
        seed=args.seed,
        maxiter=args.maxiter,
        chain_id=args.chain_id,
        deadline_seconds=args.deadline_seconds,
        max_slippage_bps=args.max_slippage_bps,
    )
    text = json.dumps(payload, indent=2)
    if args.out:
        args.out.write_text(text + "\n")
        print(f"Wrote {args.out}", file=sys.stderr)
    print(text)
    selected = payload["optimizer"]["selected"]
    weights = payload["optimizer"]["weightsBps"]
    print(
        f"Selected {selected} weights_bps={weights} quboHash={payload['rebalance']['quboHash']}",
        file=sys.stderr,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
