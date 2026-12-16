// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: Deploy.s.sol
// So, one command deploys and wires the whole system, locally (Anvil) or on Sepolia:
//   forge script script/Deploy.s.sol --rpc-url sepolia --broadcast --verify
// Environment variables (all optional except the key on Sepolia):
//   PRIVATE_KEY        deployer key (dedicated testnet wallet only)
//   KEEPER_ADDRESS     address whose signatures the oracle accepts (default: deployer)
//   CHAINLINK_ETH_USD  Chainlink ETH/USD feed (default on Sepolia: 0x694A...5306; on Anvil a mock)
// ==========================================================================

import {Script, console2} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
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
import {IAggregatorV3, IPlimsollOracle, IPlimsollMargin, IPlimsollEngine} from "../src/interfaces/IPlimsoll.sol";

contract Deploy is Script {
    address internal constant SEPOLIA_CHAINLINK_ETH_USD = 0x694AA1769357215DE4FAC081bf1f309aDC325306;
    uint64 internal constant Z_EPS_1PCT = 2_575_829_303_548_900_400; // Phi^-1(0.995)

    struct Deployment {
        MockUSDC usdc;
        MockWETH weth;
        KTNote ktnote;
        address ethFeed;
        MockAggregator tnoteFeed;
        ThinPool ethPool;
        ThinPool tnotePool;
        PlimsollOracle oracle;
        PlimsollMargin margin;
        PlimsollEngine engine;
        PlimsollLiquidator liquidator;
        NaiveVault naive;
    }

    function run() external returns (Deployment memory d) {
        uint256 deployerKey = vm.envOr("PRIVATE_KEY", uint256(0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80));
        address deployer = vm.addr(deployerKey);
        address keeper = vm.envOr("KEEPER_ADDRESS", deployer);
        vm.startBroadcast(deployerKey);
        d = deployAll(deployer, keeper);
        vm.stopBroadcast();
        _writeAddresses(d, deployer, keeper);
    }

    /// @notice Let's deploy and wire everything; also used by the tests
    function deployAll(address deployer, address keeper) public returns (Deployment memory d) {
        // So, tokens first: a testnet dollar, crypto collateral and a tokenized T-note
        d.usdc = new MockUSDC();
        d.weth = new MockWETH();
        d.ktnote = new KTNote(425, 7e18, block.timestamp + 7 * 365 days);

        // Source 1, the reference feeds: real Chainlink ETH/USD on Sepolia, mocks locally and for kTNOTE
        if (block.chainid == 11155111) d.ethFeed = vm.envOr("CHAINLINK_ETH_USD", SEPOLIA_CHAINLINK_ETH_USD);
        else d.ethFeed = address(new MockAggregator(deployer, 8, 3_000e8));
        d.tnoteFeed = new MockAggregator(deployer, 8, 98.5e8);
        (, int256 ethAnswer,,,) = IAggregatorV3(d.ethFeed).latestRoundData();
        uint256 ethPriceUsd6 = uint256(ethAnswer) / 100; // 8 decimals -> 6 decimals

        // Source 3, the thin pools (the attack surface), seeded at the reference price
        d.ethPool = new ThinPool(IERC20(address(d.weth)), IERC20(address(d.usdc)));
        d.tnotePool = new ThinPool(IERC20(address(d.ktnote)), IERC20(address(d.usdc)));
        d.weth.faucet(deployer, 1_000e18);
        d.ktnote.faucet(deployer, 100_000e18);
        for (uint256 i; i < 20; ++i) d.usdc.faucet(deployer, 1_000_000e6);
        d.weth.approve(address(d.ethPool), type(uint256).max);
        d.ktnote.approve(address(d.tnotePool), type(uint256).max);
        d.usdc.approve(address(d.ethPool), type(uint256).max);
        d.usdc.approve(address(d.tnotePool), type(uint256).max);
        d.ethPool.addLiquidity(10e18, 10 * ethPriceUsd6);
        d.tnotePool.addLiquidity(1_000e18, 98_500e6);

        // Now I will wire the 4 core contracts
        d.oracle = new PlimsollOracle(deployer, keeper);
        d.oracle.setSources(address(d.weth), PlimsollOracle.SourceConfig({
            referenceFeed: d.ethFeed, twapSource: address(d.ethPool), referenceMaxAge: 4 hours,
            signedMaxAge: 1 hours, twapWindowSecs: 300, maxDeviationBps: 300
        }));
        d.oracle.setSources(address(d.ktnote), PlimsollOracle.SourceConfig({
            referenceFeed: address(d.tnoteFeed), twapSource: address(d.tnotePool), referenceMaxAge: 7 days,
            signedMaxAge: 1 days, twapWindowSecs: 300, maxDeviationBps: 300
        }));
        d.margin = new PlimsollMargin(deployer, IPlimsollOracle(address(d.oracle)));
        d.margin.setRiskParams(address(d.weth), ethRiskParams(), 0.55e18);
        d.margin.setRiskParams(address(d.ktnote), tnoteRiskParams(), 0.06e18);
        d.engine = new PlimsollEngine(deployer, IERC20(address(d.usdc)), IPlimsollOracle(address(d.oracle)), IPlimsollMargin(address(d.margin)));
        d.liquidator = new PlimsollLiquidator(deployer, IPlimsollEngine(address(d.engine)), IPlimsollOracle(address(d.oracle)), IPlimsollMargin(address(d.margin)));
        d.engine.setLiquidator(address(d.liquidator));
        d.engine.listCollateral(address(d.weth), true);
        d.engine.listCollateral(address(d.ktnote), true);
        d.engine.setOpenAccess(true); // demo mode; institutional mode allowlists participants instead
        d.naive = new NaiveVault(deployer, IERC20(address(d.usdc)), IPlimsollMargin(address(d.margin)));
        d.naive.setVenue(address(d.weth), address(d.ethPool), 300);
        d.naive.setVenue(address(d.ktnote), address(d.tnotePool), 300);

        // Finally, the deployer acts as the first lender in both vaults
        d.usdc.approve(address(d.engine), type(uint256).max);
        d.usdc.approve(address(d.naive), type(uint256).max);
        d.engine.setCreditLine(5_000_000e6, 500, 30 days);
        d.naive.setCreditLine(5_000_000e6, 500, 30 days);
        d.usdc.approve(address(d.liquidator), type(uint256).max);
        d.liquidator.fundReserve(50_000e6);
    }

    /// @notice ETH: eps = 1%, floor 86%, 4h cure + 1h auction, speed limit +25%/day
    function ethRiskParams() public pure returns (PlimsollMargin.RiskParams memory) {
        return PlimsollMargin.RiskParams({
            zWad: Z_EPS_1PCT, sigmaFloorWad: 0.8614e18, maxDailyRiseWad: 1.25e18, ewmaLambdaWad: 0.97e18,
            cureWindowSecs: 4 hours, auctionSecs: 1 hours, liquidityWaitSecs: 0, minUpdateIntervalSecs: 60,
            gapVarianceWad: 0, naiveWindowSecs: 1 hours, closedOnWeekends: false
        });
    }

    /// @notice kTNOTE: floor 8.6% price vol, 8h close-out, weekend gap term (1.5% sd)
    function tnoteRiskParams() public pure returns (PlimsollMargin.RiskParams memory) {
        return PlimsollMargin.RiskParams({
            zWad: Z_EPS_1PCT, sigmaFloorWad: 0.0864e18, maxDailyRiseWad: 1.10e18, ewmaLambdaWad: 0.97e18,
            cureWindowSecs: 4 hours, auctionSecs: 1 hours, liquidityWaitSecs: 3 hours, minUpdateIntervalSecs: 60,
            gapVarianceWad: 0.000225e18, naiveWindowSecs: 1 hours, closedOnWeekends: true
        });
    }

    function _writeAddresses(Deployment memory d, address deployer, address keeper) internal {
        string memory key = "deployment";
        vm.serializeUint(key, "chainId", block.chainid);
        vm.serializeAddress(key, "deployer", deployer);
        vm.serializeAddress(key, "keeper", keeper);
        vm.serializeAddress(key, "usdc", address(d.usdc));
        vm.serializeAddress(key, "weth", address(d.weth));
        vm.serializeAddress(key, "ktnote", address(d.ktnote));
        vm.serializeAddress(key, "ethFeed", d.ethFeed);
        vm.serializeAddress(key, "tnoteFeed", address(d.tnoteFeed));
        vm.serializeAddress(key, "ethPool", address(d.ethPool));
        vm.serializeAddress(key, "tnotePool", address(d.tnotePool));
        vm.serializeAddress(key, "oracle", address(d.oracle));
        vm.serializeAddress(key, "margin", address(d.margin));
        vm.serializeAddress(key, "engine", address(d.engine));
        vm.serializeAddress(key, "liquidator", address(d.liquidator));
        string memory json = vm.serializeAddress(key, "naiveVault", address(d.naive));
        string memory path = string.concat("deployments/", vm.toString(block.chainid), ".json");
        vm.writeJson(json, path);
        console2.log("Deployment written to", path);
        console2.log("Engine:", address(d.engine));
    }
}
