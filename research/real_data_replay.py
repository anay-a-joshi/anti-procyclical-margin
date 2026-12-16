# ==========================================================================
# Name: Anay A. Joshi
# Date: December 15, 2026
# Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
# File: real_data_replay.py
# So, this replays REAL market data through the same naive and PLIMSOLL rules:
#   - ETH/USDT 15-minute bars from Binance's free public archive
#     (March 2020 and October 2025 crash weeks)
#   - 10-year Treasury yields from FRED (March 2020, autumn 2022), turned into
#     tokenized T-note prices with duration 7
#   - a Treasury version of the procyclicality test (standard vs my haircut)
# Run on your own machine (it downloads free public data, no keys needed):
#   python real_data_replay.py --stage all
#   python real_data_replay.py --stage replay --offline    (reuse downloaded files)
# ==========================================================================

import argparse
import io
import json
import sys
import zipfile
from datetime import date, timedelta
from pathlib import Path

import numpy as np
import pandas as pd

RESEARCH_FOLDER = Path(__file__).resolve().parent
RAW_FOLDER = RESEARCH_FOLDER / "data" / "raw"
RESULTS_FOLDER = RESEARCH_FOLDER / "results"
sys.argv_backup = list(sys.argv)
sys.argv = [sys.argv[0], str(RESULTS_FOLDER), str(RESEARCH_FOLDER / "data" / "vix.csv")]
import margin_lab  # noqa: E402  (margin_lab reads its folders from argv at import time)
sys.argv = sys.argv_backup

BINANCE_DAILY_KLINES = "https://data.binance.vision/data/spot/daily/klines/{symbol}/{interval}/{symbol}-{interval}-{day}.zip"
FRED_CSV = "https://fred.stlouisfed.org/graph/fredgraph.csv?id={series}"
JUMP_VOL_MULTIPLIER = 1.0768  # from the Monte Carlo (Python and C++ agree)
CRYPTO_EPISODES = {
    "ETH, COVID crash, March 2020": (date(2020, 3, 9), 7),
    "ETH, crash week, October 2025": (date(2025, 10, 7), 7),
}
TREASURY_EPISODES = {
    "10y Treasury, dash for cash, March 2020": ("2020-02-24", "2020-04-30"),
    "10y Treasury, rates shock, autumn 2022": ("2022-08-15", "2022-11-30"),
}


def print_task_banner(task_number, task_title):
    print("")
    print("*" * 20 + f" TASK {task_number}: {task_title} " + "*" * 20)


# --------------------------------------------------------------------------
# Helpers: downloading and parsing
# --------------------------------------------------------------------------

def download_file(url, target_path, offline):
    # Let's cache every download, so the replay is reproducible offline later
    if target_path.exists():
        return True
    if offline:
        print(f"Oops! Missing cached file {target_path.name} (run without --offline once)")
        return False
    import requests
    response = requests.get(url, timeout=60)
    if response.status_code != 200:
        print(f"Oops! {url} returned HTTP {response.status_code}")
        return False
    target_path.parent.mkdir(parents=True, exist_ok=True)
    target_path.write_bytes(response.content)
    return True


def read_binance_kline_zip(zip_path):
    # So, Binance switched spot timestamps from milliseconds to microseconds in 2025; handle both
    with zipfile.ZipFile(zip_path) as archive:
        csv_bytes = archive.read(archive.namelist()[0])
    frame = pd.read_csv(io.BytesIO(csv_bytes), header=None)
    if not str(frame.iloc[0, 0]).isdigit():
        frame = frame.iloc[1:].reset_index(drop=True)
    open_times = frame.iloc[:, 0].astype("int64")
    time_unit = "us" if open_times.iloc[0] > 10**14 else "ms"
    return pd.Series(frame.iloc[:, 4].astype(float).values, index=pd.to_datetime(open_times, unit=time_unit, utc=True))


def load_binance_closes(symbol, first_day, day_count, offline):
    daily_series = []
    for offset in range(day_count + 1):
        day_text = (first_day + timedelta(days=offset)).isoformat()
        zip_path = RAW_FOLDER / "binance" / f"{symbol}-15m-{day_text}.zip"
        url = BINANCE_DAILY_KLINES.format(symbol=symbol, interval="15m", day=day_text)
        if download_file(url, zip_path, offline):
            daily_series.append(read_binance_kline_zip(zip_path))
    if not daily_series:
        return None
    return pd.concat(daily_series).sort_index()


