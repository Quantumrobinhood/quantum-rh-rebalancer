// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// @title IPriceOracle
/// @notice USD (or USDG-equivalent) price source for vault NAV and swap quotes.
/// @dev Stock Token Chainlink feeds on Robinhood Chain already include the ERC-8056
///      corporate-action multiplier, so consumers must not apply `uiMultiplier()` again.
interface IPriceOracle {
    /// @return price Token price in `priceDecimals` fixed-point USD.
    /// @return priceDecimals Decimal precision of `price` (Chainlink USD feeds use 8).
    /// @return updatedAt Unix timestamp of the last price update.
    function getPrice(address token)
        external
        view
        returns (uint256 price, uint8 priceDecimals, uint256 updatedAt);
}
