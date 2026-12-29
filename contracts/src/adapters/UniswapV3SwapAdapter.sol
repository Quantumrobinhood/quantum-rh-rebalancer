// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {ISwapAdapter} from "../interfaces/ISwapAdapter.sol";
import {ISwapRouter02, IUniswapV3Factory, IUniswapV3Pool} from "../interfaces/IUniswapV3.sol";

/// @title UniswapV3SwapAdapter
/// @notice Production ISwapAdapter that routes vault rebalances through Uniswap V3 SwapRouter02.
/// @dev SwapRouter02 dropped the per-swap deadline field, so this adapter enforces
///      `block.timestamp <= deadline` before calling `exactInputSingle`. Fee tiers are
///      owner-configurable and keyed independently of token order. `swap` pulls `tokenIn`
///      from `msg.sender` and returns `tokenOut` to `msg.sender`, and is restricted to
///      authorized callers (the vault).
contract UniswapV3SwapAdapter is ISwapAdapter, ReentrancyGuard {
    using SafeERC20 for IERC20;
    using Math for uint256;

    uint24 internal constant FEE_DENOMINATOR = 1_000_000;
    uint256 internal constant Q96 = 1 << 96;
    uint256 internal constant DEFAULT_DEADLINE_SECONDS = 5 minutes;

    address public immutable owner;
    ISwapRouter02 public immutable swapRouter;
    IUniswapV3Factory public immutable factory;

    uint256 public defaultDeadlineSeconds;
    mapping(bytes32 pairKey => uint24 fee) public feeTiers;
    mapping(address caller => bool allowed) public authorizedCallers;

    error Unauthorized();
    error ZeroAddress();
    error ZeroAmount();
    error InvalidTokens();
    error InvalidFee();
    error FeeTierNotSet(address tokenIn, address tokenOut);
    error PoolNotFound(address tokenIn, address tokenOut, uint24 fee);
    error DeadlineExpired(uint256 deadline, uint256 timestamp);
    error InsufficientOutput(uint256 amountOut, uint256 minAmountOut);
    error InvalidQuote();

    event FeeTierUpdated(address indexed tokenA, address indexed tokenB, uint24 fee);
    event AuthorizedCallerUpdated(address indexed caller, bool allowed);
    event DefaultDeadlineUpdated(uint256 defaultDeadlineSeconds);
    event Swapped(
        address indexed caller,
        address indexed tokenIn,
        address indexed tokenOut,
        uint256 amountIn,
        uint256 amountOut,
        uint24 fee
    );

    constructor(address swapRouter_) {
        if (swapRouter_ == address(0)) revert ZeroAddress();
        owner = msg.sender;
        swapRouter = ISwapRouter02(swapRouter_);
        address factory_ = ISwapRouter02(swapRouter_).factory();
        if (factory_ == address(0)) revert ZeroAddress();
        factory = IUniswapV3Factory(factory_);
        defaultDeadlineSeconds = DEFAULT_DEADLINE_SECONDS;
        authorizedCallers[msg.sender] = true;
        emit AuthorizedCallerUpdated(msg.sender, true);
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    /// @notice Order-independent key for a token pair.
    function pairKey(address tokenA, address tokenB) public pure returns (bytes32) {
        (address token0, address token1) = tokenA < tokenB ? (tokenA, tokenB) : (tokenB, tokenA);
        return keccak256(abi.encode(token0, token1));
    }

    function feeOf(address tokenIn, address tokenOut) public view returns (uint24 fee) {
        fee = feeTiers[pairKey(tokenIn, tokenOut)];
    }

    function setFeeTier(address tokenA, address tokenB, uint24 fee) external onlyOwner {
        if (tokenA == address(0) || tokenB == address(0) || tokenA == tokenB) revert InvalidTokens();
        if (fee == 0 || fee >= FEE_DENOMINATOR) revert InvalidFee();
        feeTiers[pairKey(tokenA, tokenB)] = fee;
        emit FeeTierUpdated(tokenA, tokenB, fee);
    }

    function setAuthorizedCaller(address caller, bool allowed) external onlyOwner {
        if (caller == address(0)) revert ZeroAddress();
        authorizedCallers[caller] = allowed;
        emit AuthorizedCallerUpdated(caller, allowed);
    }

    function setDefaultDeadlineSeconds(uint256 defaultDeadlineSeconds_) external onlyOwner {
        if (defaultDeadlineSeconds_ == 0) revert DeadlineExpired(0, block.timestamp);
        defaultDeadlineSeconds = defaultDeadlineSeconds_;
        emit DefaultDeadlineUpdated(defaultDeadlineSeconds_);
    }

    /// @inheritdoc ISwapAdapter
    /// @dev `data` may be empty (uses `defaultDeadlineSeconds`) or `abi.encode(uint256 deadline)`.
    function swap(address tokenIn, address tokenOut, uint256 amountIn, uint256 minAmountOut, bytes calldata data)
        external
        nonReentrant
        returns (uint256 amountOut)
    {
        if (!authorizedCallers[msg.sender]) revert Unauthorized();
        if (tokenIn == address(0) || tokenOut == address(0) || tokenIn == tokenOut) revert InvalidTokens();
        if (amountIn == 0) revert ZeroAmount();

        uint256 deadline = _deadlineFromData(data);
        if (block.timestamp > deadline) revert DeadlineExpired(deadline, block.timestamp);

        uint24 fee = feeTiers[pairKey(tokenIn, tokenOut)];
        if (fee == 0) revert FeeTierNotSet(tokenIn, tokenOut);

        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);
        IERC20(tokenIn).forceApprove(address(swapRouter), amountIn);

        amountOut = swapRouter.exactInputSingle(
            ISwapRouter02.ExactInputSingleParams({
                tokenIn: tokenIn,
                tokenOut: tokenOut,
                fee: fee,
                recipient: msg.sender,
                amountIn: amountIn,
                amountOutMinimum: minAmountOut,
                sqrtPriceLimitX96: 0
            })
        );

        IERC20(tokenIn).forceApprove(address(swapRouter), 0);

        uint256 leftover = IERC20(tokenIn).balanceOf(address(this));
        if (leftover > 0) IERC20(tokenIn).safeTransfer(msg.sender, leftover);

        if (amountOut < minAmountOut) revert InsufficientOutput(amountOut, minAmountOut);

        emit Swapped(msg.sender, tokenIn, tokenOut, amountIn, amountOut, fee);
    }

    /// @inheritdoc ISwapAdapter
    /// @dev Spot quote from the configured pool's `slot0` price, net of the pool fee.
    ///      This is a view approximation; keepers still enforce `minAmountOut` on swap.
    function quote(address tokenIn, address tokenOut, uint256 amountIn, bytes calldata)
        external
        view
        returns (uint256 amountOut)
    {
        if (amountIn == 0) return 0;
        if (tokenIn == address(0) || tokenOut == address(0) || tokenIn == tokenOut) revert InvalidTokens();

        uint24 fee = feeTiers[pairKey(tokenIn, tokenOut)];
        if (fee == 0) revert FeeTierNotSet(tokenIn, tokenOut);

        address pool = factory.getPool(tokenIn, tokenOut, fee);
        if (pool == address(0)) revert PoolNotFound(tokenIn, tokenOut, fee);

        (uint160 sqrtPriceX96,,,,,,) = IUniswapV3Pool(pool).slot0();
        if (sqrtPriceX96 == 0) revert InvalidQuote();

        uint256 amountInAfterFee = amountIn.mulDiv(FEE_DENOMINATOR - fee, FEE_DENOMINATOR);
        uint256 priceX96 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, Q96);
        if (priceX96 == 0) revert InvalidQuote();

        if (IUniswapV3Pool(pool).token0() == tokenIn) {
            amountOut = amountInAfterFee.mulDiv(priceX96, Q96);
        } else {
            amountOut = amountInAfterFee.mulDiv(Q96, priceX96);
        }
    }

    function _deadlineFromData(bytes calldata data) internal view returns (uint256 deadline) {
        if (data.length == 0) {
            return block.timestamp + defaultDeadlineSeconds;
        }
        if (data.length != 32) revert DeadlineExpired(0, block.timestamp);
        deadline = abi.decode(data, (uint256));
    }
}
