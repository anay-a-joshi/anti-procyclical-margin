# ==========================================================================
# Name: Anay A. Joshi
# Date: December 6, 2026 (real-data hook added December 15, 2026)
# Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
# File: margin_lab.py
# So, this is my Python reference model of the margin engine. It runs
# the three pieces of research evidence in the deck:
#   Part A: Monte Carlo check of my first-passage haircut (GBM, Merton,
#           Heston) and calibration of the anti-procyclical volatility floor
#   Part B: Real-data procyclicality test on CBOE VIX (1990 to 2026)
#   Part C: Stress replay, naive margin vault vs. my engine, four scenarios
#           (the three metrics of my research question)
# Everything is seeded, so anyone can re-run it and get the same numbers.
# ==========================================================================

import json
import os
import sys

import numpy as np
import pandas as pd
from scipy.stats import norm

OUTPUT_FOLDER = sys.argv[1] if len(sys.argv) > 1 else "out"
VIX_CSV_PATH = sys.argv[2] if len(sys.argv) > 2 else "vix.csv"
os.makedirs(OUTPUT_FOLDER, exist_ok=True)

RISK_TOLERANCE_EPS = 0.01                                  # In my opinion, 1% is a sensible lender risk appetite
Z_CRITICAL_VALUE = norm.ppf(1.0 - RISK_TOLERANCE_EPS / 2.0)  # So, z = 2.5758 for eps = 1%
HOURS_PER_YEAR = 8760.0                                    # Crypto trades 24/7, so calendar time is trading time


def print_task_banner(task_number, task_title):
    print("")
    print("*" * 20 + f" TASK {task_number}: {task_title} " + "*" * 20)


# --------------------------------------------------------------------------
# Helper: the haircut formula itself
# --------------------------------------------------------------------------

# Let's turn (sigma, window) into the log-haircut h and the haircut 1 - e^-h
def haircut_from_vol(sigma_annual, window_hours):
    log_haircut_h = Z_CRITICAL_VALUE * sigma_annual * np.sqrt(window_hours / HOURS_PER_YEAR)
    return 1.0 - np.exp(-log_haircut_h)


# --------------------------------------------------------------------------
# Helper: Monte Carlo path minimums for three price models
# --------------------------------------------------------------------------

# Now I will simulate the running minimum of log price over the window, chunk by chunk
def simulate_path_minimums(model_name, diffusion_sigma, window_hours, path_count, step_count,
                           rng_engine, jump_params=None, heston_params=None):
    step_years = window_hours / HOURS_PER_YEAR / step_count
    running_minimum_all = np.empty(path_count)
    chunk_size = 25000
    for chunk_start in range(0, path_count, chunk_size):
        chunk_paths = min(chunk_size, path_count - chunk_start)
        log_price_now = np.zeros(chunk_paths)
        running_minimum = np.zeros(chunk_paths)
        if model_name == "heston":
            variance_now = np.full(chunk_paths, heston_params["v0"])
        for _ in range(step_count):
            if model_name == "gbm":
                log_price_now += diffusion_sigma * np.sqrt(step_years) * rng_engine.standard_normal(chunk_paths)
            elif model_name == "merton":
                log_price_now += diffusion_sigma * np.sqrt(step_years) * rng_engine.standard_normal(chunk_paths)
                jump_counts = rng_engine.poisson(jump_params["lam"] * step_years, chunk_paths)
                jumped_mask = jump_counts > 0
                if jumped_mask.any():
                    jump_n = jump_counts[jumped_mask]
                    log_price_now[jumped_mask] += rng_engine.normal(jump_params["muJ"] * jump_n,
                                                                    jump_params["sigJ"] * np.sqrt(jump_n))
            else:
                # So, full-truncation Euler for Heston, with the leverage correlation rho
                shock_price = rng_engine.standard_normal(chunk_paths)
                shock_vol = (heston_params["rho"] * shock_price
                             + np.sqrt(1.0 - heston_params["rho"] ** 2) * rng_engine.standard_normal(chunk_paths))
                variance_positive = np.maximum(variance_now, 0.0)
                log_price_now += np.sqrt(variance_positive * step_years) * shock_price
                variance_now += (heston_params["kappa"] * (heston_params["theta"] - variance_positive) * step_years
                                 + heston_params["xi"] * np.sqrt(variance_positive * step_years) * shock_vol)
            np.minimum(running_minimum, log_price_now, out=running_minimum)
        running_minimum_all[chunk_start:chunk_start + chunk_paths] = running_minimum
    return running_minimum_all


