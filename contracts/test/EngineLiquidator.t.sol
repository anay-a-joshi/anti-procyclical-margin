// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: EngineLiquidator.t.sol
// So, unit tests for every engine and liquidator function, including revert paths,
// plus the side-by-side oracle attack against the naive vault
// ==========================================================================

import {PlimsollBase} from "./Base.t.sol";
import {PlimsollEngine} from "../src/PlimsollEngine.sol";
import {PlimsollLiquidator} from "../src/PlimsollLiquidator.sol";
import {RepoState} from "../src/interfaces/IPlimsoll.sol";

contract EngineTest is PlimsollBase {
    function test_OpenRepoIsAtomicDvP() public {
        uint256 borrowerWethBefore = weth.balanceOf(borrowerAddr);
        uint256 borrowerCashBefore = usdc.balanceOf(borrowerAddr);
        uint256 lenderCashBefore = usdc.balanceOf(deployerAddr);
        uint256 repoId = openEthRepo(10e18, 25_000e6);
        // Both legs moved in the same transaction
        assertEq(weth.balanceOf(borrowerAddr), borrowerWethBefore - 10e18);
        assertEq(weth.balanceOf(address(engine)), 10e18);
        assertEq(usdc.balanceOf(borrowerAddr), borrowerCashBefore + 25_000e6);
        assertEq(usdc.balanceOf(deployerAddr), lenderCashBefore - 25_000e6);
        (,, uint256 healthWad, RepoState state, uint256 debtCash, bool priceOk) = engine.healthOf(repoId);
        assertEq(uint8(state), uint8(RepoState.Healthy));
        assertEq(debtCash, 25_000e6);
        assertTrue(priceOk);
        assertGt(healthWad, 1e18);
    }

    function test_RevertWhen_OpenRepoIsUnderMargined() public {
        // So, 10 ETH at $3,000 with a 5.16% haircut supports at most about $28,450
        vm.startPrank(borrowerAddr);
        weth.approve(address(engine), type(uint256).max);
        vm.expectRevert();
        engine.openRepo(address(weth), 10e18, 28_600e6, block.timestamp + 1 days, deployerAddr);
        engine.openRepo(address(weth), 10e18, 28_400e6, block.timestamp + 1 days, deployerAddr);
        vm.stopPrank();
    }

    function test_RevertWhen_MaturityOrCreditLineIsBad() public {
        vm.startPrank(borrowerAddr);
        weth.approve(address(engine), type(uint256).max);
        vm.expectRevert(PlimsollEngine.BadMaturity.selector);
        engine.openRepo(address(weth), 10e18, 1_000e6, block.timestamp + 31 days, deployerAddr);
        vm.expectRevert(PlimsollEngine.InsufficientCreditLine.selector);
        engine.openRepo(address(weth), 10e18, 1_000e6, block.timestamp + 1 days, bidderAddr);
        vm.stopPrank();
    }

    function test_CloseRepoRepaysPrincipalPlusInterest() public {
        uint256 repoId = openEthRepo(10e18, 20_000e6);
        vm.warp(block.timestamp + 365 days / 2);
        uint256 lenderBefore = usdc.balanceOf(deployerAddr);
        vm.prank(borrowerAddr);
        engine.closeRepo(repoId);
        // 5% a year for half a year on $20,000 = $500
        assertApproxEqAbs(usdc.balanceOf(deployerAddr) - lenderBefore, 20_500e6, 1e6);
        assertEq(weth.balanceOf(address(engine)), 0);
        (,,, RepoState state,,) = engine.healthOf(repoId);
        assertEq(uint8(state), uint8(RepoState.Closed));
    }

    function test_SubstituteCollateralToTokenizedTNote() public {
        uint256 repoId = openEthRepo(10e18, 20_000e6);
        vm.startPrank(borrowerAddr);
        ktnote.approve(address(engine), type(uint256).max);
        engine.substituteCollateral(repoId, address(ktnote), 250e18);
        vm.stopPrank();
        (,, address collateralAsset, uint256 collateralAmt) = engine.repoParties(repoId);
        assertEq(collateralAsset, address(ktnote));
        assertEq(collateralAmt, 250e18);
        assertEq(weth.balanceOf(address(engine)), 0);
        assertEq(engine.escrowedOf(address(ktnote)), 250e18);
    }

    function test_AddCollateralThenWithdrawExcess() public {
        uint256 repoId = openEthRepo(10e18, 20_000e6);
        vm.startPrank(borrowerAddr);
        engine.addCollateral(repoId, 5e18);
        engine.withdrawExcess(repoId, 4e18);
        vm.expectRevert();
        engine.withdrawExcess(repoId, 4e18); // would leave it under-margined
        vm.stopPrank();
        (,,, uint256 collateralAmt) = engine.repoParties(repoId);
        assertEq(collateralAmt, 11e18);
    }

    function test_PartialRepayReducesDebt() public {
        uint256 repoId = openEthRepo(10e18, 20_000e6);
        vm.prank(borrowerAddr);
        engine.repay(repoId, 5_000e6);
        assertEq(engine.debtOf(repoId), 15_000e6);
    }

    function test_BreakerBlocksNewReposButNeverRepaymentOrTopUps() public {
        uint256 repoId = openEthRepo(10e18, 20_000e6);
        // Let's trip the breaker: the 3 sources all disagree
        pushSigned(address(weth), 2_500e18);
        _setPoolPrice(ethPool, 1_950e18);
        vm.warp(block.timestamp + 301);
        ethPool.poke();
        vm.startPrank(borrowerAddr);
        vm.expectRevert();
        engine.openRepo(address(weth), 10e18, 1_000e6, block.timestamp + 1 days, deployerAddr);
        engine.addCollateral(repoId, 1e18);
        engine.repay(repoId, 1_000e6);
        engine.closeRepo(repoId);
        vm.stopPrank();
        (,,, RepoState state,,) = engine.healthOf(repoId);
        assertEq(uint8(state), uint8(RepoState.Closed));
    }
}

