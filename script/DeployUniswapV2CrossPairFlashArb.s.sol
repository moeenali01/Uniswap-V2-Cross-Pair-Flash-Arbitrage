// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {UniswapV2CrossPairFlashArb} from "../src/UniswapV2CrossPairFlashArb.sol";

contract DeployUniswapV2CrossPairFlashArbScript is Script {
    function run() external returns (UniswapV2CrossPairFlashArb arb) {
        address admin = vm.envAddress("ARB_ADMIN");
        address operator = vm.envAddress("ARB_OPERATOR");

        vm.startBroadcast();
        arb = new UniswapV2CrossPairFlashArb(admin, operator);
        vm.stopBroadcast();
    }
}
