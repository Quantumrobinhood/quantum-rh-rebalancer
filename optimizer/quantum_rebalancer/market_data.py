"""Market data helpers for the 5-name Robinhood Chain sample basket."""

from __future__ import annotations

import csv
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable

import numpy as np

# Robinhood Chain lists Alphabet Class A as GOOGL. GOOG is accepted as an alias.
SAMPLE_TICKERS = ("NVDA", "AAPL", "MSFT", "GOOGL", "SPY")
TICKER_ALIASES = {"GOOG": "GOOGL"}

# Canonical Robinhood Chain mainnet Stock Token addresses (chain ID 4663).
# Always re-verify against https://docs.robinhood.com/chain/contracts/ before mainnet use.
MAINNET_ADDRESSES = {
    "USDG": "0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168",
    "NVDA": "0xd0601CE157Db5bdC3162BbaC2a2C8aF5320D9EEC",
    "AAPL": "0xaF3D76f1834A1d425780943C99Ea8A608f8a93f9",
    "MSFT": "0xe93237C50D904957Cf27E7B1133b510C669c2e74",
    "GOOGL": "0x2e0847E8910a9732eB3fb1bb4b70a580ADAD4FE3",
    "GOOG": "0x2e0847E8910a9732eB3fb1bb4b70a580ADAD4FE3",
    "SPY": "0x117cc2133c37B721F49dE2A7a74833232B3B4C0C",
}

# Annualized sample moments used when no custom history is supplied.
# Means are arithmetic expected returns; covariance is a PSD matrix built from
# realistic equity vols and correlations (NVDA high-vol, SPY lowest-vol).
SAMPLE_MU = np.array([0.42, 0.18, 0.20, 0.16, 0.12], dtype=float)
SAMPLE_VOL = np.array([0.48, 0.28, 0.26, 0.30, 0.17], dtype=float)
SAMPLE_CORR = np.array(
    [
        [1.00, 0.55, 0.58, 0.52, 0.62],
        [0.55, 1.00, 0.68, 0.64, 0.78],
        [0.58, 0.68, 1.00, 0.70, 0.80],
        [0.52, 0.64, 0.70, 1.00, 0.76],
        [0.62, 0.78, 0.80, 0.76, 1.00],
    ],
    dtype=float,
)


@dataclass(frozen=True)
class MarketData:
    tickers: tuple[str, ...]
    mu: np.ndarray
    cov: np.ndarray
    source: str

    def as_dict(self) -> dict:
        return {
            "tickers": list(self.tickers),
            "mu": [round(float(x), 12) for x in self.mu],
            "cov": [[round(float(v), 12) for v in row] for row in self.cov],
            "source": self.source,
        }


def canonicalize_ticker(ticker: str) -> str:
    key = ticker.strip().upper()
    return TICKER_ALIASES.get(key, key)


def sample_covariance() -> np.ndarray:
    return np.outer(SAMPLE_VOL, SAMPLE_VOL) * SAMPLE_CORR


def load_sample_market_data() -> MarketData:
    cov = sample_covariance()
    _assert_psd(cov)
    return MarketData(SAMPLE_TICKERS, SAMPLE_MU.copy(), cov, source="sample-moments")


def subset_market_data(market: MarketData, tickers: Iterable[str] | None) -> MarketData:
    """Restrict moments to a selected ticker subset, preserving request order."""
    if not tickers:
        return market
    requested = tuple(canonicalize_ticker(t) for t in tickers)
    if len(set(requested)) != len(requested):
        raise ValueError("ticker selection contains duplicates")
    index = {ticker: i for i, ticker in enumerate(market.tickers)}
    missing = [ticker for ticker in requested if ticker not in index]
    if missing:
        raise ValueError(f"unknown tickers: {', '.join(missing)}")
    if len(requested) < 2:
        raise ValueError("select at least two Stock Tokens")
    idx = [index[ticker] for ticker in requested]
    mu = market.mu[idx]
    cov = market.cov[np.ix_(idx, idx)]
    return MarketData(requested, mu, cov, source=market.source)


def load_market_data(path: str | Path | None) -> MarketData:
    if path is None:
        return load_sample_market_data()
    path = Path(path)
    if not path.exists():
        raise FileNotFoundError(path)
    suffix = path.suffix.lower()
    if suffix == ".json":
        return _load_json(path)
    if suffix == ".csv":
        return _load_csv(path)
    raise ValueError(f"Unsupported market data file type: {path.suffix}")


def prices_to_moments(tickers: Iterable[str], prices: np.ndarray, periods_per_year: int = 252) -> MarketData:
    """Convert a (T, N) price matrix into annualized mean and covariance."""
    prices = np.asarray(prices, dtype=float)
    if prices.ndim != 2 or prices.shape[0] < 3:
        raise ValueError("Price history must be a (T, N) matrix with at least 3 rows")
    rets = prices[1:] / prices[:-1] - 1.0
    mu = rets.mean(axis=0) * periods_per_year
    cov = np.cov(rets, rowvar=False, ddof=1) * periods_per_year
    cov = np.atleast_2d(cov)
    _assert_psd(cov)
    names = tuple(canonicalize_ticker(t) for t in tickers)
    return MarketData(names, mu, cov, source="price-history")


def _load_json(path: Path) -> MarketData:
    payload = json.loads(path.read_text())
    if "mu" in payload and "cov" in payload:
        tickers = tuple(canonicalize_ticker(t) for t in payload["tickers"])
        mu = np.asarray(payload["mu"], dtype=float)
        cov = np.asarray(payload["cov"], dtype=float)
        _validate_moments(tickers, mu, cov)
        return MarketData(tickers, mu, cov, source=str(path))
    if "prices" in payload:
        raw_tickers = payload.get("tickers", list(payload["prices"].keys()))
        tickers = [canonicalize_ticker(t) for t in raw_tickers]
        matrix = np.column_stack([payload["prices"][t] for t in raw_tickers])
        data = prices_to_moments(tickers, matrix)
        return MarketData(data.tickers, data.mu, data.cov, source=str(path))
    raise ValueError("JSON must contain either mu/cov or prices")


def _load_csv(path: Path) -> MarketData:
    with path.open(newline="") as handle:
        reader = csv.DictReader(handle)
        if reader.fieldnames is None:
            raise ValueError("CSV is missing a header row")
        tickers = [canonicalize_ticker(name) for name in reader.fieldnames if name.lower() not in {"date", "timestamp"}]
        rows = []
        for row in reader:
            rows.append([float(row[name]) for name in reader.fieldnames if name.lower() not in {"date", "timestamp"}])
    data = prices_to_moments(tickers, np.asarray(rows, dtype=float))
    return MarketData(data.tickers, data.mu, data.cov, source=str(path))


def _validate_moments(tickers: tuple[str, ...], mu: np.ndarray, cov: np.ndarray) -> None:
    n = len(tickers)
    if mu.shape != (n,):
        raise ValueError("mu length must match tickers")
    if cov.shape != (n, n):
        raise ValueError("cov must be N x N")
    _assert_psd(cov)


def _assert_psd(cov: np.ndarray, tol: float = 1e-10) -> None:
    eigvals = np.linalg.eigvalsh(0.5 * (cov + cov.T))
    if np.min(eigvals) < -tol:
        raise ValueError("covariance matrix must be positive semi-definite")
