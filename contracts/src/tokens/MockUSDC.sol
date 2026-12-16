// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: MockUSDC.sol
// So, a 6-decimal testnet dollar with a public faucet. The engine works with any
// 6-decimal stablecoin, including Circle's testnet USDC; this one keeps demos free.
// ==========================================================================

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

contract MockUSDC is ERC20 {
    uint256 public constant FAUCET_LIMIT = 1_000_000e6;

    constructor() ERC20("Plimsoll Test USD", "tUSDC") {}

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    /// @notice Free test dollars, up to 1,000,000 per call
    function faucet(address to, uint256 amount) external {
        require(amount <= FAUCET_LIMIT, "faucet limit");
        _mint(to, amount);
    }
}
