from pathlib import Path

import numpy as np

from quantum_rebalancer.market_data import (
    load_market_data,
    load_sample_market_data,
    prices_to_moments,
    subset_market_data,
)


def test_sample_covariance_is_psd():
    market = load_sample_market_data()
    eigvals = np.linalg.eigvalsh(market.cov)
    assert np.min(eigvals) > -1e-10
    assert market.tickers == ("NVDA", "AAPL", "MSFT", "GOOGL", "SPY")


def test_csv_price_history_loader(tmp_path: Path):
    csv_path = tmp_path / "prices.csv"
    csv_path.write_text(
        "date,NVDA,AAPL,MSFT,GOOG,SPY\n"
        "2024-01-02,100,100,100,100,100\n"
        "2024-01-03,110,101,102,99,100.5\n"
        "2024-01-04,108,103,101,100,101\n"
        "2024-01-05,112,102,104,101,101.5\n"
    )
    market = load_market_data(csv_path)
    assert market.tickers[-2] == "GOOGL"
    assert market.mu.shape == (5,)
    assert market.cov.shape == (5, 5)


def test_subset_market_data_maps_goog_alias():
    market = subset_market_data(load_sample_market_data(), ["NVDA", "GOOG", "SPY"])
    assert market.tickers == ("NVDA", "GOOGL", "SPY")
    assert market.mu.shape == (3,)
    assert market.cov.shape == (3, 3)


def test_prices_to_moments_shapes():
    prices = np.array(
        [
            [100, 50],
            [101, 51],
            [99, 50.5],
            [102, 52],
        ],
        dtype=float,
    )
    market = prices_to_moments(["NVDA", "SPY"], prices)
    assert market.cov.shape == (2, 2)
