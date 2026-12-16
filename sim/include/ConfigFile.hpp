// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: ConfigFile.hpp
// So, a tiny key = value reader for config.ini
// ==========================================================================
#pragma once
#include <map>
#include <string>
#include <vector>

class ConfigFile {
public:
    explicit ConfigFile(const std::string& configPath);
    double getDouble(const std::string& key, double fallback) const;
    long getLong(const std::string& key, long fallback) const;
    std::vector<double> getList(const std::string& key) const;

private:
    std::map<std::string, std::string> settingsByKey;
};