# ==========================================================================
# TASK 1: Monte Carlo Check Of The First-Passage Haircut
# ==========================================================================

def run_monte_carlo_validation():
    print_task_banner(1, "Monte Carlo Check Of The First-Passage Haircut")
    rng_engine = np.random.default_rng(20261207)
    calm_sigma_eth = 0.55          # Calm-market ETH volatility the EWMA would see (parameter)
    path_count = 200000
    step_count = 1000
    jump_params = {"lam": 12.0, "muJ": -0.08, "sigJ": 0.10}        # Crash-style jumps added on top
    heston_params = {"v0": calm_sigma_eth ** 2, "theta": 0.75 ** 2, "kappa": 3.0, "xi": 2.0, "rho": -0.6}

    monte_carlo_rows = []
    minimums_by_window = {}
    for window_hours in [5.0, 24.0, 64.0]:
        log_haircut_h = Z_CRITICAL_VALUE * calm_sigma_eth * np.sqrt(window_hours / HOURS_PER_YEAR)
        # Let's also compute the discrete-monitoring (Broadie-Glasserman-Kou) expectation for the GBM check
        step_sigma = calm_sigma_eth * np.sqrt(window_hours / HOURS_PER_YEAR / step_count)
        closed_form_continuous = 2.0 * norm.cdf(-log_haircut_h / (calm_sigma_eth * np.sqrt(window_hours / HOURS_PER_YEAR)))
        closed_form_discrete = 2.0 * norm.cdf(-(log_haircut_h + 0.5826 * step_sigma)
                                              / (calm_sigma_eth * np.sqrt(window_hours / HOURS_PER_YEAR)))
        minimums_by_window[window_hours] = {}
        for model_name in ["gbm", "merton", "heston"]:
            path_minimums = simulate_path_minimums(model_name, calm_sigma_eth, window_hours, path_count, step_count,
                                                   rng_engine, jump_params, heston_params)
            minimums_by_window[window_hours][model_name] = path_minimums
            breach_probability = float(np.mean(path_minimums <= -log_haircut_h))
            breach_std_error = float(np.sqrt(breach_probability * (1 - breach_probability) / path_count))
            required_log_haircut = float(-np.quantile(path_minimums, RISK_TOLERANCE_EPS))
            implied_sigma_needed = required_log_haircut / (Z_CRITICAL_VALUE * np.sqrt(window_hours / HOURS_PER_YEAR))
            monte_carlo_rows.append({
                "window_hours": window_hours, "model": model_name,
                "haircut_pct": 100 * (1 - np.exp(-log_haircut_h)),
                "closed_form_pct": 100 * closed_form_continuous,
                "closed_form_discrete_pct": 100 * closed_form_discrete,
                "mc_breach_pct": 100 * breach_probability, "mc_std_err_pct": 100 * breach_std_error,
                "required_haircut_pct": 100 * (1 - np.exp(-required_log_haircut)),
                "sigma_needed": implied_sigma_needed,
            })
            print(f"Step-Number {len(monte_carlo_rows)}: Window {window_hours:.0f}h, Model {model_name.upper()}")
            print(f"  closed form breach = {100 * closed_form_continuous:.6f}")
            print(f"  monte carlo breach = {100 * breach_probability:.6f}  (std err {100 * breach_std_error:.6f})")
            print(f"  sigma needed for eps = {implied_sigma_needed:.6f}")

    monte_carlo_table = pd.DataFrame(monte_carlo_rows)
    monte_carlo_table.to_csv(os.path.join(OUTPUT_FOLDER, "a3_monte_carlo.csv"), index=False)

    # Finally, the floor: the worst model's needed sigma over the 5h cure + auction window
    five_hour_rows = monte_carlo_table[monte_carlo_table.window_hours == 5.0]
    jump_vol_multiplier = float(five_hour_rows.sigma_needed.max() / calm_sigma_eth)
    print(f"Final Conclusion: Worst-Model Volatility Multiplier At 5h = {jump_vol_multiplier:.6f}")
    return monte_carlo_table, jump_vol_multiplier


