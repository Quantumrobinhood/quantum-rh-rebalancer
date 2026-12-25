// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ISwapAdapter} from "../interfaces/ISwapAdapter.sol";
import {IPriceOracle} from "../interfaces/IPriceOracle.sol";

/// @notice Inventory-based swap adapter that prices trades from IPriceOracle.
/// @dev Used for Foundry tests and local demos. Not suitable for production liquidity.
contract MockSwapAdapter is ISwapAdapter {
    using SafeERC20 for IERC20;
    using Math for uint256;

    address public immutable owner;
    IPriceOracle public immutable oracle;
    uint16 public feeBps;

    error Unauthorized();
    error InvalidFee();
    error InsufficientOutput();
    error InsufficientInventory();
    error InvalidPrice();

    event FeeUpdated(uint16 feeBps);
    event Swapped(
        address indexed caller,
        address indexed tokenIn,
        address indexed tokenOut,
        uint256 amountIn,
        uint256 amountOut
    );

    constructor(address oracle_, uint16 feeBps_) {
        if (feeBps_ > 1_000) revert InvalidFee();
        owner = msg.sender;
        oracle = IPriceOracle(oracle_);
        feeBps = feeBps_;
    }

    function setFeeBps(uint16 feeBps_) external {
        if (msg.sender != owner) revert Unauthorized();
        if (feeBps_ > 1_000) revert InvalidFee();
        feeBps = feeBps_;
        emit FeeUpdated(feeBps_);
    }

    function quote(address tokenIn, address tokenOut, uint256 amountIn, bytes calldata)
        public
        view
        returns (uint256 amountOut)
    {
        if (amountIn == 0) return 0;
        uint256 valueIn = _usdValue(tokenIn, amountIn);
        uint256 valueAfterFee = valueIn.mulDiv(10_000 - feeBps, 10_000);
        amountOut = _tokenAmount(tokenOut, valueAfterFee);
    }

    function swap(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 minAmountOut,
        bytes calldata data
    ) external returns (uint256 amountOut) {
        amountOut = quote(tokenIn, tokenOut, amountIn, data);
        if (amountOut < minAmountOut) revert InsufficientOutput();
        if (IERC20(tokenOut).balanceOf(address(this)) < amountOut) revert InsufficientInventory();

        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);
        IERC20(tokenOut).safeTransfer(msg.sender, amountOut);

        emit Swapped(msg.sender, tokenIn, tokenOut, amountIn, amountOut);
    }

    /// @dev USD value scaled to 18 decimals.
    function _usdValue(address token, uint256 amount) internal view returns (uint256) {
        (uint256 price, uint8 priceDecimals,) = oracle.getPrice(token);
        if (price == 0) revert InvalidPrice();
        uint8 tokenDecimals = IERC20Metadata(token).decimals();
        return amount.mulDiv(price * 1e18, 10 ** (uint256(tokenDecimals) + uint256(priceDecimals)));
    }

    function _tokenAmount(address token, uint256 usdValue18) internal view returns (uint256) {
        (uint256 price, uint8 priceDecimals,) = oracle.getPrice(token);
        if (price == 0) revert InvalidPrice();
        uint8 tokenDecimals = IERC20Metadata(token).decimals();
        return usdValue18.mulDiv(10 ** (uint256(tokenDecimals) + uint256(priceDecimals)), price * 1e18);
    }
}