contract LiquidatorTest is PlimsollBase {
    uint256 internal repoId;

    function setUp() public override {
        super.setUp();
        repoId = openEthRepo(10e18, 28_000e6); // close to the maximum loan
    }

    function _refreshAfter(uint256 secondsLater, uint256 priceWad) internal {
        vm.warp(block.timestamp + secondsLater);
        moveMarket(priceWad);
        vm.warp(block.timestamp + 301);
        ethPool.poke();
        pushSigned(address(weth), priceWad);
    }

    function test_MarginCallStartsCureWindow() public {
        _refreshAfter(60, 2_900e18);
        liquidator.marginCall(repoId);
        (,,, RepoState state,,) = engine.healthOf(repoId);
        assertEq(uint8(state), uint8(RepoState.Called));
        vm.expectRevert();
        liquidator.liquidate(repoId); // the cure window is still open
    }

    function test_RevertWhen_MarginCallOnHealthyRepo() public {
        vm.expectRevert();
        liquidator.marginCall(repoId);
    }

    function test_CureAfterTopUp() public {
        _refreshAfter(60, 2_900e18);
        liquidator.marginCall(repoId);
        vm.prank(borrowerAddr);
        engine.addCollateral(repoId, 2e18);
        liquidator.cure(repoId);
        (,,, RepoState state,,) = engine.healthOf(repoId);
        assertEq(uint8(state), uint8(RepoState.Healthy));
    }

    function test_PartialDutchAuctionAfterCureWindow() public {
        _refreshAfter(60, 2_900e18);
        liquidator.marginCall(repoId);
        _refreshAfter(4 hours, 2_900e18);
        uint256 auctionId = liquidator.liquidate(repoId);
        (, uint96 unitsForSale,,, uint128 startPrice, uint128 reservePrice) = liquidator.auctions(auctionId);
        // So, only part of the collateral is for sale, not all 10 ETH
        assertGt(unitsForSale, 0);
        assertLt(unitsForSale, 10e18);
        assertGt(startPrice, reservePrice);
        uint256 debtBefore = engine.debtOf(repoId);
        vm.prank(bidderAddr);
        liquidator.bid(auctionId, unitsForSale);
        assertLt(engine.debtOf(repoId), debtBefore);
        (,, uint256 healthWad, RepoState state,,) = engine.healthOf(repoId);
        assertEq(uint8(state), uint8(RepoState.Healthy));
        assertGe(healthWad, 1e18);
        (,,, uint256 collateralLeft) = engine.repoParties(repoId);
        assertGt(collateralLeft, 0, "borrower keeps the rest");
    }

    function test_InsolvencyGuardStartsAuctionEarly() public {
        _refreshAfter(60, 2_700e18); // a fast 10% drop eats the cure window's slice of the haircut
        liquidator.marginCall(repoId);
        uint256 auctionId = liquidator.liquidate(repoId); // no 4-hour wait
        assertGt(auctionId, 0);
    }

    function testFuzz_AuctionNeverSellsBelowReserve(uint256 secondsIn) public {
        _refreshAfter(60, 2_700e18);
        liquidator.marginCall(repoId);
        uint256 auctionId = liquidator.liquidate(repoId);
        (,,,,, uint128 reservePrice) = liquidator.auctions(auctionId);
        secondsIn = bound(secondsIn, 0, 3 days);
        vm.warp(block.timestamp + secondsIn);
        assertGe(liquidator.currentPrice(auctionId), reservePrice);
    }

    function test_SettleUnsoldAuctionReturnsToCalled() public {
        _refreshAfter(60, 2_700e18);
        liquidator.marginCall(repoId);
        uint256 auctionId = liquidator.liquidate(repoId);
        vm.warp(block.timestamp + 1 hours + 1);
        vm.expectRevert(PlimsollLiquidator.AuctionNotActive.selector);
        vm.prank(bidderAddr);
        liquidator.bid(auctionId, 1e18);
        liquidator.settleAuction(auctionId);
        (,,, RepoState state,,) = engine.healthOf(repoId);
        assertEq(uint8(state), uint8(RepoState.Called));
    }

    function test_MarginCallPausedWhileBreakerTripped() public {
        _refreshAfter(60, 2_700e18);
        pushSigned(address(weth), 2_000e18);
        _setPoolPrice(ethPool, 3_500e18);
        vm.warp(block.timestamp + 301);
        ethPool.poke();
        vm.expectRevert(PlimsollLiquidator.OracleBreakerTripped.selector);
        liquidator.marginCall(repoId);
    }

    function test_ShortfallIsCoveredByReserveNotOtherUsers() public {
        _refreshAfter(60, 2_700e18);
        liquidator.marginCall(repoId);
        _refreshAfter(60, 1_500e18); // collateral now worth far less than the debt
        uint256 auctionId = liquidator.liquidate(repoId);
        (, uint96 unitsForSale,,,,) = liquidator.auctions(auctionId);
        assertEq(unitsForSale, 10e18, "everything is for sale");
        uint256 lenderBefore = usdc.balanceOf(deployerAddr);
        uint256 reserveBefore = liquidator.reserveCash();
        vm.prank(bidderAddr);
        liquidator.bid(auctionId, unitsForSale);
        (,,, RepoState state,,) = engine.healthOf(repoId);
        assertEq(uint8(state), uint8(RepoState.Closed));
        assertLt(liquidator.reserveCash(), reserveBefore + 1e12, "reserve paid out");
        assertGt(usdc.balanceOf(deployerAddr), lenderBefore);
    }
}

