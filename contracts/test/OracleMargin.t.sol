// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: OracleMargin.t.sol
// So, unit and fuzz tests for the median oracle and the haircut formula
// ==========================================================================

import {PlimsollBase} from "./Base.t.sol";
import {PlimsollOracle} from "../src/PlimsollOracle.sol";
import {PlimsollMargin} from "../src/PlimsollMargin.sol";

contract OracleTest is PlimsollBase {
    function test_MedianOfThreeHonestSources() public view {
        (uint256[3] memory prices,, bool[3] memory accepted, uint256 medianPrice, bool tripped) = oracle.oracleStatus(address(weth));
        assertFalse(tripped);
        assertTrue(accepted[0] && accepted[1] && accepted[2]);
        assertApproxEqRel(medianPrice, 3_000e18, 0.001e18);
        assertApproxEqRel(prices[2], 3_000e18, 0.001e18);
    }

    function test_RejectsManipulatedThinPool() public {
        // Let's re-create October 10: one venue prints 35% below the market
        _setPoolPrice(ethPool, 1_950e18);
        vm.warp(block.timestamp + 301);
        ethPool.poke();
        (uint256[3] memory prices,, bool[3] memory accepted, uint256 medianPrice, bool tripped) = oracle.oracleStatus(address(weth));
        assertLt(prices[2], 2_000e18, "twap moved");
        assertFalse(accepted[2], "bad print rejected");
        assertFalse(tripped);
        assertApproxEqRel(medianPrice, 3_000e18, 0.001e18);
    }

    function test_BreakerTripsWhenSourcesDisagree() public {
        pushSigned(address(weth), 2_500e18);
        _setPoolPrice(ethPool, 1_950e18);
        vm.warp(block.timestamp + 301);
        ethPool.poke();
        (,,,, bool tripped) = oracle.oracleStatus(address(weth));
        assertTrue(tripped);
        vm.expectRevert(abi.encodeWithSelector(PlimsollOracle.OracleBreakerTripped.selector, address(weth)));
        oracle.getPrice(address(weth));
        (, bool priceOk) = oracle.tryGetPrice(address(weth));
        assertFalse(priceOk);
    }

    function test_StaleSignedPriceIsIgnored() public {
        vm.warp(block.timestamp + 2 hours);
        ethPool.poke();
        (, uint256[3] memory ages, bool[3] memory accepted, uint256 medianPrice, bool tripped) = oracle.oracleStatus(address(weth));
        assertGt(ages[1], 1 hours);
        assertFalse(accepted[1]);
        assertFalse(tripped, "two fresh sources still agree");
        assertApproxEqRel(medianPrice, 3_000e18, 0.001e18);
    }

    function test_RevertWhen_SignatureIsWrong() public {
        uint256 ts = block.timestamp + 1;
        bytes32 digest = oracle.priceDigest(address(weth), 1e18, ts);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(0xBEEF, digest);
        vm.expectRevert(PlimsollOracle.BadSignature.selector);
        oracle.pushSignedPrice(address(weth), 1e18, ts, abi.encodePacked(r, s, v));
    }

    function test_RevertWhen_SignedPriceIsReplayed() public {
        (, uint64 lastTs) = oracle.signedPriceOf(address(weth));
        bytes32 digest = oracle.priceDigest(address(weth), 3_000e18, lastTs);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(DEPLOYER_KEY, digest);
        vm.expectRevert(PlimsollOracle.StaleOrFuturePrice.selector);
        oracle.pushSignedPrice(address(weth), 3_000e18, lastTs, abi.encodePacked(r, s, v));
    }
}

