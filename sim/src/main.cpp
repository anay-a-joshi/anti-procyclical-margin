// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: main.cpp
// So, one entry point:
//   ./plimsoll_sim --stage breach  --config config.ini   breach probability by model and window
//   ./plimsoll_sim --stage floor   --config config.ini   calibrate the volatility floor
//   ./plimsoll_sim --stage cascade --config config.ini   naive vs PLIMSOLL cascade
//   ./plimsoll_sim --stage all     --config config.ini
// Results go to results/*.csv
// ==========================================================================
#include "CascadeSimulator.hpp"
#include "ConfigFile.hpp"
#include "MonteCarloEngine.hpp"
#include <chrono>
#include <cmath>
#include <cstdio>
#include <fstream>
#include <memory>
#include <string>
#include <vector>

static void printBanner(int taskNumber, const std::string& title) {
    std::printf("\n******************** TASK %d: %s ********************\n", taskNumber, title.c_str());
}

static double runBreachStage(const ConfigFile& settings, const MonteCarloEngine& engine, const std::string& resultsFolder) {
    printBanner(1, "Breach Probability By Model And Window");
    const double epsilon = settings.getDouble("epsilon", 0.01);
    const double calmSigma = settings.getDouble("calm_sigma", 0.55);
    const double zValue = inverseNormalCdf(1.0 - epsilon / 2.0);
    const int stepCount = static_cast<int>(settings.getLong("steps", 1000));
    std::vector<std::unique_ptr<PricePathModel>> models;
    models.emplace_back(new GbmModel(calmSigma));
    models.emplace_back(new MertonJumpModel(calmSigma, settings.getDouble("merton_lambda", 12), settings.getDouble("merton_mu_jump", -0.08), settings.getDouble("merton_sigma_jump", 0.10)));
    models.emplace_back(new HestonModel(calmSigma * calmSigma, settings.getDouble("heston_theta", 0.5625), settings.getDouble("heston_kappa", 3.0), settings.getDouble("heston_xi", 2.0), settings.getDouble("heston_rho", -0.6)));

    std::ofstream csvOut(resultsFolder + "/breach_probability_cpp.csv");
    csvOut << "window_hours,model,haircut_pct,closed_form_pct,closed_form_discrete_pct,mc_breach_pct,mc_std_err_pct,required_haircut_pct,sigma_needed\n";
    double worstFiveHourMultiplier = 0.0;
    int stepNumber = 0;
    for (double windowHours : settings.getList("windows_hours")) {
        const double windowYears = windowHours / 8760.0;
        const double logHaircut = zValue * calmSigma * std::sqrt(windowYears);
        for (const auto& model : models) {
            const auto startClock = std::chrono::steady_clock::now();
            const BreachEstimate estimate = engine.estimateBreach(*model, windowYears, logHaircut, epsilon);
            const double secondsTaken = std::chrono::duration<double>(std::chrono::steady_clock::now() - startClock).count();
            const double sigmaNeeded = estimate.requiredLogHaircut / (zValue * std::sqrt(windowYears));
            if (windowHours == 5.0) worstFiveHourMultiplier = std::max(worstFiveHourMultiplier, sigmaNeeded / calmSigma);
            std::printf("Step-Number %d: Window %.0f Hours, Model %s\n", ++stepNumber, windowHours, model->modelName().c_str());
            std::printf("  closed form breach = %.6f\n", 100.0 * closedFormBreach(logHaircut, calmSigma, windowYears));
            std::printf("  discrete monitoring breach = %.6f\n", 100.0 * discreteMonitoringBreach(logHaircut, calmSigma, windowYears, stepCount));
            std::printf("  monte carlo breach = %.6f (std err %.6f)\n", 100.0 * estimate.breachProbability, 100.0 * estimate.standardError);
            std::printf("  sigma needed = %.6f\n", sigmaNeeded);
            std::printf("  seconds = %.6f\n", secondsTaken);
            csvOut << windowHours << "," << model->modelName() << "," << 100.0 * (1.0 - std::exp(-logHaircut)) << ","
                   << 100.0 * closedFormBreach(logHaircut, calmSigma, windowYears) << ","
                   << 100.0 * discreteMonitoringBreach(logHaircut, calmSigma, windowYears, stepCount) << ","
                   << 100.0 * estimate.breachProbability << "," << 100.0 * estimate.standardError << ","
                   << 100.0 * (1.0 - std::exp(-estimate.requiredLogHaircut)) << "," << sigmaNeeded << "\n";
        }
    }
    std::printf("Final Conclusion: Worst-Model Volatility Multiplier At 5 Hours = %.6f\n", worstFiveHourMultiplier);
    return worstFiveHourMultiplier;
}