# ==========================================================================
# TASK 2: Real-Data Procyclicality Test On CBOE VIX
# ==========================================================================

def run_vix_procyclicality():
    print_task_banner(2, "Real-Data Procyclicality Test On CBOE VIX")
    vix_frame = pd.read_csv(VIX_CSV_PATH, parse_dates=["DATE"]).set_index("DATE").sort_index()
    implied_sigma_series = vix_frame["CLOSE"] / 100.0
    margin_window_hours = 48.0   # So, a two-day margin period of risk for equity collateral

    # Now I will build the anti-procyclical floor from a 10-year look-back (75th percentile), like EMIR's look-back idea
    floor_sigma_series = implied_sigma_series.rolling(2520, min_periods=750).quantile(0.75).shift(1)
    floor_sigma_series = floor_sigma_series.bfill()
    effective_sigma_series = np.maximum(implied_sigma_series, floor_sigma_series)

    # Let's apply the speed limit: effective sigma may rise at most 10% per trading day
    speed_limited_sigma = effective_sigma_series.to_numpy(dtype=float).copy()
    for day_index in range(1, len(speed_limited_sigma)):
        speed_limited_sigma[day_index] = min(effective_sigma_series.values[day_index],
                                             speed_limited_sigma[day_index - 1] * 1.10)
    speed_limited_sigma = pd.Series(speed_limited_sigma, index=effective_sigma_series.index)

    standard_haircut = haircut_from_vol(implied_sigma_series, margin_window_hours)
    my_engine_haircut = haircut_from_vol(speed_limited_sigma, margin_window_hours)
    haircut_frame = pd.DataFrame({"vix": vix_frame["CLOSE"], "standard_haircut": standard_haircut,
                                  "engine_haircut": my_engine_haircut})
    haircut_frame.to_csv(os.path.join(OUTPUT_FOLDER, "a1_vix_haircuts.csv"))

    stress_episodes = {
        "Lehman, fall 2008": ("2008-09-01", "2008-11-30"),
        "COVID dash for cash, Mar 2020": ("2020-02-15", "2020-04-15"),
        "Rates shock, 2022": ("2022-01-01", "2022-10-31"),
        "Yen carry unwind, Aug 2024": ("2024-07-15", "2024-08-31"),
        "Tariff shock, Apr 2025": ("2025-03-20", "2025-05-15"),
        "Crypto crash week, Oct 2025": ("2025-10-01", "2025-10-31"),
    }
    episode_rows = []
    for episode_label, (window_start, window_end) in stress_episodes.items():
        episode_slice = haircut_frame.loc[window_start:window_end]
        # So, the "margin shock" is the largest 5-day multiplier of required margin inside the episode
        standard_jump = float((episode_slice.standard_haircut / episode_slice.standard_haircut.shift(5)).max())
        engine_jump = float((episode_slice.engine_haircut / episode_slice.engine_haircut.shift(5)).max())
        episode_rows.append({"episode": episode_label,
                             "standard_peak_pct": 100 * episode_slice.standard_haircut.max(),
                             "engine_peak_pct": 100 * episode_slice.engine_haircut.max(),
                             "standard_5d_jump_x": standard_jump, "engine_5d_jump_x": engine_jump})
        print(f"Step-Number {len(episode_rows)}: {episode_label}")
        print(f"  standard 5-day margin jump = {standard_jump:.6f}")
        print(f"  engine 5-day margin jump = {engine_jump:.6f}")
    episode_table = pd.DataFrame(episode_rows)
    episode_table.to_csv(os.path.join(OUTPUT_FOLDER, "a1_vix_episodes.csv"), index=False)

    calm_mask = haircut_frame.vix < haircut_frame.vix.median()
    calm_extra_pp = float(100 * (haircut_frame.engine_haircut - haircut_frame.standard_haircut)[calm_mask].mean())
    print(f"Final Conclusion: Calm-Day Extra Haircut = {calm_extra_pp:.6f} Percentage Points")
    return haircut_frame, episode_table, calm_extra_pp


