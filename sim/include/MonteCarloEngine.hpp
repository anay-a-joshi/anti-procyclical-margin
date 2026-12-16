// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: MonteCarloEngine.hpp
// So, a multithreaded Monte Carlo engine: it simulates path minimums in parallel
// (one seeded random engine per thread) and turns them into breach probabilities.
// ==========================================================================
#pragma once
#include "PathModels.hpp"
#include <cstdint>
#include <vector>

struct BreachEstimate {
    double breachProbability;
    double standardError;
    double requiredLogHaircut; // the h that would give exactly epsilon under this model
};

class MonteCarloEngine {
public:
    MonteCarloEngine(long pathCount, int stepCount, unsigned threadCount, std::uint64_t baseSeed);
    std::vector<double> simulateMinimums(const PricePathModel& model, double windowYears) const;
    BreachEstimate estimateBreach(const PricePathModel& model, double windowYears, double logHaircut, double epsilon) const;

private:
    long totalPaths;
    int stepsPerPath;
    unsigned workerThreads;
    std::uint64_t seedBase;
};

// The closed form from the reflection principle: P(min <= -h) = 2 * Phi(-h / (sigma * sqrt(T)))
double closedFormBreach(double logHaircut, double sigmaAnnual, double windowYears);
// Broadie-Glasserman-Kou: discrete monitoring shifts the barrier by 0.5826 * sigma * sqrt(dt)
double discreteMonitoringBreach(double logHaircut, double sigmaAnnual, double windowYears, int stepCount);
