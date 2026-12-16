// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: CascadeSimulator.cpp
// ==========================================================================
#include "CascadeSimulator.hpp"
#include "PathModels.hpp"
#include <algorithm>
#include <cmath>
#include <random>
#include <vector>

CascadeSimulator::CascadeSimulator(int agentCount, double shockLog, double recoveryLog, double impactPerBook, std::uint64_t seed)
    : borrowerCount(agentCount), crashLogLevel(shockLog), recoveryLogLevel(recoveryLog), impactCoefficient(impactPerBook), randomSeed(seed) {}

CascadeResult CascadeSimulator::run(bool usePlimsollRules) const {
    // Let's build one 7-day path in 15-minute steps: calm 2 days, crash over 1 day, partial recovery over 3 days
    const int stepCount = 672;
    const double stepYears = 0.25 / 8760.0;
    const double zValue = inverseNormalCdf(0.995);
    std::mt19937_64 randomEngine(randomSeed);
    std::normal_distribution<double> standardNormal(0.0, 1.0);
    std::uniform_real_distribution<double> uniformDraw(0.0, 1.0);
    std::vector<double> exogenousLog(stepCount + 1, 0.0);
    double noiseLevel = 0.0;
    for (int step = 1; step <= stepCount; ++step) {
        const double hour = step * 0.25;
        double shapeLevel = 0.0;
        if (hour > 48 && hour <= 72) shapeLevel = crashLogLevel * (hour - 48) / 24.0;
        else if (hour > 72 && hour <= 144) shapeLevel = crashLogLevel + (recoveryLogLevel - crashLogLevel) * (hour - 72) / 72.0;
        else if (hour > 144) shapeLevel = recoveryLogLevel;
        const double stepSigma = (hour > 48 && hour < 96 ? 2.5 : 1.0) * 0.55;
        noiseLevel += stepSigma * std::sqrt(stepYears) * standardNormal(randomEngine);
        exogenousLog[step] = shapeLevel + noiseLevel;
    }

    // So, borrowers use 55% to 95% of the loan their rule allows on day 0
    const double floorSigma = 0.80 * 1.08;
    const double plimsollHaircut = 1.0 - std::exp(-zValue * floorSigma * std::sqrt(5.0 / 8760.0));
    std::vector<double> utilization(borrowerCount), collateralUnits(borrowerCount), debtValue(borrowerCount);
    std::vector<int> calledAtStep(borrowerCount, -1);
    std::vector<bool> willCure(borrowerCount), everSold(borrowerCount, false);
    for (int agent = 0; agent < borrowerCount; ++agent) {
        utilization[agent] = 0.55 + 0.40 * uniformDraw(randomEngine);
        willCure[agent] = uniformDraw(randomEngine) < 0.5;
        collateralUnits[agent] = 1.0;
        const double openHaircut = usePlimsollRules ? plimsollHaircut : 1.0 - std::exp(-zValue * 0.55 * std::sqrt(1.0 / 8760.0));
        debtValue[agent] = utilization[agent] * (1.0 - openHaircut);
    }

    double ewmaVariance = 0.55 * 0.55 * stepYears, impactLevel = 0.0, troughPrice = 1.0, previousPrice = 1.0, sigmaEff = floorSigma;
    for (int step = 1; step <= stepCount; ++step) {
        const double marketPrice = std::exp(exogenousLog[step] - impactLevel);
        troughPrice = std::min(troughPrice, marketPrice);
        const double logReturn = std::log(marketPrice / previousPrice);
        previousPrice = marketPrice;
        ewmaVariance = 0.97 * ewmaVariance + 0.03 * logReturn * logReturn;
        const double sigmaEwma = std::sqrt(ewmaVariance / stepYears);
        double haircutNow;
        if (usePlimsollRules) {
            sigmaEff = std::min(std::max(sigmaEwma, floorSigma), sigmaEff * std::pow(1.25, 0.25 / 24.0));
            haircutNow = 1.0 - std::exp(-zValue * sigmaEff * std::sqrt(5.0 / 8760.0));
        } else {
            haircutNow = 1.0 - std::exp(-zValue * sigmaEwma * std::sqrt(1.0 / 8760.0));
        }
        double soldValue = 0.0;
        for (int agent = 0; agent < borrowerCount; ++agent) {
            if (collateralUnits[agent] <= 0.0 || debtValue[agent] <= 0.0) continue;
            const double healthFactor = collateralUnits[agent] * marketPrice * (1.0 - haircutNow) / debtValue[agent];
            if (!usePlimsollRules) {
                if (healthFactor < 1.0) {
                    // Naive: sell everything right now
                    soldValue += collateralUnits[agent] * marketPrice;
                    collateralUnits[agent] = 0.0;
                    everSold[agent] = true;
                }
                continue;
            }
            if (calledAtStep[agent] < 0 && healthFactor < 1.0) calledAtStep[agent] = step;
            if (calledAtStep[agent] >= 0 && healthFactor >= 1.0) calledAtStep[agent] = -1;
            const bool windowOver = calledAtStep[agent] >= 0 && step - calledAtStep[agent] >= 16;
            if (calledAtStep[agent] >= 0 && willCure[agent] && step - calledAtStep[agent] >= 4) {
                collateralUnits[agent] *= 1.25 / std::max(healthFactor, 0.01);
                calledAtStep[agent] = -1;
            } else if (windowOver) {
                // PLIMSOLL: sell just enough to restore health 1.25
                const double haircutPrice = marketPrice * (1.0 - haircutNow);
                const double unitsToSell = std::min(collateralUnits[agent],
                    std::max(0.0, (1.25 * debtValue[agent] - collateralUnits[agent] * haircutPrice) / (1.25 * marketPrice * 0.98 - haircutPrice)));
                soldValue += unitsToSell * marketPrice;
                collateralUnits[agent] -= unitsToSell;
                debtValue[agent] = std::max(0.0, debtValue[agent] - unitsToSell * marketPrice * 0.98);
                everSold[agent] = true;
                calledAtStep[agent] = -1;
            }
        }
        impactLevel = impactLevel * std::exp(-0.25 / 12.0) + impactCoefficient * soldValue / borrowerCount;
    }

    // Finally, count liquidations that the recovery would have made unnecessary
    const double endPrice = std::exp(exogenousLog[stepCount]);
    int soldCount = 0, unnecessaryCount = 0;
    for (int agent = 0; agent < borrowerCount; ++agent) {
        if (!everSold[agent]) continue;
        ++soldCount;
        if (endPrice >= utilization[agent] * (1.0 - (usePlimsollRules ? plimsollHaircut : 0.015))) ++unnecessaryCount;
    }
    return {static_cast<double>(soldCount) / borrowerCount, static_cast<double>(unnecessaryCount) / borrowerCount, troughPrice};
}
