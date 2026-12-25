#!/usr/bin/env python3
"""Submit a QAOA rebalance payload to QuantumRebalancerVault on Robinhood Chain.

Dry-run is the default. Pass --broadcast to send the transaction.

The optimizer leaves `swaps` empty. This keeper can plan oracle-priced swaps
against MockSwapAdapter (or any adapter that implements ISwapAdapter.quote)
when --plan-swaps is set.
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path

from dotenv import load_dotenv
from web3 import Web3

VAULT_ABI = [
    {
        "name": "basket",
        "type": "function",
        "stateMutability": "view",
        "inputs": [],
        "outputs": [{"name": "", "type": "address[]"}],
    },
    {
        "name": "quoteToken",
        "type": "function",
        "stateMutability": "view",
        "inputs": [],
        "outputs": [{"name": "", "type": "address"}],
    },
    {
        "name": "totalAssets",
        "type": "function",
        "stateMutability": "view",
        "inputs": [],
        "outputs": [{"name": "", "type": "uint256"}],
    },
    {
        "name": "quoteValue",
        "type": "function",
        "stateMutability": "view",
        "inputs": [{"name": "token", "type": "address"}, {"name": "amount", "type": "uint256"}],
        "outputs": [{"name": "", "type": "uint256"}],
    },
    {
        "name": "swapAdapter",
        "type": "function",
        "stateMutability": "view",
        "inputs": [],
        "outputs": [{"name": "", "type": "address"}],
    },
    {
        "name": "rebalance",
        "type": "function",
        "stateMutability": "nonpayable",
        "inputs": [
            {"name": "tokens", "type": "address[]"},
            {"name": "targetWeightsBps", "type": "uint16[]"},
            {"name": "quboHash", "type": "bytes32"},
            {"name": "qaoaRunHash", "type": "bytes32"},
            {"name": "deadline", "type": "uint256"},
            {"name": "maxSlippageBps", "type": "uint16"},
            {
                "name": "swaps",
                "type": "tuple[]",
                "components": [
                    {"name": "tokenIn", "type": "address"},
                    {"name": "tokenOut", "type": "address"},
                    {"name": "amountIn", "type": "uint256"},
                    {"name": "minAmountOut", "type": "uint256"},
                    {"name": "data", "type": "bytes"},
                ],
            },
        ],
        "outputs": [],
    },
]

ERC20_ABI = [
    {
        "name": "balanceOf",
        "type": "function",
        "stateMutability": "view",
        "inputs": [{"name": "account", "type": "address"}],
        "outputs": [{"name": "", "type": "uint256"}],
    }
]

ADAPTER_ABI = [
    {
        "name": "quote",
        "type": "function",
        "stateMutability": "view",
        "inputs": [
            {"name": "tokenIn", "type": "address"},
            {"name": "tokenOut", "type": "address"},
            {"name": "amountIn", "type": "uint256"},
            {"name": "data", "type": "bytes"},
        ],
        "outputs": [{"name": "amountOut", "type": "uint256"}],
    }
]


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--payload", type=Path, required=True)
    parser.add_argument("--rpc", default=os.getenv("RH_TESTNET_RPC", "https://rpc.testnet.chain.robinhood.com"))
    parser.add_argument("--vault", default=os.getenv("VAULT_ADDRESS"))
    parser.add_argument("--private-key", default=os.getenv("PRIVATE_KEY"))
    parser.add_argument("--plan-swaps", action="store_true")
    parser.add_argument("--broadcast", action="store_true")
    parser.add_argument("--slippage-bps", type=int, default=None)
    return parser.parse_args()


def plan_swaps(w3: Web3, vault, weights: list[int], slippage_bps: int) -> list[tuple]:
    tokens = vault.functions.basket().call()
    quote = vault.functions.quoteToken().call()
    adapter_addr = vault.functions.swapAdapter().call()
    adapter = w3.eth.contract(address=adapter_addr, abi=ADAPTER_ABI)
    nav = vault.functions.totalAssets().call()
    if nav == 0:
        return []

    sells = []
    buys = []
    for token, weight in zip(tokens, weights):
        erc20 = w3.eth.contract(address=token, abi=ERC20_ABI)
        bal = erc20.functions.balanceOf(vault.address).call()
        current = vault.functions.quoteValue(token, bal).call() if bal else 0
        target = nav * int(weight) // 10_000
        if current > target + 1 and bal:
            sell_value = current - target
            amount_in = bal * sell_value // current
            quoted = adapter.functions.quote(token, quote, amount_in, b"").call()
            min_out = quoted * (10_000 - slippage_bps) // 10_000
            sells.append((token, quote, amount_in, min_out, b""))
        elif target > current + 1:
            amount_in = target - current
            quoted = adapter.functions.quote(quote, token, amount_in, b"").call()
            min_out = quoted * (10_000 - slippage_bps) // 10_000
            buys.append((quote, token, amount_in, min_out, b""))
    return sells + buys


def main() -> int:
    load_dotenv()
    args = parse_args()
    if not args.vault:
        raise SystemExit("VAULT_ADDRESS / --vault is required")

    payload = json.loads(args.payload.read_text())
    body = payload["rebalance"]
    slippage = args.slippage_bps if args.slippage_bps is not None else int(body["maxSlippageBps"])

    w3 = Web3(Web3.HTTPProvider(args.rpc, request_kwargs={"timeout": 30}))
    if not w3.is_connected():
        raise SystemExit(f"Unable to connect to RPC {args.rpc}")

    vault = w3.eth.contract(address=Web3.to_checksum_address(args.vault), abi=VAULT_ABI)
    tokens = [Web3.to_checksum_address(t) for t in body["tokens"]]
    basket = [Web3.to_checksum_address(t) for t in vault.functions.basket().call()]
    if basket and basket != tokens:
        print("Warning: payload token order does not match vault.basket(); using vault order")
        tokens = basket

    swaps = [tuple(s) if not isinstance(s, dict) else (
        Web3.to_checksum_address(s["tokenIn"]),
        Web3.to_checksum_address(s["tokenOut"]),
        int(s["amountIn"]),
        int(s["minAmountOut"]),
        bytes.fromhex(s.get("data", "0x")[2:]),
    ) for s in body.get("swaps", [])]

    if args.plan_swaps:
        swaps = plan_swaps(w3, vault, body["targetWeightsBps"], slippage)

    tx_args = (
        tokens,
        [int(v) for v in body["targetWeightsBps"]],
        body["quboHash"],
        body["qaoaRunHash"],
        int(body["deadline"]),
        int(slippage),
        swaps,
    )

    print(json.dumps({
        "chainId": w3.eth.chain_id,
        "vault": vault.address,
        "tokens": tokens,
        "targetWeightsBps": body["targetWeightsBps"],
        "quboHash": body["quboHash"],
        "qaoaRunHash": body["qaoaRunHash"],
        "deadline": body["deadline"],
        "swaps": [
            {
                "tokenIn": s[0],
                "tokenOut": s[1],
                "amountIn": s[2],
                "minAmountOut": s[3],
            }
            for s in swaps
        ],
        "broadcast": bool(args.broadcast),
    }, indent=2))

    if not args.broadcast:
        vault.functions.rebalance(*tx_args).call()
        print("Dry-run eth_call succeeded")
        return 0

    if not args.private_key:
        raise SystemExit("PRIVATE_KEY is required to broadcast")

    account = w3.eth.account.from_key(args.private_key)
    tx = vault.functions.rebalance(*tx_args).build_transaction({
        "from": account.address,
        "nonce": w3.eth.get_transaction_count(account.address),
        "chainId": w3.eth.chain_id,
    })
    signed = account.sign_transaction(tx)
    tx_hash = w3.eth.send_raw_transaction(signed.raw_transaction)
    print(f"Submitted {tx_hash.hex()}")
    receipt = w3.eth.wait_for_transaction_receipt(tx_hash)
    print(f"Status {receipt.status} block {receipt.blockNumber}")
    return 0 if receipt.status == 1 else 1


if __name__ == "__main__":
    raise SystemExit(main())
