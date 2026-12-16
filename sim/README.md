# PLIMSOLL C++ Simulation

C++17 multithreaded Monte Carlo engine that checks the haircut formula and calibrates the volatility floor.

## Build and run
```bash
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build -j
./build/plimsoll_sim --stage all        # breach | floor | cascade | all
./build/plimsoll_sim_tests              # 4 unit tests
```
Settings are in `config.ini` (paths, steps, seed, threads). Results go to `results/*_cpp.csv`.

## What it does
- **breach:** probability that GBM, Merton (jumps) and Heston (stochastic vol) paths breach the haircut within the window, vs the closed form, with the Broadie, Glasserman and Kou discrete-monitoring correction
- **floor:** jump multiplier and σ_floor for the 5-hour ETH window
- **cascade:** simplified fire-sale cascade, naive rule vs PLIMSOLL (no insolvency guard)

### Thank You!