# --------------------------------------------------------------------------
# Helper: stress scenario price paths (stylized, seeded)
# --------------------------------------------------------------------------

# Let's describe each scenario as log-price knots (hour, log level) plus a stress window for the vol spike
STRESS_SCENARIOS = {
    "A": {"title": "Crypto crash, 2020-style", "asset": "crypto", "calm_sigma": 0.55,
          "knots": [(0, 0.0), (48, 0.0), (72, np.log(0.65)), (144, np.log(0.85)), (168, np.log(0.85))],
          "stress_window": (48, 96), "oracle_attack": None},
    "B": {"title": "Bond-yield spiral, 2022 gilt-style", "asset": "bond", "calm_sigma": 0.06,
          "knots": [(0, 0.0), (48, 0.0), (120, np.log(0.88)), (132, np.log(0.95)), (168, np.log(0.95))],
          "stress_window": (48, 132), "oracle_attack": None},
    "C": {"title": "Flash crash + bad oracle print, Oct-2025-style", "asset": "crypto", "calm_sigma": 0.55,
          "knots": [(0, 0.0), (60, 0.0), (62, np.log(0.84)), (74, np.log(0.93)), (168, np.log(0.93))],
          "stress_window": (60, 80), "oracle_attack": (61.0, 61.75, 0.65)},
    "D": {"title": "Control: crash with no recovery", "asset": "crypto", "calm_sigma": 0.55,
          "knots": [(0, 0.0), (48, 0.0), (96, np.log(0.70)), (168, np.log(0.70))],
          "stress_window": (48, 96), "oracle_attack": None},
}


