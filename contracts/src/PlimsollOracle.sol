// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: PlimsollOracle.sol
// So, this is the price oracle: a median of 3 independent sources, with a
// deviation guard, a staleness check and a circuit breaker. In my opinion, no
// single venue should ever be able to set a collateral price (October 10, 2025).
// ==========================================================================

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {EIP712} from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {IAggregatorV3, ITwapSource} from "./interfaces/IPlimsoll.sol";

contract PlimsollOracle is Ownable, EIP712 {
    // --------------------------------------------------------------------------
    // Types, storage, events, errors
    // --------------------------------------------------------------------------

    /// @notice Where the 3 prices for one asset come from, and how fresh they must be
    struct SourceConfig {
        address referenceFeed; // Chainlink-style aggregator (source 1)
        address twapSource; // thin on-chain pool (source 3, the attack surface)
        uint32 referenceMaxAge; // seconds
        uint32 signedMaxAge; // seconds
        uint32 twapWindowSecs; // TWAP averaging window
        uint16 maxDeviationBps; // a source further than this from the median is ignored
    }

    /// @notice The latest EIP-712 signed price (source 2), packed in one slot
    struct SignedPrice {
        uint192 priceWad;
        uint64 timestamp;
    }

    bytes32 public constant PRICE_TYPEHASH = keccak256("PriceUpdate(address asset,uint256 price,uint256 timestamp)");

    mapping(address asset => SourceConfig) public sourceConfigOf;
    mapping(address asset => SignedPrice) public signedPriceOf;
    address public priceSigner;

    event SourcesConfigured(address indexed asset, SourceConfig config);
    event PriceSignerSet(address indexed signer);
    event SignedPricePushed(address indexed asset, uint256 priceWad, uint256 timestamp);

    error UnknownAsset(address asset);
    error BadSignature();
    error StaleOrFuturePrice();
    error OracleBreakerTripped(address asset);
    error BadConfig();

    constructor(address initialOwner, address initialSigner) Ownable(initialOwner) EIP712("PlimsollOracle", "1") {
        priceSigner = initialSigner;
        emit PriceSignerSet(initialSigner);
    }

    // --------------------------------------------------------------------------
    // Admin
    // --------------------------------------------------------------------------

    /// @notice Let's register the 3 sources for an asset
    function setSources(address asset, SourceConfig calldata newConfig) external onlyOwner {
        if (newConfig.maxDeviationBps == 0 || newConfig.maxDeviationBps > 5_000) revert BadConfig();
        sourceConfigOf[asset] = newConfig;
        emit SourcesConfigured(asset, newConfig);
    }

    function setPriceSigner(address newSigner) external onlyOwner {
        priceSigner = newSigner;
        emit PriceSignerSet(newSigner);
    }

    // --------------------------------------------------------------------------
    // Source 2: signed price feed
    // --------------------------------------------------------------------------

    /// @notice Accepts a price signed (EIP-712) by the authorized feed signer, the keeper on testnet
    /// @dev Anyone can relay the signed message; only the signature matters
    function pushSignedPrice(address asset, uint256 priceWad, uint256 timestamp, bytes calldata signature) external {
        if (sourceConfigOf[asset].maxDeviationBps == 0) revert UnknownAsset(asset);
        // So, no prices from the future and no replays of older prices
        if (timestamp > block.timestamp + 60 || timestamp <= signedPriceOf[asset].timestamp) revert StaleOrFuturePrice();
        bytes32 structHash = keccak256(abi.encode(PRICE_TYPEHASH, asset, priceWad, timestamp));
        address recoveredSigner = ECDSA.recover(_hashTypedDataV4(structHash), signature);
        if (recoveredSigner != priceSigner) revert BadSignature();
        signedPriceOf[asset] = SignedPrice(uint192(priceWad), uint64(timestamp));
        emit SignedPricePushed(asset, priceWad, timestamp);
    }

    /// @notice The EIP-712 digest a keeper signs, exposed so off-chain code can double-check it
    function priceDigest(address asset, uint256 priceWad, uint256 timestamp) external view returns (bytes32) {
        return _hashTypedDataV4(keccak256(abi.encode(PRICE_TYPEHASH, asset, priceWad, timestamp)));
    }

    // --------------------------------------------------------------------------
    // Reading the 3 sources
    // --------------------------------------------------------------------------

    /// @notice Each source's price, age and whether it was accepted, plus the breaker state
    /// @return sourcePrices    [reference, signed, twap] in WAD (0 if unavailable)
    /// @return sourceAges      seconds since each source updated (type(uint256).max if unavailable)
    /// @return sourceAccepted  true if the source was fresh and within the deviation guard
    /// @return medianPriceWad  the price the system would use
    /// @return breakerTripped  true if fewer than 2 fresh sources agree
    function oracleStatus(address asset)
        public
        view
        returns (
            uint256[3] memory sourcePrices,
            uint256[3] memory sourceAges,
            bool[3] memory sourceAccepted,
            uint256 medianPriceWad,
            bool breakerTripped
        )
    {
        SourceConfig memory cfg = sourceConfigOf[asset];
        if (cfg.maxDeviationBps == 0) revert UnknownAsset(asset);

        bool[3] memory isFresh;
        (sourcePrices[0], sourceAges[0], isFresh[0]) = _readReference(cfg);
        (sourcePrices[1], sourceAges[1], isFresh[1]) = _readSigned(asset, cfg);
        (sourcePrices[2], sourceAges[2], isFresh[2]) = _readTwap(cfg);

        // Now I will take the median of the fresh sources
        uint256 freshMedian = _medianOfSelected(sourcePrices, isFresh);
        if (freshMedian == 0) return (sourcePrices, sourceAges, sourceAccepted, 0, true);

        // So, the deviation guard: drop anything too far from the median
        uint256 acceptedCount;
        for (uint256 i; i < 3; ++i) {
            if (!isFresh[i]) continue;
            uint256 gap = sourcePrices[i] > freshMedian ? sourcePrices[i] - freshMedian : freshMedian - sourcePrices[i];
            if (gap * 10_000 <= freshMedian * cfg.maxDeviationBps) {
                sourceAccepted[i] = true;
                ++acceptedCount;
            }
        }
        // Finally, fewer than 2 agreeing sources trips the breaker
        if (acceptedCount < 2) return (sourcePrices, sourceAges, sourceAccepted, freshMedian, true);
        medianPriceWad = _medianOfSelected(sourcePrices, sourceAccepted);
        breakerTripped = false;
    }

    /// @notice Median of the accepted sources; reverts if the circuit breaker is tripped
    function getPrice(address asset) external view returns (uint256 priceWad) {
        (,,, uint256 medianPriceWad, bool breakerTripped) = oracleStatus(asset);
        if (breakerTripped) revert OracleBreakerTripped(asset);
        return medianPriceWad;
    }

    /// @notice Same as getPrice, but returns a flag instead of reverting
    function tryGetPrice(address asset) external view returns (uint256 priceWad, bool priceOk) {
        (,,, uint256 medianPriceWad, bool breakerTripped) = oracleStatus(asset);
        return (medianPriceWad, !breakerTripped && medianPriceWad > 0);
    }

    // --------------------------------------------------------------------------
    // Internal helpers
    // --------------------------------------------------------------------------

    function _readReference(SourceConfig memory cfg) internal view returns (uint256 priceWad, uint256 ageSecs, bool fresh) {
        ageSecs = type(uint256).max;
        if (cfg.referenceFeed == address(0)) return (0, ageSecs, false);
        try IAggregatorV3(cfg.referenceFeed).latestRoundData() returns (uint80, int256 answer, uint256, uint256 updatedAt, uint80) {
            if (answer <= 0 || updatedAt > block.timestamp) return (0, ageSecs, false);
            uint8 feedDecimals = IAggregatorV3(cfg.referenceFeed).decimals();
            priceWad = feedDecimals <= 18
                ? uint256(answer) * 10 ** (18 - feedDecimals)
                : uint256(answer) / 10 ** (feedDecimals - 18);
            ageSecs = block.timestamp - updatedAt;
            fresh = ageSecs <= cfg.referenceMaxAge;
        } catch {
            return (0, ageSecs, false);
        }
    }

    function _readSigned(address asset, SourceConfig memory cfg) internal view returns (uint256 priceWad, uint256 ageSecs, bool fresh) {
        SignedPrice memory latestSigned = signedPriceOf[asset];
        if (latestSigned.timestamp == 0 || latestSigned.timestamp > block.timestamp) return (0, type(uint256).max, false);
        priceWad = latestSigned.priceWad;
        ageSecs = block.timestamp - latestSigned.timestamp;
        fresh = priceWad > 0 && ageSecs <= cfg.signedMaxAge;
    }

    function _readTwap(SourceConfig memory cfg) internal view returns (uint256 priceWad, uint256 ageSecs, bool fresh) {
        if (cfg.twapSource == address(0)) return (0, type(uint256).max, false);
        try ITwapSource(cfg.twapSource).consult(cfg.twapWindowSecs) returns (uint256 twapPriceWad) {
            return (twapPriceWad, 0, twapPriceWad > 0);
        } catch {
            return (0, type(uint256).max, false);
        }
    }

    /// @dev Median of the selected entries: 3 -> middle, 2 -> average, 1 -> that value, 0 -> 0
    function _medianOfSelected(uint256[3] memory values, bool[3] memory selected) internal pure returns (uint256) {
        uint256[3] memory picked;
        uint256 count;
        for (uint256 i; i < 3; ++i) {
            if (selected[i]) picked[count++] = values[i];
        }
        if (count == 0) return 0;
        if (count == 1) return picked[0];
        if (count == 2) return (picked[0] + picked[1]) / 2;
        // So, sort 3 values with 3 compare-and-swaps
        if (picked[0] > picked[1]) (picked[0], picked[1]) = (picked[1], picked[0]);
        if (picked[1] > picked[2]) (picked[1], picked[2]) = (picked[2], picked[1]);
        if (picked[0] > picked[1]) (picked[0], picked[1]) = (picked[1], picked[0]);
        return picked[1];
    }
}
