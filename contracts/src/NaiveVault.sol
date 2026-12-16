// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: NaiveVault.sol
// So, this is the baseline I compare against. It has the same repo interface
// as the engine, but naive rules:
//   - one price venue (the thin pool's TWAP, exactly what October 10 exploited)
//   - spot EWMA haircut with no floor, no speed limit and a 1-hour window
//   - instant FULL liquidation: whoever pays the debt takes all the collateral
// It exists only to show, side by side, what my design avoids.
// ==========================================================================

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {FixedPointMathLib as FPM} from "solady/utils/FixedPointMathLib.sol";
import {RepoState, ITwapSource, IPlimsollMargin} from "./interfaces/IPlimsoll.sol";

contract NaiveVault is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint256 internal constant WAD = 1e18;

    struct NaiveRepo {
        address borrower;
        uint32 accrualStart;
        uint32 maturity;
        uint16 rateBps;
        RepoState state;
        address lender;
        uint96 debtPrincipal;
        address collateralAsset;
        uint96 collateralAmt;
    }

    struct PriceVenue {
        address twapSource;
        uint32 twapWindowSecs;
    }

    struct NaiveCreditLine {
        uint96 availableCash;
        uint16 rateBps;
        uint32 maxTenorSecs;
    }

    IERC20 public immutable cashToken;
    uint256 public immutable cashToWadScale;
    IPlimsollMargin public immutable margin;

    uint256 public nextRepoId = 1;
    mapping(uint256 repoId => NaiveRepo) public repos;
    mapping(address asset => PriceVenue) public venueOf;
    mapping(address lender => NaiveCreditLine) public creditLineOf;
    mapping(address asset => uint256) public escrowedOf;

    event RepoOpened(uint256 indexed repoId, address indexed borrower, address indexed lender, address collateralAsset, uint256 collateralAmt, uint256 cashAmt, uint256 haircutWad);
    event RepoClosed(uint256 indexed repoId, uint256 debtPaidCash, uint256 collateralReturned);
    event Liquidated(uint256 indexed repoId, address indexed liquidator, uint256 debtPaidCash, uint256 collateralSeized, uint256 venuePriceWad);
    event CreditLineSet(address indexed lender, uint256 availableCash, uint256 rateBps, uint256 maxTenorSecs);

    error NotCollateral(address asset);
    error NotBorrower();
    error BadState(RepoState state);
    error BadMaturity();
    error InsufficientCreditLine();
    error UnderMargined();
    error StillHealthy(uint256 healthWad);
    error ZeroAmount();

    constructor(address initialOwner, IERC20 cashTokenAddress, IPlimsollMargin marginAddress) Ownable(initialOwner) {
        cashToken = cashTokenAddress;
        cashToWadScale = 10 ** (18 - IERC20Metadata(address(cashTokenAddress)).decimals());
        margin = marginAddress;
    }

    function setVenue(address asset, address twapSource, uint32 twapWindowSecs) external onlyOwner {
        venueOf[asset] = PriceVenue(twapSource, twapWindowSecs);
    }

    function setCreditLine(uint96 availableCash, uint16 rateBps, uint32 maxTenorSecs) external {
        creditLineOf[msg.sender] = NaiveCreditLine(availableCash, rateBps, maxTenorSecs);
        emit CreditLineSet(msg.sender, availableCash, rateBps, maxTenorSecs);
    }

    /// @notice Same DvP as the engine, but priced by one venue with a naive haircut
    function openRepo(address collateralAsset, uint256 collateralAmt, uint256 cashAmt, uint256 maturity, address lender)
        external
        nonReentrant
        returns (uint256 repoId)
    {
        if (venueOf[collateralAsset].twapSource == address(0)) revert NotCollateral(collateralAsset);
        if (collateralAmt == 0 || cashAmt == 0) revert ZeroAmount();
        NaiveCreditLine memory line = creditLineOf[lender];
        if (line.availableCash < cashAmt) revert InsufficientCreditLine();
        if (maturity <= block.timestamp || maturity > block.timestamp + line.maxTenorSecs) revert BadMaturity();

        uint256 haircutWad = margin.naiveHaircut(collateralAsset);
        uint256 haircutAdjustedWad = FPM.mulWad(FPM.mulWad(collateralAmt, venuePrice(collateralAsset)), WAD - haircutWad);
        if (haircutAdjustedWad < cashAmt * cashToWadScale) revert UnderMargined();

        repoId = nextRepoId++;
        repos[repoId] = NaiveRepo({
            borrower: msg.sender,
            accrualStart: uint32(block.timestamp),
            maturity: uint32(maturity),
            rateBps: line.rateBps,
            state: RepoState.Healthy,
            lender: lender,
            debtPrincipal: uint96(cashAmt),
            collateralAsset: collateralAsset,
            collateralAmt: uint96(collateralAmt)
        });
        creditLineOf[lender].availableCash = line.availableCash - uint96(cashAmt);
        escrowedOf[collateralAsset] += collateralAmt;
        IERC20(collateralAsset).safeTransferFrom(msg.sender, address(this), collateralAmt);
        cashToken.safeTransferFrom(lender, msg.sender, cashAmt);
        emit RepoOpened(repoId, msg.sender, lender, collateralAsset, collateralAmt, cashAmt, haircutWad);
    }

    function closeRepo(uint256 repoId) external nonReentrant {
        NaiveRepo storage repo = repos[repoId];
        if (msg.sender != repo.borrower) revert NotBorrower();
        if (repo.state != RepoState.Healthy) revert BadState(repo.state);
        uint256 debtCash = debtOf(repoId);
        uint256 collateralBack = repo.collateralAmt;
        repo.state = RepoState.Closed;
        repo.debtPrincipal = 0;
        repo.collateralAmt = 0;
        escrowedOf[repo.collateralAsset] -= collateralBack;
        cashToken.safeTransferFrom(msg.sender, repo.lender, debtCash);
        IERC20(repo.collateralAsset).safeTransfer(msg.sender, collateralBack);
        emit RepoClosed(repoId, debtCash, collateralBack);
    }

    /// @notice Instant full liquidation: anyone who pays the whole debt takes all the collateral
    function liquidate(uint256 repoId) external nonReentrant {
        NaiveRepo storage repo = repos[repoId];
        if (repo.state != RepoState.Healthy) revert BadState(repo.state);
        (uint256 collateralValueWad,, uint256 healthWad,,) = healthOf(repoId);
        if (healthWad >= WAD) revert StillHealthy(healthWad);
        uint256 debtCash = debtOf(repoId);
        uint256 seizedAmt = repo.collateralAmt;
        repo.state = RepoState.Closed;
        repo.debtPrincipal = 0;
        repo.collateralAmt = 0;
        escrowedOf[repo.collateralAsset] -= seizedAmt;
        cashToken.safeTransferFrom(msg.sender, repo.lender, debtCash);
        IERC20(repo.collateralAsset).safeTransfer(msg.sender, seizedAmt);
        emit Liquidated(repoId, msg.sender, debtCash, seizedAmt, FPM.divWad(collateralValueWad, seizedAmt == 0 ? 1 : seizedAmt));
    }

    function venuePrice(address asset) public view returns (uint256) {
        PriceVenue memory venue = venueOf[asset];
        return ITwapSource(venue.twapSource).consult(venue.twapWindowSecs);
    }

    function debtOf(uint256 repoId) public view returns (uint256) {
        NaiveRepo storage repo = repos[repoId];
        uint256 principal = repo.debtPrincipal;
        if (principal == 0) return 0;
        return principal + principal * repo.rateBps * (block.timestamp - repo.accrualStart) / (10_000 * 365 days);
    }

    function healthOf(uint256 repoId)
        public
        view
        returns (uint256 collateralValueWad, uint256 requiredValueWad, uint256 healthWad, RepoState state, uint256 debtCash)
    {
        NaiveRepo storage repo = repos[repoId];
        state = repo.state;
        debtCash = debtOf(repoId);
        if (state != RepoState.Healthy) return (0, 0, 0, state, debtCash);
        uint256 haircutWad = margin.naiveHaircut(repo.collateralAsset);
        collateralValueWad = FPM.mulWad(repo.collateralAmt, venuePrice(repo.collateralAsset));
        uint256 debtWad = debtCash * cashToWadScale;
        requiredValueWad = FPM.divWad(debtWad, WAD - haircutWad);
        healthWad = FPM.divWad(FPM.mulWad(collateralValueWad, WAD - haircutWad), debtWad);
    }
}
