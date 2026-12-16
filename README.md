<p align="center">
  <img src="docs/assets/plimsoll-mark.png" width="96" alt="PLIMSOLL mark">
</p>

<h1 align="center">PLIMSOLL</h1>
<p align="center"><b>Margin That Doesn't Panic.</b><br>
A transparent, crash-resistant margin and settlement engine for 24/7 tokenized markets.</p>

<p align="center">
  <a href="https://anay-a-joshi.github.io/anti-procyclical-margin/">Project site</a> ·
  <a href="https://anay-a-joshi.github.io/anti-procyclical-margin/app/">Live dashboard</a> ·
  <a href="https://anay-a-joshi.github.io/anti-procyclical-margin/#video"><b>Demo video</b></a> ·
  <a href="PLIMSOLL_Report_Anay_Joshi.pdf">Report (PDF)</a> ·
  <a href="#proof-screenshots">Screenshots</a> ·
  <a href="https://anay-a-joshi.github.io/anti-procyclical-margin/#slides">Slides</a> ·
  <a href="https://anay-a-joshi.github.io/anti-procyclical-margin/#research">Results</a> ·
  <a href="https://anay-a-joshi.github.io/anti-procyclical-margin/#system">The 15 functions</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/network-Ethereum%20Sepolia-9B6BFF" alt="Ethereum Sepolia">
  <img src="https://img.shields.io/badge/contracts-Solidity%20%2B%20Foundry-00F0A0" alt="Solidity and Foundry">
  <img src="https://img.shields.io/badge/research-Python-22D3EE" alt="Python">
  <img src="https://img.shields.io/badge/simulation-C%2B%2B17-FF3D81" alt="C++17">
  <img src="https://img.shields.io/badge/dashboard-Next.js%20%2B%20TypeScript-FFB547" alt="Next.js and TypeScript">
  <img src="https://img.shields.io/badge/cost-%240-00F0A0" alt="Total cost $0">
</p>

<p align="center">
  <img src="https://komarev.com/ghpvc/?username=anay-a-joshi&color=green" alt="Profile Views">
</p>

---

<table align="center">
  <tr><td><b>Author</b></td><td><b>Anay Abhijit Joshi</b> · individual project, approved by Prof. Liang</td></tr>
  <tr><td><b>Course</b></td><td>MGT 4074 Fintech &amp; Crypto Tokens · Georgia Tech Scheller College of Business · Fall 2026</td></tr>
  <tr><td><b>Instructor</b></td><td>Prof. Pauline Liang</td></tr>
  <tr><td><b>Track</b></td><td>Option 1: a smart contract, with a supporting empirical analysis</td></tr>
  <tr><td><b>Timeline</b></td><td>Presented December 7, 2026 · Final submission December 16, 2026</td></tr>
</table>

<table align="center">
  <tr>
    <td align="center"><b>5 / 5 → 0 / 5</b><br><sub>borrowers liquidated in the live Sepolia oracle attack, naive vs. PLIMSOLL</sub></td>
    <td align="center"><b>53.6% → 33.5%</b><br><sub>unnecessary liquidations on real October 2025 ETH prices</sub></td>
    <td align="center"><b>30 + 4</b><br><sub>unit and fuzz tests + invariants, all passing<br><i>(forge shows 31: the 4 invariants run as 1 suite)</i></sub></td>
    <td align="center"><b>0.000216 ETH</b><br><sub>to deploy all 11 contracts, verified on Etherscan</sub></td>
  </tr>
</table>

<p align="center"><a href="https://anay-a-joshi.github.io/anti-procyclical-margin/#video"><b>▶ Watch the demo video</b></a>: the live oracle attack on Sepolia, end to end.</p>

## Find it fast

