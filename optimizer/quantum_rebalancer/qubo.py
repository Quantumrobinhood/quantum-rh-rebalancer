"""Cardinality-constrained Markowitz selection as a QUBO / Ising Hamiltonian."""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np


@dataclass(frozen=True)
class QuboProblem:
    """Minimize x^T Q x + c, with Q symmetric and x binary."""

    tickers: tuple[str, ...]
    linear: np.ndarray
    quadratic: np.ndarray
    offset: float
    cardinality: int
    risk_aversion: float
    penalty: float

    @property
    def n(self) -> int:
        return len(self.tickers)

    def energy(self, bits: np.ndarray) -> float:
        x = np.asarray(bits, dtype=float)
        return float(self.offset + self.linear @ x + x @ self.quadratic @ x)

    def as_dict(self) -> dict:
        return {
            "tickers": list(self.tickers),
            "linear": [round(float(v), 12) for v in self.linear],
            "quadratic": [[round(float(v), 12) for v in row] for row in self.quadratic],
            "offset": round(float(self.offset), 12),
            "cardinality": int(self.cardinality),
            "risk_aversion": round(float(self.risk_aversion), 12),
            "penalty": round(float(self.penalty), 12),
        }


@dataclass(frozen=True)
class IsingProblem:
    """H = offset + sum_i h_i Z_i + sum_{i<j} J_ij Z_i Z_j."""

    h: np.ndarray
    couplings: dict[tuple[int, int], float]
    offset: float

    @property
    def n(self) -> int:
        return int(self.h.shape[0])

    def energy(self, bits: np.ndarray) -> float:
        z = 1.0 - 2.0 * np.asarray(bits, dtype=float)
        value = self.offset + float(self.h @ z)
        for (i, j), coeff in self.couplings.items():
            value += coeff * z[i] * z[j]
        return value


def default_penalty(mu: np.ndarray, cov: np.ndarray, risk_aversion: float) -> float:
    scale = float(np.max(np.abs(mu)) + abs(risk_aversion) * np.max(np.abs(cov)) + 1.0)
    return 8.0 * scale


def build_selection_qubo(
    tickers: tuple[str, ...] | list[str],
    mu: np.ndarray,
    cov: np.ndarray,
    cardinality: int,
    risk_aversion: float,
    penalty: float | None = None,
) -> QuboProblem:
    """Build the asset-selection QUBO.

    Decision variables x_i in {0,1} indicate whether asset i is eligible.
    The unconstrained objective is the Markowitz score of the selected subset
    plus a quadratic penalty that enforces sum_i x_i = K:

        - mu·x + q * x^T Σ x + λ (1·x - K)^2

    Continuous weights are solved classically after QAOA selects the support.
    """
    mu = np.asarray(mu, dtype=float)
    cov = np.asarray(cov, dtype=float)
    n = len(tickers)
    if mu.shape != (n,) or cov.shape != (n, n):
        raise ValueError("mu/cov shapes must match the ticker list")
    if not 1 <= cardinality <= n:
        raise ValueError("cardinality must be between 1 and the basket size")

    lam = default_penalty(mu, cov, risk_aversion) if penalty is None else float(penalty)

    # Expand λ (sum x_i - K)^2 using x_i^2 = x_i:
    #   λ [ sum_i x_i + 2 sum_{i<j} x_i x_j - 2 K sum_i x_i + K^2 ]
    linear = -mu + risk_aversion * np.diag(cov) + lam * (1.0 - 2.0 * cardinality)
    # Energy uses x^T Q x, so each pair (i,j) contributes 2 Q_ij.
    # Markowitz + penalty contribute 2 (q Σ_ij + λ) per pair, therefore Q_ij = q Σ_ij + λ.
    quadratic = risk_aversion * cov.copy()
    np.fill_diagonal(quadratic, 0.0)
    quadratic = 0.5 * (quadratic + quadratic.T)
    off = ~np.eye(n, dtype=bool)
    quadratic[off] += lam

    offset = lam * (cardinality**2)
    return QuboProblem(
        tickers=tuple(tickers),
        linear=linear,
        quadratic=quadratic,
        offset=float(offset),
        cardinality=cardinality,
        risk_aversion=float(risk_aversion),
        penalty=lam,
    )


def qubo_to_ising(qubo: QuboProblem) -> IsingProblem:
    """Map x_i = (1 - Z_i) / 2 into an Ising Hamiltonian."""
    n = qubo.n
    h = np.zeros(n)
    couplings: dict[tuple[int, int], float] = {}
    offset = qubo.offset

    # linear_i * x_i = linear_i * (1 - z_i) / 2
    for i in range(n):
        offset += 0.5 * qubo.linear[i]
        h[i] -= 0.5 * qubo.linear[i]

    # quadratic_ij stored so energy includes x^T Q x = sum_i Q_ii x_i + 2 sum_{i<j} Q_ij x_i x_j
    # Diagonal of Q is zero by construction.
    for i in range(n):
        for j in range(i + 1, n):
            qij = qubo.quadratic[i, j]
            # 2 Q_ij x_i x_j = 2 Q_ij (1 - z_i)(1 - z_j) / 4 = (Q_ij / 2) (1 - z_i - z_j + z_i z_j)
            offset += 0.5 * qij
            h[i] -= 0.5 * qij
            h[j] -= 0.5 * qij
            couplings[(i, j)] = 0.5 * qij

        # If a diagonal quadratic term is ever present: Q_ii x_i
        qii = qubo.quadratic[i, i]
        if abs(qii) > 0:
            offset += 0.5 * qii
            h[i] -= 0.5 * qii

    return IsingProblem(h=h, couplings=couplings, offset=float(offset))


def brute_force_selection(qubo: QuboProblem) -> tuple[np.ndarray, float]:
    """Exact enumeration for n <= 16, used by tests and as a QAOA sanity check."""
    n = qubo.n
    if n > 16:
        raise ValueError("brute force is limited to 16 assets")
    best_bits = None
    best_energy = float("inf")
    for mask in range(1 << n):
        bits = np.array([(mask >> i) & 1 for i in range(n)], dtype=int)
        if int(bits.sum()) != qubo.cardinality:
            continue
        energy = qubo.energy(bits)
        if energy < best_energy:
            best_energy = energy
            best_bits = bits
    if best_bits is None:
        raise RuntimeError("no feasible bitstring found")
    return best_bits, best_energy
