// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {IUniswapV2Pair} from "./interfaces/uniswap-v2/IUniswapV2Pair.sol";

error ZeroAddress();
error ZeroAmount();
error Expired(uint256 deadline);
error IdenticalPairs();
error PairNotAllowed(address pair);
error TokenNotAllowed(address token);
error PairFeeConfigMissing(address pair);
error InvalidPairFeeConfig(address pair, uint24 numerator, uint24 denominator);
error PairTokenMismatch(address pair0, address pair1);
error InvalidReserves(address pair);
error ExecutionInProgress();
error UnexpectedCallback();
error InvalidCallbackCaller(address caller);
error InvalidCallbackSender(address sender);
error InvalidBorrowedAmounts();
error InsufficientProfit(uint256 actual, uint256 required);

contract UniswapV2CrossPairFlashArb is AccessControl, Pausable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");

    struct PairFeeConfig {
        uint24 numerator; // e.g. 997
        uint24 denominator; // e.g. 1000
        bool enabled;
    }

    struct ArbParams {
        // Pair to flash swap from
        address pair0;
        // Pair to sell borrowed tokens into
        address pair1;
        // True means repay pair0 in token0 and borrow token1 from pair0
        // False means repay pair0 in token1 and borrow token0 from pair0
        bool isZeroForOne;
        // Amount repaid to pair0
        uint256 amountIn;
        // Minimum profit denominated in repayment token
        uint256 minProfit;
        // Transaction validity bound
        uint256 deadline;
        // Where profit should be sent
        address beneficiary;
    }

    struct CallbackData {
        ArbParams params;
        uint256 borrowAmount;
    }

    mapping(address => bool) public allowedPairs;
    mapping(address => bool) public allowedTokens;
    mapping(address => PairFeeConfig) public pairFeeConfig;

    bool private _executionActive;
    address private _expectedPair;
    bytes32 private _expectedCallbackHash;

    event PairAllowed(address indexed pair, bool allowed);
    event TokenAllowed(address indexed token, bool allowed);
    event PairFeeConfigured(address indexed pair, uint24 numerator, uint24 denominator, bool enabled);
    event FlashArbExecuted(
        address indexed pair0,
        address indexed pair1,
        address indexed beneficiary,
        address tokenIn,
        address tokenOut,
        uint256 amountRepaid,
        uint256 amountBorrowed,
        uint256 amountReceivedFromPair1,
        uint256 profit
    );
    event Swept(address indexed token, address indexed to, uint256 amount);

    constructor(address admin, address operator) {
        if (admin == address(0) || operator == address(0)) revert ZeroAddress();
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(OPERATOR_ROLE, operator);
    }

    function pause() external onlyRole(DEFAULT_ADMIN_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(DEFAULT_ADMIN_ROLE) {
        _unpause();
    }

    function setPairAllowed(address pair, bool allowed) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (pair == address(0)) revert ZeroAddress();
        allowedPairs[pair] = allowed;
        emit PairAllowed(pair, allowed);
    }

    function setTokenAllowed(address token, bool allowed) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (token == address(0)) revert ZeroAddress();
        allowedTokens[token] = allowed;
        emit TokenAllowed(token, allowed);
    }

    function setPairFeeConfig(address pair, uint24 numerator, uint24 denominator, bool enabled)
        external
        onlyRole(DEFAULT_ADMIN_ROLE)
    {
        if (pair == address(0)) revert ZeroAddress();
        if (denominator == 0 || numerator == 0 || numerator >= denominator) {
            revert InvalidPairFeeConfig(pair, numerator, denominator);
        }

        pairFeeConfig[pair] = PairFeeConfig({numerator: numerator, denominator: denominator, enabled: enabled});

        emit PairFeeConfigured(pair, numerator, denominator, enabled);
    }

    function sweep(address token, address to, uint256 amount) external onlyRole(DEFAULT_ADMIN_ROLE) whenPaused {
        if (token == address(0) || to == address(0)) revert ZeroAddress();
        IERC20(token).safeTransfer(to, amount);
        emit Swept(token, to, amount);
    }

    function previewOpportunity(ArbParams calldata p)
        external
        view
        returns (uint256 borrowAmount, uint256 amountReceivedFromPair1, uint256 profit)
    {
        _basicValidate(p);

        (address token0, address token1) = _validateMatchingPairs(p.pair0, p.pair1);
        PairFeeConfig memory fee0 = _getPairFeeConfig(p.pair0);
        PairFeeConfig memory fee1 = _getPairFeeConfig(p.pair1);

        (uint112 reserve00, uint112 reserve01,) = IUniswapV2Pair(p.pair0).getReserves();
        (uint112 reserve10, uint112 reserve11,) = IUniswapV2Pair(p.pair1).getReserves();

        if (reserve00 == 0 || reserve01 == 0) revert InvalidReserves(p.pair0);
        if (reserve10 == 0 || reserve11 == 0) revert InvalidReserves(p.pair1);

        borrowAmount = p.isZeroForOne
            ? _getAmountOut(p.amountIn, reserve00, reserve01, fee0.numerator, fee0.denominator)
            : _getAmountOut(p.amountIn, reserve01, reserve00, fee0.numerator, fee0.denominator);

        // pair1 token order must match pair0 token order due validation above
        // if isZeroForOne, we sell token1 into pair1 and receive token0
        // else we sell token0 into pair1 and receive token1
        amountReceivedFromPair1 = p.isZeroForOne
            ? _getAmountOut(borrowAmount, reserve11, reserve10, fee1.numerator, fee1.denominator)
            : _getAmountOut(borrowAmount, reserve10, reserve11, fee1.numerator, fee1.denominator);

        address tokenIn = p.isZeroForOne ? token0 : token1;
        tokenIn; // silence warnings in some toolchains

        if (amountReceivedFromPair1 > p.amountIn) {
            profit = amountReceivedFromPair1 - p.amountIn;
        }
    }

    /// @notice Execute cross-pair flash swap arbitrage.
    /// pair0: flash source
    /// pair1: where borrowed token is sold
    /// amountIn: exact repayment sent back to pair0
    function executeFlashSwap(ArbParams calldata p)
        external
        onlyRole(OPERATOR_ROLE)
        whenNotPaused
        nonReentrant
        returns (uint256 borrowAmount)
    {
        if (_executionActive) revert ExecutionInProgress();

        _basicValidate(p);
        _validateMatchingPairs(p.pair0, p.pair1);

        PairFeeConfig memory fee0 = _getPairFeeConfig(p.pair0);

        (uint112 reserve0, uint112 reserve1,) = IUniswapV2Pair(p.pair0).getReserves();
        if (reserve0 == 0 || reserve1 == 0) revert InvalidReserves(p.pair0);

        borrowAmount = p.isZeroForOne
            ? _getAmountOut(p.amountIn, reserve0, reserve1, fee0.numerator, fee0.denominator)
            : _getAmountOut(p.amountIn, reserve1, reserve0, fee0.numerator, fee0.denominator);

        bytes memory data = abi.encode(CallbackData({params: p, borrowAmount: borrowAmount}));

        _executionActive = true;
        _expectedPair = p.pair0;
        _expectedCallbackHash = keccak256(data);

        // pair0 token order is global sorted order for the two tokens
        // isZeroForOne = repay token0 / borrow token1
        IUniswapV2Pair(p.pair0)
            .swap(p.isZeroForOne ? 0 : borrowAmount, p.isZeroForOne ? borrowAmount : 0, address(this), data);

        // callback must have consumed and cleared these
        if (_expectedPair != address(0) || _expectedCallbackHash != bytes32(0)) {
            revert UnexpectedCallback();
        }

        _executionActive = false;
    }

    function uniswapV2Call(address sender, uint256 amount0Out, uint256 amount1Out, bytes calldata data) external {
        if (!_executionActive) revert UnexpectedCallback();
        if (msg.sender != _expectedPair) revert InvalidCallbackCaller(msg.sender);
        if (sender != address(this)) revert InvalidCallbackSender(sender);
        if (keccak256(data) != _expectedCallbackHash) revert UnexpectedCallback();

        _expectedPair = address(0);
        _expectedCallbackHash = bytes32(0);

        CallbackData memory c = abi.decode(data, (CallbackData));
        ArbParams memory p = c.params;

        (address token0, address token1) = _validateMatchingPairs(p.pair0, p.pair1);

        address tokenIn = p.isZeroForOne ? token0 : token1;
        address tokenOut = p.isZeroForOne ? token1 : token0;

        if (p.isZeroForOne) {
            // Expect token1 borrowed from pair0
            if (amount0Out != 0 || amount1Out != c.borrowAmount) {
                revert InvalidBorrowedAmounts();
            }
        } else {
            // Expect token0 borrowed from pair0
            if (amount0Out != c.borrowAmount || amount1Out != 0) {
                revert InvalidBorrowedAmounts();
            }
        }

        PairFeeConfig memory fee1 = _getPairFeeConfig(p.pair1);

        (uint112 reserve0, uint112 reserve1,) = IUniswapV2Pair(p.pair1).getReserves();
        if (reserve0 == 0 || reserve1 == 0) revert InvalidReserves(p.pair1);

        uint256 expectedTokenInOut = p.isZeroForOne
            ? _getAmountOut(c.borrowAmount, reserve1, reserve0, fee1.numerator, fee1.denominator)
            : _getAmountOut(c.borrowAmount, reserve0, reserve1, fee1.numerator, fee1.denominator);

        uint256 tokenInBalanceBefore = IERC20(tokenIn).balanceOf(address(this));

        // Send borrowed tokenOut into pair1
        IERC20(tokenOut).safeTransfer(p.pair1, c.borrowAmount);

        // Receive tokenIn from pair1
        IUniswapV2Pair(p.pair1)
            .swap(
                p.isZeroForOne ? expectedTokenInOut : 0,
                p.isZeroForOne ? 0 : expectedTokenInOut,
                address(this),
                new bytes(0)
            );

        uint256 amountReceivedFromPair1 = IERC20(tokenIn).balanceOf(address(this)) - tokenInBalanceBefore;
        _settleAndEmit(p, tokenIn, tokenOut, c.borrowAmount, amountReceivedFromPair1);
    }

    function _basicValidate(ArbParams calldata p) internal view {
        if (p.pair0 == address(0) || p.pair1 == address(0) || p.beneficiary == address(0)) {
            revert ZeroAddress();
        }
        if (p.pair0 == p.pair1) revert IdenticalPairs();
        if (p.amountIn == 0) revert ZeroAmount();
        if (block.timestamp > p.deadline) revert Expired(p.deadline);
        if (!allowedPairs[p.pair0]) revert PairNotAllowed(p.pair0);
        if (!allowedPairs[p.pair1]) revert PairNotAllowed(p.pair1);
    }

    function _validateMatchingPairs(address pair0, address pair1)
        internal
        view
        returns (address token0, address token1)
    {
        token0 = IUniswapV2Pair(pair0).token0();
        token1 = IUniswapV2Pair(pair0).token1();

        if (!allowedTokens[token0]) revert TokenNotAllowed(token0);
        if (!allowedTokens[token1]) revert TokenNotAllowed(token1);

        if (IUniswapV2Pair(pair1).token0() != token0 || IUniswapV2Pair(pair1).token1() != token1) {
            revert PairTokenMismatch(pair0, pair1);
        }
    }

    function _getPairFeeConfig(address pair) internal view returns (PairFeeConfig memory cfg) {
        cfg = pairFeeConfig[pair];
        if (!cfg.enabled) revert PairFeeConfigMissing(pair);
    }

    function _settleAndEmit(
        ArbParams memory p,
        address tokenIn,
        address tokenOut,
        uint256 borrowAmount,
        uint256 amountReceivedFromPair1
    ) internal {
        uint256 required = p.amountIn + p.minProfit;
        if (amountReceivedFromPair1 < required) {
            revert InsufficientProfit(amountReceivedFromPair1, required);
        }

        uint256 profit = amountReceivedFromPair1 - p.amountIn;

        // Repay pair0 with tokenIn
        IERC20(tokenIn).safeTransfer(p.pair0, p.amountIn);

        // Send profit to beneficiary
        IERC20(tokenIn).safeTransfer(p.beneficiary, profit);

        emit FlashArbExecuted(
            p.pair0,
            p.pair1,
            p.beneficiary,
            tokenIn,
            tokenOut,
            p.amountIn,
            borrowAmount,
            amountReceivedFromPair1,
            profit
        );
    }

    function _getAmountOut(
        uint256 amountIn,
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 feeNumerator,
        uint256 feeDenominator
    ) internal pure returns (uint256 amountOut) {
        uint256 amountInWithFee = amountIn * feeNumerator;
        uint256 numerator = amountInWithFee * reserveOut;
        uint256 denominator = reserveIn * feeDenominator + amountInWithFee;
        amountOut = numerator / denominator;
    }
}