| I want to... | Go here | What is there |
|---|---|---|
| **See the whole project** | [Project site](https://anay-a-joshi.github.io/anti-procyclical-margin/) | 9 tabs: overview, system, math, research, slides, demo, demo video, report, code |
| **Watch it run** | [Demo video](https://anay-a-joshi.github.io/anti-procyclical-margin/#video) | The live oracle attack on Sepolia, end to end |
| **Try it myself** | [Live dashboard](https://anay-a-joshi.github.io/anti-procyclical-margin/app/) | Connect MetaMask on Sepolia, mint test tokens, open a repo |
| **Read the report** | [Report on the site](https://anay-a-joshi.github.io/anti-procyclical-margin/#report) (scrollable) · [PDF in this repo](PLIMSOLL_Report_Anay_Joshi.pdf) | 17 pages: problem, design, math, contracts, every result |
| **See the slides** | [Slides on the site](https://anay-a-joshi.github.io/anti-procyclical-margin/#slides) · [`Presentation Slides/`](Presentation%20Slides/) | The deck I presented on December 7 (PDF and PPTX) |
| **Check the contracts** | [PlimsollEngine on Etherscan](https://sepolia.etherscan.io/address/0xeB808643199A68B7f552B9478D9f66278A2c6df1#code) · [all 12 addresses](#deployed-contracts-ethereum-sepolia) | Verified source, Read and Write tabs open to anyone |
| **See the evidence** | [Proof gallery](#proof-screenshots) · [`screenshots/`](screenshots/) | 19 screenshots: tests, C++ and Python runs, deploy, Etherscan, dashboard |
| **Check the numbers** | [Results](#results) · [`research/results/`](research/results/) · [`sim/results/`](sim/results/) · [`keeper/runs/`](keeper/runs/) | Every number in this README, as CSV or JSON |
| **Read the code** | [`contracts/`](contracts/) · [`keeper/`](keeper/) · [`sim/`](sim/) · [`research/`](research/) · [`web/`](web/) | Solidity, Python keeper, C++17 engine, Python research, Next.js dashboard; each folder has its own README |
| **Run it myself** | [Reproduce everything](#reproduce-everything) | Every command, from `forge test` to the Sepolia demo |
| **Grade it** | [Rubric map](#how-this-project-maps-to-the-rubric) | Each rubric line and where its evidence is |

---

## Why "PLIMSOLL"?

The Plimsoll line is the mark painted on the side of a ship's hull: a circle with a horizontal line through it. It shows how deep a ship can safely sit in the water, which means how much cargo it can safely carry. It is named after Samuel Plimsoll, the British MP who campaigned against overloaded "coffin ships" that sank with their crews. Britain made the mark mandatory in 1876.

4 things about that mark are exactly what I think margin should be:

| The Plimsoll line | PLIMSOLL margin |
|---|---|
| Painted on the outside of the hull, where anyone can check it | The haircut formula lives in the smart contract, where anyone can recompute it |
| The same rule for every ship, not the captain's judgment | Rule-based, not discretionary: no overnight jump like Robinhood's in 2021 |
| Separate lines for different conditions (summer, winter, tropical, fresh water) | The haircut adjusts for conditions: volatility, the cure window, weekends |
| Set before the voyage, not in the middle of the storm | Anti-procyclical: a bit more margin in calm markets, so it doesn't have to jump in a crisis |

Overloaded ships sank. Overloaded balance sheets get liquidated. The mark is the logo.

---

## The problem

Every recent market blow-up was, at its core, a margin failure.

| Episode | What happened | Lesson |
|---|---|---|
| **Robinhood / GameStop, Jan 2021** | Robinhood's clearinghouse deposit requirement rose from $124M to $3.7B in 1 week. With about $696M on hand, it halted buying of volatile stocks. | Opaque, discretionary margin that jumps overnight |
| **UK gilts / LDI, Sept 2022** | Margin calls forced pension funds to sell gilts. Selling pushed yields higher, which triggered more calls, until the Bank of England stepped in. | Procyclical margin turns a shock into a spiral |
| **Crypto, Oct 10, 2025** | Over $19B of leveraged positions liquidated in about a day across 1.6M+ accounts. A single-venue oracle priced USDe as low as $0.65 and amplified the cascade. | Transparent and instant, but fragile |

TradFi margin is opaque and slow. Crypto margin is transparent and fast, but fragile. PLIMSOLL keeps the lessons of both.

## The innovation

None of these mechanisms is entirely new on its own. My contribution is integrating them into **1 unified, testable margin-management system**, and measuring whether it works.

1. **Probability-calibrated, anti-procyclical haircut.** Set from a first-passage (reflection principle) bound, with a volatility floor and a speed limit.
2. **Multi-source median oracle.** Chainlink, an EIP-712 signed feed and an on-chain TWAP, with deviation and staleness guards and a circuit breaker.
3. **Cure window, then partial Dutch auction.** Borrowers get time to top up. If they don't, only enough collateral is sold to restore health, never below a reserve price. No auto-deleveraging.
4. **Atomic delivery-versus-payment, 24/7.** Tokenized Treasury notes and crypto collateral against test USDC, settled in 1 transaction or not at all.

**Why blockchain:** atomic DvP removes settlement risk, settlement runs 24/7, and the margin rule is public and verifiable.

## Research question

> Can my system reduce unnecessary forced liquidations during market stress without increasing lender losses or imposing excessive borrowing costs?

I measure all 3 against a naive margin vault, replaying 2020-, 2022- and 2025-style stress episodes.

---

## The smart contract: 4 core contracts, 15 core functions

The course requires at least 2N functions, where N is the group size. I work alone, so the requirement is 2. The 15 below are the core user-facing ones; the contracts also have admin and view helpers (`repay`, `debtOf`, `currentPrice`, `tryGetPrice`, `naiveHaircut`, and so on).

### Engine: positions and atomic settlement (`contracts/src/PlimsollEngine.sol`)
| Function | What it does |
|---|---|
| `openRepo(collateralAsset, collateralAmt, cashAmt, maturity, lender)` | Atomic DvP: collateral into escrow, USDC to the borrower, 1 transaction. Reverts unless collateral × (1 − haircut) ≥ cash |
| `closeRepo(repoId)` | Borrower repays cash plus interest; collateral returns in the same transaction |
| `substituteCollateral(repoId, newAsset, newAmt)` | Swap collateral atomically if the new asset passes the haircut check |
| `addCollateral(repoId, amount)` | Top up a position; this is how a borrower cures a margin call |
| `withdrawExcess(repoId, amount)` | Take back collateral above the current requirement |
| `healthOf(repoId)` *view* | Collateral value, requirement, health factor, state (Healthy, Called, InAuction, Closed), debt, oracle OK flag |

### Margin: the risk rule (`PlimsollMargin.sol`)
| Function | What it does |
|---|---|
| `requiredHaircut(asset, nowTs)` *view* | Computes h = z·σ_eff·√T and returns the haircut 1 − e⁻ʰ with its components |
| `updateVol(asset)` | Permissionless, rate-limited EWMA update from the oracle price, in 1 packed storage slot; applies the floor and speed limit |

### Oracle: the price (`PlimsollOracle.sol`)
| Function | What it does |
|---|---|
| `getPrice(asset)` *view* | Median of fresh sources; drops outliers more than 3% away; reverts if fewer than 2 agree |
| `pushSignedPrice(asset, priceWad, timestamp, signature)` | Accepts an EIP-712 signed price from the authorized signer; rejects replays and future timestamps |
| `oracleStatus(asset)` *view* | Each source's price, age and acceptance, the median, and the circuit-breaker state |

### Liquidator: the safety net (`PlimsollLiquidator.sol`)
| Function | What it does |
|---|---|
| `marginCall(repoId)` | Anyone can call when health < 1; starts the 4-hour cure window |
| `cure(repoId)` | Ends the call once the borrower has restored health |
| `liquidate(repoId)` | After the window (or early, if the insolvency guard fires): partial Dutch auction for just enough collateral |
| `bid(auctionId, maxUnits)` | Buy collateral at the falling price, never below the reserve; the lender is repaid first |

**Also on-chain:** `NaiveVault` (the baseline, same `openRepo` interface: spot EWMA haircut with no floor, 1 price venue, instant full liquidation), `ThinPool` (x·y=k pool with a TWAP ring buffer, the manipulable venue), `KTNote` (ERC-20 tokenized T-note, 4.25% coupon), `MockWETH`, and `MockUSDC`.

**About USDC:** the demo uses a 6-decimal mintable test USDC with the same ERC-20 interface as Circle's Sepolia USDC. Circle's faucet limits each request to a few dollars, which cannot fund a lender's credit line, so a mintable twin keeps the demo self-serve. The engine accepts any 6-decimal ERC-20 as its cash token.

**Low-gas design:** every function is O(1) with no loops over users; per-asset risk state is packed into a single 256-bit slot; z is precomputed; custom errors instead of revert strings; events instead of a paid indexer.

### Tests: 30 unit and fuzz tests + 4 invariants, all passing

```
cd contracts && forge test
Ran 6 test suites: 31 tests passed, 0 failed   (the invariant suite counts as 1 test and checks 4 invariants)
```

- **Unit tests** for every function in all 4 contracts, plus a side-by-side test against `NaiveVault`. Highlights: DvP is atomic; an under-margined repo cannot open; the circuit breaker blocks new repos but never repayment or top-ups; a shortfall is covered by the reserve, not other users
- **Fuzz tests** (256 runs each): haircut monotone in volatility; an auction never sells below its reserve
- **Invariants** (64 runs × depth 40, random open / top-up / repay / close / time jumps): escrow always equals the sum over open repos; escrow always equals the engine's actual token balance; a closed repo holds nothing; an open repo always holds both collateral and debt

### Gas (median, from `forge test --gas-report`, full table in `contracts/gas-report.txt`)

| Function | Gas | Function | Gas |
|---|---|---|---|
| `openRepo` | 214,967 | `marginCall` | 134,743 |
| `closeRepo` | 83,550 | `cure` | 109,645 |
| `addCollateral` | 58,157 | `liquidate` | 233,319 |
| `withdrawExcess` | 108,848 | `bid` | 211,496 |
| `substituteCollateral` | 173,075 | `requiredHaircut` | 9,500 |
| `healthOf` | 70,843 | `updateVol` | 61,449 |
| `getPrice` | 42,947 | `pushSignedPrice` | 39,861 |

---

## The math

If log-price is driftless Brownian motion, the reflection principle gives the chance that collateral falls through the haircut before it can be sold:

```
P( min over t ≤ T of [ln S_t − ln S_0] ≤ −h ) = 2Φ( −h / (σ√T) ) = ε

=>  h = Φ⁻¹(1 − ε/2) · σ_eff · √T
    haircut = 1 − e^(−h),   max LTV = e^(−h)
    σ_eff = max(σ_EWMA, σ_floor), with a speed limit on how fast it rises
```

- **ε = 1%**, so z = 2.576
- **T** = cure window + auction + time until the collateral can be sold (4h + 1h for ETH)
- **σ_floor** = long-run volatility (80%) × a Monte Carlo jump multiplier for the 5-hour window: 1.077 from my Python engine, so the deployed floor is 0.8614 and the ETH haircut is 5.16% (my independent C++ engine gets 1.074, within 0.3%)
- **Weekends:** trading-time variance plus an explicit gap term, h² = z²(σ²·T_trading + σ²_gap). Crypto trades 24/7, so for ETH calendar time is trading time.
- **Insolvency guard:** the auction starts early once collateral value < debt × e^(z·σ·√(auction time))

---

## Results

All seeded and reproducible. Every number below comes from a CSV or JSON file in this repo.

**1. Monte Carlo (Python reference + C++17 engine, 200,000 paths)**
- GBM breach rate 0.958% (C++, 200,000 paths) vs. a 1% target: the closed form is right.
- With crash-style Merton jumps, √T scaling under-covers on long windows (4.7% over a 64-hour weekend). This sets the floor and motivates the weekend gap term.

**2. Real data (CBOE VIX, 1990 to 2026, equity collateral)**

| Episode | Standard 5-day margin jump | Mine |
|---|---|---|
| Lehman, fall 2008 | 1.51× | 1.51× |
| COVID dash for cash, Mar 2020 | 2.46× | 1.59× |
| Rates shock, 2022 | 1.55× | 1.54× |
| Yen carry unwind, Aug 2024 | 2.28× | 1.30× |
| Tariff shock, Apr 2025 | 2.34× | 1.55× |
| Crypto crash week, Oct 2025 | 1.53× | 1.10× |

Honest limits: the speed limit caps a 5-day rise at 1.61× by design; slow-building crises (2008, 2022) rise about the same under both rules; calm days carry +1.5 points of haircut.

**3. Stress replay (4 scenarios × 40 runs × 2,000 borrowers)**

| Scenario | Unnecessary liquidations, naive → mine | Lender loss, naive → mine |
|---|---|---|
| A · Crypto crash, 2020-style | 60.7% → 50.5% | 1.4 → 15.2 bps |
| B · Bond-yield spiral, 2022 gilt-style | 19.3% → 11.3% | 0.0 → 0.1 bps |
| C · Flash crash + bad oracle print, Oct-2025-style | 94.3% → 19.4% | 1,617.5 → 57.8 bps |
| D · Control: crash with no recovery | 16.2% → 12.2% | 0.6 → 1.5 bps |

Borrowing cost: opening haircut 5.16% vs. 1.50% for crypto and 0.67% vs. 0.16% for tokenized T-notes.

**4. Live oracle attack on Ethereum Sepolia**

5 identical repos in each vault (1 tWETH each, 80% to 92% of my limit), then the thin pool pushed 35% down, from $1,404.63 to $910.03. PLIMSOLL's oracle saw Chainlink ($1,404.63) and the signed feed ($1,409.41) agree, rejected the pool, and kept every repo healthy:

| Pair | Naive health | Naive | PLIMSOLL health | PLIMSOLL |
|---|---|---|---|---|
| 1 | 0.841 | Liquidated | 1.252 | Healthy |
| 2 | 0.811 | Liquidated | 1.207 | Healthy |
| 3 | 0.782 | Liquidated | 1.165 | Healthy |
| 4 | 0.756 | Liquidated | 1.126 | Healthy |
| 5 | 0.731 | Liquidated | 1.089 | Healthy |

**Naive vault liquidated 5 of 5. PLIMSOLL: 0 of 5.** Every number was read from the chain; the result file is [`keeper/runs/side_by_side_sepolia.json`](keeper/runs/side_by_side_sepolia.json). On a local chain the same scripts also ran a real crash ($3,000 → $2,550): 4 margin calls, then 4 partial auctions only after the cure window, then 4 bids filled.

**5. C++ cascade model (simplified, no insolvency guard):** unnecessary liquidations 58.2% naive vs. 28.6% mine.

**6. Real price paths (Binance ETHUSDT 15-minute candles, FRED 10-year Treasury yield)**

| Real episode | Worst move | Unnecessary liquidations, naive → mine | Lender loss, naive → mine | Opening haircut, naive → mine |
|---|---|---|---|---|
| ETH, March 2020 COVID crash | -56.7% | 3.6% → 10.2% | 343.4 → 516.0 bps | 3.48% → 7.62% |
| ETH, October 2025 crash week | -23.3% | 53.6% → 33.5% | 36.7 → 23.1 bps | 1.49% → 5.16% |
| 10-yr Treasury, March 2020 | 0.0% | 0.0% → 0.0% | 0.0 → 0.0 bps | 0.26% → 0.74% |
| 10-yr Treasury, 2022 rates shock | -9.7% | 10.3% → 7.9% | 10.1 → 4.5 bps | 0.18% → 0.67% |

Treasury margin jump over 5 days on the real yield path: 1.70× → 1.57× (2020) and 1.65× → 1.51× (2022), reaching the same peak a few days later.

On real data my rule wins on both goals in the October 2025 crash week and the 2022 Treasury shock. March 2020 put no stress on T-note collateral (yields fell, so prices rose). **It loses in the March 2020 ETH crash**: the price fell 57% and ended the week 45% down, so nearly everyone had to be liquidated anyway, and the cure window let the price fall further before the auction. It also shows more "unnecessary" liquidations there, because my borrowers start with bigger cushions, so more of them would have been solvent by the end of the week.

**My answer: mostly yes.** My system reduces unnecessary liquidations when stress is a false alarm or a manipulation, without raising lender losses: the live Sepolia attack (5 of 5 vs. 0 of 5), the real October 2025 ETH week, the real 2022 Treasury shock, and all 4 stylized scenarios (155 of 160 runs). It costs lenders more in a fast crash that never recovers (stylized scenario A: about 14 bps; real March 2020 ETH: 516 vs. 343 bps), and it charges a higher opening haircut in calm markets.

**What the replay taught me:** my first design (a fixed 4-hour cure window) lost lenders 142 bps in scenario A. The fix uses the same formula: the cure window may spend only its own slice of the haircut, and once the cushion shrinks to what the 1-hour auction needs, the auction starts early. Losses fell to 15 bps.

Scenarios A to D are stylized shapes of each episode; result 6 is the real-data check. Market-impact and cure parameters are assumptions, listed on the [Research page](https://anay-a-joshi.github.io/anti-procyclical-margin/#research).

---

## Proof (screenshots)

Every number in this README was produced by the code in this repo. Here is the evidence, straight from my terminal and browser. All 19 are in [`screenshots/`](screenshots/).

<table>
  <tr>
    <td width="50%"><img src="screenshots/17_dashboard_side_by_side_live_attack.png" alt="Live attack result"><br><sub><b>Live on Sepolia:</b> naive vault liquidated 5 of 5, PLIMSOLL 0 of 5</sub></td>
    <td width="50%"><img src="screenshots/18_dashboard_risk_monitor_after_attack.png" alt="Risk monitor"><br><sub><b>Risk Monitor after the attack:</b> PLIMSOLL repos healthy, naive repos closed</sub></td>
  </tr>
  <tr>
    <td><img src="screenshots/15_dashboard_borrow_repo_6_opened.png" alt="Borrow from MetaMask"><br><sub><b>Atomic DvP from MetaMask:</b> repo 6 opened, 1,201.13 tUSDC against 1 tWETH</sub></td>
    <td><img src="screenshots/16_etherscan_plimsoll_engine_verified.png" alt="Etherscan verified"><br><sub><b>Etherscan:</b> source code verified, exact match</sub></td>
  </tr>
  <tr>
    <td><img src="screenshots/01_contracts_forge_test_unit_and_fuzz.png" alt="forge test"><br><sub><b>forge test:</b> 30 unit and fuzz tests passing</sub></td>
    <td><img src="screenshots/02_contracts_forge_test_invariants.png" alt="invariants"><br><sub><b>4 invariants</b> over 2,560 random calls, 0 reverts</sub></td>
  </tr>
  <tr>
    <td><img src="screenshots/04_cpp_monte_carlo_floor_and_cascade.png" alt="C++ Monte Carlo"><br><sub><b>C++17 Monte Carlo:</b> GBM, Merton, Heston; floor calibration; cascade</sub></td>
    <td><img src="screenshots/06_python_real_data_replay_binance_fred.png" alt="Real data replay"><br><sub><b>Python real-data replay</b> on Binance and FRED price paths</sub><br><br><img src="screenshots/05_python_keeper_status_on_sepolia.png" alt="Keeper status"><br><sub><b>Python keeper</b> reading the live system on Sepolia</sub></td>
  </tr>
  <tr>
    <td><img src="screenshots/14_sepolia_deploy_8_total_cost_and_verification.png" alt="Deploy total"><br><sub><b>Deploy:</b> 55 transactions for 0.000216 ETH, then Etherscan verification</sub></td>
    <td><img src="screenshots/03_cpp_engine_unit_tests.png" alt="C++ unit tests"><br><sub><b>C++ unit tests:</b> 4 of 4 passing</sub><br><br><img src="screenshots/19_dashboard_oracle_watch.png" alt="Oracle Watch"><br><sub><b>Oracle Watch:</b> 3 sources, the median and the live haircut breakdown</sub></td>
  </tr>
</table>

---

## How this project maps to the rubric

| Rubric item | Evidence |
|---|---|
| **Pressing need** (10) | Robinhood 2021, UK gilts 2022, October 10, 2025; about $351B/day of tokenized repo already on-chain |
| **Strengths of blockchain** (10) | A public margin rule anyone can verify on Etherscan, atomic 24/7 DvP, permissionless liquidation, a median-of-3 oracle |
| **Sound economics** (10) | Borrowers trade a higher haircut for a cure window and partial liquidation; lenders are paid first with a reserve behind them; keepers are permissionless; honest real-data results including March 2020 |
| **Runs smoothly** (15) | Deployed and verified on Sepolia, live oracle attack, a repo opened from MetaMask, keeper and dashboard working end to end |
| **Code does what it says** (15) | 30 unit and fuzz tests + 4 invariants; Python and C++ engines agree with the closed form |
| **Low gas** (10) | O(1) functions, 1-slot risk state, custom errors; `openRepo` ≈ 215k gas; the whole deploy cost 0.000216 ETH |
| **Presented attractively** (10) | PLIMSOLL name and logo, [project site](https://anay-a-joshi.github.io/anti-procyclical-margin/), [live dashboard](https://anay-a-joshi.github.io/anti-procyclical-margin/app/), slides, [demo video](https://anay-a-joshi.github.io/anti-procyclical-margin/#video) |
| **Files match the presentation** (10) | The same slides ([`Presentation Slides/`](Presentation%20Slides/)), the same 15 functions, the same results; everything is in this repo |

---

## Status

| Component | Status |
|---|---|
| System design and the 15-function interface | ✅ Done |
| Haircut math and Monte Carlo validation (Python + C++17) | ✅ Done |
| Real-data procyclicality test (VIX) | ✅ Done |
| 40-run stress replay | ✅ Done |
| Solidity contracts + 30 unit and fuzz tests + 4 invariants + gas table | ✅ Done |
| C++ Monte Carlo engine (GBM, Merton, Heston, cascade) | ✅ Done |
| Python keeper bot, oracle-attack and crash scripts | ✅ Done |
| Next.js wallet dashboard ([live](https://anay-a-joshi.github.io/anti-procyclical-margin/app/)) | ✅ Done |
| Real-data replay on Binance + FRED price paths | ✅ Done |
| Deployed and verified on Ethereum Sepolia, live oracle-attack demo | ✅ Done |
| Final report ([PDF](PLIMSOLL_Report_Anay_Joshi.pdf)) | ✅ Done |
| Demo video ([watch](https://anay-a-joshi.github.io/anti-procyclical-margin/#video)) | ✅ Done |
| Every result captured in [screenshots](screenshots/) | ✅ Done |

### Deployed contracts (Ethereum Sepolia)

All contracts are verified on Etherscan (exact source match). The full deploy was 55 transactions, 98,690,148 gas, **0.000216 ETH**. Addresses are also in [`contracts/deployments/11155111.json`](contracts/deployments/11155111.json).

| Contract | Address |
|---|---|
| PlimsollEngine | [`0xeB808643199A68B7f552B9478D9f66278A2c6df1`](https://sepolia.etherscan.io/address/0xeB808643199A68B7f552B9478D9f66278A2c6df1#code) |
| PlimsollMargin | [`0x11834C2e9a04962315476D5398EAD0aE4B683178`](https://sepolia.etherscan.io/address/0x11834C2e9a04962315476D5398EAD0aE4B683178#code) |
| PlimsollOracle | [`0xdEfA1b36376231624B2C01b9f52AEbC64A3F4147`](https://sepolia.etherscan.io/address/0xdEfA1b36376231624B2C01b9f52AEbC64A3F4147#code) |
| PlimsollLiquidator | [`0x46d76F40d1Ead9764f4B7B193C6706Ab4412dA3b`](https://sepolia.etherscan.io/address/0x46d76F40d1Ead9764f4B7B193C6706Ab4412dA3b#code) |
| NaiveVault | [`0x5118c3498A8F21f60B9334C554754fDE1FF2fF2F`](https://sepolia.etherscan.io/address/0x5118c3498A8F21f60B9334C554754fDE1FF2fF2F#code) |
| ThinPool (tWETH) | [`0x45628AA1F069F61BB2c6402680927236219cc685`](https://sepolia.etherscan.io/address/0x45628AA1F069F61BB2c6402680927236219cc685#code) |
| ThinPool (kTNOTE) | [`0x81e5a5D3008A4fD90B7A6322ce791B203540673F`](https://sepolia.etherscan.io/address/0x81e5a5D3008A4fD90B7A6322ce791B203540673F#code) |
| MockUSDC (tUSDC) | [`0xeAC35E2fEF12a8a2E2E55CaC244475D0308fc412`](https://sepolia.etherscan.io/address/0xeAC35E2fEF12a8a2E2E55CaC244475D0308fc412#code) |
| MockWETH (tWETH) | [`0x1FbEBDEB1F231d8273612017410D076991915D35`](https://sepolia.etherscan.io/address/0x1FbEBDEB1F231d8273612017410D076991915D35#code) |
| KTNote (kTNOTE) | [`0x541b684ed6de4C551119D327350990A1686035D2`](https://sepolia.etherscan.io/address/0x541b684ed6de4C551119D327350990A1686035D2#code) |
| MockAggregator (T-note feed) | [`0x5a087DAa0C2eDAA0b0f6d0FA7E0572Db60ade680`](https://sepolia.etherscan.io/address/0x5a087DAa0C2eDAA0b0f6d0FA7E0572Db60ade680#code) |
| Chainlink ETH/USD (existing feed) | [`0x694AA1769357215DE4FAC081bf1f309aDC325306`](https://sepolia.etherscan.io/address/0x694AA1769357215DE4FAC081bf1f309aDC325306#code) |

**Try it:** open the [live dashboard](https://anay-a-joshi.github.io/anti-procyclical-margin/app/) in Chrome with MetaMask on Sepolia, click **Get test tokens**, then **Open repo**. (MetaMask's site scanner flags this brand-new github.io page; the contracts are verified and hold only test tokens, so use a testnet-only account.)

---

## Repository layout

```
anti-procyclical-margin/
├── contracts/   # Foundry: Engine, Margin, Oracle, Liquidator, NaiveVault, ThinPool, tokens, tests, Deploy script
├── keeper/      # Python web3.py keeper bot: signed prices, vol updates, margin calls, auctions, attack + crash demos
├── sim/         # C++17 multithreaded Monte Carlo (GBM, Merton, Heston) and cascade simulator
├── research/    # Python reference model, VIX data, stress replay, real-data replay (Binance + FRED)
├── web/         # Next.js + TypeScript + viem wallet dashboard (static export into docs/app)
├── docs/        # GitHub Pages site (9 tabs, incl. the demo video and the scrollable report) + dashboard at docs/app
├── Presentation Slides/   # the slides I presented on Dec 7
├── screenshots/           # 19 screenshots: tests, C++ and Python runs, the Sepolia deploy, Etherscan, the dashboard
└── PLIMSOLL_Report_Anay_Joshi.pdf    # the final report (17 pages)
```

## Reproduce everything

```bash
# 1. Contracts (needs Foundry: curl -L https://foundry.paradigm.xyz | bash && foundryup)
cd contracts && forge build && forge test --gas-report

# 2. Local end-to-end demo
anvil                                                    # terminal 1
cd contracts && forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast   # terminal 2
cd .. && pip install -r keeper/requirements.txt
python keeper/main.py --stage export-abi
python keeper/main.py --stage demo      # oracle attack: naive vs PLIMSOLL
python keeper/main.py --stage crash     # cure window, then partial auctions

# 3. Sepolia (put SEPOLIA_RPC_URL, PRIVATE_KEY, ETHERSCAN_API_KEY in contracts/.env)
cd contracts && source .env && forge script script/Deploy.s.sol --rpc-url sepolia --broadcast --verify
cd .. && python keeper/main.py --stage status --network sepolia
python keeper/main.py --stage demo --network sepolia

# 4. Research
pip install numpy pandas scipy matplotlib requests
cd research && python margin_lab.py results data/vix.csv && python real_data_replay.py --stage all

# 5. C++ simulation
cd sim && cmake -S . -B build -DCMAKE_BUILD_TYPE=Release && cmake --build build -j && ./build/plimsoll_sim --stage all && ./build/plimsoll_sim_tests

# 6. Dashboard
cd web && npm install && npm run sync && npm run dev        # http://localhost:3000/?network=local
```

## Tech stack (all free)

| Layer | Tools | Job |
|---|---|---|
| Contracts | Solidity 0.8.24, Foundry, OpenZeppelin 5, Solady, EIP-712, ERC-20 | Margin engine, tests, gas |
| Research | Python, pandas, NumPy, SciPy, matplotlib | Data, stress replay, figures |
| Simulation | C++17, CMake, std::thread | Monte Carlo and cascade simulation |
| Off-chain | Python, web3.py | Keeper bot, signed prices, attack script |
| Dashboard | Next.js 15, React 19, TypeScript, viem | Wallet-connected UI, static export on GitHub Pages |
| Infra | Ethereum Sepolia, Alchemy free tier, Chainlink ETH/USD feed, GitHub Pages | $0 total |

---

## Sources

- Vlad Tenev, written congressional testimony (2021), via Stratrix and CNBC
- FIA, "Mobilising collateral key to avoiding liquidity crisis"; ESRB, "The macroprudential use of margins and haircuts" (2017)
- The Defiant, "The Ultimate 10/10 Crash Autopsy"; Cointelegraph; FTI Consulting, "The Crypto Crash of October 2025"
- Finance Magnates on Broadridge DLR ($351B/day, Aug 2026); J.P. Morgan Kinexys
- SIFMA and the Federal Register on the SEC Treasury clearing mandate
- CBOE VIX daily data; FRED DGS10; Binance public market data
- Brunnermeier and Pedersen (2009); RiskMetrics technical document; Broadie, Glasserman and Kou (1997)

## Disclaimer

Educational project for MGT 4074. Runs on the Sepolia testnet only, with no real funds. Not financial advice.

### Thank You!
