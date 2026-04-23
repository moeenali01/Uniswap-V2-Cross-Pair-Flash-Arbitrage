// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";

import {
    UniswapV2CrossPairFlashArb,
    ZeroAddress,
    ZeroAmount,
    Expired,
    IdenticalPairs,
    PairNotAllowed,
    TokenNotAllowed,
    PairFeeConfigMissing,
    InvalidPairFeeConfig,
    PairTokenMismatch,
    InvalidReserves,
    UnexpectedCallback,
    InvalidCallbackSender,
    InvalidBorrowedAmounts,
    InsufficientProfit
} from "../src/UniswapV2CrossPairFlashArb.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockV2Pair} from "./mocks/MockV2Pair.sol";
import {MockIntruder} from "./mocks/MockIntruder.sol";

contract UniswapV2CrossPairFlashArbUnitTest is Test {
    bytes32 internal constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");

    MockERC20 internal token0;
    MockERC20 internal token1;
    MockERC20 internal tokenX;
    MockV2Pair internal pair0;
    MockV2Pair internal pair1;
    MockV2Pair internal wrongPair;
    MockIntruder internal intruder;
    UniswapV2CrossPairFlashArb internal arb;

    address internal admin = address(this);
    address internal operator = address(this);
    address internal beneficiary = address(0xBEEF);

    function setUp() external {
        token0 = new MockERC20("Token0", "TK0");
        token1 = new MockERC20("Token1", "TK1");
        tokenX = new MockERC20("TokenX", "TKX");

        pair0 = new MockV2Pair(address(token0), address(token1));
        pair1 = new MockV2Pair(address(token0), address(token1));
        wrongPair = new MockV2Pair(address(token0), address(tokenX));
        intruder = new MockIntruder();

        arb = new UniswapV2CrossPairFlashArb(admin, operator);

        // Seed balances and initial reserves used by mocks.
        token0.mint(address(pair0), 1_000_000e6);
        token1.mint(address(pair0), 500 ether);

        token0.mint(address(pair1), 1_100_000e6);
        token1.mint(address(pair1), 450 ether);

        pair0.syncReservesToBalances();
        pair1.syncReservesToBalances();

        arb.setPairAllowed(address(pair0), true);
        arb.setPairAllowed(address(pair1), true);
        arb.setTokenAllowed(address(token0), true);
        arb.setTokenAllowed(address(token1), true);
        arb.setPairFeeConfig(address(pair0), 997, 1000, true);
        arb.setPairFeeConfig(address(pair1), 997, 1000, true);
    }

    function _params() internal view returns (UniswapV2CrossPairFlashArb.ArbParams memory p) {
        p = UniswapV2CrossPairFlashArb.ArbParams({
            pair0: address(pair0),
            pair1: address(pair1),
            isZeroForOne: true,
            amountIn: 1_000e6,
            minProfit: 0,
            deadline: block.timestamp + 1,
            beneficiary: beneficiary
        });
    }

    function test_ConstructorRevertsOnZeroAddresses() external {
        vm.expectRevert(ZeroAddress.selector);
        new UniswapV2CrossPairFlashArb(address(0), operator);

        vm.expectRevert(ZeroAddress.selector);
        new UniswapV2CrossPairFlashArb(admin, address(0));
    }

    function test_PauseUnpauseAndSweep() external {
        token0.mint(address(arb), 100e6);

        arb.pause();
        arb.sweep(address(token0), beneficiary, 100e6);
        assertEq(token0.balanceOf(beneficiary), 100e6);

        arb.unpause();
        vm.expectRevert();
        arb.sweep(address(token0), beneficiary, 1);
    }

    function test_SettersRevertOnZeroAddress() external {
        vm.expectRevert(ZeroAddress.selector);
        arb.setPairAllowed(address(0), true);

        vm.expectRevert(ZeroAddress.selector);
        arb.setTokenAllowed(address(0), true);

        vm.expectRevert(ZeroAddress.selector);
        arb.setPairFeeConfig(address(0), 997, 1000, true);
    }

    function test_SetPairFeeConfigRevertsOnInvalidConfig() external {
        vm.expectRevert(abi.encodeWithSelector(InvalidPairFeeConfig.selector, address(pair0), 0, 1000));
        arb.setPairFeeConfig(address(pair0), 0, 1000, true);

        vm.expectRevert(abi.encodeWithSelector(InvalidPairFeeConfig.selector, address(pair0), 997, 0));
        arb.setPairFeeConfig(address(pair0), 997, 0, true);

        vm.expectRevert(abi.encodeWithSelector(InvalidPairFeeConfig.selector, address(pair0), 1000, 1000));
        arb.setPairFeeConfig(address(pair0), 1000, 1000, true);
    }

    function test_PreviewRevertsOnBasicValidationErrors() external {
        UniswapV2CrossPairFlashArb.ArbParams memory p = _params();

        p.pair0 = address(0);
        vm.expectRevert(ZeroAddress.selector);
        arb.previewOpportunity(p);

        p = _params();
        p.pair1 = p.pair0;
        vm.expectRevert(IdenticalPairs.selector);
        arb.previewOpportunity(p);

        p = _params();
        p.amountIn = 0;
        vm.expectRevert(ZeroAmount.selector);
        arb.previewOpportunity(p);

        p = _params();
        p.deadline = block.timestamp - 1;
        vm.expectRevert(abi.encodeWithSelector(Expired.selector, p.deadline));
        arb.previewOpportunity(p);

        p = _params();
        arb.setPairAllowed(address(pair0), false);
        vm.expectRevert(abi.encodeWithSelector(PairNotAllowed.selector, address(pair0)));
        arb.previewOpportunity(p);
    }

    function test_PreviewRevertsOnTokenPairFeeReserveChecks() external {
        UniswapV2CrossPairFlashArb.ArbParams memory p = _params();

        arb.setTokenAllowed(address(token0), false);
        vm.expectRevert(abi.encodeWithSelector(TokenNotAllowed.selector, address(token0)));
        arb.previewOpportunity(p);

        arb.setTokenAllowed(address(token0), true);

        p.pair1 = address(wrongPair);
        arb.setPairAllowed(address(wrongPair), true);
        arb.setPairFeeConfig(address(wrongPair), 997, 1000, true);
        vm.expectRevert(abi.encodeWithSelector(PairTokenMismatch.selector, address(pair0), address(wrongPair)));
        arb.previewOpportunity(p);

        p = _params();
        arb.setPairFeeConfig(address(pair1), 997, 1000, false);
        vm.expectRevert(abi.encodeWithSelector(PairFeeConfigMissing.selector, address(pair1)));
        arb.previewOpportunity(p);

        arb.setPairFeeConfig(address(pair1), 997, 1000, true);
        pair0.setReserves(0, 1000);
        vm.expectRevert(abi.encodeWithSelector(InvalidReserves.selector, address(pair0)));
        arb.previewOpportunity(p);

        pair0.syncReservesToBalances();
        pair1.setReserves(1000, 0);
        vm.expectRevert(abi.encodeWithSelector(InvalidReserves.selector, address(pair1)));
        arb.previewOpportunity(p);
    }

    function test_PreviewOpportunitySuccessBothDirections() external view {
        UniswapV2CrossPairFlashArb.ArbParams memory p = _params();
        (uint256 borrowAmount, uint256 received, uint256 profit) = arb.previewOpportunity(p);

        assertGt(borrowAmount, 0);
        assertGt(received, 0);
        assertGe(profit, 0);

        p.isZeroForOne = false;
        (borrowAmount, received, profit) = arb.previewOpportunity(p);
        assertGt(borrowAmount, 0);
        assertGt(received, 0);
        assertGe(profit, 0);
    }

    function test_ExecuteFlashSwapSuccessTransfersProfit() external {
        UniswapV2CrossPairFlashArb.ArbParams memory p = _params();

        uint256 balanceBefore = token0.balanceOf(beneficiary);
        uint256 borrow = arb.executeFlashSwap(p);

        assertGt(borrow, 0);
        assertGt(token0.balanceOf(beneficiary), balanceBefore);
    }

    function test_ExecuteRevertsWhenPaused() external {
        arb.pause();

        vm.expectRevert();
        arb.executeFlashSwap(_params());
    }

    function test_ExecuteRevertsForNonOperator() external {
        vm.prank(address(0xABCD));
        vm.expectRevert();
        arb.executeFlashSwap(_params());
    }

    function test_ExecuteRevertsOnInsufficientProfit() external {
        UniswapV2CrossPairFlashArb.ArbParams memory p = _params();
        p.minProfit = type(uint128).max;

        (, uint256 amountReceivedFromPair1,) = arb.previewOpportunity(p);
        uint256 required = p.amountIn + p.minProfit;
        vm.expectRevert(abi.encodeWithSelector(InsufficientProfit.selector, amountReceivedFromPair1, required));
        arb.executeFlashSwap(p);
    }

    function test_ExecuteRevertsOnUnexpectedCallbackBySkippingIt() external {
        pair0.setCallbackMode(MockV2Pair.CallbackMode.SkipCallback);

        vm.expectRevert(UnexpectedCallback.selector);
        arb.executeFlashSwap(_params());
    }

    function test_CallbackDirectCallRevertsWhenNoExecutionActive() external {
        vm.expectRevert(UnexpectedCallback.selector);
        arb.uniswapV2Call(address(this), 0, 0, hex"");
    }

    function test_ExecuteRevertsOnInvalidCallbackSender() external {
        pair0.setCallbackMode(MockV2Pair.CallbackMode.WrongSender);

        vm.expectRevert(abi.encodeWithSelector(InvalidCallbackSender.selector, address(0xBEEF)));
        arb.executeFlashSwap(_params());
    }

    function test_ExecuteRevertsOnInvalidBorrowedAmounts() external {
        pair0.setCallbackMode(MockV2Pair.CallbackMode.WrongAmounts);

        vm.expectRevert(InvalidBorrowedAmounts.selector);
        arb.executeFlashSwap(_params());
    }

    function test_ExecuteRevertsOnUnexpectedCallbackHashMismatch() external {
        pair0.setCallbackMode(MockV2Pair.CallbackMode.WrongData);

        vm.expectRevert(UnexpectedCallback.selector);
        arb.executeFlashSwap(_params());
    }

    function test_ExecuteRevertsWhenIntruderCallsDuringActiveExecution() external {
        pair0.setIntruder(address(intruder));
        pair0.setCallbackMode(MockV2Pair.CallbackMode.TriggerIntruder);

        vm.expectRevert();
        arb.executeFlashSwap(_params());
    }

    function test_ExecuteRevertsWhenPair1ReservesInvalidDuringCallback() external {
        pair1.setReserves(0, 0);

        vm.expectRevert(abi.encodeWithSelector(InvalidReserves.selector, address(pair1)));
        arb.executeFlashSwap(_params());
    }

    function test_RoleAssignmentsOnDeploy() external view {
        assertTrue(arb.hasRole(arb.DEFAULT_ADMIN_ROLE(), admin));
        assertTrue(arb.hasRole(OPERATOR_ROLE, operator));
    }
}
