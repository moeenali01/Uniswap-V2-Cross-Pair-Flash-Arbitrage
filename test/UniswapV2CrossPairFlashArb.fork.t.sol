// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";

import {
    UniswapV2CrossPairFlashArb,
    InvalidReserves,
    InsufficientProfit,
    PairNotAllowed,
    Expired
} from "../src/UniswapV2CrossPairFlashArb.sol";
import {MainnetAddressBook} from "../src/constants/MainnetAddressBook.sol";
import {IUniswapV2Pair} from "../src/interfaces/uniswap-v2/IUniswapV2Pair.sol";
import {IUniswapV2Factory} from "../src/interfaces/uniswap-v2/IUniswapV2Factory.sol";

contract UniswapV2CrossPairFlashArbForkTest is Test {
    MainnetAddressBook internal addressBook;
    UniswapV2CrossPairFlashArb internal arb;

    address internal uniWethUsdc;
    address internal sushiWethUsdc;

    bool internal forkAvailable;

    modifier onlyFork() {
        if (!forkAvailable) {
            return;
        }
        _;
    }

    function setUp() external {
        string memory rpc = vm.envOr("MAINNET_RPC_URL", string(""));
        if (bytes(rpc).length == 0) {
            forkAvailable = false;
            return;
        }

        vm.createSelectFork(rpc);
        forkAvailable = true;

        addressBook = new MainnetAddressBook();

        uniWethUsdc =
            IUniswapV2Factory(addressBook.UNISWAP_V2_FACTORY()).getPair(addressBook.WETH(), addressBook.USDC());
        sushiWethUsdc =
            IUniswapV2Factory(addressBook.SUSHISWAP_V2_FACTORY()).getPair(addressBook.WETH(), addressBook.USDC());

        arb = new UniswapV2CrossPairFlashArb(address(this), address(this));
        arb.setPairAllowed(uniWethUsdc, true);
        arb.setPairAllowed(sushiWethUsdc, true);
        arb.setTokenAllowed(addressBook.WETH(), true);
        arb.setTokenAllowed(addressBook.USDC(), true);
        arb.setPairFeeConfig(uniWethUsdc, addressBook.V2_FEE_NUMERATOR(), addressBook.V2_FEE_DENOMINATOR(), true);
        arb.setPairFeeConfig(sushiWethUsdc, addressBook.V2_FEE_NUMERATOR(), addressBook.V2_FEE_DENOMINATOR(), true);
    }

    function _params(uint256 minProfit) internal view returns (UniswapV2CrossPairFlashArb.ArbParams memory p) {
        p = UniswapV2CrossPairFlashArb.ArbParams({
            pair0: uniWethUsdc,
            pair1: sushiWethUsdc,
            isZeroForOne: true,
            amountIn: 1_000e6,
            minProfit: minProfit,
            deadline: block.timestamp + 1 hours,
            beneficiary: address(this)
        });
    }

    function testFork_PairsExistAndHaveCode() external view onlyFork {
        assertTrue(uniWethUsdc != address(0));
        assertTrue(sushiWethUsdc != address(0));
        assertGt(uniWethUsdc.code.length, 0);
        assertGt(sushiWethUsdc.code.length, 0);
    }

    function testFork_PreviewOpportunityReturnsNumbers() external view onlyFork {
        (uint112 u0, uint112 u1,) = IUniswapV2Pair(uniWethUsdc).getReserves();
        (uint112 s0, uint112 s1,) = IUniswapV2Pair(sushiWethUsdc).getReserves();
        assertGt(uint256(u0), 0);
        assertGt(uint256(u1), 0);
        assertGt(uint256(s0), 0);
        assertGt(uint256(s1), 0);

        (uint256 borrowAmount, uint256 amountReceivedFromPair1, uint256 profit) = arb.previewOpportunity(_params(0));
        assertGt(borrowAmount, 0);
        assertGt(amountReceivedFromPair1, 0);
        assertGe(profit, 0);
    }

    function testFork_ExecuteFlashSwapRevertsForHugeProfitRequirement() external onlyFork {
        UniswapV2CrossPairFlashArb.ArbParams memory p = _params(type(uint128).max);

        vm.expectRevert(InsufficientProfit.selector);
        arb.executeFlashSwap(p);
    }

    function testFork_PreviewRevertsOnExpiredAndDisallowedPair() external onlyFork {
        UniswapV2CrossPairFlashArb.ArbParams memory p = _params(0);

        p.deadline = block.timestamp - 1;
        vm.expectRevert(abi.encodeWithSelector(Expired.selector, p.deadline));
        arb.previewOpportunity(p);

        p = _params(0);
        arb.setPairAllowed(uniWethUsdc, false);
        vm.expectRevert(abi.encodeWithSelector(PairNotAllowed.selector, uniWethUsdc));
        arb.previewOpportunity(p);
    }

    function testFork_ExecuteFlashSwapRevertsIfPairReservesAreZero() external onlyFork {
        // Use a local mock pair address with zero code should fail before callback path.
        UniswapV2CrossPairFlashArb.ArbParams memory p = _params(0);
        p.pair0 = address(0x123456);
        p.pair1 = sushiWethUsdc;

        arb.setPairAllowed(address(0x123456), true);
        vm.expectRevert();
        arb.executeFlashSwap(p);

        // Sanity: real pair still has reserves and produces reserve-aware behavior.
        (uint112 r0, uint112 r1,) = IUniswapV2Pair(uniWethUsdc).getReserves();
        if (r0 == 0 || r1 == 0) {
            vm.expectRevert(abi.encodeWithSelector(InvalidReserves.selector, uniWethUsdc));
            arb.executeFlashSwap(_params(0));
        }
    }
}
