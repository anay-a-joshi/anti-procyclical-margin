// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: PlimsollLiquidator.sol
// So, this is the safety net: margin call -> cure window -> partial Dutch auction.
// - Anyone can call marginCall when health < 1; that starts the cure window.
// - The borrower can cure by adding collateral or repaying part of the debt.
// - After the window, only enough collateral is auctioned to restore health,
//   at a price that falls over time but never below a reserve price.
// - Insolvency guard: if collateral falls to the cushion the auction alone
//   needs, e^(z*sigma*sqrt(auction time)), the window closes early.
// - No auto-deleveraging: other users' positions are never touched.
// ==========================================================================

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {FixedPointMathLib as FPM} from "solady/utils/FixedPointMathLib.sol";
import {RepoState, IPlimsollOracle, IPlimsollMargin, IPlimsollEngine} from "./interfaces/IPlimsoll.sol";

contract PlimsollLiquidator is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // --------------------------------------------------------------------------
    // Types, storage, events, errors
    // --------------------------------------------------------------------------

    uint256 internal constant WAD = 1e18;

    struct LiquidationParams {
        uint16 penaltyBps; // share of auction proceeds sent to the shortfall reserve
        uint16 startPremiumBps; // auction starts this far above the oracle price
        uint16 reserveDiscountBps; // reserve price this far below the oracle price
        uint64 targetHealthWad; // sell just enough to get back to this health, e.g. 1.25e18
        uint96 keeperRewardCash; // small fixed reward for marginCall and liquidate, paid from the reserve
    }

    struct Auction {
        uint256 repoId;
        uint96 unitsLeft;
        uint40 startTime;
        uint40 endTime;
        uint128 startPriceWad;
        uint128 reservePriceWad;
    }

    IPlimsollEngine public immutable engine;
    IPlimsollOracle public immutable oracle;
    IPlimsollMargin public immutable margin;
    IERC20 public immutable cashToken;
    uint256 public immutable cashToWadScale;

    LiquidationParams public params;
    uint256 public nextAuctionId = 1;
    mapping(uint256 repoId => uint256) public callDeadlineOf;
    mapping(uint256 repoId => uint256) public activeAuctionOf;
    mapping(uint256 auctionId => Auction) public auctions;
    uint256 public reserveCash; // shortfall reserve funded by penalties

    event MarginCalled(uint256 indexed repoId, uint256 healthWad, uint256 cureDeadline, address indexed caller);
    event Cured(uint256 indexed repoId, uint256 healthWad);
    event AuctionStarted(
        uint256 indexed auctionId, uint256 indexed repoId, uint256 unitsForSale, uint256 startPriceWad, uint256 reservePriceWad, uint256 endTime, bool guardTriggered
    );
    event Bid(uint256 indexed auctionId, address indexed bidder, uint256 units, uint256 priceWad, uint256 paidCash, uint256 lenderReceivedCash);
    event AuctionClosed(uint256 indexed auctionId, uint256 indexed repoId, RepoState repoStateAfter);
    event ShortfallCovered(uint256 indexed repoId, uint256 coveredFromReserveCash, uint256 badDebtCash);
    event ParamsSet(LiquidationParams newParams);

    error BadState(RepoState state);
    error OracleBreakerTripped();
    error StillHealthy(uint256 healthWad);
    error NotHealthyYet(uint256 healthWad);
    error CureWindowOpen(uint256 deadline);
    error AuctionNotActive();
    error AuctionStillRunning();
    error ZeroAmount();

    constructor(address initialOwner, IPlimsollEngine engineAddress, IPlimsollOracle oracleAddress, IPlimsollMargin marginAddress)
        Ownable(initialOwner)
    {
        engine = engineAddress;
        oracle = oracleAddress;
        margin = marginAddress;
        cashToken = IERC20(engineAddress.cashToken());
        cashToWadScale = 10 ** (18 - _decimalsOf(address(cashToken)));
        params = LiquidationParams({
            penaltyBps: 200,
            startPremiumBps: 500,
            reserveDiscountBps: 1_000,
            targetHealthWad: 1.25e18,
            keeperRewardCash: 0
        });
    }

    function setParams(LiquidationParams calldata newParams) external onlyOwner {
        params = newParams;
        emit ParamsSet(newParams);
    }

    /// @notice Anyone can top up the shortfall reserve
    function fundReserve(uint256 amountCash) external {
        reserveCash += amountCash;
        cashToken.safeTransferFrom(msg.sender, address(this), amountCash);
    }

    // --------------------------------------------------------------------------
    // 1. Margin call
    // --------------------------------------------------------------------------

    /// @notice Anyone (usually the keeper) can call when health < 1. Starts the cure window.
    function marginCall(uint256 repoId) external nonReentrant {
        (,, uint256 healthWad, RepoState state,, bool priceOk) = engine.healthOf(repoId);
        if (state != RepoState.Healthy) revert BadState(state);
        // So, the circuit breaker pauses margin calls while prices disagree
        if (!priceOk) revert OracleBreakerTripped();
        if (healthWad >= WAD) revert StillHealthy(healthWad);
        (,, address collateralAsset,) = engine.repoParties(repoId);
        uint256 cureDeadline = block.timestamp + margin.cureWindowOf(collateralAsset);
        callDeadlineOf[repoId] = cureDeadline;
        engine.setStateByLiquidator(repoId, RepoState.Called);
        _payKeeper(msg.sender);
        emit MarginCalled(repoId, healthWad, cureDeadline, msg.sender);
    }

    // --------------------------------------------------------------------------
    // 2. Cure
    // --------------------------------------------------------------------------

    /// @notice Once the borrower has added collateral or repaid, health >= target clears the call (or cancels the auction)
    function cure(uint256 repoId) external nonReentrant {
        (,, uint256 healthWad, RepoState state,, bool priceOk) = engine.healthOf(repoId);
        if (state != RepoState.Called && state != RepoState.InAuction) revert BadState(state);
        if (!priceOk) revert OracleBreakerTripped();
        uint256 requiredHealth = state == RepoState.InAuction ? params.targetHealthWad : WAD;
        if (healthWad < requiredHealth) revert NotHealthyYet(healthWad);
        uint256 auctionId = activeAuctionOf[repoId];
        if (auctionId != 0) {
            delete auctions[auctionId];
            delete activeAuctionOf[repoId];
        }
        delete callDeadlineOf[repoId];
        engine.setStateByLiquidator(repoId, RepoState.Healthy);
        emit Cured(repoId, healthWad);
    }

    // --------------------------------------------------------------------------
    // 3. Partial Dutch auction
    // --------------------------------------------------------------------------

    /// @notice After the cure window (or when the insolvency guard fires), auction just enough collateral
    function liquidate(uint256 repoId) external nonReentrant returns (uint256 auctionId) {
        (uint256 collateralValueWad,, uint256 healthWad, RepoState state, uint256 debtCash, bool priceOk) =
            engine.healthOf(repoId);
        if (state != RepoState.Called) revert BadState(state);
        if (!priceOk) revert OracleBreakerTripped();
        if (healthWad >= WAD) revert StillHealthy(healthWad);

        (,, address collateralAsset, uint256 collateralAmt) = engine.repoParties(repoId);
        uint256 debtWad = debtCash * cashToWadScale;
        bool guardTriggered = collateralValueWad < FPM.mulWad(debtWad, margin.auctionCushionWad(collateralAsset));
        if (block.timestamp < callDeadlineOf[repoId] && !guardTriggered) revert CureWindowOpen(callDeadlineOf[repoId]);

        uint256 priceWad = oracle.getPrice(collateralAsset);
        uint256 unitsForSale = _unitsToRestoreHealth(collateralAsset, collateralAmt, priceWad, debtWad);
        auctionId = _startAuction(repoId, collateralAsset, unitsForSale, priceWad, guardTriggered);
        _payKeeper(msg.sender);
    }

    /// @dev Let's write the auction to storage and flip the repo to InAuction
    function _startAuction(uint256 repoId, address collateralAsset, uint256 unitsForSale, uint256 priceWad, bool guardTriggered)
        internal
        returns (uint256 auctionId)
    {
        uint256 auctionEnd = block.timestamp + margin.auctionSecsOf(collateralAsset);
        uint256 startPriceWad = priceWad * (10_000 + params.startPremiumBps) / 10_000;
        uint256 reservePriceWad = priceWad * (10_000 - params.reserveDiscountBps) / 10_000;
        auctionId = nextAuctionId++;
        auctions[auctionId] = Auction({
            repoId: repoId,
            unitsLeft: uint96(unitsForSale),
            startTime: uint40(block.timestamp),
            endTime: uint40(auctionEnd),
            startPriceWad: uint128(startPriceWad),
            reservePriceWad: uint128(reservePriceWad)
        });
        activeAuctionOf[repoId] = auctionId;
        engine.setStateByLiquidator(repoId, RepoState.InAuction);
        emit AuctionStarted(auctionId, repoId, unitsForSale, startPriceWad, reservePriceWad, auctionEnd, guardTriggered);
    }

    /// @notice Current auction price: falls linearly from start to reserve, never below reserve
    function currentPrice(uint256 auctionId) public view returns (uint256 priceWad) {
        Auction memory auction = auctions[auctionId];
        if (auction.startTime == 0) return 0;
        if (block.timestamp >= auction.endTime) return auction.reservePriceWad;
        uint256 elapsedSecs = block.timestamp - auction.startTime;
        uint256 durationSecs = auction.endTime - auction.startTime;
        uint256 priceDrop = (uint256(auction.startPriceWad) - auction.reservePriceWad) * elapsedSecs / durationSecs;
        return uint256(auction.startPriceWad) - priceDrop;
    }

    /// @notice Buy collateral at the current price. Proceeds repay the lender first; the penalty funds the reserve.
    function bid(uint256 auctionId, uint256 maxUnits) external nonReentrant returns (uint256 unitsBought) {
        Auction storage auction = auctions[auctionId];
        if (auction.startTime == 0 || block.timestamp >= auction.endTime || auction.unitsLeft == 0) revert AuctionNotActive();
        if (maxUnits == 0) revert ZeroAmount();
        uint256 repoId = auction.repoId;
        (,,, RepoState state, uint256 debtCash, bool priceOk) = engine.healthOf(repoId);
        if (state != RepoState.InAuction) revert AuctionNotActive();
        if (!priceOk) revert OracleBreakerTripped();

        uint256 priceWad = currentPrice(auctionId);
        unitsBought = FPM.min(maxUnits, auction.unitsLeft);
        auction.unitsLeft -= uint96(unitsBought);
        uint256 lenderReceivedCash = _collectPayment(repoId, unitsBought, priceWad, debtCash);
        engine.settleSaleByLiquidator(repoId, unitsBought, msg.sender, lenderReceivedCash);
        emit Bid(auctionId, msg.sender, unitsBought, priceWad, FPM.divUp(FPM.mulWad(unitsBought, priceWad), cashToWadScale), lenderReceivedCash);

        if (auction.unitsLeft == 0 || engine.debtOf(repoId) == 0) _closeAuction(auctionId);
    }

    /// @dev Now I will move the cash: lender first, then any excess back to the borrower, then the penalty
    function _collectPayment(uint256 repoId, uint256 unitsBought, uint256 priceWad, uint256 debtCash)
        internal
        returns (uint256 lenderReceivedCash)
    {
        uint256 paidCash = FPM.divUp(FPM.mulWad(unitsBought, priceWad), cashToWadScale);
        uint256 penaltyCash = paidCash * params.penaltyBps / 10_000;
        uint256 netCash = paidCash - penaltyCash;
        lenderReceivedCash = FPM.min(netCash, debtCash);
        (address borrower, address lender,,) = engine.repoParties(repoId);
        reserveCash += penaltyCash;
        cashToken.safeTransferFrom(msg.sender, lender, lenderReceivedCash);
        if (netCash > lenderReceivedCash) cashToken.safeTransferFrom(msg.sender, borrower, netCash - lenderReceivedCash);
        if (penaltyCash > 0) cashToken.safeTransferFrom(msg.sender, address(this), penaltyCash);
    }

    /// @notice After the auction ends with unsold collateral, return the repo to Called so it can be re-auctioned at a fresh price
    function settleAuction(uint256 auctionId) external nonReentrant {
        Auction memory auction = auctions[auctionId];
        if (auction.startTime == 0) revert AuctionNotActive();
        if (block.timestamp < auction.endTime) revert AuctionStillRunning();
        _closeAuction(auctionId);
    }

    // --------------------------------------------------------------------------
    // Internal helpers
    // --------------------------------------------------------------------------

    function _closeAuction(uint256 auctionId) internal {
        uint256 repoId = auctions[auctionId].repoId;
        delete auctions[auctionId];
        delete activeAuctionOf[repoId];
        (,, uint256 healthWad,, uint256 debtCash,) = engine.healthOf(repoId);
        (, address lender,, uint256 collateralLeft) = engine.repoParties(repoId);

        RepoState stateAfter;
        if (debtCash == 0) {
            // So, debt fully repaid: leftover collateral goes back to the borrower
            engine.closeAfterAuctionByLiquidator(repoId);
            stateAfter = RepoState.Closed;
        } else if (collateralLeft == 0) {
            // Shortfall: the reserve pays what it can, the rest is bad debt. Nobody else is deleveraged.
            uint256 coveredCash = FPM.min(reserveCash, debtCash);
            reserveCash -= coveredCash;
            if (coveredCash > 0) cashToken.safeTransfer(lender, coveredCash);
            engine.closeAfterAuctionByLiquidator(repoId);
            emit ShortfallCovered(repoId, coveredCash, debtCash - coveredCash);
            stateAfter = RepoState.Closed;
        } else if (healthWad >= WAD) {
            engine.setStateByLiquidator(repoId, RepoState.Healthy);
            delete callDeadlineOf[repoId];
            stateAfter = RepoState.Healthy;
        } else {
            // Still unhealthy: back to Called with no new cure window, so it can be re-auctioned right away
            engine.setStateByLiquidator(repoId, RepoState.Called);
            callDeadlineOf[repoId] = block.timestamp;
            stateAfter = RepoState.Called;
        }
        emit AuctionClosed(auctionId, repoId, stateAfter);
    }

    /// @dev Units x so that (C - x) * P * (1 - h) >= target * (D - x * s), with s = P * (1 - penalty)
    function _unitsToRestoreHealth(address collateralAsset, uint256 collateralAmt, uint256 priceWad, uint256 debtWad)
        internal
        view
        returns (uint256 units)
    {
        (uint256 haircutWad,,,,) = margin.requiredHaircut(collateralAsset, block.timestamp);
        uint256 haircutPriceWad = FPM.mulWad(priceWad, WAD - haircutWad);
        uint256 expectedSaleWad = priceWad * (10_000 - params.penaltyBps) / 10_000;
        uint256 targetWad = params.targetHealthWad;
        uint256 shortfallWad = FPM.mulWad(targetWad, debtWad); // target * D
        uint256 coverWad = FPM.mulWad(collateralAmt, haircutPriceWad); // C * P * (1 - h)
        uint256 perUnitGainWad = FPM.mulWad(targetWad, expectedSaleWad); // target * s
        // So, selling one unit lowers the requirement by target*s and the cushion by P*(1-h)
        if (coverWad >= shortfallWad) return 0;
        if (perUnitGainWad <= haircutPriceWad) return collateralAmt;
        units = FPM.divWadUp(shortfallWad - coverWad, perUnitGainWad - haircutPriceWad);
        if (units > collateralAmt) units = collateralAmt;
    }

    function _payKeeper(address keeper) internal {
        uint256 reward = params.keeperRewardCash;
        if (reward == 0 || reserveCash < reward) return;
        reserveCash -= reward;
        cashToken.safeTransfer(keeper, reward);
    }

    function _decimalsOf(address token) internal view returns (uint8) {
        (bool ok, bytes memory data) = token.staticcall(abi.encodeWithSignature("decimals()"));
        return ok && data.length >= 32 ? abi.decode(data, (uint8)) : 18;
    }
}
