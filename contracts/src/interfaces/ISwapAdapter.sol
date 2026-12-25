// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// @title ISwapAdapter
/// @notice Minimal DEX / RFQ adapter used by QuantumRebalancerVault during rebalances.
/// @dev Production adapters can wrap Uniswap, an RFQ filler, or a propAMM. The vault
///      approves `tokenIn` and expects `tokenOut` to be transferred back to the vault.
interface ISwapAdapter {
    /// @notice Swap an exact amount of `tokenIn` for `tokenOut`.
    /// @param tokenIn Token sold by the vault.
    /// @param tokenOut Token bought by the vault.
    /// @param amountIn Exact amount of `tokenIn` pulled from `msg.sender`.
    /// @param minAmountOut Minimum acceptable `tokenOut` amount (slippage bound).
    /// @param data Adapter-specific routing payload (path, fee tier, RFQ quote, etc.).
    /// @return amountOut Amount of `tokenOut` delivered to `msg.sender`.
    function swap(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 minAmountOut,
        bytes calldata data
    ) external returns (uint256 amountOut);

    /// @notice View quote for the same trade the adapter would execute.
    function quote(address tokenIn, address tokenOut, uint256 amountIn, bytes calldata data)
        external
        view
        returns (uint256 amountOut);
}
