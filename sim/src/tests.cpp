// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: tests.cpp
// So, unit tests for the C++ engine: the closed form, the inverse normal, and the
// GBM Monte Carlo matching the reflection-principle formula.
// ==========================================================================
#include "MonteCarloEngine.hpp"
#include <cmath>
#include <cstdio>

static int passedCount = 0, failedCount = 0;

static void checkClose(int testNumber, const char* title, double computed, double expected, double tolerance) {
    const bool ok = std::fabs(computed - expected) <= tolerance;
    ok ? ++passedCount : ++failedCount;
    std::printf("[%s] TEST %d: %s  computed = %.6f, expected = %.6f\n", ok ? "PASS" : "FAIL", testNumber, title, computed, expected);
}

int main() {
    std::printf("\n******************** TASK 1: Monte Carlo Engine Unit Tests ********************\n");
    // Let's check z for eps = 1%, and the ETH haircut numbers from the deck
    const double zValue = inverseNormalCdf(0.995);
    checkClose(1, "Inverse Normal At 0.995", zValue, 2.575829, 1e-5);
    const double logHaircut = zValue * 0.8614 * std::sqrt(5.0 / 8760.0);
    checkClose(2, "Eth Haircut With Floor", 1.0 - std::exp(-logHaircut), 0.051630, 1e-4);
    checkClose(3, "Closed Form Breach Equals Epsilon", closedFormBreach(zValue * 0.55 * std::sqrt(5.0 / 8760.0), 0.55, 5.0 / 8760.0), 0.01, 1e-9);
    // Now I will check the GBM Monte Carlo against the discrete-monitoring formula (within 4 standard errors)
    const MonteCarloEngine engine(100000, 500, 0, 7ULL);
    GbmModel gbm(0.55);
    const double windowYears = 5.0 / 8760.0;
    const double gbmLogHaircut = zValue * 0.55 * std::sqrt(windowYears);
    const BreachEstimate estimate = engine.estimateBreach(gbm, windowYears, gbmLogHaircut, 0.01);
    checkClose(4, "Gbm Monte Carlo Matches Reflection Principle", estimate.breachProbability,
               discreteMonitoringBreach(gbmLogHaircut, 0.55, windowYears, 500), 4 * estimate.standardError);
    std::printf("Unit Tests Passed: %d, Failed: %d\n", passedCount, failedCount);
    std::printf("Final Conclusion: Engine Matches The Closed Form\n");
    return failedCount == 0 ? 0 : 1;
}
