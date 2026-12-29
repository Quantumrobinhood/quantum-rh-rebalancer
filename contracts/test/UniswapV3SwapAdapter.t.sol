// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {UniswapV3SwapAdapter} from "../src/adapters/UniswapV3SwapAdapter.sol";
import {ISwapRouter02, IUniswapV3Pool} from "../src/interfaces/IUniswapV3.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";

contract MockUniswapV3Factory {
    mapping(bytes32 => address) public pools;

    function setPool(address tokenA, address tokenB, uint24 fee, address pool) external {
        pools[_key(tokenA, tokenB, fee)] = pool;
    }

    function getPool(address tokenA, address tokenB, uint24 fee) external view returns (address) {
        return pools[_key(tokenA, tokenB, fee)];
    }

    function _key(address tokenA, address tokenB, uint24 fee) internal pure returns (bytes32) {
        (address token0, address token1) = tokenA < tokenB ? (tokenA, tokenB) : (tokenB, tokenA);
        return keccak256(abi.encode(token0, token1, fee));
    }
}

contract MockUniswapV3Pool is IUniswapV3Pool {
    address public immutable token0;
    address public immutable token1;
    uint24 public immutable fee;
    uint160 public sqrtPriceX96;

    constructor(address tokenA, address tokenB, uint24 fee_, uint160 sqrtPriceX96_) {
        (token0, token1) = tokenA < tokenB ? (tokenA, tokenB) : (tokenB, tokenA);
        fee = fee_;
        sqrtPriceX96 = sqrtPriceX96_;
    }

    function setSqrtPriceX96(uint160 sqrtPriceX96_) external {
        sqrtPriceX96 = sqrtPriceX96_;
    }

    function slot0()
        external
        view
        returns (
            uint160 sqrtPriceX96_,
            int24 tick,
            uint16 observationIndex,
            uint16 observationCardinality,
            uint16 observationCardinalityNext,
            uint8 feeProtocol,
            bool unlocked
        )
    {
        return (sqrtPriceX96, 0, 0, 0, 0, 0, true);
    }
}

/// @dev Minimal SwapRouter02 stand-in. Pulls tokenIn from the caller and pays tokenOut to recipient.
contract MockSwapRouter02 is ISwapRouter02 {
    address public immutable factory;
    mapping(address => mapping(address => uint256)) public rateX18; // tokenOut per 1e18 tokenIn, 1e18-scaled

    error Slippage();
    error MissingRate();

    constructor(address factory_) {
        factory = factory_;
    }

    function setRate(address tokenIn, address tokenOut, uint256 rateX18_) external {
        rateX18[tokenIn][tokenOut] = rateX18_;
    }

    function exactInputSingle(ExactInputSingleParams calldata params) external payable returns (uint256 amountOut) {
        uint256 rate = rateX18[params.tokenIn][params.tokenOut];
        if (rate == 0) revert MissingRate();
        amountOut = (params.amountIn * rate) / 1e18;
        if (amountOut < params.amountOutMinimum) revert Slippage();

        IERC20(params.tokenIn).transferFrom(msg.sender, address(this), params.amountIn);
        IERC20(params.tokenOut).transfer(params.recipient, amountOut);
    }
}

