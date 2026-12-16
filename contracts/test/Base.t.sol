// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: Base.t.sol
// So, every test starts from the exact same deployment script I use on Sepolia
// ==========================================================================

import {Test} from "forge-std/Test.sol";
import {Deploy} from "../script/Deploy.s.sol";
import {PlimsollOracle} from "../src/PlimsollOracle.sol";
import {PlimsollMargin} from "../src/PlimsollMargin.sol";
import {PlimsollEngine} from "../src/PlimsollEngine.sol";
import {PlimsollLiquidator} from "../src/PlimsollLiquidator.sol";
import {NaiveVault} from "../src/NaiveVault.sol";
import {ThinPool} from "../src/ThinPool.sol";
import {MockUSDC} from "../src/tokens/MockUSDC.sol";
import {MockWETH} from "../src/tokens/MockWETH.sol";
import {KTNote} from "../src/tokens/KTNote.sol";
import {MockAggregator} from "../src/mocks/MockAggregator.sol";
import {RepoState} from "../src/interfaces/IPlimsoll.sol";

abstract contract PlimsollBase is Test {
    uint256 internal constant DEPLOYER_KEY = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;
    address internal deployerAddr;
    address internal borrowerAddr = makeAddr("borrower");
    address internal bidderAddr = makeAddr("bidder");
    address internal attackerAddr = makeAddr("attacker");

    MockUSDC internal usdc;
    MockWETH internal weth;
    KTNote internal ktnote;
    MockAggregator internal ethFeed;
    MockAggregator internal tnoteFeed;
    ThinPool internal ethPool;
    ThinPool internal tnotePool;
    PlimsollOracle internal oracle;
    PlimsollMargin internal margin;
    PlimsollEngine internal engine;
    PlimsollLiquidator internal liquidator;
    NaiveVault internal naive;

    function setUp() public virtual {
        // Let's start on a Wednesday at noon UTC, far from any weekend gap
        vm.warp(1_765_368_000); // Wednesday, December 10, 2025, 12:00 UTC
        deployerAddr = vm.addr(DEPLOYER_KEY);
        // So, Foundry auto-loads contracts/.env; I pin the local test key here so a real Sepolia key there never leaks into the tests
        vm.setEnv("PRIVATE_KEY", vm.toString(bytes32(DEPLOYER_KEY)));
        vm.setEnv("KEEPER_ADDRESS", vm.toString(deployerAddr));
        Deploy.Deployment memory d = new Deploy().run();
        usdc = d.usdc;
        weth = d.weth;
        ktnote = d.ktnote;
        ethFeed = MockAggregator(d.ethFeed);
        tnoteFeed = d.tnoteFeed;
        ethPool = d.ethPool;
        tnotePool = d.tnotePool;
        oracle = d.oracle;
        margin = d.margin;
        engine = d.engine;
        liquidator = d.liquidator;
        naive = d.naive;

        // So, the keeper (the deployer here) signs a fresh price so all 3 sources are live
        pushSigned(address(weth), 3_000e18);
        pushSigned(address(ktnote), 98.5e18);
        _fund(borrowerAddr);
        _fund(bidderAddr);
        _fund(attackerAddr);
    }

    // --------------------------------------------------------------------------
    // Helpers
    // --------------------------------------------------------------------------

    function pushSigned(address asset, uint256 priceWad) internal {
        uint256 ts = block.timestamp;
        (,uint64 lastTs) = oracle.signedPriceOf(asset);
        if (ts <= lastTs) ts = lastTs + 1;
        bytes32 digest = oracle.priceDigest(asset, priceWad, ts);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(DEPLOYER_KEY, digest);
        oracle.pushSignedPrice(asset, priceWad, ts, abi.encodePacked(r, s, v));
    }

    /// @notice Move all 3 honest sources to a new price (a real market move)
    function moveMarket(uint256 newPriceWad) internal {
        vm.prank(deployerAddr);
        ethFeed.updateAnswer(int256(newPriceWad / 1e10));
        pushSigned(address(weth), newPriceWad);
        _setPoolPrice(ethPool, newPriceWad);
    }

    /// @notice Push the thin pool's spot price to a target with one swap
    function _setPoolPrice(ThinPool pool, uint256 targetPriceWad) internal {
        uint256 spot = pool.spotPriceWad();
        uint256 reserveBase = pool.reserveBase();
        // x * y = k  =>  new base reserve = sqrt(k / targetPrice)
        uint256 k = reserveBase * pool.reserveQuote();
        uint256 newBase = _sqrt(k * 1e18 / (targetPriceWad / 1e12));
        vm.startPrank(attackerAddr);
        if (targetPriceWad < spot) {
            uint256 baseIn = newBase - reserveBase;
            MockWETH(address(pool.baseToken())).faucet(attackerAddr, baseIn > 1_000e18 ? 1_000e18 : baseIn);
            pool.baseToken().approve(address(pool), type(uint256).max);
            pool.swap(true, baseIn);
        } else if (targetPriceWad > spot) {
            uint256 newQuote = k / newBase;
            uint256 quoteIn = newQuote - pool.reserveQuote();
            pool.quoteToken().approve(address(pool), type(uint256).max);
            pool.swap(false, quoteIn);
        }
        vm.stopPrank();
    }

    function openEthRepo(uint256 collateralAmt, uint256 cashAmt) internal returns (uint256 repoId) {
        vm.startPrank(borrowerAddr);
        weth.approve(address(engine), type(uint256).max);
        repoId = engine.openRepo(address(weth), collateralAmt, cashAmt, block.timestamp + 7 days, deployerAddr);
        vm.stopPrank();
    }

    function openNaiveRepo(uint256 collateralAmt, uint256 cashAmt) internal returns (uint256 repoId) {
        vm.startPrank(borrowerAddr);
        weth.approve(address(naive), type(uint256).max);
        repoId = naive.openRepo(address(weth), collateralAmt, cashAmt, block.timestamp + 7 days, deployerAddr);
        vm.stopPrank();
    }

    function _fund(address who) internal {
        weth.faucet(who, 1_000e18);
        ktnote.faucet(who, 100_000e18);
        usdc.faucet(who, 1_000_000e6);
        vm.startPrank(who);
        usdc.approve(address(engine), type(uint256).max);
        usdc.approve(address(liquidator), type(uint256).max);
        usdc.approve(address(naive), type(uint256).max);
        vm.stopPrank();
    }

    function _sqrt(uint256 x) internal pure returns (uint256 y) {
        if (x == 0) return 0;
        y = x;
        uint256 z = (x + 1) / 2;
        while (z < y) {
            y = z;
            z = (x / z + z) / 2;
        }
    }
}
