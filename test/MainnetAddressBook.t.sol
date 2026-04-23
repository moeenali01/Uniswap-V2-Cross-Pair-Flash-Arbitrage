// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {MainnetAddressBook} from "../src/constants/MainnetAddressBook.sol";

contract MainnetAddressBookTest is Test {
    MainnetAddressBook internal addressBook;

    function setUp() external {
        addressBook = new MainnetAddressBook();
    }

    function test_ConstantsAreCorrect() external view {
        assertEq(addressBook.WETH(), 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2);
        assertEq(addressBook.USDC(), 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48);
        assertEq(addressBook.USDT(), 0xdAC17F958D2ee523a2206206994597C13D831ec7);
        assertEq(addressBook.DAI(), 0x6B175474E89094C44Da98b954EedeAC495271d0F);
        assertEq(addressBook.UNISWAP_V2_FACTORY(), 0x5C69bEe701ef814a2B6a3EDD4B1652CB9cc5aA6f);
        assertEq(addressBook.UNISWAP_V2_ROUTER(), 0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D);
        assertEq(addressBook.SUSHISWAP_V2_FACTORY(), 0xC0AEe478e3658e2610c5F7A4A2E1777cE9e4f2Ac);
        assertEq(addressBook.SUSHISWAP_V2_ROUTER(), 0xd9e1cE17f2641f24aE83637ab66a2cca9C378B9F);
        assertEq(addressBook.V2_FEE_NUMERATOR(), 997);
        assertEq(addressBook.V2_FEE_DENOMINATOR(), 1000);
    }
}
