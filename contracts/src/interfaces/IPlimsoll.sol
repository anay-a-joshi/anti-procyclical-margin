// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: IPlimsoll.sol
// So, these are the small interfaces the 4 core contracts use to talk to each other
// ==========================================================================

/// @notice Lifecycle of a repo inside the engine
enum RepoState {
    None,
    Healthy,
    Called,
    InAuction,
    Closed
}

/// @notice A thin on-chain pool that can report a time-weighted average price
interface ITwapSource {
    function consult(uint32 windowSecs) external view returns (uint256 twapPriceWad);
}

/// @notice The subset of Chainlink's AggregatorV3Interface the oracle needs
interface IAggregatorV3 {
    function decimals() external view returns (uint8);
    function latestRoundData()
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound);
}

interface IPlimsollOracle {
    function getPrice(address asset) external view returns (uint256 priceWad);
    function tryGetPrice(address asset) external view returns (uint256 priceWad, bool priceOk);
}

interface IPlimsollMargin {
    function requiredHaircut(address asset, uint256 nowTs)
        external
        view
        returns (uint256 haircutWad, uint256 logHaircutWad, uint256 sigmaEffWad, uint256 windowSecs, uint256 gapVarianceWad);
    function naiveHaircut(address asset) external view returns (uint256 haircutWad);
    function auctionCushionWad(address asset) external view returns (uint256 cushionWad);
    function cureWindowOf(address asset) external view returns (uint256 cureWindowSecs);
    function auctionSecsOf(address asset) external view returns (uint256 auctionSecs);
}

interface IPlimsollEngine {
    function cashToken() external view returns (address);
    function healthOf(uint256 repoId)
        external
        view
        returns (uint256 collateralValueWad, uint256 requiredValueWad, uint256 healthWad, RepoState state, uint256 debtCash, bool priceOk);
    function repoParties(uint256 repoId)
        external
        view
        returns (address borrower, address lender, address collateralAsset, uint256 collateralAmt);
    function debtOf(uint256 repoId) external view returns (uint256 debtCash);
    function setStateByLiquidator(uint256 repoId, RepoState newState) external;
    function settleSaleByLiquidator(uint256 repoId, uint256 unitsSold, address buyer, uint256 debtRepaidCash) external;
    function closeAfterAuctionByLiquidator(uint256 repoId) external returns (uint256 badDebtCash);
}
