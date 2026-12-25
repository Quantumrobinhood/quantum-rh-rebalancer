// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ISwapAdapter} from "./interfaces/ISwapAdapter.sol";
import {IPriceOracle} from "./interfaces/IPriceOracle.sol";

/// @title QuantumRebalancerVault
/// @notice ERC-4626-style share vault that holds USDG plus a configurable basket of
///         Robinhood Chain Stock Tokens. Keepers submit target allocations produced by
///         an off-chain QUBO / QAOA optimizer; the vault enforces on-chain guardrails
///         and logs commitment hashes so each quantum run is auditable.
///
/// Accounting:
/// - Deposit / mint are denominated in the quote token (USDG).
/// - `totalAssets()` is the oracle NAV of idle USDG plus every basket holding.
/// - `withdraw` / `redeem` pay USDG when idle quote liquidity is sufficient.
/// - `redeemInKind` returns a pro-rata slice of every vault asset.
contract QuantumRebalancerVault is ERC20, ReentrancyGuard {
    using SafeERC20 for IERC20;
    using Math for uint256;

    uint16 public constant BPS_DENOMINATOR = 10_000;
    uint8 public constant MAX_BASKET_SIZE = 16;
    uint256 private constant VIRTUAL_ASSETS = 1;

    struct SwapOrder {
        address tokenIn;
        address tokenOut;
        uint256 amountIn;
        uint256 minAmountOut;
        bytes data;
    }

    struct Guardrails {
        uint16 maxWeightBps;
        uint8 maxCardinality;
        uint16 maxSlippageBps;
        uint16 rebalanceToleranceBps;
        uint64 maxPriceStaleness;
        uint64 minRebalanceInterval;
    }

    IERC20 public immutable quoteToken;
    uint8 public immutable quoteDecimals;

    address public owner;
    address public keeper;
    IPriceOracle public priceOracle;
    ISwapAdapter public swapAdapter;

    Guardrails public guardrails;

    address[] private _basket;
    mapping(address token => bool) public isBasketAsset;
    mapping(address token => uint8) public assetDecimals;

    uint16[] private _lastTargetWeightsBps;
    bytes32 public lastQuboHash;
    bytes32 public lastQaoaRunHash;
    uint256 public lastRebalanceAt;

    error Unauthorized();
    error UnauthorizedKeeper();
    error ZeroAddress();
    error ZeroAmount();
    error InvalidGuardrails();
    error BasketFull();
    error AssetAlreadyListed(address token);
    error AssetNotListed(address token);
    error AssetHasBalance(address token);
    error InvalidAsset(address token);
    error LengthMismatch();
    error MaxWeightExceeded(address token, uint16 weightBps);
    error MaxCardinalityExceeded(uint8 cardinality, uint8 maxCardinality);
    error WeightsSumExceeded(uint256 sumBps);
    error StaleDeadline(uint256 deadline, uint256 timestamp);
    error SlippageBoundExceeded(uint16 requested, uint16 maxAllowed);
    error StalePrice(address token);
    error InvalidPrice(address token);
    error RebalanceTooSoon(uint256 nextAllowedAt);
    error InsufficientQuoteLiquidity(uint256 requested, uint256 available);
    error NavSlippage(uint256 navBefore, uint256 navAfter, uint16 maxSlippageBps);
    error TargetWeightMiss(address token, uint16 targetBps, uint16 realizedBps);
    error SwapTokenNotAllowed(address token);
    error MinAmountOutNotMet();

    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event KeeperUpdated(address indexed previousKeeper, address indexed newKeeper);
    event OracleUpdated(address indexed oracle);
    event SwapAdapterUpdated(address indexed adapter);
    event GuardrailsUpdated(Guardrails guardrails);
    event AssetAdded(address indexed token, uint8 decimals);
    event AssetRemoved(address indexed token);
    event Deposit(address indexed caller, address indexed owner, uint256 assets, uint256 shares);
    event Withdraw(
        address indexed caller, address indexed receiver, address indexed owner, uint256 assets, uint256 shares
    );
    event RedeemInKind(address indexed caller, address indexed receiver, address indexed owner, uint256 shares);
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

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    modifier onlyKeeper() {
        if (msg.sender != keeper && msg.sender != owner) revert UnauthorizedKeeper();
        _;
    }

    constructor(
        address quoteToken_,
        address priceOracle_,
        address swapAdapter_,
        address keeper_,
        Guardrails memory guardrails_
    ) ERC20("Quantum Rebalancer Vault", "qRBL") {
        if (
            quoteToken_ == address(0) || priceOracle_ == address(0) || swapAdapter_ == address(0)
                || keeper_ == address(0)
        ) revert ZeroAddress();

        quoteToken = IERC20(quoteToken_);
        quoteDecimals = IERC20Metadata(quoteToken_).decimals();
        owner = msg.sender;
        keeper = keeper_;
        priceOracle = IPriceOracle(priceOracle_);
        swapAdapter = ISwapAdapter(swapAdapter_);
        _setGuardrails(guardrails_);

        emit OwnershipTransferred(address(0), msg.sender);
        emit KeeperUpdated(address(0), keeper_);
        emit OracleUpdated(priceOracle_);
        emit SwapAdapterUpdated(swapAdapter_);
    }

    // -------------------------------------------------------------------------
    // ERC-4626-style views
    // -------------------------------------------------------------------------

    function asset() external view returns (address) {
        return address(quoteToken);
    }

    function decimals() public pure override returns (uint8) {
        return 18;
    }

    function totalAssets() public view returns (uint256) {
        return _navQuote();
    }

    function basket() external view returns (address[] memory) {
        return _basket;
    }

    function basketLength() external view returns (uint256) {
        return _basket.length;
    }

    function lastTargetWeightsBps() external view returns (uint16[] memory) {
        return _lastTargetWeightsBps;
    }

    function convertToShares(uint256 assets) public view returns (uint256) {
        return _convertToShares(assets, Math.Rounding.Floor);
    }

    function convertToAssets(uint256 shares) public view returns (uint256) {
        return _convertToAssets(shares, Math.Rounding.Floor);
    }

    function previewDeposit(uint256 assets) public view returns (uint256) {
        return _convertToShares(assets, Math.Rounding.Floor);
    }

    function previewMint(uint256 shares) public view returns (uint256) {
        return _convertToAssets(shares, Math.Rounding.Ceil);
    }

    function previewWithdraw(uint256 assets) public view returns (uint256) {
        return _convertToShares(assets, Math.Rounding.Ceil);
    }

    function previewRedeem(uint256 shares) public view returns (uint256) {
        return _convertToAssets(shares, Math.Rounding.Floor);
    }

    function maxDeposit(address) external pure returns (uint256) {
        return type(uint256).max;
    }

    function maxMint(address) external pure returns (uint256) {
        return type(uint256).max;
    }

    function maxWithdraw(address owner_) external view returns (uint256) {
        uint256 assets = convertToAssets(balanceOf(owner_));
        uint256 idle = quoteToken.balanceOf(address(this));
        return assets < idle ? assets : idle;
    }

    function maxRedeem(address owner_) external view returns (uint256) {
        uint256 shares = balanceOf(owner_);
        uint256 assets = convertToAssets(shares);
        uint256 idle = quoteToken.balanceOf(address(this));
        if (assets <= idle) return shares;
        if (idle == 0) return 0;
        return previewWithdraw(idle);
    }

    /// @notice Quote-token value of `amount` units of `token` using the vault oracle.
    function quoteValue(address token, uint256 amount) public view returns (uint256) {
        return _quoteValue(token, amount, true);
    }

    // -------------------------------------------------------------------------
    // Deposit / withdraw
    // -------------------------------------------------------------------------

    function deposit(uint256 assets, address receiver) external nonReentrant returns (uint256 shares) {
        if (assets == 0) revert ZeroAmount();
        if (receiver == address(0)) revert ZeroAddress();
        shares = previewDeposit(assets);
        if (shares == 0) revert ZeroAmount();
        quoteToken.safeTransferFrom(msg.sender, address(this), assets);
        _mint(receiver, shares);
        emit Deposit(msg.sender, receiver, assets, shares);
    }

    function mint(uint256 shares, address receiver) external nonReentrant returns (uint256 assets) {
        if (shares == 0) revert ZeroAmount();
        if (receiver == address(0)) revert ZeroAddress();
        assets = previewMint(shares);
        quoteToken.safeTransferFrom(msg.sender, address(this), assets);
        _mint(receiver, shares);
        emit Deposit(msg.sender, receiver, assets, shares);
    }

    function withdraw(uint256 assets, address receiver, address owner_)
        external
        nonReentrant
        returns (uint256 shares)
    {
        if (assets == 0) revert ZeroAmount();
        if (receiver == address(0)) revert ZeroAddress();
        shares = previewWithdraw(assets);
        _spendAllowanceIfNeeded(owner_, shares);
        _burn(owner_, shares);
        _transferQuote(receiver, assets);
        emit Withdraw(msg.sender, receiver, owner_, assets, shares);
    }

    function redeem(uint256 shares, address receiver, address owner_)
        external
        nonReentrant
        returns (uint256 assets)
    {
        if (shares == 0) revert ZeroAmount();
        if (receiver == address(0)) revert ZeroAddress();
        assets = previewRedeem(shares);
        _spendAllowanceIfNeeded(owner_, shares);
        _burn(owner_, shares);
        _transferQuote(receiver, assets);
        emit Withdraw(msg.sender, receiver, owner_, assets, shares);
    }

    /// @notice Burn shares and return a pro-rata slice of USDG and every basket token.
    function redeemInKind(uint256 shares, address receiver, address owner_) external nonReentrant {
        if (shares == 0) revert ZeroAmount();
        if (receiver == address(0)) revert ZeroAddress();
        uint256 supply = totalSupply();
        _spendAllowanceIfNeeded(owner_, shares);
        _burn(owner_, shares);

        uint256 quoteBal = quoteToken.balanceOf(address(this));
        uint256 quoteOut = quoteBal.mulDiv(shares, supply);
        if (quoteOut > 0) quoteToken.safeTransfer(receiver, quoteOut);

        uint256 n = _basket.length;
        for (uint256 i; i < n; ++i) {
            IERC20 token = IERC20(_basket[i]);
            uint256 out = token.balanceOf(address(this)).mulDiv(shares, supply);
            if (out > 0) token.safeTransfer(receiver, out);
        }

        emit RedeemInKind(msg.sender, receiver, owner_, shares);
    }

    // -------------------------------------------------------------------------
    // Rebalance
    // -------------------------------------------------------------------------

    /// @notice Execute a keeper-submitted target allocation.
    /// @param tokens Basket tokens in vault order (`basket()`), used for event alignment.
    /// @param targetWeightsBps Target weights in basis points; unallocated bps remain in USDG.
    /// @param quboHash Commitment over the off-chain QUBO inputs.
    /// @param qaoaRunHash Commitment over the QAOA run output.
    /// @param deadline Unix timestamp after which the submission is stale.
    /// @param maxSlippageBps Caller slippage bound; must be <= the vault maximum.
    /// @param swaps Ordered adapter swaps that move the vault toward the target.
    function rebalance(
        address[] calldata tokens,
        uint16[] calldata targetWeightsBps,
        bytes32 quboHash,
        bytes32 qaoaRunHash,
        uint256 deadline,
        uint16 maxSlippageBps,
        SwapOrder[] calldata swaps
    ) external nonReentrant onlyKeeper {
        if (block.timestamp > deadline) revert StaleDeadline(deadline, block.timestamp);
        if (tokens.length != targetWeightsBps.length || tokens.length != _basket.length) {
            revert LengthMismatch();
        }
        if (maxSlippageBps > guardrails.maxSlippageBps) {
            revert SlippageBoundExceeded(maxSlippageBps, guardrails.maxSlippageBps);
        }
        if (
            lastRebalanceAt != 0 && block.timestamp < lastRebalanceAt + guardrails.minRebalanceInterval
        ) revert RebalanceTooSoon(lastRebalanceAt + guardrails.minRebalanceInterval);

        uint8 cardinality = 0;
        uint256 weightSum = 0;
        for (uint256 i; i < tokens.length; ++i) {
            if (tokens[i] != _basket[i]) revert InvalidAsset(tokens[i]);
            uint16 weight = targetWeightsBps[i];
            if (weight > guardrails.maxWeightBps) revert MaxWeightExceeded(tokens[i], weight);
            if (weight > 0) {
                unchecked {
                    ++cardinality;
                }
            }
            weightSum += weight;
        }
        if (cardinality > guardrails.maxCardinality) {
            revert MaxCardinalityExceeded(cardinality, guardrails.maxCardinality);
        }
        if (weightSum > BPS_DENOMINATOR) revert WeightsSumExceeded(weightSum);

        uint256 navBefore = _navQuote();

        for (uint256 i; i < swaps.length; ++i) {
            _executeSwap(swaps[i]);
        }

        uint256 navAfter = _navQuote();
        if (navBefore > 0) {
            uint256 minNav = navBefore.mulDiv(BPS_DENOMINATOR - maxSlippageBps, BPS_DENOMINATOR);
            if (navAfter < minNav) revert NavSlippage(navBefore, navAfter, maxSlippageBps);
            _enforceTargetWeights(targetWeightsBps, navAfter);
        }

        lastQuboHash = quboHash;
        lastQaoaRunHash = qaoaRunHash;
        lastRebalanceAt = block.timestamp;
        _lastTargetWeightsBps = targetWeightsBps;

        emit Rebalanced(
            msg.sender, quboHash, qaoaRunHash, tokens, targetWeightsBps, navBefore, navAfter, block.timestamp
        );
    }

    // -------------------------------------------------------------------------
    // Owner administration
    // -------------------------------------------------------------------------

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert ZeroAddress();
        emit OwnershipTransferred(owner, newOwner);
        owner = newOwner;
    }

    function setKeeper(address newKeeper) external onlyOwner {
        if (newKeeper == address(0)) revert ZeroAddress();
        emit KeeperUpdated(keeper, newKeeper);
        keeper = newKeeper;
    }

    function setPriceOracle(address newOracle) external onlyOwner {
        if (newOracle == address(0)) revert ZeroAddress();
        priceOracle = IPriceOracle(newOracle);
        emit OracleUpdated(newOracle);
    }

    function setSwapAdapter(address newAdapter) external onlyOwner {
        if (newAdapter == address(0)) revert ZeroAddress();
        swapAdapter = ISwapAdapter(newAdapter);
        emit SwapAdapterUpdated(newAdapter);
    }

    function setGuardrails(Guardrails calldata guardrails_) external onlyOwner {
        _setGuardrails(guardrails_);
    }

    function addAsset(address token) external onlyOwner {
        if (token == address(0) || token == address(quoteToken)) revert InvalidAsset(token);
        if (isBasketAsset[token]) revert AssetAlreadyListed(token);
        if (_basket.length >= MAX_BASKET_SIZE) revert BasketFull();

        uint8 decimals_ = IERC20Metadata(token).decimals();
        isBasketAsset[token] = true;
        assetDecimals[token] = decimals_;
        _basket.push(token);
        emit AssetAdded(token, decimals_);
    }

    function removeAsset(address token) external onlyOwner {
        if (!isBasketAsset[token]) revert AssetNotListed(token);
        if (IERC20(token).balanceOf(address(this)) != 0) revert AssetHasBalance(token);

        uint256 n = _basket.length;
        for (uint256 i; i < n; ++i) {
            if (_basket[i] == token) {
                _basket[i] = _basket[n - 1];
                _basket.pop();
                break;
            }
        }
        isBasketAsset[token] = false;
        assetDecimals[token] = 0;
        emit AssetRemoved(token);
    }

    // -------------------------------------------------------------------------
    // Internal accounting
    // -------------------------------------------------------------------------

    function _setGuardrails(Guardrails memory g) internal {
        if (
            g.maxWeightBps == 0 || g.maxWeightBps > BPS_DENOMINATOR || g.maxCardinality == 0
                || g.maxCardinality > MAX_BASKET_SIZE || g.maxSlippageBps > 2_000
                || g.rebalanceToleranceBps > 2_000 || g.maxPriceStaleness == 0
        ) revert InvalidGuardrails();
        guardrails = g;
        emit GuardrailsUpdated(g);
    }

    /// @dev Share token uses 18 decimals while USDG uses 6, so the virtual offset is 10^(18-quoteDecimals).
    function _virtualShares() internal view returns (uint256) {
        return 10 ** (uint256(decimals()) - uint256(quoteDecimals));
    }

    function _convertToShares(uint256 assets, Math.Rounding rounding) internal view returns (uint256) {
        return assets.mulDiv(totalSupply() + _virtualShares(), totalAssets() + VIRTUAL_ASSETS, rounding);
    }

    function _convertToAssets(uint256 shares, Math.Rounding rounding) internal view returns (uint256) {
        return shares.mulDiv(totalAssets() + VIRTUAL_ASSETS, totalSupply() + _virtualShares(), rounding);
    }

    function _navQuote() internal view returns (uint256 nav) {
        nav = quoteToken.balanceOf(address(this));
        // Always touch the quote feed so a stale USDG price cannot silently value the vault.
        _quoteValue(address(quoteToken), nav == 0 ? 1 : nav, true);
        uint256 n = _basket.length;
        for (uint256 i; i < n; ++i) {
            address token = _basket[i];
            uint256 bal = IERC20(token).balanceOf(address(this));
            if (bal == 0) continue;
            nav += _quoteValue(token, bal, true);
        }
    }

    function _quoteValue(address token, uint256 amount, bool checkStale) internal view returns (uint256) {
        if (amount == 0) return 0;

        uint8 tokenDecimals;
        if (token == address(quoteToken)) {
            tokenDecimals = quoteDecimals;
        } else {
            if (!isBasketAsset[token]) revert InvalidAsset(token);
            tokenDecimals = assetDecimals[token];
        }

        (uint256 price, uint8 priceDecimals, uint256 updatedAt) = priceOracle.getPrice(token);
        if (price == 0) revert InvalidPrice(token);
        if (checkStale && block.timestamp > updatedAt + guardrails.maxPriceStaleness) {
            revert StalePrice(token);
        }

        uint256 denomExp = uint256(tokenDecimals) + uint256(priceDecimals);
        uint256 quoteScale = 10 ** uint256(quoteDecimals);
        return amount.mulDiv(price * quoteScale, 10 ** denomExp);
    }

    function _executeSwap(SwapOrder calldata order) internal {
        if (order.amountIn == 0) revert ZeroAmount();
        if (!_isVaultToken(order.tokenIn) || !_isVaultToken(order.tokenOut)) {
            revert SwapTokenNotAllowed(order.tokenIn);
        }
        IERC20(order.tokenIn).forceApprove(address(swapAdapter), order.amountIn);
        uint256 amountOut = swapAdapter.swap(
            order.tokenIn, order.tokenOut, order.amountIn, order.minAmountOut, order.data
        );
        if (amountOut < order.minAmountOut) revert MinAmountOutNotMet();
        IERC20(order.tokenIn).forceApprove(address(swapAdapter), 0);
    }

    function _enforceTargetWeights(uint16[] calldata targetWeightsBps, uint256 navAfter) internal view {
        uint256 n = _basket.length;
        uint16 tolerance = guardrails.rebalanceToleranceBps;
        for (uint256 i; i < n; ++i) {
            address token = _basket[i];
            uint256 value = _quoteValue(token, IERC20(token).balanceOf(address(this)), true);
            uint16 realized = uint16(value.mulDiv(BPS_DENOMINATOR, navAfter));
            uint16 target = targetWeightsBps[i];
            uint16 delta = realized > target ? realized - target : target - realized;
            if (delta > tolerance) revert TargetWeightMiss(token, target, realized);
        }
    }

    function _isVaultToken(address token) internal view returns (bool) {
        return token == address(quoteToken) || isBasketAsset[token];
    }

    function _transferQuote(address receiver, uint256 assets) internal {
        uint256 idle = quoteToken.balanceOf(address(this));
        if (idle < assets) revert InsufficientQuoteLiquidity(assets, idle);
        quoteToken.safeTransfer(receiver, assets);
    }

    function _spendAllowanceIfNeeded(address owner_, uint256 shares) internal {
        if (msg.sender != owner_) {
            _spendAllowance(owner_, msg.sender, shares);
        }
    }
}
