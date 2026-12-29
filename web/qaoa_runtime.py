"""Persistent QAOA worker process.

Qiskit's native accelerator can segfault when `QuantumCircuit` is constructed
from successive short-lived `ThreadingHTTPServer` request threads. All optimizer
runs therefore execute in one long-lived child process so the HTTP parent never
loads Qiskit on a request thread.
"""

from __future__ import annotations

import atexit
import multiprocessing
import sys
import threading
import traceback
from pathlib import Path
from typing import Any

WEB_ROOT = Path(__file__).resolve().parent
REPO_ROOT = WEB_ROOT.parent
OPTIMIZER_ROOT = REPO_ROOT / "optimizer"

_START_TIMEOUT_SECONDS = 60
_JOB_TIMEOUT_SECONDS = 120


def _worker_main(job_queue: Any, result_queue: Any) -> None:
    if str(OPTIMIZER_ROOT) not in sys.path:
        sys.path.insert(0, str(OPTIMIZER_ROOT))
    try:
        import qiskit
        from quantum_rebalancer.pipeline import run_optimizer

        result_queue.put(
            {
                "op": "ready",
                "ok": True,
                "qiskit": {"available": True, "version": getattr(qiskit, "__version__", "unknown")},
            }
        )
    except Exception as exc:  # pragma: no cover - environment dependent
        result_queue.put({"op": "ready", "ok": False, "error": str(exc), "qiskit": {"available": False, "error": str(exc)}})
        return

    while True:
        job = job_queue.get()
        if job is None:
            break
        try:
            payload = run_optimizer(**job)
            result_queue.put({"op": "result", "ok": True, "payload": payload})
        except Exception as exc:
            result_queue.put(
                {
                    "op": "result",
                    "ok": False,
                    "error": str(exc),
                    "traceback": traceback.format_exc(),
                }
            )


class QaoaRuntime:
    """Serialize QAOA jobs onto one spawned worker process."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._ctx = multiprocessing.get_context("spawn")
        self._job_queue: Any = None
        self._result_queue: Any = None
        self._process: multiprocessing.Process | None = None
        self._qiskit: dict[str, Any] = {"available": False, "error": "worker not started"}
        atexit.register(self.close)

    def qiskit_status(self) -> dict[str, Any]:
        with self._lock:
            self._ensure_worker()
            return dict(self._qiskit)

    def run(self, **kwargs: Any) -> dict[str, Any]:
        with self._lock:
            self._ensure_worker()
            if not self._qiskit.get("available"):
                raise RuntimeError(self._qiskit.get("error") or "Qiskit worker is unavailable")
            assert self._job_queue is not None
            assert self._result_queue is not None
            self._job_queue.put(kwargs)
            message = self._recv(_JOB_TIMEOUT_SECONDS)
            if message.get("op") != "result":
                raise RuntimeError(f"unexpected worker response: {message!r}")
            if not message.get("ok"):
                raise RuntimeError(message.get("error") or "optimizer failed")
            payload = message.get("payload")
            if not isinstance(payload, dict):
                raise RuntimeError("optimizer returned a non-object payload")
            return payload

    def close(self) -> None:
        process = self._process
        job_queue = self._job_queue
        self._process = None
        self._job_queue = None
        self._result_queue = None
        if process is None:
            return
        try:
            if job_queue is not None and process.is_alive():
                job_queue.put(None)
                process.join(timeout=5)
        except Exception:
            pass
        if process.is_alive():
            process.terminate()
            process.join(timeout=5)

    def _ensure_worker(self) -> None:
        if self._process is not None and self._process.is_alive():
            return
        self._spawn_worker()

    def _spawn_worker(self) -> None:
        self.close()
        self._job_queue = self._ctx.Queue()
        self._result_queue = self._ctx.Queue()
        self._process = self._ctx.Process(
            target=_worker_main,
            args=(self._job_queue, self._result_queue),
            name="qaoa-worker",
            daemon=True,
        )
        self._process.start()
        ready = self._recv(_START_TIMEOUT_SECONDS)
        if ready.get("op") != "ready":
            self.close()
            raise RuntimeError(f"QAOA worker failed to start: {ready!r}")
        self._qiskit = dict(ready.get("qiskit") or {"available": bool(ready.get("ok"))})
        if not ready.get("ok"):
            self._qiskit.setdefault("available", False)
            self._qiskit.setdefault("error", ready.get("error") or "Qiskit worker failed to import")

    def _recv(self, timeout: float) -> dict[str, Any]:
        assert self._result_queue is not None
        try:
            message = self._result_queue.get(timeout=timeout)
        except Exception as exc:
            alive = self._process is not None and self._process.is_alive()
            self.close()
            if not alive:
                raise RuntimeError("QAOA worker exited unexpectedly") from exc
            raise RuntimeError("QAOA worker timed out") from exc
        if not isinstance(message, dict):
            raise RuntimeError("QAOA worker returned a non-object message")
        if self._process is not None and not self._process.is_alive() and message.get("op") != "ready":
            # Drain completed even if the process later died; next call respawns.
            pass
        return message


RUNTIME = QaoaRuntime()
