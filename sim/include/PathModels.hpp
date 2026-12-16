// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: PathModels.hpp
// So, three models for the log-price over the margin window. Each one returns the
// running MINIMUM of the log return, because the lender loses if the price is
// ever below the loan before the collateral can be sold.
// ==========================================================================
#pragma once
#include <random>
#include <string>

class PricePathModel {
public:
    virtual ~PricePathModel() = default;
    virtual std::string modelName() const = 0;
    virtual double simulateRunningMinimum(std::mt19937_64& randomEngine, double windowYears, int stepCount) const = 0;
};

class GbmModel : public PricePathModel {
public:
    explicit GbmModel(double sigmaAnnual) : diffusionSigma(sigmaAnnual) {}
    std::string modelName() const override { return "gbm"; }
    double simulateRunningMinimum(std::mt19937_64& randomEngine, double windowYears, int stepCount) const override;
private:
    double diffusionSigma;
};

class MertonJumpModel : public PricePathModel {
public:
    MertonJumpModel(double sigmaAnnual, double jumpsPerYear, double meanJump, double jumpSigma)
        : diffusionSigma(sigmaAnnual), jumpIntensity(jumpsPerYear), jumpMean(meanJump), jumpStdDev(jumpSigma) {}
    std::string modelName() const override { return "merton"; }
    double simulateRunningMinimum(std::mt19937_64& randomEngine, double windowYears, int stepCount) const override;
private:
    double diffusionSigma, jumpIntensity, jumpMean, jumpStdDev;
};

class HestonModel : public PricePathModel {
public:
    HestonModel(double startVariance, double longRunVariance, double meanReversion, double volOfVol, double correlation)
        : initialVariance(startVariance), thetaVariance(longRunVariance), kappaSpeed(meanReversion), xiVolOfVol(volOfVol), rhoCorrelation(correlation) {}
    std::string modelName() const override { return "heston"; }
    double simulateRunningMinimum(std::mt19937_64& randomEngine, double windowYears, int stepCount) const override;
private:
    double initialVariance, thetaVariance, kappaSpeed, xiVolOfVol, rhoCorrelation;
};

// Standard normal helpers used by the closed form
double normalCdf(double xValue);
double inverseNormalCdf(double probability);
