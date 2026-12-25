// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IPriceOracle} from "../interfaces/IPriceOracle.sol";
import {AggregatorV3Interface} from "../interfaces/AggregatorV3Interface.sol";

/// @title ChainlinkPriceOracle
/// @notice Maps Stock Tokens (and USDG) to Chainlink AggregatorV3 feeds on Robinhood Chain.
/// @dev USDG is treated as a $1.00 quote asset and does not need a feed. Stock Token
///      feeds already include the ERC-8056 multiplier; do not apply `uiMultiplier()`.
contract ChainlinkPriceOracle is IPriceOracle {
    address public immutable owner;
    address public immutable quoteToken;
    uint8 public constant QUOTE_PRICE_DECIMALS = 8;
    uint256 public constant QUOTE_PRICE = 1e8;

    mapping(address token => address feed) public feeds;

    error Unauthorized();
    error FeedNotSet(address token);
    error InvalidPrice(address token);

    event FeedUpdated(address indexed token, address indexed feed);

    constructor(address quoteToken_) {
        owner = msg.sender;
        quoteToken = quoteToken_;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    function setFeed(address token, address feed) external onlyOwner {
        feeds[token] = feed;
        emit FeedUpdated(token, feed);
    }

    function getPrice(address token)
        external
        view
        returns (uint256 price, uint8 priceDecimals, uint256 updatedAt)
    {
        if (token == quoteToken) {
            return (QUOTE_PRICE, QUOTE_PRICE_DECIMALS, block.timestamp);
        }

        address feed = feeds[token];
        if (feed == address(0)) revert FeedNotSet(token);

        AggregatorV3Interface aggregator = AggregatorV3Interface(feed);
        (, int256 answer,, uint256 updatedAt_,) = aggregator.latestRoundData();
        if (answer <= 0 || updatedAt_ == 0) revert InvalidPrice(token);

        return (uint256(answer), aggregator.decimals(), updatedAt_);
    }
}
