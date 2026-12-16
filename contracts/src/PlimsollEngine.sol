// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: PlimsollEngine.sol
// So, this is the engine: it holds collateral in escrow and settles repos with
// atomic delivery-versus-payment. In one transaction, collateral moves from the
// borrower into escrow and cash moves from the lender to the borrower, or
// nothing happens at all. Every external function is O(1): no loops over users.
// ==========================================================================

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {FixedPointMathLib as FPM} from "solady/utils/FixedPointMathLib.sol";
import {RepoState, IPlimsollOracle, IPlimsollMargin} from "./interfaces/IPlimsoll.sol";

contract PlimsollEngine is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // --------------------------------------------------------------------------
    // Types, storage, events, errors
    // --------------------------------------------------------------------------

    uint256 internal constant WAD = 1e18;

    /// @notice One repo in 3 storage slots
    struct Repo {
        // slot 1
        address borrower;
        uint32 accrualStart;
        uint32 maturity;
        uint16 rateBps;
        RepoState state;
        // slot 2
        address lender;
        uint96 debtPrincipal; // cash token units (USDC: 6 decimals)
        // slot 3
        address collateralAsset;
        uint96 collateralAmt; // 18-decimal collateral units
    }

    /// @notice A lender's standing offer: how much cash, at what rate, for how long
    struct CreditLine {
        uint96 availableCash;
        uint16 rateBps;
        uint32 maxTenorSecs;
    }

    IERC20 public immutable cashToken;
    uint256 public immutable cashToWadScale; // 1e12 for a 6-decimal stablecoin
    IPlimsollOracle public immutable oracle;
    IPlimsollMargin public immutable margin;
    address public liquidator;

    uint256 public nextRepoId = 1;
    mapping(uint256 repoId => Repo) public repos;
    mapping(address lender => CreditLine) public creditLineOf;
    mapping(address asset => bool) public isCollateral;
    mapping(address asset => uint256) public escrowedOf; // total collateral held per asset
    mapping(address account => bool) public isParticipant;
    bool public openAccess; // demo switch; institutional mode allowlists participants

    event RepoOpened(
        uint256 indexed repoId,
        address indexed borrower,
        address indexed lender,
        address collateralAsset,
        uint256 collateralAmt,
        uint256 cashAmt,
        uint256 maturity,
        uint256 haircutWad
    );
    event RepoClosed(uint256 indexed repoId, uint256 debtPaidCash, uint256 collateralReturned);
    event CollateralSubstituted(uint256 indexed repoId, address oldAsset, uint256 oldAmt, address newAsset, uint256 newAmt);
    event CollateralAdded(uint256 indexed repoId, uint256 amount, uint256 newCollateralAmt);
    event ExcessWithdrawn(uint256 indexed repoId, uint256 amount, uint256 newCollateralAmt);
    event DebtRepaid(uint256 indexed repoId, uint256 amountCash, uint256 newDebtCash);
    event RepoStateChanged(uint256 indexed repoId, RepoState newState);
    event AuctionSaleSettled(uint256 indexed repoId, uint256 unitsSold, address indexed buyer, uint256 debtRepaidCash);
    event CreditLineSet(address indexed lender, uint256 availableCash, uint256 rateBps, uint256 maxTenorSecs);
    event CollateralListed(address indexed asset, bool listed);
    event ParticipantSet(address indexed account, bool allowed);
    event LiquidatorSet(address indexed liquidator);

    error NotParticipant(address account);
    error NotCollateral(address asset);
    error NotBorrower();
    error NotLiquidator();
    error BadState(RepoState state);
    error BadMaturity();
    error InsufficientCreditLine();
    error UnderMargined(uint256 haircutAdjustedValueWad, uint256 debtWad);
    error ZeroAmount();
    error AmountTooLarge();
    error AlreadySet();

    constructor(address initialOwner, IERC20 cashTokenAddress, IPlimsollOracle oracleAddress, IPlimsollMargin marginAddress)
        Ownable(initialOwner)
    {
        cashToken = cashTokenAddress;
        cashToWadScale = 10 ** (18 - IERC20Metadata(address(cashTokenAddress)).decimals());
        oracle = oracleAddress;
        margin = marginAddress;
    }

    modifier onlyParticipant() {
        if (!openAccess && !isParticipant[msg.sender]) revert NotParticipant(msg.sender);
        _;
    }

    modifier onlyLiquidator() {
        if (msg.sender != liquidator) revert NotLiquidator();
        _;
    }

    // --------------------------------------------------------------------------
    // Admin and lender setup
    // --------------------------------------------------------------------------

    function setLiquidator(address liquidatorAddress) external onlyOwner {
        if (liquidator != address(0)) revert AlreadySet();
        liquidator = liquidatorAddress;
        emit LiquidatorSet(liquidatorAddress);
    }

    function listCollateral(address asset, bool listed) external onlyOwner {
        // So, collateral math assumes 18 decimals; anything else is rejected up front
        if (listed && IERC20Metadata(asset).decimals() != 18) revert NotCollateral(asset);
        isCollateral[asset] = listed;
        emit CollateralListed(asset, listed);
    }

    function setParticipant(address account, bool allowed) external onlyOwner {
        isParticipant[account] = allowed;
        emit ParticipantSet(account, allowed);
    }

    function setOpenAccess(bool isOpen) external onlyOwner {
        openAccess = isOpen;
    }

    /// @notice A lender posts a credit line; borrowers can then open repos against it
    /// @dev The lender must also approve this contract to pull up to `availableCash` of the cash token
    function setCreditLine(uint96 availableCash, uint16 rateBps, uint32 maxTenorSecs) external onlyParticipant {
        creditLineOf[msg.sender] = CreditLine(availableCash, rateBps, maxTenorSecs);
        emit CreditLineSet(msg.sender, availableCash, rateBps, maxTenorSecs);
    }

    // --------------------------------------------------------------------------
    // Core repo lifecycle
    // --------------------------------------------------------------------------

    /// @notice Atomic DvP: collateral into escrow and cash to the borrower in one transaction
    /// @dev Reverts unless collateralValue * (1 - haircut) >= cash. Blocked while the oracle breaker is tripped.
    function openRepo(address collateralAsset, uint256 collateralAmt, uint256 cashAmt, uint256 maturity, address lender)
        external
        nonReentrant
        onlyParticipant
        returns (uint256 repoId)
    {
        if (!isCollateral[collateralAsset]) revert NotCollateral(collateralAsset);
        if (collateralAmt == 0 || cashAmt == 0) revert ZeroAmount();
        if (collateralAmt > type(uint96).max || cashAmt > type(uint96).max) revert AmountTooLarge();
        CreditLine memory line = creditLineOf[lender];
        if (line.availableCash < cashAmt) revert InsufficientCreditLine();
        if (maturity <= block.timestamp || maturity > block.timestamp + line.maxTenorSecs || maturity > type(uint32).max) {
            revert BadMaturity();
        }

        // Let's check the margin rule with the median price (reverts if the breaker is tripped)
        uint256 priceWad = oracle.getPrice(collateralAsset);
        (uint256 haircutWad,,,,) = margin.requiredHaircut(collateralAsset, block.timestamp);
        uint256 haircutAdjustedWad = FPM.mulWad(FPM.mulWad(collateralAmt, priceWad), WAD - haircutWad);
        uint256 cashWad = cashAmt * cashToWadScale;
        if (haircutAdjustedWad < cashWad) revert UnderMargined(haircutAdjustedWad, cashWad);

        repoId = nextRepoId++;
        repos[repoId] = Repo({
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

        // Finally, both legs move in the same transaction: delivery versus payment
        IERC20(collateralAsset).safeTransferFrom(msg.sender, address(this), collateralAmt);
        cashToken.safeTransferFrom(lender, msg.sender, cashAmt);
        emit RepoOpened(repoId, msg.sender, lender, collateralAsset, collateralAmt, cashAmt, maturity, haircutWad);
    }

    /// @notice Atomic repurchase: cash plus interest to the lender, collateral back to the borrower
    /// @dev Works in Healthy, Called and InAuction states. Never needs the oracle, so the breaker can't block it.
    function closeRepo(uint256 repoId) external nonReentrant {
        Repo storage repo = repos[repoId];
        if (msg.sender != repo.borrower) revert NotBorrower();
        RepoState currentState = repo.state;
        if (currentState == RepoState.None || currentState == RepoState.Closed) revert BadState(currentState);

        uint256 debtCash = debtOf(repoId);
        uint256 collateralBack = repo.collateralAmt;
        address collateralAsset = repo.collateralAsset;
        repo.debtPrincipal = 0;
        repo.collateralAmt = 0;
        repo.state = RepoState.Closed;
        escrowedOf[collateralAsset] -= collateralBack;

        cashToken.safeTransferFrom(msg.sender, repo.lender, debtCash);
        IERC20(collateralAsset).safeTransfer(msg.sender, collateralBack);
        emit RepoClosed(repoId, debtCash, collateralBack);
    }

    /// @notice Partial repayment (one of the two ways to cure a margin call). No oracle needed.
    function repay(uint256 repoId, uint256 amountCash) external nonReentrant {
        Repo storage repo = repos[repoId];
        if (msg.sender != repo.borrower) revert NotBorrower();
        RepoState currentState = repo.state;
        if (currentState == RepoState.None || currentState == RepoState.Closed) revert BadState(currentState);
        uint256 debtCash = debtOf(repoId);
        if (amountCash == 0 || amountCash >= debtCash) revert AmountTooLarge();
        _resetDebt(repo, debtCash - amountCash);
        cashToken.safeTransferFrom(msg.sender, repo.lender, amountCash);
        emit DebtRepaid(repoId, amountCash, debtCash - amountCash);
    }

    /// @notice Swap collateral atomically if the new collateral passes the haircut check
    function substituteCollateral(uint256 repoId, address newAsset, uint256 newAmt) external nonReentrant {
        Repo storage repo = repos[repoId];
        if (msg.sender != repo.borrower) revert NotBorrower();
        if (repo.state != RepoState.Healthy) revert BadState(repo.state);
        if (!isCollateral[newAsset]) revert NotCollateral(newAsset);
        if (newAmt == 0) revert ZeroAmount();
        if (newAmt > type(uint96).max) revert AmountTooLarge();

        uint256 priceWad = oracle.getPrice(newAsset);
        (uint256 haircutWad,,,,) = margin.requiredHaircut(newAsset, block.timestamp);
        uint256 haircutAdjustedWad = FPM.mulWad(FPM.mulWad(newAmt, priceWad), WAD - haircutWad);
        uint256 debtWad = debtOf(repoId) * cashToWadScale;
        if (haircutAdjustedWad < debtWad) revert UnderMargined(haircutAdjustedWad, debtWad);

        address oldAsset = repo.collateralAsset;
        uint256 oldAmt = repo.collateralAmt;
        repo.collateralAsset = newAsset;
        repo.collateralAmt = uint96(newAmt);
        escrowedOf[oldAsset] -= oldAmt;
        escrowedOf[newAsset] += newAmt;

        IERC20(newAsset).safeTransferFrom(msg.sender, address(this), newAmt);
        IERC20(oldAsset).safeTransfer(msg.sender, oldAmt);
        emit CollateralSubstituted(repoId, oldAsset, oldAmt, newAsset, newAmt);
    }

    /// @notice Top up a position. This is how a borrower cures a margin call. No oracle needed.
    function addCollateral(uint256 repoId, uint256 amount) external nonReentrant {
        Repo storage repo = repos[repoId];
        RepoState currentState = repo.state;
        if (currentState == RepoState.None || currentState == RepoState.Closed) revert BadState(currentState);
        if (amount == 0) revert ZeroAmount();
        uint256 newCollateralAmt = uint256(repo.collateralAmt) + amount;
        if (newCollateralAmt > type(uint96).max) revert AmountTooLarge();
        repo.collateralAmt = uint96(newCollateralAmt);
        escrowedOf[repo.collateralAsset] += amount;
        IERC20(repo.collateralAsset).safeTransferFrom(msg.sender, address(this), amount);
        emit CollateralAdded(repoId, amount, newCollateralAmt);
    }

    /// @notice Withdraw collateral above the requirement, if the repo stays healthy
    function withdrawExcess(uint256 repoId, uint256 amount) external nonReentrant {
        Repo storage repo = repos[repoId];
        if (msg.sender != repo.borrower) revert NotBorrower();
        if (repo.state != RepoState.Healthy) revert BadState(repo.state);
        if (amount == 0 || amount >= repo.collateralAmt) revert AmountTooLarge();

        uint256 remainingAmt = uint256(repo.collateralAmt) - amount;
        uint256 priceWad = oracle.getPrice(repo.collateralAsset);
        (uint256 haircutWad,,,,) = margin.requiredHaircut(repo.collateralAsset, block.timestamp);
        uint256 haircutAdjustedWad = FPM.mulWad(FPM.mulWad(remainingAmt, priceWad), WAD - haircutWad);
        uint256 debtWad = debtOf(repoId) * cashToWadScale;
        if (haircutAdjustedWad < debtWad) revert UnderMargined(haircutAdjustedWad, debtWad);

        repo.collateralAmt = uint96(remainingAmt);
        escrowedOf[repo.collateralAsset] -= amount;
        IERC20(repo.collateralAsset).safeTransfer(msg.sender, amount);
        emit ExcessWithdrawn(repoId, amount, remainingAmt);
    }

    // --------------------------------------------------------------------------
    // Views
    // --------------------------------------------------------------------------

    /// @notice Debt today: principal plus simple interest since the last reset
    function debtOf(uint256 repoId) public view returns (uint256 debtCash) {
        Repo storage repo = repos[repoId];
        uint256 principal = repo.debtPrincipal;
        if (principal == 0) return 0;
        uint256 elapsedSecs = block.timestamp - repo.accrualStart;
        uint256 interestCash = principal * repo.rateBps * elapsedSecs / (10_000 * 365 days);
        return principal + interestCash;
    }

    /// @notice Collateral value, required value, health factor (1e18 = exactly at the line) and state
    /// @return collateralValueWad  collateral * median price
    /// @return requiredValueWad    debt / (1 - haircut), the value needed to be exactly healthy
    /// @return healthWad           collateral * price * (1 - haircut) / debt
    /// @return state               Healthy, Called, InAuction or Closed
    /// @return debtCash            debt in cash-token units
    /// @return priceOk             false if the oracle breaker is tripped (values use the raw median)
    function healthOf(uint256 repoId)
        public
        view
        returns (uint256 collateralValueWad, uint256 requiredValueWad, uint256 healthWad, RepoState state, uint256 debtCash, bool priceOk)
    {
        Repo storage repo = repos[repoId];
        state = repo.state;
        debtCash = debtOf(repoId);
        if (state == RepoState.None || state == RepoState.Closed) return (0, 0, 0, state, debtCash, true);
        uint256 priceWad;
        (priceWad, priceOk) = oracle.tryGetPrice(repo.collateralAsset);
        (uint256 haircutWad,,,,) = margin.requiredHaircut(repo.collateralAsset, block.timestamp);
        collateralValueWad = FPM.mulWad(repo.collateralAmt, priceWad);
        uint256 debtWad = debtCash * cashToWadScale;
        requiredValueWad = FPM.divWad(debtWad, WAD - haircutWad);
        healthWad = debtWad == 0 ? type(uint256).max : FPM.divWad(FPM.mulWad(collateralValueWad, WAD - haircutWad), debtWad);
    }

    function repoParties(uint256 repoId)
        external
        view
        returns (address borrower, address lender, address collateralAsset, uint256 collateralAmt)
    {
        Repo storage repo = repos[repoId];
        return (repo.borrower, repo.lender, repo.collateralAsset, repo.collateralAmt);
    }

    // --------------------------------------------------------------------------
    // Hooks for the liquidator only
    // --------------------------------------------------------------------------

    function setStateByLiquidator(uint256 repoId, RepoState newState) external onlyLiquidator {
        repos[repoId].state = newState;
        emit RepoStateChanged(repoId, newState);
    }

    /// @notice Hand sold collateral to the auction buyer and reduce the debt by what the lender received
    function settleSaleByLiquidator(uint256 repoId, uint256 unitsSold, address buyer, uint256 debtRepaidCash)
        external
        onlyLiquidator
        nonReentrant
    {
        Repo storage repo = repos[repoId];
        repo.collateralAmt -= uint96(unitsSold);
        escrowedOf[repo.collateralAsset] -= unitsSold;
        uint256 debtCash = debtOf(repoId);
        _resetDebt(repo, debtRepaidCash >= debtCash ? 0 : debtCash - debtRepaidCash);
        IERC20(repo.collateralAsset).safeTransfer(buyer, unitsSold);
        emit AuctionSaleSettled(repoId, unitsSold, buyer, debtRepaidCash);
    }

    /// @notice After an auction: return leftover collateral if the debt is paid, or write off bad debt if collateral ran out
    function closeAfterAuctionByLiquidator(uint256 repoId) external onlyLiquidator nonReentrant returns (uint256 badDebtCash) {
        Repo storage repo = repos[repoId];
        uint256 leftoverCollateral = repo.collateralAmt;
        badDebtCash = debtOf(repoId);
        repo.debtPrincipal = 0;
        repo.collateralAmt = 0;
        repo.state = RepoState.Closed;
        escrowedOf[repo.collateralAsset] -= leftoverCollateral;
        if (leftoverCollateral > 0) IERC20(repo.collateralAsset).safeTransfer(repo.borrower, leftoverCollateral);
        emit RepoClosed(repoId, 0, leftoverCollateral);
    }

    function _resetDebt(Repo storage repo, uint256 newDebtCash) internal {
        repo.debtPrincipal = uint96(newDebtCash);
        repo.accrualStart = uint32(block.timestamp);
    }
}