# Now I will run one scenario, one seed, for one margin rule
def run_one_world(scenario_spec, rule_name, seed_number, engine_floor_sigma, keep_series=False,
                  insolvency_guard="auto", auction_target_health=1.25, exogenous_log_override=None, step_hours=0.25):
    # So, a real-data replay passes its own log-price path; otherwise I build a stylized one
    if exogenous_log_override is not None:
        step_count = len(exogenous_log_override) - 1
    else:
        step_count = int(168.0 / step_hours)
    step_years = step_hours / HOURS_PER_YEAR
    hour_grid = np.arange(step_count + 1) * step_hours
    borrower_count = 2000

    # Both rules see the SAME market path and the SAME borrower draws (common random numbers)
    scenario_rng = np.random.default_rng(seed_number)
    if exogenous_log_override is not None:
        exogenous_log_price = np.asarray(exogenous_log_override, dtype=float)
    else:
        knot_hours, knot_levels = zip(*scenario_spec["knots"])
        shock_profile = np.interp(hour_grid, knot_hours, knot_levels)
        in_stress = (hour_grid >= scenario_spec["stress_window"][0]) & (hour_grid <= scenario_spec["stress_window"][1])
        noise_sigma = np.where(in_stress, 2.5, 1.0) * scenario_spec["calm_sigma"]
        noise_steps = noise_sigma[1:] * np.sqrt(step_years) * scenario_rng.standard_normal(step_count)
        exogenous_log_price = shock_profile + np.concatenate([[0.0], np.cumsum(noise_steps)])
    loan_utilization = scenario_rng.uniform(0.55, 0.95, borrower_count)
    loan_size = scenario_rng.lognormal(0.0, 0.5, borrower_count)
    loan_size = loan_size / loan_size.sum()                       # total lent = 1.0
    will_cure = scenario_rng.uniform(size=borrower_count) < 0.5
    cure_delay_hours = scenario_rng.uniform(0.0, 4.0, borrower_count)
    venue_noise = 1.0 + 0.001 * scenario_rng.standard_normal(step_count + 1)

    is_engine = rule_name == "engine"
    close_out_hours = (5.0 if scenario_spec["asset"] == "crypto" else 8.0) if is_engine else 1.0
    calm_sigma = scenario_spec["calm_sigma"]

    # Let's set up EWMA volatility from the rule's own oracle (lambda 0.97 per 15 minutes)
    ewma_lambda = 0.97
    ewma_variance = calm_sigma ** 2 * step_years
    effective_sigma = max(calm_sigma, engine_floor_sigma) if is_engine else calm_sigma
    opening_haircut = haircut_from_vol(effective_sigma, close_out_hours)

    debt_owed = loan_size.copy()
    collateral_units = debt_owed / (loan_utilization * (1.0 - opening_haircut))   # price starts at 1.0
    position_state = np.zeros(borrower_count, dtype=int)   # 0 healthy, 1 called, 2 in auction, 3 closed
    call_started_hour = np.full(borrower_count, np.nan)
    auction_units_left = np.zeros(borrower_count)
    auction_tranches_left = np.zeros(borrower_count, dtype=int)
    auction_reserve_price = np.zeros(borrower_count)
    ever_force_sold = np.zeros(borrower_count, dtype=bool)
    trigger_collateral = np.zeros(borrower_count)
    trigger_debt = np.zeros(borrower_count)
    lender_shortfall = 0.0
    force_sold_value = 0.0
    cure_topup_value = 0.0

    impact_level = 0.0                     # permanent price impact from forced selling (decays)
    market_depth = 1.0                     # selling the whole loan book's value moves log price by beta
    beta_permanent, alpha_temporary, resilience_hours = 0.15, 0.30, 12.0
    previous_oracle_price = 1.0
    previous_market_price = 1.0
    series_rows = []

    for step_index in range(1, step_count + 1):
        hour_now = hour_grid[step_index]
        market_price = float(np.exp(exogenous_log_price[step_index] - impact_level))

        # Now I will build the oracle prices: thin venue (attack target), reference feed, signed feed
        thin_venue_price = market_price * venue_noise[step_index]
        attack_spec = scenario_spec["oracle_attack"]
        if attack_spec is not None and attack_spec[0] <= hour_now <= attack_spec[1]:
            thin_venue_price = market_price * attack_spec[2]
        breaker_tripped = False
        if is_engine:
            reference_feed_price = previous_market_price             # heartbeat lag of one step
            signed_feed_price = market_price * (1.0 + 0.0005 * venue_noise[step_index - 1] - 0.0005)
            three_sources = np.array([reference_feed_price, signed_feed_price, thin_venue_price])
            raw_median = float(np.median(three_sources))
            accepted_sources = three_sources[np.abs(three_sources / raw_median - 1.0) <= 0.03]
            if accepted_sources.size >= 2:
                oracle_price = float(np.median(accepted_sources))
            else:
                oracle_price = previous_oracle_price
                breaker_tripped = True
        else:
            oracle_price = thin_venue_price

        # Let's update EWMA volatility from the oracle's own return
        oracle_log_return = np.log(oracle_price / previous_oracle_price)
        ewma_variance = ewma_lambda * ewma_variance + (1.0 - ewma_lambda) * oracle_log_return ** 2
        ewma_sigma = np.sqrt(ewma_variance / step_years)
        if is_engine:
            target_sigma = max(ewma_sigma, engine_floor_sigma)
            speed_limit = effective_sigma * (1.25 ** (step_hours / 24.0))    # at most +25% per day
            effective_sigma = min(target_sigma, speed_limit)
        else:
            effective_sigma = ewma_sigma
        haircut_now = haircut_from_vol(effective_sigma, close_out_hours)
        previous_oracle_price = oracle_price
        previous_market_price = market_price

        open_mask = position_state < 3
        health_factor = np.where(open_mask, collateral_units * oracle_price * (1.0 - haircut_now)
                                 / np.maximum(debt_owed, 1e-12), np.inf)
        step_sold_value = 0.0

        if not is_engine:
            # So, the naive vault: one price, instant FULL liquidation of anything below health 1
            liquidate_mask = open_mask & (health_factor < 1.0)
            if liquidate_mask.any():
                sell_value_at_mid = float(np.sum(collateral_units[liquidate_mask]) * market_price)
                fire_sale_discount = min(alpha_temporary * sell_value_at_mid / market_depth, 0.5)
                proceeds = collateral_units[liquidate_mask] * market_price * (1.0 - fire_sale_discount)
                lender_shortfall += float(np.sum(np.maximum(debt_owed[liquidate_mask] - proceeds, 0.0)))
                ever_force_sold |= liquidate_mask
                trigger_collateral[liquidate_mask] = collateral_units[liquidate_mask]
                trigger_debt[liquidate_mask] = debt_owed[liquidate_mask]
                collateral_units[liquidate_mask] = 0.0
                debt_owed[liquidate_mask] = 0.0
                position_state[liquidate_mask] = 3
                step_sold_value = sell_value_at_mid
        else:
            # Now I will run my engine's state machine: call -> cure window -> partial Dutch auction
            if not breaker_tripped:
                new_call_mask = (position_state == 0) & (health_factor < 1.0)
                position_state[new_call_mask] = 1
                call_started_hour[new_call_mask] = hour_now

            called_mask = position_state == 1
            recovered_mask = called_mask & (health_factor >= 1.0)
            position_state[recovered_mask] = 0                              # price came back, call cancelled
            cure_now_mask = called_mask & ~recovered_mask & will_cure & (hour_now - call_started_hour >= cure_delay_hours)
            if cure_now_mask.any():
                # Let's top up collateral so health returns to 1.25
                units_needed = (1.25 * debt_owed[cure_now_mask] / (oracle_price * (1.0 - haircut_now))
                                - collateral_units[cure_now_mask])
                units_needed = np.maximum(units_needed, 0.0)
                cure_topup_value += float(np.sum(units_needed) * market_price)
                collateral_units[cure_now_mask] += units_needed
                position_state[cure_now_mask] = 0
            # In my opinion, the cure window should forgive noise, not insolvency: if the collateral's plain
            # market value falls too close to the debt, the window closes early and the auction starts now
            # So, the guard level is the same first-passage math over the 1-hour auction alone: the cure window may
            # spend the part of the haircut reserved for it, and once that part is used up, the auction starts
            if insolvency_guard is None:
                guard_hit = np.zeros(borrower_count, dtype=bool)
            else:
                guard_level = (np.exp(Z_CRITICAL_VALUE * effective_sigma * np.sqrt(1.0 / HOURS_PER_YEAR))
                               if insolvency_guard == "auto" else insolvency_guard)
                guard_hit = collateral_units * oracle_price < guard_level * debt_owed
            expired_mask = ((position_state == 1) & ((hour_now - call_started_hour >= 4.0) | guard_hit)
                            & (not breaker_tripped))
            if expired_mask.any():
                # So, sell only enough to get back to the target health, at an expected 1% execution cost
                expected_sale_price = market_price * 0.99
                numerator = (collateral_units[expired_mask] * oracle_price * (1.0 - haircut_now)
                             - auction_target_health * debt_owed[expired_mask])
                denominator = oracle_price * (1.0 - haircut_now) - auction_target_health * expected_sale_price
                units_to_sell = np.where(denominator < 0, numerator / denominator, collateral_units[expired_mask])
                units_to_sell = np.clip(units_to_sell, 0.0, collateral_units[expired_mask])
                auction_units_left[expired_mask] = units_to_sell
                auction_tranches_left[expired_mask] = max(1, int(round(1.0 / step_hours)))  # spread over one hour
                auction_reserve_price[expired_mask] = 0.90 * oracle_price
                position_state[expired_mask] = 2
                ever_force_sold |= expired_mask
                first_time = trigger_debt[expired_mask] == 0
                expired_index = np.where(expired_mask)[0][first_time]
                trigger_collateral[expired_index] = collateral_units[expired_index]
                trigger_debt[expired_index] = debt_owed[expired_index]

            auction_mask = (position_state == 2) & (not breaker_tripped)
            if auction_mask.any():
                tranche_units = auction_units_left[auction_mask] / np.maximum(auction_tranches_left[auction_mask], 1)
                above_reserve = market_price >= auction_reserve_price[auction_mask]
                tranche_units = np.where(above_reserve, tranche_units, 0.0)
                sell_value_at_mid = float(np.sum(tranche_units) * market_price)
                auction_discount = min(alpha_temporary * sell_value_at_mid / market_depth, 0.5)
                proceeds = tranche_units * market_price * (1.0 - auction_discount)
                auction_index = np.where(auction_mask)[0]
                repay_amount = np.minimum(proceeds, debt_owed[auction_index])
                debt_owed[auction_index] -= repay_amount
                collateral_units[auction_index] -= tranche_units
                auction_units_left[auction_index] -= tranche_units
                auction_tranches_left[auction_index] = np.where(above_reserve,
                                                                auction_tranches_left[auction_index] - 1,
                                                                auction_tranches_left[auction_index])
                step_sold_value = sell_value_at_mid
                finished = auction_tranches_left[auction_index] <= 0
                exhausted = collateral_units[auction_index] <= 1e-12
                position_state[auction_index[finished]] = 0
                if exhausted.any():
                    lender_shortfall += float(np.sum(debt_owed[auction_index[exhausted]]))
                    debt_owed[auction_index[exhausted]] = 0.0
                    position_state[auction_index[exhausted]] = 3
                repaid_mask = debt_owed[auction_index] <= 1e-12
                position_state[auction_index[repaid_mask]] = 3

        # Finally for this step, forced selling pushes the price down, and the impact decays over time
        force_sold_value += step_sold_value
        impact_level = impact_level * np.exp(-step_hours / resilience_hours) + beta_permanent * step_sold_value / market_depth
        if keep_series:
            series_rows.append({"hour": hour_now, "market_price": market_price, "oracle_price": oracle_price,
                                "thin_venue_price": thin_venue_price, "haircut_pct": 100 * haircut_now,
                                "force_sold_cum": int(ever_force_sold.sum())})

    # Let's mark the book at the end and count the three metrics
    final_market_price = float(np.exp(exogenous_log_price[-1] - impact_level))
    still_open = position_state < 3
    lender_shortfall += float(np.sum(np.maximum(debt_owed[still_open] - collateral_units[still_open] * final_market_price, 0.0)))
    exogenous_end_price = float(np.exp(exogenous_log_price[-1]))
    unnecessary_mask = ever_force_sold & (trigger_collateral * exogenous_end_price >= trigger_debt)
    result_row = {
        "forced_liquidation_pct": 100.0 * ever_force_sold.mean(),
        "unnecessary_liquidation_pct": 100.0 * unnecessary_mask.mean(),
        "lender_loss_bps": 1e4 * lender_shortfall,                  # total lent is 1.0
        "force_sold_value_pct": 100.0 * force_sold_value,
        "opening_haircut_pct": 100.0 * opening_haircut,
        "cure_topup_pct": 100.0 * cure_topup_value,
        "lowest_market_price": float(np.exp(np.min(exogenous_log_price))) if not keep_series else None,
    }
    return result_row, pd.DataFrame(series_rows)


