// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: ThinPool.sol
// So, a deliberately thin constant-product pool (x * y = k) with a TWAP, like a
// tiny Uniswap V2 pair. It is oracle source 3 and the attack surface in my demo:
// one big swap pushes its price far off-market, just like USDe's $0.65 print.
// ==========================================================================

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

contract ThinPool {
    using SafeERC20 for IERC20;

    struct Observation {
        uint40 timestamp;
        uint216 priceCumulative; // sum of spot price (WAD) x seconds
    }

    uint256 internal constant OBSERVATION_SLOTS = 32;
    uint256 internal constant MIN_OBSERVATION_GAP = 12; // seconds, about one Ethereum block

    IERC20 public immutable baseToken; // the collateral, 18 decimals
    IERC20 public immutable quoteToken; // the stablecoin
    uint256 public immutable quoteToWadScale;

    uint256 public reserveBase;
    uint256 public reserveQuote;
    uint256 public priceCumulativeLast;
    uint256 public lastUpdateTs;
    Observation[OBSERVATION_SLOTS] public observations;
    uint256 public observationIndex;

    event Swap(address indexed trader, bool baseIn, uint256 amountIn, uint256 amountOut, uint256 newSpotPriceWad);
    event LiquidityAdded(address indexed provider, uint256 baseAmount, uint256 quoteAmount);

    error EmptyPool();
    error ZeroAmount();

    constructor(IERC20 baseTokenAddress, IERC20 quoteTokenAddress) {
        baseToken = baseTokenAddress;
        quoteToken = quoteTokenAddress;
        quoteToWadScale = 10 ** (18 - IERC20Metadata(address(quoteTokenAddress)).decimals());
    }

    /// @notice Spot price of 1 base token in dollars (WAD)
    function spotPriceWad() public view returns (uint256) {
        if (reserveBase == 0) return 0;
        return reserveQuote * quoteToWadScale * 1e18 / reserveBase;
    }

    function addLiquidity(uint256 baseAmount, uint256 quoteAmount) external {
        _accumulate();
        baseToken.safeTransferFrom(msg.sender, address(this), baseAmount);
        quoteToken.safeTransferFrom(msg.sender, address(this), quoteAmount);
        reserveBase += baseAmount;
        reserveQuote += quoteAmount;
        _observe();
        emit LiquidityAdded(msg.sender, baseAmount, quoteAmount);
    }

    /// @notice Exact-in swap along x * y = k (no fee, to keep the demo math obvious)
    function swap(bool baseIn, uint256 amountIn) external returns (uint256 amountOut) {
        if (amountIn == 0) revert ZeroAmount();
        if (reserveBase == 0 || reserveQuote == 0) revert EmptyPool();
        _accumulate();
        if (baseIn) {
            amountOut = reserveQuote * amountIn / (reserveBase + amountIn);
            baseToken.safeTransferFrom(msg.sender, address(this), amountIn);
            reserveBase += amountIn;
            reserveQuote -= amountOut;
            quoteToken.safeTransfer(msg.sender, amountOut);
        } else {
            amountOut = reserveBase * amountIn / (reserveQuote + amountIn);
            quoteToken.safeTransferFrom(msg.sender, address(this), amountIn);
            reserveQuote += amountIn;
            reserveBase -= amountOut;
            baseToken.safeTransfer(msg.sender, amountOut);
        }
        _observe();
        emit Swap(msg.sender, baseIn, amountIn, amountOut, spotPriceWad());
    }

    /// @notice Anyone can record an observation, so the TWAP stays current without trades
    function poke() external {
        _accumulate();
        _observe();
    }

    /// @notice Time-weighted average price over roughly the last `windowSecs`
    function consult(uint32 windowSecs) external view returns (uint256 twapPriceWad) {
        uint256 spot = spotPriceWad();
        if (spot == 0) revert EmptyPool();
        uint256 cumulativeNow = priceCumulativeLast + spot * (block.timestamp - lastUpdateTs);
        uint256 targetTs = block.timestamp > windowSecs ? block.timestamp - windowSecs : 0;

        // So, walk back through the ring buffer to the newest observation at least `windowSecs` old
        Observation memory chosen;
        Observation memory oldest;
        for (uint256 step; step < OBSERVATION_SLOTS; ++step) {
            uint256 slotIndex = (observationIndex + OBSERVATION_SLOTS - step) % OBSERVATION_SLOTS;
            Observation memory candidate = observations[slotIndex];
            if (candidate.timestamp == 0) break;
            oldest = candidate;
            if (candidate.timestamp <= targetTs) {
                chosen = candidate;
                break;
            }
        }
        if (chosen.timestamp == 0) chosen = oldest;
        if (chosen.timestamp == 0 || chosen.timestamp >= block.timestamp) return spot;
        return (cumulativeNow - chosen.priceCumulative) / (block.timestamp - chosen.timestamp);
    }

    function _accumulate() internal {
        if (lastUpdateTs != 0) priceCumulativeLast += spotPriceWad() * (block.timestamp - lastUpdateTs);
        lastUpdateTs = block.timestamp;
    }

    function _observe() internal {
        Observation memory latest = observations[observationIndex];
        if (latest.timestamp != 0 && block.timestamp < latest.timestamp + MIN_OBSERVATION_GAP) {
            // Let's just refresh the latest slot inside the same block window
            observations[observationIndex] = Observation(latest.timestamp, latest.priceCumulative);
            return;
        }
        uint256 nextIndex = latest.timestamp == 0 ? observationIndex : (observationIndex + 1) % OBSERVATION_SLOTS;
        observations[nextIndex] = Observation(uint40(block.timestamp), uint216(priceCumulativeLast));
        observationIndex = nextIndex;
    }
}
