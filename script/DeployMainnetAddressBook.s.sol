// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {MainnetAddressBook} from "../src/constants/MainnetAddressBook.sol";

contract DeployMainnetAddressBookScript is Script {
    function run() external returns (MainnetAddressBook addressBook) {
        vm.startBroadcast();
        addressBook = new MainnetAddressBook();
        vm.stopBroadcast();
    }
}
