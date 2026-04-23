// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IUniswapV2Pair} from "../../src/interfaces/uniswap-v2/IUniswapV2Pair.sol";
import {MockIntruder} from "./MockIntruder.sol";

interface IUniswapV2Callee {
    function uniswapV2Call(address sender, uint256 amount0Out, uint256 amount1Out, bytes calldata data) external;
}

contract MockV2Pair is IUniswapV2Pair {
    enum CallbackMode {
        Normal,
        WrongSender,
        WrongAmounts,
        WrongData,
        TriggerIntruder,
        SkipCallback
    }

    address public immutable override token0;
    address public immutable override token1;

    uint112 private _reserve0;
    uint112 private _reserve1;
    uint32 private _lastTimestamp;

    CallbackMode public callbackMode = CallbackMode.Normal;
    MockIntruder public intruder;

    constructor(address _token0, address _token1) {
        token0 = _token0;
        token1 = _token1;
    }

    function setReserves(uint112 r0, uint112 r1) external {
        _reserve0 = r0;
        _reserve1 = r1;
        _lastTimestamp = uint32(block.timestamp);
    }

    function setCallbackMode(CallbackMode mode) external {
        callbackMode = mode;
    }

    function setIntruder(address who) external {
        intruder = MockIntruder(who);
    }

    function getReserves() external view returns (uint112 reserve0, uint112 reserve1, uint32 blockTimestampLast) {
        return (_reserve0, _reserve1, _lastTimestamp);
    }

    function syncReservesToBalances() external {
        _reserve0 = uint112(IERC20(token0).balanceOf(address(this)));
        _reserve1 = uint112(IERC20(token1).balanceOf(address(this)));
        _lastTimestamp = uint32(block.timestamp);
    }

    function swap(uint256 amount0Out, uint256 amount1Out, address to, bytes calldata data) external {
        if (amount0Out > 0) {
            IERC20(token0).transfer(to, amount0Out);
        }
        if (amount1Out > 0) {
            IERC20(token1).transfer(to, amount1Out);
        }

        if (data.length > 0) {
            if (callbackMode == CallbackMode.SkipCallback) {
                return;
            }

            if (callbackMode == CallbackMode.TriggerIntruder && address(intruder) != address(0)) {
                intruder.trigger(to, data);
            }

            address senderArg = callbackMode == CallbackMode.WrongSender ? address(0xBEEF) : msg.sender;
            bytes memory callbackData = callbackMode == CallbackMode.WrongData ? abi.encode(uint256(1337)) : data;

            uint256 cb0 = amount0Out;
            uint256 cb1 = amount1Out;

            if (callbackMode == CallbackMode.WrongAmounts) {
                if (cb0 > 0) {
                    cb0 += 1;
                } else {
                    cb1 += 1;
                }
            }

            IUniswapV2Callee(to).uniswapV2Call(senderArg, cb0, cb1, callbackData);
        }

        _reserve0 = uint112(IERC20(token0).balanceOf(address(this)));
        _reserve1 = uint112(IERC20(token1).balanceOf(address(this)));
        _lastTimestamp = uint32(block.timestamp);
    }
}
