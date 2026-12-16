// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: PlimsollMargin.sol
// So, this is the risk rule. The haircut comes from the reflection principle:
//   P(min log-price <= -h within T) = 2 * Phi(-h / (sigma * sqrt(T))) = eps
//   => h = z * sigma_eff * sqrt(T),  z = Phi^-1(1 - eps/2)
//   haircut = 1 - e^(-h),  max LTV = e^(-h)
// sigma_eff = max(sigma_EWMA, sigma_floor), with a speed limit on how fast it rises.
// For markets that close on weekends: h^2 = z^2 * (sigma^2 * T + sigma_gap^2).
// ==========================================================================

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {FixedPointMathLib as FPM} from "solady/utils/FixedPointMathLib.sol";
import {IPlimsollOracle} from "./interfaces/IPlimsoll.sol";

contract PlimsollMargin is Ownable {
    // --------------------------------------------------------------------------
    // Types, storage, events, errors
    // --------------------------------------------------------------------------

    uint256 internal constant WAD = 1e18;
    uint256 internal constant SECONDS_PER_YEAR = 365 days;

    /// @notice Per-asset risk parameters (2 slots)
    struct RiskParams {
        uint64 zWad; // Phi^-1(1 - eps/2), e.g. 2.5758e18 for eps = 1%
        uint64 sigmaFloorWad; // annualized volatility floor
        uint64 maxDailyRiseWad; // speed limit, e.g. 1.25e18 = sigma_eff may rise 25% per day
        uint64 ewmaLambdaWad; // EWMA decay per update, e.g. 0.97e18
        uint32 cureWindowSecs; // borrower's grace period
        uint32 auctionSecs; // Dutch auction length
        uint32 liquidityWaitSecs; // extra wait until collateral can actually be sold
        uint32 minUpdateIntervalSecs; // updateVol can run at most this often
        uint64 gapVarianceWad; // weekend gap variance (log-price), 0 for 24/7 assets
        uint32 naiveWindowSecs; // close-out window the naive vault assumes
        bool closedOnWeekends;
    }

    /// @notice Per-asset volatility state, packed into exactly one 256-bit slot
    struct RiskState {
        uint112 ewmaVarianceWad; // annualized variance estimate
        uint96 sigmaEffWad; // floored and speed-limited sigma actually used
        uint40 lastUpdate;
        uint8 initialized;
    }

    IPlimsollOracle public immutable oracle;
    mapping(address asset => RiskParams) public riskParamsOf;
    mapping(address asset => RiskState) public riskStateOf;
    mapping(address asset => uint256) public lastPriceOf;

    event RiskParamsSet(address indexed asset, RiskParams params);
    event VolUpdated(address indexed asset, uint256 sigmaEwmaWad, uint256 sigmaEffWad, uint256 priceWad);

    error UnknownAsset(address asset);
    error UpdateTooSoon();
    error BadParams();

    constructor(address initialOwner, IPlimsollOracle oracleAddress) Ownable(initialOwner) {
        oracle = oracleAddress;
    }

    // --------------------------------------------------------------------------
    // Admin
    // --------------------------------------------------------------------------

    /// @notice Let's set the risk parameters and seed the volatility state for an asset
    /// @dev Owner-only. In production this would sit behind a timelock or be frozen after launch.
    function setRiskParams(address asset, RiskParams calldata newParams, uint256 initialSigmaWad) external onlyOwner {
        if (newParams.zWad == 0 || newParams.ewmaLambdaWad >= WAD || newParams.maxDailyRiseWad < WAD) revert BadParams();
        riskParamsOf[asset] = newParams;
        uint256 seededEff = FPM.max(initialSigmaWad, newParams.sigmaFloorWad);
        riskStateOf[asset] = RiskState({
            ewmaVarianceWad: uint112(FPM.mulWad(initialSigmaWad, initialSigmaWad)),
            sigmaEffWad: uint96(seededEff),
            lastUpdate: uint40(block.timestamp),
            initialized: 1
        });
        (uint256 seedPrice, bool priceOk) = oracle.tryGetPrice(asset);
        if (priceOk) lastPriceOf[asset] = seedPrice;
        emit RiskParamsSet(asset, newParams);
    }

    // --------------------------------------------------------------------------
    // Volatility update (anyone can call, rate-limited)
    // --------------------------------------------------------------------------

    /// @notice EWMA variance update from the oracle's median price, at most once per interval
    function updateVol(address asset) external returns (uint256 sigmaEffWad) {
        RiskParams memory params = riskParamsOf[asset];
        RiskState memory state = riskStateOf[asset];
        if (state.initialized == 0) revert UnknownAsset(asset);
        uint256 elapsedSecs = block.timestamp - state.lastUpdate;
        if (elapsedSecs < params.minUpdateIntervalSecs) revert UpdateTooSoon();

        // So, the oracle reverts if its breaker is tripped: bad prices never feed the volatility
        uint256 currentPrice = oracle.getPrice(asset);
        uint256 previousPrice = lastPriceOf[asset];
        uint256 newVarianceWad = state.ewmaVarianceWad;
        if (previousPrice != 0 && elapsedSecs != 0) {
            int256 logReturnWad = FPM.lnWad(int256(FPM.divWad(currentPrice, previousPrice)));
            uint256 absReturnWad = logReturnWad < 0 ? uint256(-logReturnWad) : uint256(logReturnWad);
            uint256 squaredReturnWad = FPM.mulWad(absReturnWad, absReturnWad);
            uint256 elapsedYearsWad = elapsedSecs * WAD / SECONDS_PER_YEAR;
            uint256 instantVarianceWad = FPM.divWad(squaredReturnWad, elapsedYearsWad);
            newVarianceWad = FPM.mulWad(params.ewmaLambdaWad, newVarianceWad)
                + FPM.mulWad(WAD - params.ewmaLambdaWad, instantVarianceWad);
        }
        uint256 sigmaEwmaWad = FPM.sqrtWad(newVarianceWad);

        // Now I will apply the floor, then the speed limit (sigma_eff may fall freely, rise only slowly)
        uint256 targetSigmaWad = FPM.max(sigmaEwmaWad, params.sigmaFloorWad);
        uint256 previousEffWad = state.sigmaEffWad;
        if (targetSigmaWad > previousEffWad) {
            uint256 elapsedDaysWad = elapsedSecs * WAD / 1 days;
            uint256 riseFactorWad = uint256(FPM.powWad(int256(uint256(params.maxDailyRiseWad)), int256(elapsedDaysWad)));
            uint256 speedCapWad = FPM.mulWad(previousEffWad, riseFactorWad);
            sigmaEffWad = FPM.min(targetSigmaWad, speedCapWad);
        } else {
            sigmaEffWad = targetSigmaWad;
        }

        riskStateOf[asset] = RiskState({
            ewmaVarianceWad: uint112(newVarianceWad),
            sigmaEffWad: uint96(sigmaEffWad),
            lastUpdate: uint40(block.timestamp),
            initialized: 1
        });
        lastPriceOf[asset] = currentPrice;
        emit VolUpdated(asset, sigmaEwmaWad, sigmaEffWad, currentPrice);
    }

    // --------------------------------------------------------------------------
    // The haircut
    // --------------------------------------------------------------------------

    /// @notice h = z * sqrt(sigma_eff^2 * T + gap), haircut = 1 - e^(-h)
    /// @return haircutWad      the haircut (WAD, 0.05e18 = 5%)
    /// @return logHaircutWad   h
    /// @return sigmaEffWad     the sigma used
    /// @return windowSecs      T = cure window + auction + liquidity wait
    /// @return gapVarianceWad  weekend gap variance applied (0 on weekdays or for 24/7 assets)
    function requiredHaircut(address asset, uint256 nowTs)
        public
        view
        returns (uint256 haircutWad, uint256 logHaircutWad, uint256 sigmaEffWad, uint256 windowSecs, uint256 gapVarianceWad)
    {
        RiskParams memory params = riskParamsOf[asset];
        RiskState memory state = riskStateOf[asset];
        if (state.initialized == 0) revert UnknownAsset(asset);
        sigmaEffWad = state.sigmaEffWad;
        windowSecs = uint256(params.cureWindowSecs) + params.auctionSecs + params.liquidityWaitSecs;
        if (params.closedOnWeekends && isWeekendClosed(nowTs)) gapVarianceWad = params.gapVarianceWad;
        uint256 windowYearsWad = windowSecs * WAD / SECONDS_PER_YEAR;
        uint256 diffusionVarianceWad = FPM.mulWad(FPM.mulWad(sigmaEffWad, sigmaEffWad), windowYearsWad);
        logHaircutWad = FPM.mulWad(params.zWad, FPM.sqrtWad(diffusionVarianceWad + gapVarianceWad));
        haircutWad = WAD - uint256(FPM.expWad(-int256(logHaircutWad)));
    }

    /// @notice What a naive rule would charge: spot EWMA sigma, no floor, no speed limit, short window
    function naiveHaircut(address asset) external view returns (uint256 haircutWad) {
        RiskParams memory params = riskParamsOf[asset];
        RiskState memory state = riskStateOf[asset];
        if (state.initialized == 0) revert UnknownAsset(asset);
        uint256 windowYearsWad = uint256(params.naiveWindowSecs) * WAD / SECONDS_PER_YEAR;
        uint256 naiveVarianceWad = FPM.mulWad(state.ewmaVarianceWad, windowYearsWad);
        uint256 naiveLogHaircut = FPM.mulWad(params.zWad, FPM.sqrtWad(naiveVarianceWad));
        haircutWad = WAD - uint256(FPM.expWad(-int256(naiveLogHaircut)));
    }

    /// @notice Cushion the 1-hour auction alone needs: e^(z * sigma_eff * sqrt(auction time))
    /// @dev The insolvency guard: once collateral value falls below debt * cushion, the cure window ends early
    function auctionCushionWad(address asset) external view returns (uint256 cushionWad) {
        RiskParams memory params = riskParamsOf[asset];
        RiskState memory state = riskStateOf[asset];
        if (state.initialized == 0) revert UnknownAsset(asset);
        uint256 auctionYearsWad = uint256(params.auctionSecs) * WAD / SECONDS_PER_YEAR;
        uint256 auctionLogHaircut = FPM.mulWad(params.zWad, FPM.mulWad(state.sigmaEffWad, FPM.sqrtWad(auctionYearsWad)));
        cushionWad = uint256(FPM.expWad(int256(auctionLogHaircut)));
    }

    function cureWindowOf(address asset) external view returns (uint256) {
        return riskParamsOf[asset].cureWindowSecs;
    }

    function auctionSecsOf(address asset) external view returns (uint256) {
        return riskParamsOf[asset].auctionSecs;
    }

    /// @notice Closed-market window: Friday 21:00 UTC through Sunday 23:59 UTC
    function isWeekendClosed(uint256 nowTs) public pure returns (bool) {
        // So, 1970-01-01 was a Thursday, which makes (days + 4) % 7 equal 0 on Sunday
        uint256 weekday = (nowTs / 1 days + 4) % 7;
        uint256 secondOfDay = nowTs % 1 days;
        return weekday == 6 || weekday == 0 || (weekday == 5 && secondOfDay >= 21 hours);
    }
}
