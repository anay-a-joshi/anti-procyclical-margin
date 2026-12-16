// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: KTNote.sol
// So, kTNOTE is a mock tokenized Treasury note: 1 token = $100 face value, with a
// fixed coupon and a stored modified duration (price vol = duration x yield vol).
// ==========================================================================

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

contract KTNote is ERC20 {
    uint256 public constant FAUCET_LIMIT = 100_000e18;
    uint256 public immutable couponRateBps; // e.g. 425 = 4.25% a year
    uint256 public immutable modifiedDurationWad; // e.g. 7e18 = 7 years
    uint256 public immutable maturityTimestamp;
    uint256 public immutable issueTimestamp;

    constructor(uint256 couponBps, uint256 durationWad, uint256 maturityTs) ERC20("Plimsoll Tokenized T-Note", "kTNOTE") {
        couponRateBps = couponBps;
        modifiedDurationWad = durationWad;
        maturityTimestamp = maturityTs;
        issueTimestamp = block.timestamp;
    }

    /// @notice Coupon accrued per token since issue, in dollars (WAD), on $100 face
    function accruedCouponPerTokenWad() external view returns (uint256) {
        uint256 accrualEnd = block.timestamp < maturityTimestamp ? block.timestamp : maturityTimestamp;
        return 100e18 * couponRateBps * (accrualEnd - issueTimestamp) / (10_000 * 365 days);
    }

    /// @notice Free test notes, up to 100,000 per call
    function faucet(address to, uint256 amount) external {
        require(amount <= FAUCET_LIMIT, "faucet limit");
        _mint(to, amount);
    }
}
