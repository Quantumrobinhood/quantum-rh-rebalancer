# Quantum Stock Token Rebalancer

Greenfield starter for a keeper-driven vault on **Robinhood Chain**, an EVM-compatible Arbitrum Orbit Layer 2. An off-chain QAOA optimizer selects a cardinality-constrained basket of tokenized US equities and ETFs; `QuantumRebalancerVault` enforces on-chain guardrails and records commitment hashes so each quantum run is auditable.

## Architecture

```
 price history / sample moments
            |
            v
   optimizer/qaoa_optimizer.py
   - Markowitz selection QUBO
   - QAOA on a local Aer simulator
   - capped basis-point weights
   - keccak256 quboHash + qaoaRunHash
            |
            v
   optimizer/keeper.py  ----rebalance(...)---->  QuantumRebalancerVault
                                                    |-- USDG quote token
                                                    |-- Stock Token basket
                                                    |-- IPriceOracle (NAV)
                                                    +-- ISwapAdapter (DEX / RFQ)
```

1. The optimizer builds a QUBO for “pick `K` names,” solves it with QAOA, then computes continuous Markowitz weights on the selected support.
2. Weights are normalized to basis points, clipped to `maxWeightBps`, and packed into the vault’s `rebalance(...)` calldata.
3. A keeper submits target weights, swap orders, a deadline, and the two `bytes32` commitments.
4. The vault checks roles, deadline, cardinality, max weight, slippage, and price staleness, executes swaps, then emits `Rebalanced`.

Robinhood Chain uses ETH as gas. Stock Tokens are ERC-20s with 18 decimals. USDG is the settlement stablecoin and uses 6 decimals on mainnet. Chainlink Stock Token feeds already include the ERC-8056 corporate-action multiplier, so the vault prices raw `balanceOf` amounts directly from the feed.

## Networks

| Network | Chain ID | RPC | Explorer |
| --- | --- | --- | --- |
| Robinhood Chain Testnet | `46630` | `https://rpc.testnet.chain.robinhood.com` | `https://explorer.testnet.chain.robinhood.com` |
| Robinhood Chain Mainnet | `4663` | `https://rpc.mainnet.chain.robinhood.com` | `https://robinhoodchain.blockscout.com` |

Foundry aliases `robinhood_testnet` and `robinhood_mainnet` are defined in `foundry.toml`.

