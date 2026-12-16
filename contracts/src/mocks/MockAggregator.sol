// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: MockAggregator.sol
// So, a Chainlink-style reference feed for local testing and for kTNOTE, which has
// no Chainlink feed. On testnet it is a trusted component, and I say so openly.
// ==========================================================================

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

contract MockAggregator is Ownable {
    uint8 public immutable decimals;
    int256 internal latestAnswer;
    uint256 internal latestUpdatedAt;
    uint80 internal latestRound;

    constructor(address initialOwner, uint8 feedDecimals, int256 initialAnswer) Ownable(initialOwner) {
        decimals = feedDecimals;
        _set(initialAnswer);
    }

    function updateAnswer(int256 newAnswer) external onlyOwner {
        _set(newAnswer);
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (latestRound, latestAnswer, latestUpdatedAt, latestUpdatedAt, latestRound);
    }

    function _set(int256 newAnswer) internal {
        latestAnswer = newAnswer;
        latestUpdatedAt = block.timestamp;
        ++latestRound;
    }
}