contract MarginTest is PlimsollBase {
    function test_HaircutMatchesClosedForm() public view {
        // So, ETH in a calm market: sigma_eff = floor 86.14%, T = 5h, eps = 1% -> about 5.16%
        (uint256 haircutWad, uint256 logHaircutWad, uint256 sigmaEffWad, uint256 windowSecs,) =
            margin.requiredHaircut(address(weth), block.timestamp);
        assertEq(windowSecs, 5 hours);
        assertEq(sigmaEffWad, 0.8614e18);
        assertApproxEqAbs(logHaircutWad, 0.05301e18, 0.0001e18);
        assertApproxEqAbs(haircutWad, 0.05163e18, 0.0001e18);
        // And the naive rule: spot sigma 55%, 1h window -> about 1.50%
        assertApproxEqAbs(margin.naiveHaircut(address(weth)), 0.01502e18, 0.0001e18);
    }

    function testFuzz_HaircutGrowsWithVolatility(uint64 lowFloor, uint64 extraVol) public {
        lowFloor = uint64(bound(lowFloor, 0.05e18, 2e18));
        extraVol = uint64(bound(extraVol, 0.01e18, 2e18));
        PlimsollMargin.RiskParams memory params = _ethParams();
        params.sigmaFloorWad = lowFloor;
        vm.prank(deployerAddr);
        margin.setRiskParams(address(weth), params, 0);
        (uint256 lowHaircut,,,,) = margin.requiredHaircut(address(weth), block.timestamp);
        params.sigmaFloorWad = lowFloor + extraVol;
        vm.prank(deployerAddr);
        margin.setRiskParams(address(weth), params, 0);
        (uint256 highHaircut,,,,) = margin.requiredHaircut(address(weth), block.timestamp);
        assertGt(highHaircut, lowHaircut);
        assertLt(highHaircut, 1e18);
    }

    function test_SpeedLimitCapsDailyRise() public {
        uint256 effBefore = _sigmaEff();
        // Let's crash 30% and update the volatility one minute later
        vm.warp(block.timestamp + 60);
        moveMarket(2_100e18);
        vm.warp(block.timestamp + 301);
        ethPool.poke();
        pushSigned(address(weth), 2_100e18);
        margin.updateVol(address(weth));
        uint256 effAfter = _sigmaEff();
        (uint112 ewmaVar,,,) = margin.riskStateOf(address(weth));
        assertGt(uint256(ewmaVar), 1e18, "raw EWMA variance exploded");
        // So, sigma_eff may rise at most 1.25^(elapsed days); about 6 minutes passed
        assertLt(effAfter, effBefore * 1001 / 1000, "speed limit held");
    }

    function test_WeekendGapRaisesTNoteHaircut() public view {
        (uint256 weekdayHaircut,,,, uint256 weekdayGap) = margin.requiredHaircut(address(ktnote), block.timestamp);
        assertEq(weekdayGap, 0);
        uint256 saturdayNoon = block.timestamp + 3 days; // Wednesday -> Saturday
        assertTrue(margin.isWeekendClosed(saturdayNoon));
        (uint256 weekendHaircut,,,, uint256 weekendGap) = margin.requiredHaircut(address(ktnote), saturdayNoon);
        assertEq(weekendGap, 0.000225e18);
        assertGt(weekendHaircut, weekdayHaircut * 2);
    }

    function test_RevertWhen_UpdateVolTooSoon() public {
        vm.expectRevert(PlimsollMargin.UpdateTooSoon.selector);
        margin.updateVol(address(weth));
    }

    function test_AuctionCushionIsAboveOne() public view {
        uint256 cushion = margin.auctionCushionWad(address(weth));
        assertGt(cushion, 1e18);
        assertLt(cushion, 1.05e18);
    }

    function _sigmaEff() internal view returns (uint256) {
        (, uint96 sigmaEffWad,,) = margin.riskStateOf(address(weth));
        return sigmaEffWad;
    }

    function _ethParams() internal pure returns (PlimsollMargin.RiskParams memory) {
        return PlimsollMargin.RiskParams({
            zWad: 2_575_829_303_548_900_400, sigmaFloorWad: 0.8614e18, maxDailyRiseWad: 1.25e18, ewmaLambdaWad: 0.97e18,
            cureWindowSecs: 4 hours, auctionSecs: 1 hours, liquidityWaitSecs: 0, minUpdateIntervalSecs: 60,
            gapVarianceWad: 0, naiveWindowSecs: 1 hours, closedOnWeekends: false
        });
    }
}