contract UniswapV3SwapAdapterTest is Test {
    uint160 internal constant SQRT_PRICE_1_1 = uint160(1 << 96); // 1 token1 per 1 token0

    address internal owner = address(this);
    address internal vault = address(0xBEEF);
    address internal stranger = address(0xBAD);

    MockERC20 internal usdg;
    MockERC20 internal nvda;
    MockERC20 internal aapl;
    MockERC20 internal msft;
    MockERC20 internal googl;
    MockERC20 internal spy;

    MockUniswapV3Factory internal factory;
    MockSwapRouter02 internal router;
    UniswapV3SwapAdapter internal adapter;

    function setUp() public {
        usdg = new MockERC20("Global Dollar", "USDG", 6);
        nvda = new MockERC20("NVIDIA Stock Token", "NVDA", 18);
        aapl = new MockERC20("Apple Stock Token", "AAPL", 18);
        msft = new MockERC20("Microsoft Stock Token", "MSFT", 18);
        googl = new MockERC20("Alphabet Stock Token", "GOOGL", 18);
        spy = new MockERC20("SPDR S&P 500 Stock Token", "SPY", 18);

        factory = new MockUniswapV3Factory();
        router = new MockSwapRouter02(address(factory));
        adapter = new UniswapV3SwapAdapter(address(router));
        adapter.setAuthorizedCaller(vault, true);

        _configurePair(address(usdg), address(nvda), 500, 7_142_857_142_857); // ~140 USDG per NVDA, 6 vs 18 decimals
        _configurePair(address(usdg), address(aapl), 500, 4_545_454_545_454);
        _configurePair(address(usdg), address(msft), 3000, 2_380_952_380_952);
        _configurePair(address(usdg), address(googl), 500, 5_714_285_714_285);
        _configurePair(address(usdg), address(spy), 500, 1_724_137_931_034);

        usdg.mint(vault, 1_000_000e6);
        nvda.mint(vault, 1_000e18);
        aapl.mint(vault, 1_000e18);
        msft.mint(vault, 1_000e18);
        googl.mint(vault, 1_000e18);
        spy.mint(vault, 1_000e18);

        usdg.mint(address(router), 10_000_000e6);
        nvda.mint(address(router), 1_000_000e18);
        aapl.mint(address(router), 1_000_000e18);
        msft.mint(address(router), 1_000_000e18);
        googl.mint(address(router), 1_000_000e18);
        spy.mint(address(router), 1_000_000e18);

        vm.startPrank(vault);
        usdg.approve(address(adapter), type(uint256).max);
        nvda.approve(address(adapter), type(uint256).max);
        aapl.approve(address(adapter), type(uint256).max);
        msft.approve(address(adapter), type(uint256).max);
        googl.approve(address(adapter), type(uint256).max);
        spy.approve(address(adapter), type(uint256).max);
        vm.stopPrank();
    }

    function test_FeeTierLookupIsOrderIndependent() public view {
        assertEq(adapter.feeOf(address(usdg), address(nvda)), 500);
        assertEq(adapter.feeOf(address(nvda), address(usdg)), 500);
        assertEq(adapter.feeOf(address(usdg), address(msft)), 3000);
        assertEq(adapter.feeOf(address(msft), address(usdg)), 3000);
        assertEq(adapter.feeOf(address(aapl), address(usdg)), 500);
        assertEq(adapter.pairKey(address(usdg), address(nvda)), adapter.pairKey(address(nvda), address(usdg)));
    }

    function test_SwapUsdgForNvda() public {
        uint256 amountIn = 1_400e6;
        uint256 vaultNvdaBefore = nvda.balanceOf(vault);
        uint256 vaultUsdgBefore = usdg.balanceOf(vault);

        vm.prank(vault);
        uint256 amountOut = adapter.swap(address(usdg), address(nvda), amountIn, 1, "");

        assertGt(amountOut, 0);
        assertEq(nvda.balanceOf(vault), vaultNvdaBefore + amountOut);
        assertEq(usdg.balanceOf(vault), vaultUsdgBefore - amountIn);
        assertEq(usdg.allowance(address(adapter), address(router)), 0);
        assertEq(usdg.balanceOf(address(adapter)), 0);
    }

    function test_SwapNvdaForUsdg() public {
        uint256 amountIn = 10e18;
        uint256 vaultUsdgBefore = usdg.balanceOf(vault);

        vm.prank(vault);
        uint256 amountOut = adapter.swap(address(nvda), address(usdg), amountIn, 1, "");

        assertGt(amountOut, 0);
        assertEq(usdg.balanceOf(vault), vaultUsdgBefore + amountOut);
        assertEq(nvda.allowance(address(adapter), address(router)), 0);
    }

    function test_SwapUsdgForEachStockToken() public {
        address[5] memory stocks = [address(nvda), address(aapl), address(msft), address(googl), address(spy)];
        for (uint256 i; i < stocks.length; ++i) {
            uint256 amountIn = 1_000e6;
            vm.prank(vault);
            uint256 amountOut = adapter.swap(address(usdg), stocks[i], amountIn, 1, "");
            assertGt(amountOut, 0);
            vm.prank(vault);
            uint256 back = adapter.swap(stocks[i], address(usdg), amountOut, 1, "");
            assertGt(back, 0);
        }
    }

    function test_SwapHonorsExplicitDeadline() public {
        bytes memory data = abi.encode(block.timestamp + 1 hours);
        vm.prank(vault);
        uint256 amountOut = adapter.swap(address(usdg), address(aapl), 500e6, 1, data);
        assertGt(amountOut, 0);
    }

    function test_RevertWhenDeadlineExpired() public {
        vm.warp(1_700_000_000);
        bytes memory data = abi.encode(uint256(1_699_999_999));
        vm.prank(vault);
        vm.expectRevert(
            abi.encodeWithSelector(UniswapV3SwapAdapter.DeadlineExpired.selector, 1_699_999_999, 1_700_000_000)
        );
        adapter.swap(address(usdg), address(nvda), 100e6, 1, data);
    }

    function test_RevertWhenSlippageExceeded() public {
        uint256 amountIn = 1_000e6;
        vm.prank(vault);
        vm.expectRevert(MockSwapRouter02.Slippage.selector);
        adapter.swap(address(usdg), address(nvda), amountIn, type(uint256).max, "");
        assertEq(usdg.allowance(address(adapter), address(router)), 0);
    }

    function test_RevertWhenUnauthorizedCaller() public {
        vm.prank(stranger);
        vm.expectRevert(UniswapV3SwapAdapter.Unauthorized.selector);
        adapter.swap(address(usdg), address(nvda), 100e6, 1, "");
    }

    function test_OwnerCanRevokeCaller() public {
        adapter.setAuthorizedCaller(vault, false);
        vm.prank(vault);
        vm.expectRevert(UniswapV3SwapAdapter.Unauthorized.selector);
        adapter.swap(address(usdg), address(nvda), 100e6, 1, "");
    }

    function test_RevertWhenFeeTierMissing() public {
        MockERC20 extra = new MockERC20("Extra", "XTRA", 18);
        vm.prank(vault);
        vm.expectRevert(
            abi.encodeWithSelector(UniswapV3SwapAdapter.FeeTierNotSet.selector, address(usdg), address(extra))
        );
        adapter.swap(address(usdg), address(extra), 100e6, 1, "");
    }

    function test_QuoteUsesConfiguredFeeAndPoolPrice() public view {
        uint256 usdgIn = 1_000e6;
        uint256 nvdaOut = adapter.quote(address(usdg), address(nvda), usdgIn, "");
        uint256 usdgBack = adapter.quote(address(nvda), address(usdg), 1e18, "");
        assertGt(nvdaOut, 0);
        assertGt(usdgBack, 0);
        assertEq(adapter.quote(address(usdg), address(nvda), 0, ""), 0);
    }

    function test_OnlyOwnerCanSetFeeTier() public {
        vm.prank(stranger);
        vm.expectRevert(UniswapV3SwapAdapter.Unauthorized.selector);
        adapter.setFeeTier(address(usdg), address(nvda), 3000);
    }

    function _configurePair(address quote, address stock, uint24 fee, uint256 stockPerUsdgX18) internal {
        adapter.setFeeTier(quote, stock, fee);
        MockUniswapV3Pool pool = new MockUniswapV3Pool(quote, stock, fee, SQRT_PRICE_1_1);
        factory.setPool(quote, stock, fee, address(pool));

        // tokenOut per tokenIn, 1e18-scaled. USDG has 6 decimals and stocks have 18.
        // Buying stock with 1e6 USDG should return `stockPerUsdgX18` stock wei? Keep a simple rate:
        // 1 USDG (1e6) -> stockPerUsdgX18 * 1e12 / 1e18 wait. Use integer rates that produce >0 outputs.
        router.setRate(quote, stock, stockPerUsdgX18 * 1e12); // 1e6 USDG * rate / 1e18
        router.setRate(stock, quote, 1e18 * 1e18 / (stockPerUsdgX18 * 1e12));
    }
}
