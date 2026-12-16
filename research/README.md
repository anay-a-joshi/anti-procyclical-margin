# PLIMSOLL Research

## Setup
```bash
pip install numpy pandas scipy matplotlib requests
```

## Run
| Command | Output |
|---|---|
| `python margin_lab.py results data/vix.csv` | Monte Carlo, VIX procyclicality test, 4-scenario × 40-run stress replay (`results/a*.csv`) |
| `python real_data_replay.py --stage all` | Downloads Binance ETHUSDT 15-minute candles (Mar 2020, Oct 2025) and FRED DGS10, replays both rules on real paths (`results/real_*.csv`) |
| `python real_data_replay.py --stage replay --offline` | Re-run from the cached files in `data/raw/` |

All runs are seeded. Downloads are free and need no API key.

### Thank You!