# ==========================================================================
# TASK 3: Stress Replay, Naive Vault Vs. My Engine
# ==========================================================================

def run_stress_replay(jump_vol_multiplier):
    print_task_banner(3, "Stress Replay, Naive Vault Vs. My Engine")
    long_run_sigma = {"crypto": 0.80, "bond": 0.08}     # long look-back vol estimates (parameters)
    seed_list = list(range(1, 41))
    replay_rows = []
    for scenario_key, scenario_spec in STRESS_SCENARIOS.items():
        engine_floor_sigma = long_run_sigma[scenario_spec["asset"]] * jump_vol_multiplier
        for seed_number in seed_list:
            for rule_name in ["naive", "engine"]:
                result_row, _ = run_one_world(scenario_spec, rule_name, 1000 * ord(scenario_key) + seed_number,
                                              engine_floor_sigma)
                result_row.update({"scenario": scenario_key, "title": scenario_spec["title"],
                                   "rule": rule_name, "seed": seed_number, "floor_sigma": engine_floor_sigma})
                replay_rows.append(result_row)
    replay_frame = pd.DataFrame(replay_rows)
    replay_frame.to_csv(os.path.join(OUTPUT_FOLDER, "a4_replay_all_seeds.csv"), index=False)

    summary_frame = (replay_frame.groupby(["scenario", "title", "rule"])
                     [["forced_liquidation_pct", "unnecessary_liquidation_pct", "lender_loss_bps",
                       "force_sold_value_pct", "opening_haircut_pct", "cure_topup_pct"]]
                     .agg(["mean", lambda s: s.quantile(0.05), lambda s: s.quantile(0.95)]))
    summary_frame.columns = [f"{metric}_{stat}" for metric, stat in
                             [(c[0], {"mean": "mean", "<lambda_0>": "p05", "<lambda_1>": "p95"}[c[1]])
                              for c in summary_frame.columns]]
    summary_frame = summary_frame.reset_index()
    summary_frame.to_csv(os.path.join(OUTPUT_FOLDER, "a4_replay_summary.csv"), index=False)
    for _, summary_row in summary_frame.iterrows():
        print(f"Step-Number: Scenario {summary_row.scenario} {summary_row.rule.upper()}")
        print(f"  forced liquidations pct = {summary_row.forced_liquidation_pct_mean:.6f}")
        print(f"  unnecessary liquidations pct = {summary_row.unnecessary_liquidation_pct_mean:.6f}")
        print(f"  lender loss bps = {summary_row.lender_loss_bps_mean:.6f}")
        print(f"  opening haircut pct = {summary_row.opening_haircut_pct_mean:.6f}")

    # Now I will keep one seed's time series of the oracle-attack scenario for the hero chart
    hero_series = {}
    for rule_name in ["naive", "engine"]:
        floor_c = long_run_sigma["crypto"] * jump_vol_multiplier
        _, series_frame = run_one_world(STRESS_SCENARIOS["C"], rule_name, 1000 * ord("C") + 1, floor_c, keep_series=True)
        series_frame.to_csv(os.path.join(OUTPUT_FOLDER, f"a4_series_C_{rule_name}.csv"), index=False)
        hero_series[rule_name] = series_frame
    for rule_name in ["naive", "engine"]:
        floor_a = long_run_sigma["crypto"] * jump_vol_multiplier
        _, series_frame = run_one_world(STRESS_SCENARIOS["A"], rule_name, 1000 * ord("A") + 1, floor_a, keep_series=True)
        series_frame.to_csv(os.path.join(OUTPUT_FOLDER, f"a4_series_A_{rule_name}.csv"), index=False)
    print("Final Conclusion: Replay Finished, Results Saved To CSV")
    return summary_frame


# ==========================================================================
# Main
# ==========================================================================

if __name__ == "__main__":
    # Let's run all three tasks and save one JSON with the headline numbers
    monte_carlo_table, jump_vol_multiplier = run_monte_carlo_validation()
    haircut_frame, episode_table, calm_extra_pp = run_vix_procyclicality()
    summary_frame = run_stress_replay(jump_vol_multiplier)
    with open(os.path.join(OUTPUT_FOLDER, "headline.json"), "w") as headline_file:
        json.dump({"z": Z_CRITICAL_VALUE, "jump_vol_multiplier": jump_vol_multiplier,
                   "vix_calm_extra_pp": calm_extra_pp}, headline_file, indent=2)