contract SideBySideTest is PlimsollBase {
    /// @notice The October 10 test: same borrowers, same attack, two rulebooks
    function test_OracleAttackLiquidatesNaiveVaultButNotPlimsoll() public {
        uint256[5] memory engineRepos;
        uint256[5] memory naiveRepos;
        for (uint256 i; i < 5; ++i) {
            engineRepos[i] = openEthRepo(10e18, 24_000e6 + i * 800e6);
            naiveRepos[i] = openNaiveRepo(10e18, 24_000e6 + i * 800e6);
        }
        // So, the attacker dumps ETH into the thin pool: its price prints 35% below the market
        _setPoolPrice(ethPool, 1_950e18);
        vm.warp(block.timestamp + 301);
        ethPool.poke();
        pushSigned(address(weth), 3_000e18); // honest feeds still say $3,000

        uint256 naiveLiquidated;
        uint256 plimsollCalled;
        for (uint256 i; i < 5; ++i) {
            (,, uint256 naiveHealth,,) = naive.healthOf(naiveRepos[i]);
            if (naiveHealth < 1e18) {
                vm.prank(bidderAddr);
                naive.liquidate(naiveRepos[i]);
                ++naiveLiquidated;
            }
            (,, uint256 engineHealth,,,) = engine.healthOf(engineRepos[i]);
            if (engineHealth < 1e18) ++plimsollCalled;
        }
        assertEq(naiveLiquidated, 5, "naive vault liquidated everyone");
        assertEq(plimsollCalled, 0, "PLIMSOLL ignored the bad print");
    }
}
