"""Continuous Markowitz weights and basis-point conversion."""

from __future__ import annotations

import numpy as np
from scipy.optimize import minimize


def optimize_selected_weights(
    mu: np.ndarray,
    cov: np.ndarray,
    selected: np.ndarray,
    risk_aversion: float,
    max_weight: float,
) -> np.ndarray:
    mu = np.asarray(mu, dtype=float)
    cov = np.asarray(cov, dtype=float)
    selected = np.asarray(selected, dtype=int)
    idx = np.flatnonzero(selected)
    if idx.size == 0:
        raise ValueError("at least one asset must be selected")
    if idx.size * max_weight < 1.0 - 1e-12:
        raise ValueError("max weight cap is too tight for the selected cardinality")

    sub_mu = mu[idx]
    sub_cov = cov[np.ix_(idx, idx)]
    n = idx.size

    def objective(w: np.ndarray) -> float:
        return float(risk_aversion * w @ sub_cov @ w - sub_mu @ w)

    constraints = {"type": "eq", "fun": lambda w: np.sum(w) - 1.0}
    bounds = [(0.0, max_weight) for _ in range(n)]
    w0 = np.full(n, 1.0 / n)
    w0 = np.minimum(w0, max_weight)
    w0 = w0 / w0.sum()

    result = minimize(objective, w0, method="SLSQP", bounds=bounds, constraints=constraints, tol=1e-12)
    if not result.success:
        # Equal-weight fallback that still respects the cap.
        w = np.full(n, 1.0 / n)
        if np.any(w > max_weight + 1e-12):
            raise RuntimeError(f"weight optimizer failed: {result.message}")
    else:
        w = np.clip(result.x, 0.0, max_weight)
        if w.sum() == 0:
            raise RuntimeError("weight optimizer returned a zero vector")
        w = w / w.sum()
        w = _project_capped_simplex(w, max_weight)

    full = np.zeros_like(mu, dtype=float)
    full[idx] = w
    return full


def weights_to_bps(weights: np.ndarray, max_weight_bps: int, total_bps: int = 10_000) -> np.ndarray:
    weights = np.asarray(weights, dtype=float)
    if np.any(weights < -1e-12):
        raise ValueError("weights must be non-negative")
    raw = weights * total_bps
    floored = np.floor(raw + 1e-12).astype(int)
    remainder = int(total_bps - floored.sum())
    order = np.argsort(-(raw - floored))
    for i in range(remainder):
        floored[order[i % len(floored)]] += 1

    # Enforce the per-asset cap, pushing overflow onto the next-largest names.
    for _ in range(len(floored) * 2):
        overflow_idx = np.where(floored > max_weight_bps)[0]
        if overflow_idx.size == 0:
            break
        for i in overflow_idx:
            overflow = int(floored[i] - max_weight_bps)
            floored[i] = max_weight_bps
            receivers = [j for j in np.argsort(-weights) if j != i and floored[j] < max_weight_bps and weights[j] > 0]
            if not receivers:
                receivers = [j for j in range(len(floored)) if j != i and floored[j] < max_weight_bps]
            for j in receivers:
                if overflow == 0:
                    break
                room = max_weight_bps - int(floored[j])
                take = min(room, overflow)
                floored[j] += take
                overflow -= take
            if overflow:
                raise RuntimeError("unable to enforce max-weight cap in basis points")

    if int(floored.sum()) != total_bps:
        # Keep the vault invariant: allocated bps must not exceed 10_000.
        drift = total_bps - int(floored.sum())
        target = int(np.argmax(floored))
        floored[target] += drift

    if np.any(floored > max_weight_bps):
        raise RuntimeError("basis-point weights violate the max-weight cap")
    if int(floored.sum()) > total_bps:
        raise RuntimeError("basis-point weights exceed 100%")
    return floored.astype(int)


def _project_capped_simplex(weights: np.ndarray, max_weight: float) -> np.ndarray:
    w = np.clip(weights, 0.0, max_weight)
    for _ in range(32):
        deficit = 1.0 - w.sum()
        if abs(deficit) < 1e-12:
            break
        free = np.where((w > 0) & (w < max_weight - 1e-15))[0]
        if free.size == 0:
            free = np.where(w < max_weight - 1e-15)[0]
        if free.size == 0:
            break
        w[free] += deficit / free.size
        w = np.clip(w, 0.0, max_weight)
    w = w / w.sum()
    return np.clip(w, 0.0, max_weight) / np.clip(w, 0.0, max_weight).sum()