static void runFloorStage(const ConfigFile& settings, double jumpMultiplier, const std::string& resultsFolder) {
    printBanner(2, "Calibrate The Anti-Procyclical Floor");
    const double longRunSigma = settings.getDouble("long_run_sigma", 0.80);
    const double floorSigma = longRunSigma * jumpMultiplier;
    const double zValue = inverseNormalCdf(1.0 - settings.getDouble("epsilon", 0.01) / 2.0);
    const double flooredHaircut = 1.0 - std::exp(-zValue * floorSigma * std::sqrt(5.0 / 8760.0));
    std::printf("Step-Number 1: Floor\n");
    std::printf("  long run sigma = %.6f\n", longRunSigma);
    std::printf("  jump multiplier = %.6f\n", jumpMultiplier);
    std::printf("  sigma floor = %.6f\n", floorSigma);
    std::printf("  calm-market haircut with floor = %.6f\n", flooredHaircut);
    std::ofstream csvOut(resultsFolder + "/floor_calibration_cpp.csv");
    csvOut << "long_run_sigma,jump_multiplier,sigma_floor,haircut_5h\n" << longRunSigma << "," << jumpMultiplier << "," << floorSigma << "," << flooredHaircut << "\n";
    std::printf("Final Conclusion: Sigma Floor = %.6f\n", floorSigma);
}

static void runCascadeStage(const ConfigFile& settings, const std::string& resultsFolder) {
    printBanner(3, "Naive Versus Plimsoll Cascade");
    const int runCount = static_cast<int>(settings.getLong("cascade_runs", 40));
    double naiveForced = 0, naiveUnnecessary = 0, mineForced = 0, mineUnnecessary = 0, naiveTrough = 0, mineTrough = 0;
    for (int run = 0; run < runCount; ++run) {
        CascadeSimulator simulator(static_cast<int>(settings.getLong("cascade_agents", 2000)), std::log(1.0 + settings.getDouble("cascade_shock", -0.35)),
                                   std::log(1.0 + settings.getDouble("cascade_recovery", -0.15)), settings.getDouble("cascade_impact", 0.15),
                                   settings.getLong("seed", 20261207) + run);
        const CascadeResult naiveResult = simulator.run(false);
        const CascadeResult mineResult = simulator.run(true);
        naiveForced += naiveResult.forcedLiquidationShare / runCount;
        naiveUnnecessary += naiveResult.unnecessaryShare / runCount;
        naiveTrough += naiveResult.troughPrice / runCount;
        mineForced += mineResult.forcedLiquidationShare / runCount;
        mineUnnecessary += mineResult.unnecessaryShare / runCount;
        mineTrough += mineResult.troughPrice / runCount;
    }
    std::printf("Step-Number 1: Naive Vault\n  forced liquidations pct = %.6f\n  unnecessary pct = %.6f\n  trough price = %.6f\n", 100 * naiveForced, 100 * naiveUnnecessary, naiveTrough);
    std::printf("Step-Number 2: Plimsoll\n  forced liquidations pct = %.6f\n  unnecessary pct = %.6f\n  trough price = %.6f\n", 100 * mineForced, 100 * mineUnnecessary, mineTrough);
    std::ofstream csvOut(resultsFolder + "/cascade_cpp.csv");
    csvOut << "rule,forced_liquidation_pct,unnecessary_pct,trough_price\n";
    csvOut << "naive," << 100 * naiveForced << "," << 100 * naiveUnnecessary << "," << naiveTrough << "\n";
    csvOut << "plimsoll," << 100 * mineForced << "," << 100 * mineUnnecessary << "," << mineTrough << "\n";
    std::printf("Final Conclusion: Plimsoll Cut Unnecessary Liquidations From %.6f To %.6f Percent\n", 100 * naiveUnnecessary, 100 * mineUnnecessary);
}

int main(int argc, char** argv) {
    std::string stageName = "all", configPath = "config.ini", resultsFolder = "results";
    for (int argIndex = 1; argIndex + 1 < argc; argIndex += 2) {
        const std::string flag = argv[argIndex];
        if (flag == "--stage") stageName = argv[argIndex + 1];
        else if (flag == "--config") configPath = argv[argIndex + 1];
        else if (flag == "--out") resultsFolder = argv[argIndex + 1];
    }
    try {
        const ConfigFile settings(configPath);
        const MonteCarloEngine engine(settings.getLong("paths", 200000), static_cast<int>(settings.getLong("steps", 1000)),
                                      static_cast<unsigned>(settings.getLong("threads", 0)), static_cast<std::uint64_t>(settings.getLong("seed", 20261207)));
        double jumpMultiplier = 1.08;
        if (stageName == "breach" || stageName == "all" || stageName == "floor") jumpMultiplier = runBreachStage(settings, engine, resultsFolder);
        if (stageName == "floor" || stageName == "all") runFloorStage(settings, jumpMultiplier, resultsFolder);
        if (stageName == "cascade" || stageName == "all") runCascadeStage(settings, resultsFolder);
    } catch (const std::exception& error) {
        std::printf("%s\n", error.what());
        return 1;
    }
    return 0;
}
