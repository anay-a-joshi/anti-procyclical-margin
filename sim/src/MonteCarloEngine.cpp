// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: MonteCarloEngine.cpp
// ==========================================================================
#include "MonteCarloEngine.hpp"
#include <algorithm>
#include <cmath>
#include <thread>

MonteCarloEngine::MonteCarloEngine(long pathCount, int stepCount, unsigned threadCount, std::uint64_t baseSeed)
    : totalPaths(pathCount), stepsPerPath(stepCount), seedBase(baseSeed) {
    workerThreads = threadCount == 0 ? std::max(1u, std::thread::hardware_concurrency()) : threadCount;
}

std::vector<double> MonteCarloEngine::simulateMinimums(const PricePathModel& model, double windowYears) const {
    // Let's split the paths across threads; each thread owns a slice and its own seeded engine
    std::vector<double> pathMinimums(totalPaths);
    std::vector<std::thread> workers;
    const long sliceSize = (totalPaths + workerThreads - 1) / workerThreads;
    for (unsigned workerIndex = 0; workerIndex < workerThreads; ++workerIndex) {
        const long sliceStart = workerIndex * sliceSize;
        const long sliceEnd = std::min(totalPaths, sliceStart + sliceSize);
        if (sliceStart >= sliceEnd) break;
        workers.emplace_back([&, sliceStart, sliceEnd, workerIndex]() {
            std::mt19937_64 randomEngine(seedBase + 7919ULL * (workerIndex + 1));
            for (long pathIndex = sliceStart; pathIndex < sliceEnd; ++pathIndex) {
                pathMinimums[pathIndex] = model.simulateRunningMinimum(randomEngine, windowYears, stepsPerPath);
            }
        });
    }
    for (auto& worker : workers) worker.join();
    return pathMinimums;
}

BreachEstimate MonteCarloEngine::estimateBreach(const PricePathModel& model, double windowYears, double logHaircut, double epsilon) const {
    std::vector<double> pathMinimums = simulateMinimums(model, windowYears);
    const long breachCount = std::count_if(pathMinimums.begin(), pathMinimums.end(), [&](double m) { return m <= -logHaircut; });
    const double breachProbability = static_cast<double>(breachCount) / totalPaths;
    // So, the required h is minus the epsilon-quantile of the path minimum
    const long quantileIndex = static_cast<long>(epsilon * totalPaths);
    std::nth_element(pathMinimums.begin(), pathMinimums.begin() + quantileIndex, pathMinimums.end());
    return {breachProbability, std::sqrt(breachProbability * (1.0 - breachProbability) / totalPaths), -pathMinimums[quantileIndex]};
}

double closedFormBreach(double logHaircut, double sigmaAnnual, double windowYears) {
    return 2.0 * normalCdf(-logHaircut / (sigmaAnnual * std::sqrt(windowYears)));
}

double discreteMonitoringBreach(double logHaircut, double sigmaAnnual, double windowYears, int stepCount) {
    const double barrierShift = 0.5826 * sigmaAnnual * std::sqrt(windowYears / stepCount);
    return 2.0 * normalCdf(-(logHaircut + barrierShift) / (sigmaAnnual * std::sqrt(windowYears)));
}
