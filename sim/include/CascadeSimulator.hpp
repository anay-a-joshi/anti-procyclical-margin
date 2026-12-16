// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: CascadeSimulator.hpp
// So, a simplified agent-based cascade: many leveraged borrowers, forced sales
// push the price down (impact), and that can trigger more forced sales.
// Naive rule: spot-vol haircut, instant full liquidation.
// PLIMSOLL rule: floored haircut, 4-hour cure window, partial sales.
// ==========================================================================
#pragma once
#include <cstdint>

struct CascadeResult {
    double forcedLiquidationShare; // share of borrowers force-sold at least once
    double unnecessaryShare; // force-sold, but would have covered the debt at the end
    double troughPrice; // lowest price reached, including impact
};

class CascadeSimulator {
public:
    CascadeSimulator(int agentCount, double shockLog, double recoveryLog, double impactPerBook, std::uint64_t seed);
    CascadeResult run(bool usePlimsollRules) const;

private:
    int borrowerCount;
    double crashLogLevel, recoveryLogLevel, impactCoefficient;
    std::uint64_t randomSeed;
};
