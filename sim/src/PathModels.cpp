// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: PathModels.cpp
// ==========================================================================
#include "PathModels.hpp"
#include <algorithm>
#include <cmath>

double GbmModel::simulateRunningMinimum(std::mt19937_64& randomEngine, double windowYears, int stepCount) const {
    // So, driftless log-price: over hours the drift is negligible next to sigma * sqrt(T)
    std::normal_distribution<double> standardNormal(0.0, 1.0);
    const double stepShock = diffusionSigma * std::sqrt(windowYears / stepCount);
    double logPrice = 0.0, runningMinimum = 0.0;
    for (int step = 0; step < stepCount; ++step) {
        logPrice += stepShock * standardNormal(randomEngine);
        runningMinimum = std::min(runningMinimum, logPrice);
    }
    return runningMinimum;
}

double MertonJumpModel::simulateRunningMinimum(std::mt19937_64& randomEngine, double windowYears, int stepCount) const {
    // Let's add crash-style jumps on top of the same diffusion
    std::normal_distribution<double> standardNormal(0.0, 1.0);
    const double stepYears = windowYears / stepCount;
    std::poisson_distribution<int> jumpCounter(jumpIntensity * stepYears);
    const double stepShock = diffusionSigma * std::sqrt(stepYears);
    double logPrice = 0.0, runningMinimum = 0.0;
    for (int step = 0; step < stepCount; ++step) {
        logPrice += stepShock * standardNormal(randomEngine);
        const int jumpsThisStep = jumpCounter(randomEngine);
        if (jumpsThisStep > 0) {
            logPrice += jumpMean * jumpsThisStep + jumpStdDev * std::sqrt(static_cast<double>(jumpsThisStep)) * standardNormal(randomEngine);
        }
        runningMinimum = std::min(runningMinimum, logPrice);
    }
    return runningMinimum;
}

double HestonModel::simulateRunningMinimum(std::mt19937_64& randomEngine, double windowYears, int stepCount) const {
    // Now I will use full-truncation Euler, with the leverage correlation rho
    std::normal_distribution<double> standardNormal(0.0, 1.0);
    const double stepYears = windowYears / stepCount;
    const double rhoComplement = std::sqrt(1.0 - rhoCorrelation * rhoCorrelation);
    double logPrice = 0.0, runningMinimum = 0.0, variance = initialVariance;
    for (int step = 0; step < stepCount; ++step) {
        const double priceShock = standardNormal(randomEngine);
        const double volShock = rhoCorrelation * priceShock + rhoComplement * standardNormal(randomEngine);
        const double positiveVariance = std::max(variance, 0.0);
        logPrice += std::sqrt(positiveVariance * stepYears) * priceShock;
        variance += kappaSpeed * (thetaVariance - positiveVariance) * stepYears + xiVolOfVol * std::sqrt(positiveVariance * stepYears) * volShock;
        runningMinimum = std::min(runningMinimum, logPrice);
    }
    return runningMinimum;
}

double normalCdf(double xValue) { return 0.5 * std::erfc(-xValue / std::sqrt(2.0)); }

double inverseNormalCdf(double probability) {
    // Finally, Acklam's rational approximation (relative error about 1e-9)
    static const double a[] = {-3.969683028665376e+01, 2.209460984245205e+02, -2.759285104469687e+02, 1.383577518672690e+02, -3.066479806614716e+01, 2.506628277459239e+00};
    static const double b[] = {-5.447609879822406e+01, 1.615858368580409e+02, -1.556989798598866e+02, 6.680131188771972e+01, -1.328068155288572e+01};
    static const double c[] = {-7.784894002430293e-03, -3.223964580411365e-01, -2.400758277161838e+00, -2.549732539343734e+00, 4.374664141464968e+00, 2.938163982698783e+00};
    static const double d[] = {7.784695709041462e-03, 3.224671290700398e-01, 2.445134137142996e+00, 3.754408661907416e+00};
    const double lowTail = 0.02425;
    if (probability < lowTail) {
        const double q = std::sqrt(-2.0 * std::log(probability));
        return (((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1.0);
    }
    if (probability <= 1.0 - lowTail) {
        const double q = probability - 0.5, r = q * q;
        return (((((a[0] * r + a[1]) * r + a[2]) * r + a[3]) * r + a[4]) * r + a[5]) * q / (((((b[0] * r + b[1]) * r + b[2]) * r + b[3]) * r + b[4]) * r + 1.0);
    }
    const double q = std::sqrt(-2.0 * std::log(1.0 - probability));
    return -(((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1.0);
}