def load_fred_series(series_id, offline):
    csv_path = RAW_FOLDER / "fred" / f"{series_id}.csv"
    if not download_file(FRED_CSV.format(series=series_id), csv_path, offline):
        return None
    frame = pd.read_csv(csv_path)
    date_column = "observation_date" if "observation_date" in frame.columns else frame.columns[0]
    values = pd.to_numeric(frame[series_id], errors="coerce")
    return pd.Series(values.values, index=pd.to_datetime(frame[date_column])).dropna()


# --------------------------------------------------------------------------
# Helper: replay one real path through both rulebooks
# --------------------------------------------------------------------------

def replay_real_path(log_price_path, step_hours, asset_kind, calm_sigma, long_run_sigma, seed_count=40):
    scenario_spec = {"title": "real data", "asset": asset_kind, "calm_sigma": calm_sigma,
                     "knots": [(0, 0.0)], "stress_window": (0, 0), "oracle_attack": None}
    floor_sigma = long_run_sigma * JUMP_VOL_MULTIPLIER
    rows = []
    for seed_number in range(1, seed_count + 1):
        for rule_name in ("naive", "engine"):
            result_row, _ = margin_lab.run_one_world(scenario_spec, rule_name, 5_000 + seed_number, floor_sigma,
                                                     exogenous_log_override=log_price_path, step_hours=step_hours)
            result_row.update({"rule": rule_name, "seed": seed_number})
            rows.append(result_row)
    frame = pd.DataFrame(rows)
    return frame.groupby("rule")[["forced_liquidation_pct", "unnecessary_liquidation_pct", "lender_loss_bps", "opening_haircut_pct"]].mean()


def realized_annual_vol(log_price_path, step_hours, calm_steps):
    calm_returns = np.diff(np.asarray(log_price_path[: calm_steps + 1]))
    return float(np.std(calm_returns) * np.sqrt(8760.0 / step_hours)) if len(calm_returns) > 2 else 0.5


# ==========================================================================
# TASK 1: Download The Public Data
# ==========================================================================

def run_download(offline):
    print_task_banner(1, "Download The Public Data")
    for episode_name, (first_day, day_count) in CRYPTO_EPISODES.items():
        closes = load_binance_closes("ETHUSDT", first_day, day_count, offline)
        print(f"Step-Number: {episode_name}")
        print(f"  bars = {0 if closes is None else len(closes)}")
    treasury_yields = load_fred_series("DGS10", offline)
    print("Step-Number: FRED DGS10")
    print(f"  daily observations = {0 if treasury_yields is None else len(treasury_yields)}")
    print("Final Conclusion: Public Data Cached In research/data/raw")


# ==========================================================================
# TASK 2: Replay Real Crises Through Both Rulebooks
# ==========================================================================

def run_replay(offline):
    print_task_banner(2, "Replay Real Crises Through Both Rulebooks")
    summary_rows = []

    # Let's start with ETH: 15-minute closes, 7 days around each crash
    for episode_name, (first_day, day_count) in CRYPTO_EPISODES.items():
        closes = load_binance_closes("ETHUSDT", first_day, day_count, offline)
        if closes is None or len(closes) < 200:
            print(f"Oops! Not enough data for {episode_name}; skipping")
            continue
        log_path = np.log(closes.values / closes.values[0])
        calm_sigma = realized_annual_vol(log_path, 0.25, 192)
        summary = replay_real_path(log_path, 0.25, "crypto", calm_sigma, 0.80)
        summary_rows += _summary_rows(episode_name, summary, float(np.exp(log_path.min()) - 1), float(np.exp(log_path[-1]) - 1))

    # Now I will turn daily 10-year yields into tokenized T-note prices (duration 7)
    treasury_yields = load_fred_series("DGS10", offline)
    if treasury_yields is not None:
        for episode_name, (start_text, end_text) in TREASURY_EPISODES.items():
            window = treasury_yields.loc[start_text:end_text]
            if len(window) < 20:
                print(f"Oops! Not enough data for {episode_name}; skipping")
                continue
            log_path = -7.0 * (window.values - window.values[0]) / 100.0
            calm_sigma = realized_annual_vol(log_path, 24.0, 10) if len(log_path) > 12 else 0.06
            summary = replay_real_path(log_path, 24.0, "bond", max(calm_sigma, 0.02), 0.08)
            summary_rows += _summary_rows(episode_name, summary, float(np.exp(log_path.min()) - 1), float(np.exp(log_path[-1]) - 1))

    summary_frame = pd.DataFrame(summary_rows)
    RESULTS_FOLDER.mkdir(parents=True, exist_ok=True)
    summary_frame.to_csv(RESULTS_FOLDER / "real_data_replay_summary.csv", index=False)
    for _, row in summary_frame.iterrows():
        print(f"Step-Number: {row.episode} ({row.rule})")
        print(f"  unnecessary liquidations pct = {row.unnecessary_liquidation_pct:.6f}")
        print(f"  lender loss bps = {row.lender_loss_bps:.6f}")
        print(f"  opening haircut pct = {row.opening_haircut_pct:.6f}")
    print("Final Conclusion: Real-Data Replay Saved To results/real_data_replay_summary.csv")
    return summary_frame


