// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {QuantumRebalancerVault} from "../src/QuantumRebalancerVault.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockPriceOracle} from "../src/mocks/MockPriceOracle.sol";
import {MockSwapAdapter} from "../src/mocks/MockSwapAdapter.sol";

contract QuantumRebalancerVaultTest is Test {
    uint8 internal constant PRICE_DECIMALS = 8;
    uint256 internal constant USD = 1e8;

    address internal owner = address(this);
    address internal keeper = address(0xBEEF);
    address internal alice = address(0xA11CE);
    address internal stranger = address(0xBAD);

    MockERC20 internal usdg;
    MockERC20 internal nvda;
    MockERC20 internal aapl;
    MockERC20 internal msft;
    MockERC20 internal googl;
    MockERC20 internal spy;

    MockPriceOracle internal oracle;
    MockSwapAdapter internal adapter;
    QuantumRebalancerVault internal vault;

    address[] internal tokens;

    event Rebalanced(
        address indexed keeper,
        bytes32 indexed quboHash,
        bytes32 indexed qaoaRunHash,
        address[] tokens,
        uint16[] targetWeightsBps,
        uint256 navBefore,
        uint256 navAfter,
        uint256 timestamp
    );

    function setUp() public {
        usdg = new MockERC20("Global Dollar", "USDG", 6);
        nvda = new MockERC20("NVIDIA Stock Token", "NVDA", 18);
        aapl = new MockERC20("Apple Stock Token", "AAPL", 18);
        msft = new MockERC20("Microsoft Stock Token", "MSFT", 18);
        googl = new MockERC20("Alphabet Stock Token", "GOOGL", 18);
        spy = new MockERC20("SPDR S&P 500 Stock Token", "SPY", 18);

        oracle = new MockPriceOracle(PRICE_DECIMALS);
        adapter = new MockSwapAdapter(address(oracle), 0);

        oracle.setPrice(address(usdg), 1 * USD);
        oracle.setPrice(address(nvda), 140 * USD);
        oracle.setPrice(address(aapl), 220 * USD);
        oracle.setPrice(address(msft), 420 * USD);
        oracle.setPrice(address(googl), 175 * USD);
        oracle.setPrice(address(spy), 580 * USD);

        QuantumRebalancerVault.Guardrails memory g = QuantumRebalancerVault.Guardrails({
            maxWeightBps: 4_000,
            maxCardinality: 3,
            maxSlippageBps: 100,
            rebalanceToleranceBps: 50,
            maxPriceStaleness: 3 days,
            minRebalanceInterval: 0
        });

        vault = new QuantumRebalancerVault(address(usdg), address(oracle), address(adapter), keeper, g);
        vault.addAsset(address(nvda));
        vault.addAsset(address(aapl));
        vault.addAsset(address(msft));
        vault.addAsset(address(googl));
        vault.addAsset(address(spy));

        tokens = vault.basket();

        usdg.mint(alice, 1_000_000e6);
        vm.prank(alice);
        usdg.approve(address(vault), type(uint256).max);

        // Seed adapter inventory so the vault can buy Stock Tokens and sell them back.
        usdg.mint(address(adapter), 10_000_000e6);
        nvda.mint(address(adapter), 1_000_000e18);
        aapl.mint(address(adapter), 1_000_000e18);
        msft.mint(address(adapter), 1_000_000e18);
        googl.mint(address(adapter), 1_000_000e18);
        spy.mint(address(adapter), 1_000_000e18);
    }

    function test_DepositMintsSharesAndCreditsNav() public {
        uint256 assets = 10_000e6;
        vm.prank(alice);
        uint256 shares = vault.deposit(assets, alice);

        assertGt(shares, 0);
        assertEq(vault.balanceOf(alice), shares);
        assertEq(vault.totalAssets(), assets);
        assertEq(usdg.balanceOf(address(vault)), assets);
        assertEq(vault.asset(), address(usdg));
        assertEq(vault.convertToAssets(shares), assets);
    }

    function test_WithdrawReturnsQuoteToken() public {
        vm.startPrank(alice);
        uint256 shares = vault.deposit(10_000e6, alice);
        uint256 assets = vault.redeem(shares, alice, alice);
        vm.stopPrank();

        assertEq(assets, 10_000e6);
        assertEq(vault.balanceOf(alice), 0);
        assertEq(usdg.balanceOf(alice), 1_000_000e6);
        assertEq(vault.totalSupply(), 0);
    }

    function test_MintAndWithdrawRoundTrip() public {
        vm.startPrank(alice);
        uint256 assets = vault.mint(5_000e18, alice);
        uint256 burned = vault.withdraw(assets, alice, alice);
        vm.stopPrank();

        assertEq(burned, 5_000e18);
        assertEq(vault.balanceOf(alice), 0);
    }

    function test_ValidRebalanceMovesVaultToTargetWeights() public {
        _depositAlice(10_000e6);

        uint16[] memory weights = _weights(4_000, 3_000, 3_000, 0, 0);
        QuantumRebalancerVault.SwapOrder[] memory swaps = _swapsForWeights(weights, 50);

        bytes32 quboHash = keccak256("qubo-inputs");
        bytes32 qaoaRunHash = keccak256("qaoa-output");

        vm.prank(keeper);
        vault.rebalance(tokens, weights, quboHash, qaoaRunHash, block.timestamp + 1 hours, 50, swaps);

        assertEq(vault.lastQuboHash(), quboHash);
        assertEq(vault.lastQaoaRunHash(), qaoaRunHash);
        assertEq(vault.lastRebalanceAt(), block.timestamp);
        assertGt(nvda.balanceOf(address(vault)), 0);
        assertGt(aapl.balanceOf(address(vault)), 0);
        assertGt(msft.balanceOf(address(vault)), 0);
        assertEq(googl.balanceOf(address(vault)), 0);
        assertEq(spy.balanceOf(address(vault)), 0);

        uint256 nav = vault.totalAssets();
        _assertWeightNear(address(nvda), 4_000, nav);
        _assertWeightNear(address(aapl), 3_000, nav);
        _assertWeightNear(address(msft), 3_000, nav);
    }

    function test_RebalanceEmitsCommitmentEvent() public {
        _depositAlice(10_000e6);
        uint16[] memory weights = _weights(4_000, 3_000, 3_000, 0, 0);
        QuantumRebalancerVault.SwapOrder[] memory swaps = _swapsForWeights(weights, 50);
        bytes32 quboHash = keccak256("qubo-inputs");
        bytes32 qaoaRunHash = keccak256("qaoa-output");
        uint256 navBefore = vault.totalAssets();

        vm.expectEmit(true, true, true, false);
        emit Rebalanced(
            keeper, quboHash, qaoaRunHash, tokens, weights, navBefore, 0, block.timestamp
        );

        vm.prank(keeper);
        vault.rebalance(tokens, weights, quboHash, qaoaRunHash, block.timestamp + 1 hours, 50, swaps);
    }

    function test_RevertWhenMaxWeightExceeded() public {
        _depositAlice(10_000e6);
        uint16[] memory weights = _weights(5_000, 2_500, 2_500, 0, 0);
        QuantumRebalancerVault.SwapOrder[] memory swaps;

        vm.prank(keeper);
        vm.expectRevert(abi.encodeWithSelector(QuantumRebalancerVault.MaxWeightExceeded.selector, address(nvda), 5_000));
        vault.rebalance(tokens, weights, bytes32(uint256(1)), bytes32(uint256(2)), block.timestamp + 1, 50, swaps);
    }

    function test_RevertWhenMaxCardinalityExceeded() public {
        _depositAlice(10_000e6);
        uint16[] memory weights = _weights(2_500, 2_500, 2_500, 2_500, 0);
        QuantumRebalancerVault.SwapOrder[] memory swaps;

        vm.prank(keeper);
        vm.expectRevert(abi.encodeWithSelector(QuantumRebalancerVault.MaxCardinalityExceeded.selector, 4, 3));
        vault.rebalance(tokens, weights, bytes32(uint256(1)), bytes32(uint256(2)), block.timestamp + 1, 50, swaps);
    }

    function test_RevertWhenUnauthorizedKeeper() public {
        _depositAlice(10_000e6);
        uint16[] memory weights = _weights(4_000, 3_000, 3_000, 0, 0);
        QuantumRebalancerVault.SwapOrder[] memory swaps;

        vm.prank(stranger);
        vm.expectRevert(QuantumRebalancerVault.UnauthorizedKeeper.selector);
        vault.rebalance(tokens, weights, bytes32(uint256(1)), bytes32(uint256(2)), block.timestamp + 1, 50, swaps);
    }

    function test_RevertWhenDeadlineIsStale() public {
        _depositAlice(10_000e6);
        uint16[] memory weights = _weights(4_000, 3_000, 3_000, 0, 0);
        QuantumRebalancerVault.SwapOrder[] memory swaps;

        vm.warp(1_700_000_000);
        _refreshPrices();

        vm.prank(keeper);
        vm.expectRevert(
            abi.encodeWithSelector(QuantumRebalancerVault.StaleDeadline.selector, 1_699_999_999, 1_700_000_000)
        );
        vault.rebalance(tokens, weights, bytes32(uint256(1)), bytes32(uint256(2)), 1_699_999_999, 50, swaps);
    }

    function test_RevertWhenSlippageBoundAboveVaultMax() public {
        _depositAlice(10_000e6);
        uint16[] memory weights = _weights(4_000, 3_000, 3_000, 0, 0);
        QuantumRebalancerVault.SwapOrder[] memory swaps;

        vm.prank(keeper);
        vm.expectRevert(abi.encodeWithSelector(QuantumRebalancerVault.SlippageBoundExceeded.selector, 250, 100));
        vault.rebalance(tokens, weights, bytes32(uint256(1)), bytes32(uint256(2)), block.timestamp + 1, 250, swaps);
    }

    function test_RevertWhenPriceIsStale() public {
        _depositAlice(10_000e6);
        uint16[] memory weights = _weights(4_000, 3_000, 3_000, 0, 0);
        QuantumRebalancerVault.SwapOrder[] memory swaps = _swapsForWeights(weights, 50);

        vm.warp(vm.getBlockTimestamp() + 4 days);

        vm.prank(keeper);
        vm.expectRevert(abi.encodeWithSelector(QuantumRebalancerVault.StalePrice.selector, address(usdg)));
        vault.rebalance(tokens, weights, bytes32(uint256(1)), bytes32(uint256(2)), block.timestamp + 1 hours, 50, swaps);
    }

    function test_OwnerCanRebalanceAndRotateKeeper() public {
        _depositAlice(10_000e6);
        vault.setKeeper(stranger);
        assertEq(vault.keeper(), stranger);

        uint16[] memory weights = _weights(4_000, 3_000, 3_000, 0, 0);
        QuantumRebalancerVault.SwapOrder[] memory swaps = _swapsForWeights(weights, 50);

        vault.rebalance(
            tokens, weights, keccak256("owner-qubo"), keccak256("owner-qaoa"), block.timestamp + 1 hours, 50, swaps
        );
        assertEq(vault.lastQuboHash(), keccak256("owner-qubo"));
    }

    function test_RedeemInKindAfterRebalance() public {
        vm.prank(alice);
        uint256 shares = vault.deposit(10_000e6, alice);

        uint16[] memory weights = _weights(4_000, 3_000, 3_000, 0, 0);
        QuantumRebalancerVault.SwapOrder[] memory swaps = _swapsForWeights(weights, 50);
        vm.prank(keeper);
        vault.rebalance(tokens, weights, bytes32(uint256(1)), bytes32(uint256(2)), block.timestamp + 1 hours, 50, swaps);

        vm.prank(alice);
        vault.redeemInKind(shares, alice, alice);

        assertEq(vault.balanceOf(alice), 0);
        assertGt(nvda.balanceOf(alice), 0);
        assertGt(aapl.balanceOf(alice), 0);
        assertGt(msft.balanceOf(alice), 0);
    }

    function test_RevertWithdrawWhenQuoteLiquidityIsInsufficient() public {
        vm.prank(alice);
        uint256 shares = vault.deposit(10_000e6, alice);

        uint16[] memory weights = _weights(4_000, 3_000, 3_000, 0, 0);
        QuantumRebalancerVault.SwapOrder[] memory swaps = _swapsForWeights(weights, 50);
        vm.prank(keeper);
        vault.rebalance(tokens, weights, bytes32(uint256(1)), bytes32(uint256(2)), block.timestamp + 1 hours, 50, swaps);

        vm.prank(alice);
        vm.expectRevert();
        vault.redeem(shares, alice, alice);
    }

    function _depositAlice(uint256 assets) internal {
        vm.prank(alice);
        vault.deposit(assets, alice);
    }

    function _weights(uint16 a, uint16 b, uint16 c, uint16 d, uint16 e)
        internal
        pure
        returns (uint16[] memory weights)
    {
        weights = new uint16[](5);
        weights[0] = a;
        weights[1] = b;
        weights[2] = c;
        weights[3] = d;
        weights[4] = e;
    }

    function _swapsForWeights(uint16[] memory weights, uint16 slippageBps)
        internal
        view
        returns (QuantumRebalancerVault.SwapOrder[] memory swaps)
    {
        uint256 nav = vault.totalAssets();
        uint256 n = tokens.length;
        uint256 count;
        for (uint256 i; i < n; ++i) {
            uint256 targetValue = nav * weights[i] / 10_000;
            uint256 currentValue = vault.quoteValue(tokens[i], IERC20(tokens[i]).balanceOf(address(vault)));
            if (targetValue > currentValue + 1) count++;
            else if (currentValue > targetValue + 1) count++;
        }

        swaps = new QuantumRebalancerVault.SwapOrder[](count);
        uint256 k;
        // Sell overweight assets first so the vault has USDG to buy underweights.
        for (uint256 i; i < n; ++i) {
            uint256 targetValue = nav * weights[i] / 10_000;
            uint256 bal = IERC20(tokens[i]).balanceOf(address(vault));
            uint256 currentValue = vault.quoteValue(tokens[i], bal);
            if (currentValue > targetValue + 1) {
                uint256 sellValue = currentValue - targetValue;
                uint256 amountIn = bal * sellValue / currentValue;
                uint256 quoted = adapter.quote(tokens[i], address(usdg), amountIn, "");
                swaps[k++] = QuantumRebalancerVault.SwapOrder({
                    tokenIn: tokens[i],
                    tokenOut: address(usdg),
                    amountIn: amountIn,
                    minAmountOut: quoted * (10_000 - slippageBps) / 10_000,
                    data: ""
                });
            }
        }
        for (uint256 i; i < n; ++i) {
            uint256 targetValue = nav * weights[i] / 10_000;
            uint256 currentValue = vault.quoteValue(tokens[i], IERC20(tokens[i]).balanceOf(address(vault)));
            if (targetValue > currentValue + 1) {
                uint256 buyValue = targetValue - currentValue;
                uint256 quoted = adapter.quote(address(usdg), tokens[i], buyValue, "");
                swaps[k++] = QuantumRebalancerVault.SwapOrder({
                    tokenIn: address(usdg),
                    tokenOut: tokens[i],
                    amountIn: buyValue,
                    minAmountOut: quoted * (10_000 - slippageBps) / 10_000,
                    data: ""
                });
            }
        }
    }

    function _assertWeightNear(address token, uint16 target, uint256 nav) internal view {
        uint256 value = vault.quoteValue(token, IERC20(token).balanceOf(address(vault)));
        uint256 realized = value * 10_000 / nav;
        uint256 delta = realized > target ? realized - target : target - realized;
        assertLe(delta, 50);
    }

    function _refreshPrices() internal {
        oracle.setPrice(address(usdg), 1 * USD);
        oracle.setPrice(address(nvda), 140 * USD);
        oracle.setPrice(address(aapl), 220 * USD);
        oracle.setPrice(address(msft), 420 * USD);
        oracle.setPrice(address(googl), 175 * USD);
        oracle.setPrice(address(spy), 580 * USD);
    }
}
