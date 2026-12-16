// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: Invariant.t.sol
// So, Foundry throws random sequences of actions at the engine, and after every
// step these properties must still hold:
//   1. Escrow accounting: the engine's token balance equals its escrow ledger
//   2. The ledger equals the sum of collateral over open repos (ghost tracking)
//   3. Atomic DvP: no open repo ever has cash out without collateral in
//   4. Closed repos hold nothing
// ==========================================================================

import {Test} from "forge-std/Test.sol";
import {PlimsollBase} from "./Base.t.sol";
import {PlimsollEngine} from "../src/PlimsollEngine.sol";
import {MockWETH} from "../src/tokens/MockWETH.sol";
import {MockUSDC} from "../src/tokens/MockUSDC.sol";
import {RepoState} from "../src/interfaces/IPlimsoll.sol";

contract EngineHandler is Test {
    PlimsollEngine internal engine;
    MockWETH internal weth;
    MockUSDC internal usdc;
    address internal lender;
    address internal borrower = makeAddr("invariantBorrower");

    uint256[] public openRepoIds;
    uint256 public ghostCollateralSum;

    constructor(PlimsollEngine engineAddress, MockWETH wethAddress, MockUSDC usdcAddress, address lenderAddress) {
        engine = engineAddress;
        weth = wethAddress;
        usdc = usdcAddress;
        lender = lenderAddress;
        weth.faucet(borrower, 1_000e18);
        usdc.faucet(borrower, 1_000_000e6);
        vm.startPrank(borrower);
        weth.approve(address(engine), type(uint256).max);
        usdc.approve(address(engine), type(uint256).max);
        vm.stopPrank();
    }

    function openRepo(uint256 collateralSeed, uint256 loanSeed) external {
        uint256 collateralAmt = bound(collateralSeed, 0.1e18, 20e18);
        uint256 maxCash = collateralAmt * 2_800 / 1e12; // a bit under the haircut limit at $3,000
        uint256 cashAmt = bound(loanSeed, 1e6, maxCash);
        if (weth.balanceOf(borrower) < collateralAmt) return;
        vm.prank(borrower);
        try engine.openRepo(address(weth), collateralAmt, cashAmt, block.timestamp + 7 days, lender) returns (uint256 repoId) {
            openRepoIds.push(repoId);
            ghostCollateralSum += collateralAmt;
        } catch {}
    }

    function addCollateral(uint256 indexSeed, uint256 amountSeed) external {
        if (openRepoIds.length == 0) return;
        uint256 repoId = openRepoIds[indexSeed % openRepoIds.length];
        uint256 amount = bound(amountSeed, 1, 2e18);
        if (weth.balanceOf(borrower) < amount) return;
        vm.prank(borrower);
        engine.addCollateral(repoId, amount);
        ghostCollateralSum += amount;
    }

    function repayPart(uint256 indexSeed, uint256 amountSeed) external {
        if (openRepoIds.length == 0) return;
        uint256 repoId = openRepoIds[indexSeed % openRepoIds.length];
        uint256 debtCash = engine.debtOf(repoId);
        if (debtCash < 2) return;
        vm.prank(borrower);
        engine.repay(repoId, bound(amountSeed, 1, debtCash - 1));
    }

    function closeRepo(uint256 indexSeed) external {
        if (openRepoIds.length == 0) return;
        uint256 slot = indexSeed % openRepoIds.length;
        uint256 repoId = openRepoIds[slot];
        (,,, uint256 collateralAmt) = engine.repoParties(repoId);
        vm.prank(borrower);
        engine.closeRepo(repoId);
        ghostCollateralSum -= collateralAmt;
        openRepoIds[slot] = openRepoIds[openRepoIds.length - 1];
        openRepoIds.pop();
    }

    function passTime(uint256 secondsSeed) external {
        vm.warp(block.timestamp + bound(secondsSeed, 1, 1 hours));
    }

    function openCount() external view returns (uint256) {
        return openRepoIds.length;
    }
}

contract EngineInvariantTest is PlimsollBase {
    EngineHandler internal handler;

    function setUp() public override {
        super.setUp();
        handler = new EngineHandler(engine, weth, usdc, deployerAddr);
        targetContract(address(handler));
    }

    function invariant_EscrowMatchesTokenBalance() public view {
        assertEq(weth.balanceOf(address(engine)), engine.escrowedOf(address(weth)));
    }

    function invariant_EscrowMatchesOpenRepos() public view {
        assertEq(engine.escrowedOf(address(weth)), handler.ghostCollateralSum());
    }

    function invariant_OpenReposAlwaysHoldCollateralAndDebt() public view {
        uint256 count = handler.openCount();
        for (uint256 i; i < count; ++i) {
            uint256 repoId = handler.openRepoIds(i);
            (,,, uint256 collateralAmt) = engine.repoParties(repoId);
            assertGt(collateralAmt, 0, "cash out without collateral in");
            assertGt(engine.debtOf(repoId), 0);
        }
    }

    function invariant_ClosedReposHoldNothing() public view {
        uint256 lastId = engine.nextRepoId();
        for (uint256 repoId = 1; repoId < lastId; ++repoId) {
            (,,, RepoState state,,) = engine.healthOf(repoId);
            if (state == RepoState.Closed) {
                (,,, uint256 collateralAmt) = engine.repoParties(repoId);
                assertEq(collateralAmt, 0);
                assertEq(engine.debtOf(repoId), 0);
            }
        }
    }
}
