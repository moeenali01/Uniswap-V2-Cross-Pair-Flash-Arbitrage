// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface ICallbackTarget {
    function uniswapV2Call(address sender, uint256 amount0Out, uint256 amount1Out, bytes calldata data) external;
}

contract MockIntruder {
    function trigger(address target, bytes calldata data) external {
        ICallbackTarget(target).uniswapV2Call(address(this), 0, 0, data);
    }
}
