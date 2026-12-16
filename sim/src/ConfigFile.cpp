// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: ConfigFile.cpp
// ==========================================================================
#include "ConfigFile.hpp"
#include <fstream>
#include <sstream>
#include <stdexcept>

static std::string trimSpaces(const std::string& rawText) {
    const auto firstChar = rawText.find_first_not_of(" \t\r\n");
    if (firstChar == std::string::npos) return "";
    const auto lastChar = rawText.find_last_not_of(" \t\r\n");
    return rawText.substr(firstChar, lastChar - firstChar + 1);
}

ConfigFile::ConfigFile(const std::string& configPath) {
    // Let's read every key = value line, skipping comments
    std::ifstream configStream(configPath);
    if (!configStream) throw std::runtime_error("Oops! Cannot open config file: " + configPath);
    std::string lineText;
    while (std::getline(configStream, lineText)) {
        lineText = trimSpaces(lineText);
        if (lineText.empty() || lineText[0] == '#') continue;
        const auto equalsAt = lineText.find('=');
        if (equalsAt == std::string::npos) continue;
        settingsByKey[trimSpaces(lineText.substr(0, equalsAt))] = trimSpaces(lineText.substr(equalsAt + 1));
    }
}

double ConfigFile::getDouble(const std::string& key, double fallback) const {
    const auto found = settingsByKey.find(key);
    return found == settingsByKey.end() ? fallback : std::stod(found->second);
}

long ConfigFile::getLong(const std::string& key, long fallback) const {
    const auto found = settingsByKey.find(key);
    return found == settingsByKey.end() ? fallback : std::stol(found->second);
}

std::vector<double> ConfigFile::getList(const std::string& key) const {
    std::vector<double> parsedValues;
    const auto found = settingsByKey.find(key);
    if (found == settingsByKey.end()) return parsedValues;
    std::stringstream listStream(found->second);
    std::string itemText;
    while (std::getline(listStream, itemText, ',')) parsedValues.push_back(std::stod(trimSpaces(itemText)));
    return parsedValues;
}
