// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IPriceOracle} from "../interfaces/IPriceOracle.sol";

/// @notice Owner-updatable oracle for local tests and Anvil demos.
contract MockPriceOracle is IPriceOracle {
    struct PriceData {
        uint256 price;
        uint256 updatedAt;
    }

    address public immutable owner;
    uint8 public immutable priceDecimals;
    mapping(address token => PriceData) public prices;

    error Unauthorized();
    error InvalidPrice();

    event PriceUpdated(address indexed token, uint256 price, uint256 updatedAt);

    constructor(uint8 priceDecimals_) {
        owner = msg.sender;
        priceDecimals = priceDecimals_;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    function setPrice(address token, uint256 price) external onlyOwner {
        _setPrice(token, price, block.timestamp);
    }

    function setPriceAt(address token, uint256 price, uint256 updatedAt) external onlyOwner {
        _setPrice(token, price, updatedAt);
    }

    function getPrice(address token)
        external
        view
        returns (uint256 price, uint8 decimals_, uint256 updatedAt)
    {
        PriceData memory data = prices[token];
        if (data.price == 0) revert InvalidPrice();
        return (data.price, priceDecimals, data.updatedAt);
    }

    function _setPrice(address token, uint256 price, uint256 updatedAt) internal {
        if (price == 0) revert InvalidPrice();
        prices[token] = PriceData({price: price, updatedAt: updatedAt});
        emit PriceUpdated(token, price, updatedAt);
    }
}