def _summary_rows(episode_name, summary, worst_move, end_move):
    rows = []
    for rule_name in ("naive", "engine"):
        values = summary.loc[rule_name]
        rows.append({"episode": episode_name, "rule": "plimsoll" if rule_name == "engine" else "naive",
                     "worst_move_pct": 100 * worst_move, "end_move_pct": 100 * end_move,
                     "forced_liquidation_pct": values.forced_liquidation_pct,
                     "unnecessary_liquidation_pct": values.unnecessary_liquidation_pct,
                     "lender_loss_bps": values.lender_loss_bps, "opening_haircut_pct": values.opening_haircut_pct})
    return rows


# ==========================================================================
# TASK 3: Treasury Procyclicality (Standard Vs My Haircut)
# ==========================================================================

def run_treasury_procyclicality(offline):
    print_task_banner(3, "Treasury Procyclicality, Standard Vs My Haircut")
    treasury_yields = load_fred_series("DGS10", offline)
    if treasury_yields is None:
        print("Oops! No FRED data; skipping")
        return None
    price_returns = -7.0 * treasury_yields.diff() / 100.0
    ewma_variance = price_returns.pow(2).ewm(alpha=0.06, adjust=False).mean()  # RiskMetrics lambda 0.94
    spot_sigma = np.sqrt(ewma_variance * 252)
    floor_sigma = spot_sigma.rolling(2520, min_periods=750).quantile(0.75).shift(1).bfill()
    effective_sigma = np.maximum(spot_sigma, floor_sigma).to_numpy(dtype=float).copy()
    for day_index in range(1, len(effective_sigma)):
        effective_sigma[day_index] = min(effective_sigma[day_index], effective_sigma[day_index - 1] * 1.10)
    z_value = margin_lab.Z_CRITICAL_VALUE
    window_years = 2.0 / 252.0
    standard_haircut = 1 - np.exp(-z_value * spot_sigma * np.sqrt(window_years))
    my_haircut = 1 - np.exp(-z_value * pd.Series(effective_sigma, index=spot_sigma.index) * np.sqrt(window_years))
    rows = []
    for episode_name, (start_text, end_text) in TREASURY_EPISODES.items():
        standard_slice, mine_slice = standard_haircut.loc[start_text:end_text], my_haircut.loc[start_text:end_text]
        rows.append({"episode": episode_name,
                     "standard_5d_jump_x": float((standard_slice / standard_slice.shift(5)).max()),
                     "engine_5d_jump_x": float((mine_slice / mine_slice.shift(5)).max()),
                     "standard_peak_pct": 100 * float(standard_slice.max()), "engine_peak_pct": 100 * float(mine_slice.max())})
        print(f"Step-Number: {episode_name}")
        print(f"  standard 5-day margin jump = {rows[-1]['standard_5d_jump_x']:.6f}")
        print(f"  plimsoll 5-day margin jump = {rows[-1]['engine_5d_jump_x']:.6f}")
    pd.DataFrame(rows).to_csv(RESULTS_FOLDER / "real_treasury_procyclicality.csv", index=False)
    print("Final Conclusion: Treasury Procyclicality Saved To results/real_treasury_procyclicality.csv")
    return rows


# ==========================================================================
# Main
# ==========================================================================

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="PLIMSOLL real-data replay (Binance + FRED)")
    parser.add_argument("--stage", default="all", choices=["download", "replay", "treasury", "all"])
    parser.add_argument("--offline", action="store_true", help="use cached files only")
    args = parser.parse_args()
    if args.stage in ("download", "all"):
        run_download(args.offline)
    if args.stage in ("replay", "all"):
        run_replay(args.offline)
    if args.stage in ("treasury", "all"):
        run_treasury_procyclicality(args.offline)
    (RESULTS_FOLDER / "real_data_manifest.json").write_text(json.dumps({
        "binance": BINANCE_DAILY_KLINES, "fred": FRED_CSV, "crypto_episodes": {k: [v[0].isoformat(), v[1]] for k, v in CRYPTO_EPISODES.items()},
        "treasury_episodes": TREASURY_EPISODES}, indent=2))