Canonical mainnet addresses used by the sample optimizer payload (always re-verify on [Token Contracts](https://docs.robinhood.com/chain/contracts/)):

| Asset | Address |
| --- | --- |
| USDG | `0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168` |
| NVDA | `0xd0601CE157Db5bdC3162BbaC2a2C8aF5320D9EEC` |
| AAPL | `0xaF3D76f1834A1d425780943C99Ea8A608f8a93f9` |
| MSFT | `0xe93237C50D904957Cf27E7B1133b510C669c2e74` |
| GOOGL | `0x2e0847E8910a9732eB3fb1bb4b70a580ADAD4FE3` |
| SPY | `0x117cc2133c37B721F49dE2A7a74833232B3B4C0C` |

Robinhood lists Alphabet Class A as **GOOGL**. The optimizer accepts `GOOG` as an alias. Testnet token addresses differ from mainnet; confirm them on the testnet explorer before deploying against live testnet tokens.

## Repository layout

```
contracts/src/QuantumRebalancerVault.sol   ERC-4626-style basket vault
contracts/src/interfaces/                  ISwapAdapter, IPriceOracle, Chainlink ABI
contracts/src/mocks/                       Mock ERC-20, oracle, inventory swap adapter
contracts/src/oracle/ChainlinkPriceOracle.sol
contracts/test/QuantumRebalancerVault.t.sol
contracts/script/Deploy.s.sol
optimizer/qaoa_optimizer.py                CLI that writes rebalance JSON
optimizer/keeper.py                        web3.py submission helper
optimizer/quantum_rebalancer/              QUBO, QAOA, weights, commitments
web/                                       Interactive dashboard and local QAOA API
```

## Prerequisites

- [Foundry](https://book.getfoundry.sh/getting-started/installation) (`forge`, `cast`, `anvil`)
- Python 3.11+
- Git submodules (`lib/forge-std`, `lib/openzeppelin-contracts`)

```bash
git submodule update --init --recursive
python3 -m venv optimizer/.venv
optimizer/.venv/bin/pip install -r optimizer/requirements.txt
cp .env.example .env
```

## Run the Solidity tests

```bash
forge test -vv
```

The suite covers deposits, withdrawals, in-kind redemption, a valid keeper rebalance, max-weight and max-cardinality rejections, unauthorized keepers, stale deadlines, stale prices, slippage bounds, and `Rebalanced` event emission.

## Run the Qiskit optimizer

```bash
cd optimizer
.venv/bin/pytest -q
.venv/bin/python qaoa_optimizer.py --out payload.json
```

Useful flags:

```bash
.venv/bin/python qaoa_optimizer.py \
  --cardinality 3 \
  --max-weight-bps 4000 \
  --risk-aversion 2.5 \
  --reps 2 \
  --shots 1024 \
  --seed 7 \
  --data sample_data/sample_prices.csv \
  --out payload.json
```

`--data` accepts:

- CSV price history with a header such as `date,NVDA,AAPL,MSFT,GOOGL,SPY`
- JSON moments: `{"tickers":[...],"mu":[...],"cov":[[...]]}`
- JSON prices: `{"tickers":[...],"prices":{"NVDA":[...], ...}}`

The default path uses built-in sample expected returns and a PSD covariance matrix for NVDA, AAPL, MSFT, GOOGL, and SPY. QAOA runs on `qiskit-aer` `SamplerV2`. Comments in `optimizer/quantum_rebalancer/qaoa.py` show how to point the same circuit at an IBM Quantum backend.

The JSON payload matches `QuantumRebalancerVault.rebalance`:

- `tokens` / `targetWeightsBps`
- `quboHash` over market inputs and QUBO coefficients
- `qaoaRunHash` over the discrete QAOA selection and basis-point weights
- `deadline`, `maxSlippageBps`, `swaps`

`swaps` is empty until a keeper plans trades against live vault balances.

## Local Anvil deploy

```bash
anvil
# in another shell, using the default Anvil key
export PRIVATE_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
forge script contracts/script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
```

When `QUOTE_TOKEN` is unset, the script deploys mock USDG, Stock Tokens, a mock oracle, and `MockSwapAdapter`, then lists the five-name basket.

## Deploy to Robinhood Chain Mainnet

1. Fund the deployer with mainnet ETH for gas.
2. Copy `.env.example` to `.env` and set `PRIVATE_KEY`, `KEEPER_ADDRESS`, and `QUOTE_TOKEN=0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168`.
3. Leave `SWAP_ADAPTER` and `PRICE_ORACLE` empty to deploy `UniswapV3SwapAdapter` (`SWAP_ROUTER=0xCaf681a66D020601342297493863E78C959E5cb2`) and `ChainlinkPriceOracle` with the five verified feeds and USDG pool fee tiers.
4. Broadcast:

```bash
set -a && source .env && set +a
forge script contracts/script/Deploy.s.sol \
  --rpc-url robinhood_mainnet \
  --broadcast
```

The script authorizes the vault on the adapter and lists NVDA, AAPL, MSFT, GOOGL, and SPY in one broadcast.

## Deploy to Robinhood Chain Testnet

1. Fund the deployer with testnet ETH for gas.
2. Copy `.env.example` to `.env` and set `PRIVATE_KEY` and `KEEPER_ADDRESS`.
3. Either deploy mocks (leave `QUOTE_TOKEN` empty) or set `QUOTE_TOKEN`, `SWAP_ADAPTER`, and the testnet Stock Token addresses you have verified on the explorer.
4. Broadcast:

```bash
set -a && source .env && set +a
forge script contracts/script/Deploy.s.sol \
  --rpc-url robinhood_testnet \
  --broadcast
```

Testnet can reuse the same script. Leave `QUOTE_TOKEN` empty to deploy mocks, or set verified testnet token addresses. `MockSwapAdapter` is for tests and local demos only.

## Run the web dashboard

The dashboard lives in `web/` and uses a Swiss Institutional Light layout: warm paper background, editorial serif headings, allocation donut, and a holdings ledger. Locally it serves the UI and a Python API that runs the real Qiskit QAOA optimizer:

```bash
optimizer/.venv/bin/python web/server.py --host 127.0.0.1 --port 43123
```

Open `http://127.0.0.1:43123`. Use the sliders to set risk aversion, cardinality, max weight, and slippage, then choose Stock Tokens (`NVDA`, `AAPL`, `MSFT`, `GOOGL`, `SPY`) and tap **Run QAOA Rebalance**. The page shows the allocation donut and ledger, expected return / volatility / Sharpe-style metrics, `quboHash` / `qaoaRunHash`, vault guardrail checks, explorer links, and the `rebalance(...)` payload. Runtime network settings come from `GET /api/config` (`RH_NETWORK`, `VAULT_ADDRESS`, `QUOTE_TOKEN`, `RPC_URL`). Defaults stay on testnet `46630` until you set `RH_NETWORK=mainnet`.

The same server also serves **How It Works** at `/how-it-works` and **Docs** at `/docs`. Connect an EVM wallet on Robinhood Chain Testnet (`46630`) or Mainnet (`4663`) to read live vault NAV, USDG and qRBL balances, and to deposit, withdraw, redeem, or redeem in-kind. Without a wallet the dashboard still loads read-only vault metrics for the configured network. QAOA requests run in a dedicated worker process so repeated `POST /api/optimize` calls stay healthy.

Verified Robinhood Chain Testnet deployments:

| Contract | Address |
| --- | --- |
| `QuantumRebalancerVault` | `0x2366888aB3f8c04F910c8477C9b52C1ADdD30390` |
| Mock USDG | `0xbC7768288fD7FDf8234116fE8F160B32AD146b63` |
| `MockPriceOracle` | `0x364928Ed5af46183CF2A2b12e867029691EE88C9` |
| `MockSwapAdapter` | `0x0224780f6868cd3c32481Cf2de404d5922d2780c` |
| NVDA | `0xd01099f43A1120A5fd0aE8f436A2099E38231A09` |
| AAPL | `0x998E39fa050EA0FbdDD22E8402BB4ddb73Ac9fE1` |
| MSFT | `0x29aEe827c53736B15ba2d49b027c860800Ab82b7` |
| GOOGL | `0x4906664B178C375bf175D00534D4A940f147E4ed` |
| SPY | `0x270D5077de8FD1eA8907F193918043732b48eCF7` |

Latest confirmed rebalance: [`0x965024cf…535e63`](https://explorer.testnet.chain.robinhood.com/tx/0x965024cf963b59a46e157e369dbedd954236253bedf635d678b9b52a4d535e63).

If the Python API is unavailable, the UI reports static mode and falls back to a labeled classical allocation on the same sample data.

```bash
optimizer/.venv/bin/pytest -q web/test_server.py
```

## Deploy to Fly.io

The dashboard and live Qiskit Aer QAOA API run together in one container. From the repo root, with [flyctl](https://fly.io/docs/hands-on/install-flyctl/) installed and authenticated:

```bash
fly launch --no-deploy
fly deploy
```

`fly.toml` uses app name `quantum-rh-rebalancer` in region `iad`, listens on internal port `8080`, and health-checks `GET /healthz`. If that app name is taken, pick another during `fly launch` or edit `app` in `fly.toml`.

The production image is `python:3.11-slim`, installs `optimizer/requirements.txt` (including `libgomp1` for Aer), and starts:

```bash
python web/server.py --host 0.0.0.0 --port ${PORT:-8080}
```

Machines request 1 GB RAM because Qiskit Aer needs comfortable memory. Idle machines stop (`auto_stop_machines = "stop"`) and start again on the next request.

## Submit a rebalance

After the optimizer writes `optimizer/payload.json`:

```bash
# dry-run eth_call (default)
optimizer/.venv/bin/python optimizer/keeper.py \
  --payload optimizer/payload.json \
  --vault "$VAULT_ADDRESS" \
  --rpc "$RH_TESTNET_RPC" \
  --plan-swaps

# broadcast from the keeper key
optimizer/.venv/bin/python optimizer/keeper.py \
  --payload optimizer/payload.json \
  --vault "$VAULT_ADDRESS" \
  --rpc "$RH_TESTNET_RPC" \
  --plan-swaps \
  --broadcast
```

`--plan-swaps` reads vault NAV and adapter quotes, sells overweight names into USDG, then buys underweight names. The payload `tokens` array must follow `vault.basket()` order.

## Vault guardrails

Owner-configurable `Guardrails`:

| Parameter | Default in tests | Role |
| --- | --- | --- |
| `maxWeightBps` | 4000 | Cap on any single Stock Token target weight |
| `maxCardinality` | 3 | Maximum number of names with a non-zero target |
| `maxSlippageBps` | 100 | Ceiling on the keeper-supplied NAV slippage bound |
| `rebalanceToleranceBps` | 50 | Allowed gap between target and realized weights |
| `maxPriceStaleness` | 3 days | Oracle freshness window (Stock Token feeds follow 24/5 market hours) |
| `minRebalanceInterval` | 0 | Optional cooldown between keeper submissions |

Roles: `owner` administers the basket, oracle, adapter, and keeper; `keeper` (or owner) may call `rebalance`.

Deposits mint 18-decimal vault shares against USDG. `withdraw` / `redeem` pay USDG when idle quote liquidity is sufficient. After a rebalance, use `redeemInKind` to receive a pro-rata slice of USDG and Stock Tokens.

## License

MIT
