// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {QuantumRebalancerVault} from "../src/QuantumRebalancerVault.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockPriceOracle} from "../src/mocks/MockPriceOracle.sol";
import {MockSwapAdapter} from "../src/mocks/MockSwapAdapter.sol";
import {ChainlinkPriceOracle} from "../src/oracle/ChainlinkPriceOracle.sol";
import {UniswapV3SwapAdapter} from "../src/adapters/UniswapV3SwapAdapter.sol";

/// @notice Deploy the vault stack.
///
/// Local / Anvil (default when QUOTE_TOKEN is unset):
///   forge script contracts/script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
///
/// Robinhood Chain Testnet:
///   forge script contracts/script/Deploy.s.sol --rpc-url robinhood_testnet --broadcast
///
/// Robinhood Chain Mainnet (QUOTE_TOKEN set):
///   forge script contracts/script/Deploy.s.sol --rpc-url robinhood_mainnet --broadcast
///
/// Environment:
///   PRIVATE_KEY, KEEPER_ADDRESS,
///   QUOTE_TOKEN, SWAP_ADAPTER, PRICE_ORACLE, SWAP_ROUTER,
///   NVDA_TOKEN, AAPL_TOKEN, MSFT_TOKEN, GOOGL_TOKEN, SPY_TOKEN,
///   NVDA_FEED, AAPL_FEED, MSFT_FEED, GOOGL_FEED, SPY_FEED,
///   NVDA_FEE, AAPL_FEE, MSFT_FEE, GOOGL_FEE, SPY_FEE
contract Deploy is Script {
    address internal constant MAINNET_SWAP_ROUTER = 0xCaf681a66D020601342297493863E78C959E5cb2;

    function run() external {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerKey);
        address keeper = vm.envOr("KEEPER_ADDRESS", deployer);

        vm.startBroadcast(deployerKey);

        address quote = vm.envOr("QUOTE_TOKEN", address(0));
        address adapterAddr = vm.envOr("SWAP_ADAPTER", address(0));
        address oracleAddr = vm.envOr("PRICE_ORACLE", address(0));

        bool deployMocks = quote == address(0);
        bool deployedUniswapAdapter = false;
        MockERC20 mockUsdg;
        MockPriceOracle mockOracle;
        MockSwapAdapter mockAdapter;
        UniswapV3SwapAdapter uniswapAdapter;

        if (deployMocks) {
            mockUsdg = new MockERC20("Global Dollar", "USDG", 6);
            mockOracle = new MockPriceOracle(8);
            mockAdapter = new MockSwapAdapter(address(mockOracle), 10);
            quote = address(mockUsdg);
            oracleAddr = address(mockOracle);
            adapterAddr = address(mockAdapter);
            mockOracle.setPrice(quote, 1e8);
            mockUsdg.mint(deployer, 1_000_000e6);
            mockUsdg.mint(address(mockAdapter), 10_000_000e6);
            console2.log("Deployed mock USDG", quote);
            console2.log("Deployed mock oracle", oracleAddr);
            console2.log("Deployed mock adapter", adapterAddr);
        } else {
            if (oracleAddr == address(0)) {
                ChainlinkPriceOracle chainlinkOracle = new ChainlinkPriceOracle(quote);
                oracleAddr = address(chainlinkOracle);
                console2.log("Deployed ChainlinkPriceOracle", oracleAddr);
            }
            if (adapterAddr == address(0)) {
                address swapRouter = vm.envOr("SWAP_ROUTER", MAINNET_SWAP_ROUTER);
                uniswapAdapter = new UniswapV3SwapAdapter(swapRouter);
                adapterAddr = address(uniswapAdapter);
                deployedUniswapAdapter = true;
                console2.log("Deployed UniswapV3SwapAdapter", adapterAddr);
                console2.log("SwapRouter02", swapRouter);
            }
        }

        if (adapterAddr == address(0)) {
            revert("SWAP_ADAPTER is required when QUOTE_TOKEN is set");
        }

        QuantumRebalancerVault.Guardrails memory g = QuantumRebalancerVault.Guardrails({
            maxWeightBps: uint16(vm.envOr("MAX_WEIGHT_BPS", uint256(4_000))),
            maxCardinality: uint8(vm.envOr("MAX_CARDINALITY", uint256(3))),
            maxSlippageBps: uint16(vm.envOr("MAX_SLIPPAGE_BPS", uint256(100))),
            rebalanceToleranceBps: uint16(vm.envOr("REBALANCE_TOLERANCE_BPS", uint256(75))),
            maxPriceStaleness: uint64(vm.envOr("MAX_PRICE_STALENESS", uint256(3 days))),
            minRebalanceInterval: uint64(vm.envOr("MIN_REBALANCE_INTERVAL", uint256(0)))
        });

        QuantumRebalancerVault vault = new QuantumRebalancerVault(quote, oracleAddr, adapterAddr, keeper, g);
        console2.log("QuantumRebalancerVault", address(vault));
        console2.log("chainId", block.chainid);

        if (deployedUniswapAdapter) {
            uniswapAdapter.setAuthorizedCaller(address(vault), true);
            console2.log("Authorized vault on UniswapV3SwapAdapter", address(vault));
        }

        _maybeAddAsset(
            vault,
            mockOracle,
            mockAdapter,
            uniswapAdapter,
            quote,
            "NVDA_TOKEN",
            "NVDA_FEED",
            "NVDA_FEE",
            500,
            140e8,
            deployMocks,
            deployedUniswapAdapter,
            "NVDA"
        );
        _maybeAddAsset(
            vault,
            mockOracle,
            mockAdapter,
            uniswapAdapter,
            quote,
            "AAPL_TOKEN",
            "AAPL_FEED",
            "AAPL_FEE",
            500,
            220e8,
            deployMocks,
            deployedUniswapAdapter,
            "AAPL"
        );
        _maybeAddAsset(
            vault,
            mockOracle,
            mockAdapter,
            uniswapAdapter,
            quote,
            "MSFT_TOKEN",
            "MSFT_FEED",
            "MSFT_FEE",
            3_000,
            420e8,
            deployMocks,
            deployedUniswapAdapter,
            "MSFT"
        );
        _maybeAddAsset(
            vault,
            mockOracle,
            mockAdapter,
            uniswapAdapter,
            quote,
            "GOOGL_TOKEN",
            "GOOGL_FEED",
            "GOOGL_FEE",
            500,
            175e8,
            deployMocks,
            deployedUniswapAdapter,
            "GOOGL"
        );
        _maybeAddAsset(
            vault,
            mockOracle,
            mockAdapter,
            uniswapAdapter,
            quote,
            "SPY_TOKEN",
            "SPY_FEED",
            "SPY_FEE",
            500,
            580e8,
            deployMocks,
            deployedUniswapAdapter,
            "SPY"
        );

        vm.stopBroadcast();
    }

    function _maybeAddAsset(
        QuantumRebalancerVault vault,
        MockPriceOracle mockOracle,
        MockSwapAdapter mockAdapter,
        UniswapV3SwapAdapter uniswapAdapter,
        address quote,
        string memory tokenEnv,
        string memory feedEnv,
        string memory feeEnv,
        uint256 defaultFee,
        uint256 mockPrice,
        bool deployMocks,
        bool deployedUniswapAdapter,
        string memory symbol
    ) internal {
        address token = vm.envOr(tokenEnv, address(0));
        if (deployMocks && token == address(0)) {
            MockERC20 mock = new MockERC20(symbol, symbol, 18);
            token = address(mock);
            mockOracle.setPrice(token, mockPrice);
            mock.mint(address(mockAdapter), 1_000_000e18);
            console2.log(string.concat("Deployed mock ", symbol), token);
        }
        if (token == address(0)) return;

        vault.addAsset(token);

        address feed = vm.envOr(feedEnv, address(0));
        if (!deployMocks && feed != address(0)) {
            ChainlinkPriceOracle(address(vault.priceOracle())).setFeed(token, feed);
            console2.log(string.concat(symbol, " feed"), feed);
        }
        if (deployedUniswapAdapter) {
            uint24 fee = uint24(vm.envOr(feeEnv, defaultFee));
            uniswapAdapter.setFeeTier(quote, token, fee);
            console2.log(string.concat(symbol, " USDG fee"), fee);
        }
        console2.log(string.concat("Listed ", symbol), token);
    }
}
