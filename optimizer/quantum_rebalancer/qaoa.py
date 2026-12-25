"""Local-simulator QAOA using current Qiskit primitives.

Default backend: qiskit-aer SamplerV2 (shot-based AerSimulator).
StatevectorSampler is used as a fallback if Aer is unavailable.

IBM Quantum hardware (optional, not required for this starter):

    # from qiskit_ibm_runtime import QiskitRuntimeService, SamplerV2 as RuntimeSampler
    # service = QiskitRuntimeService(
    #     channel="ibm_quantum_platform",
    #     token=os.environ["IBM_QUANTUM_TOKEN"],
    # )
    # backend = service.least_busy(operational=True, simulator=False)
    # sampler = RuntimeSampler(mode=backend)
    #
    # Then pass `sampler=` into solve_qaoa. Hardware runs need a preset
    # pass manager (`generate_preset_pass_manager`) and typically more shots.
"""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np
from qiskit import QuantumCircuit
from qiskit.circuit import Parameter
from scipy.optimize import minimize

from .qubo import IsingProblem, QuboProblem, qubo_to_ising


@dataclass
class QaoaResult:
    bitstring: str
    bits: np.ndarray
    energy: float
    expectation: float
    optimal_parameters: list[float]
    counts: dict[str, int]
    reps: int
    shots: int
    seed: int
    backend: str
    feasible: bool
    repaired: bool

    def as_dict(self) -> dict:
        return {
            "bitstring": self.bitstring,
            "bits": [int(b) for b in self.bits],
            "energy": round(float(self.energy), 12),
            "expectation": round(float(self.expectation), 12),
            "optimal_parameters": [round(float(v), 12) for v in self.optimal_parameters],
            "counts": dict(sorted(self.counts.items())),
            "reps": self.reps,
            "shots": self.shots,
            "seed": self.seed,
            "backend": self.backend,
            "feasible": self.feasible,
            "repaired": self.repaired,
        }


def build_qaoa_circuit(ising: IsingProblem, reps: int) -> tuple[QuantumCircuit, list[Parameter]]:
    n = ising.n
    circuit = QuantumCircuit(n, name="qaoa")
    circuit.h(range(n))

    gammas = [Parameter(f"gamma_{p}") for p in range(reps)]
    betas = [Parameter(f"beta_{p}") for p in range(reps)]

    for p in range(reps):
        gamma = gammas[p]
        beta = betas[p]
        for i, hi in enumerate(ising.h):
            if abs(hi) > 1e-15:
                circuit.rz(2.0 * gamma * float(hi), i)
        for (i, j), coupling in ising.couplings.items():
            if abs(coupling) > 1e-15:
                circuit.rzz(2.0 * gamma * float(coupling), i, j)
        for i in range(n):
            circuit.rx(2.0 * beta, i)

    circuit.measure_all()
    return circuit, [*gammas, *betas]


def bits_from_bitstring(bitstring: str, n: int) -> np.ndarray:
    """Qiskit counts are little-endian: the rightmost bit is qubit 0."""
    cleaned = bitstring.replace(" ", "")
    if len(cleaned) != n:
        raise ValueError(f"bitstring length {len(cleaned)} != {n}")
    return np.array([int(b) for b in cleaned[::-1]], dtype=int)


def make_sampler(seed: int, shots: int, prefer_aer: bool = True):
    if prefer_aer:
        try:
            from qiskit_aer.primitives import SamplerV2

            return SamplerV2(seed=seed, default_shots=shots), "qiskit-aer-SamplerV2"
        except Exception:
            pass
    from qiskit.primitives import StatevectorSampler

    return StatevectorSampler(seed=seed, default_shots=shots), "StatevectorSampler"


def _sample_counts(sampler, circuit: QuantumCircuit, params: np.ndarray, shots: int) -> dict[str, int]:
    job = sampler.run([(circuit, params)], shots=shots)
    pub = job.result()[0]
    data = pub.data
    register = data.meas if hasattr(data, "meas") else getattr(data, list(data.keys())[0])
    return {str(k): int(v) for k, v in register.get_counts().items()}


def _expectation(qubo: QuboProblem, counts: dict[str, int]) -> float:
    total = sum(counts.values())
    energy = 0.0
    for bitstring, count in counts.items():
        bits = bits_from_bitstring(bitstring, qubo.n)
        energy += qubo.energy(bits) * count
    return energy / total


def _best_feasible(qubo: QuboProblem, counts: dict[str, int]) -> tuple[str, np.ndarray, float] | None:
    best = None
    for bitstring, _count in counts.items():
        bits = bits_from_bitstring(bitstring, qubo.n)
        if int(bits.sum()) != qubo.cardinality:
            continue
        energy = qubo.energy(bits)
        if best is None or energy < best[2] or (energy == best[2] and bitstring < best[0]):
            best = (bitstring, bits, energy)
    return best


def _repair(qubo: QuboProblem, mu: np.ndarray, cov: np.ndarray) -> np.ndarray:
    """Greedy feasible fallback: pick K assets with the best standalone scores."""
    scores = mu - qubo.risk_aversion * np.diag(cov)
    order = np.argsort(-scores)
    bits = np.zeros(qubo.n, dtype=int)
    bits[order[: qubo.cardinality]] = 1
    return bits


def solve_qaoa(
    qubo: QuboProblem,
    mu: np.ndarray,
    cov: np.ndarray,
    *,
    reps: int = 2,
    shots: int = 1024,
    seed: int = 7,
    maxiter: int = 40,
    sampler=None,
) -> QaoaResult:
    ising = qubo_to_ising(qubo)
    circuit, parameters = build_qaoa_circuit(ising, reps)
    backend_name = "custom-sampler"
    if sampler is None:
        sampler, backend_name = make_sampler(seed, shots)

    rng = np.random.default_rng(seed)
    x0 = rng.uniform(0.0, np.pi, size=len(parameters))

    def objective(theta: np.ndarray) -> float:
        counts = _sample_counts(sampler, circuit, np.asarray(theta, dtype=float), shots)
        return _expectation(qubo, counts)

    optimized = minimize(objective, x0, method="COBYLA", options={"maxiter": maxiter, "rhobeg": 0.4})
    theta_star = np.asarray(optimized.x, dtype=float)
    counts = _sample_counts(sampler, circuit, theta_star, shots)
    expectation = _expectation(qubo, counts)

    feasible = _best_feasible(qubo, counts)
    repaired = False
    if feasible is None:
        bits = _repair(qubo, mu, cov)
        bitstring = "".join(str(int(b)) for b in bits[::-1])
        energy = qubo.energy(bits)
        repaired = True
        is_feasible = True
    else:
        bitstring, bits, energy = feasible
        is_feasible = True

    return QaoaResult(
        bitstring=bitstring,
        bits=bits,
        energy=float(energy),
        expectation=float(expectation),
        optimal_parameters=[float(v) for v in theta_star],
        counts=counts,
        reps=reps,
        shots=shots,
        seed=seed,
        backend=backend_name,
        feasible=is_feasible,
        repaired=repaired,
    )
