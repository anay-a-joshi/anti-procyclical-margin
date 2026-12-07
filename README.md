<p align="center">
  <img src="docs/assets/plimsoll-mark.png" width="96" alt="PLIMSOLL mark">
</p>

<h1 align="center">PLIMSOLL</h1>
<p align="center"><b>Margin That Doesn't Panic.</b><br>
A transparent, crash-resistant margin and settlement engine for 24/7 tokenized markets.</p>

<p align="center">
  <a href="https://anay-a-joshi.github.io/anti-procyclical-margin/">Project site</a> ·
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

**Course:** MGT 4074 Fintech & Crypto Tokens, Georgia Tech Scheller College of Business, Fall 2026
**Instructor:** Prof. Pauline Liang
**Author:** Anay A. Joshi, Georgia Tech (individual project, approved by Prof. Liang)
**Track:** Option 1, build a smart contract, with a supporting empirical analysis
**Presented:** December 7, 2026 · **Final submission:** December 16, 2026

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
4. **Atomic delivery-versus-payment, 24/7.** Tokenized Treasury notes and crypto collateral against Circle testnet USDC, settled in 1 transaction or not at all.

**Why blockchain:** atomic DvP removes settlement risk, settlement runs 24/7, and the margin rule is public and verifiable.

## Research question

> Can my system reduce unnecessary forced liquidations during market stress without increasing lender losses or imposing excessive borrowing costs?

I measure all 3 against a naive margin vault, replaying 2020-, 2022- and 2025-style stress episodes.

---

## The smart contract: 15 interoperable functions across 4 core contracts

The course requires at least 2N functions, where N is the group size. I work alone, so the requirement is 2.

### Engine: positions and atomic settlement
| Function | What it does |
|---|---|
| `openRepo(collateralAsset, collateralAmt, cashAmt, maturity, lender)` | Atomic DvP: collateral into escrow, USDC to the borrower, 1 transaction. Reverts unless collateral × (1 − haircut) ≥ cash |
| `closeRepo(repoId)` | Borrower repays cash plus interest; collateral returns in the same transaction |
| `substituteCollateral(repoId, newAsset, newAmt)` | Swap collateral atomically if the new asset passes the haircut check |
| `addCollateral(repoId, amt)` | Top up a position; this is how a borrower cures a margin call |
| `withdrawExcess(repoId, amt)` | Take back collateral above the current requirement |
| `healthOf(repoId)` *view* | Collateral value, requirement, health factor and state (Healthy, Called, InAuction, Closed) |

### Margin: the risk rule
| Function | What it does |
|---|---|
| `requiredHaircut(asset, nowTs)` *view* | Computes h = z·σ_eff·√T and returns the haircut 1 − e⁻ʰ with its components |
| `updateVol(asset, newReturn)` | Rate-limited EWMA volatility update in 1 packed storage slot; applies the floor and speed limit |

### Oracle: the price
| Function | What it does |
|---|---|
| `getPrice(asset)` *view* | Median of fresh sources; drops outliers; flags if fewer than 2 agree |
| `pushSignedPrice(asset, price, ts, sig)` | Accepts an EIP-712 signed price from the authorized feed signer |
| `oracleStatus(asset)` *view* | Each source's price, age and acceptance, plus the circuit-breaker state |

### Liquidator: the safety net
| Function | What it does |
|---|---|
| `marginCall(repoId)` | Anyone can call when health < 1; starts the cure window |
| `cure(repoId)` | Borrower restores health before the window ends |
| `liquidate(repoId)` | After the window: partial Dutch auction for just enough collateral, with a reserve price |
| `bid(auctionId, maxAmount)` | Buy collateral at the falling auction price; the lender is repaid first |

**Also on-chain:** `kTNOTE` (ERC-20 tokenized T-note), mock WETH, Circle testnet USDC, and `NaiveVault`, a baseline with the same interface and naive rules (EWMA margin with no floor, 1 price venue, instant full liquidation).

**Low-gas design:** every function is O(1) with no loops over users; per-asset risk state is packed into a single 256-bit slot; z is precomputed; custom errors instead of revert strings; events instead of a paid indexer.

**Invariants to be proven with Foundry tests:** neither side of a repo ever holds both cash and collateral; escrow always equals the sum over open repos; a Healthy repo always satisfies the margin rule at its last check; the circuit breaker never blocks repayment or top-ups; an auction never sells below its reserve.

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
- **σ_floor** = long-run volatility × a Monte Carlo jump multiplier (1.08 for a 5-hour window)
- **Weekends:** trading-time variance plus an explicit gap term, h² = z²(σ²·T_trading + σ²_gap), instead of stretching √T across closed markets. Crypto trades 24/7, so for ETH calendar time is trading time.

---

## Results so far

All seeded and reproducible from [`research/`](research/).

**1. Monte Carlo (200,000 paths × 1,000 steps per cell)**
- GBM breach rate 0.949% vs. 0.948% predicted: the closed form is right.
- With crash-style Merton jumps, √T scaling under-covers on long windows: 4.7% breach over a 64-hour weekend. This sets the floor and motivates the weekend gap term.

**2. Real data (CBOE VIX, 1990 to 2026, equity collateral)**

| Episode | Standard 5-day margin jump | Mine |
|---|---|---|
| COVID, Mar 2020 | 2.46× | 1.59× |
| Yen carry unwind, Aug 2024 | 2.28× | 1.30× |
| Tariff shock, Apr 2025 | 2.34× | 1.55× |

Honest limits: the speed limit caps a 5-day rise at 1.61× by design; slow-building crises (2008, 2022) rose about 1.5× under both rules; calm days carry +1.5 points of haircut.

**3. Stress replay (4 scenarios × 40 runs × 2,000 borrowers)**

| Scenario | Unnecessary liquidations, naive → mine | Lender loss, naive → mine |
|---|---|---|
| A · Crypto crash (2020-style) | 60.7% → 50.5% | 1.4 → 15.2 bps |
| B · Bond spiral (2022 gilt-style) | 19.3% → 11.3% | 0.0 → 0.1 bps |
| C · Flash crash + bad oracle print (Oct-2025-style) | 94.3% → 19.4% | 1,617 → 58 bps |
| D · Crash, no recovery (control) | 16.2% → 12.2% | 0.6 → 1.5 bps |

Borrowing cost: +$3.92 of collateral per $100 borrowed for crypto and +$0.51 for tokenized T-notes, in calm markets.

**My answer so far: mostly yes.** Unnecessary liquidations fall in all 4 scenarios (and in 155 of 160 runs). Lender losses are lower or within 1 bp in 3 of 4. A fast, one-way 2020-style crash costs lenders 14 bps more, which is the measured price of a cure window.

**What the replay taught me:** my first design (a fixed 4-hour cure window) lost lenders 142 bps in scenario A. The fix uses the same formula: the cure window may spend only its own slice of the haircut, and once the cushion shrinks to what the 1-hour auction needs, e^(z·σ·√1h), the auction starts early. Losses fell to 15 bps.

Scenarios are stylized shapes of each episode, not tick data. Market-impact and cure parameters are assumptions, listed in full on the [Research page](https://anay-a-joshi.github.io/anti-procyclical-margin/#research). The real-data replay ships with the final submission.

---

## Status

| Component | Status |
|---|---|
| System design and the 15-function interface | ✅ Done |
| Haircut math and Monte Carlo validation (Python reference model) | ✅ Done |
| Real-data procyclicality test (VIX) | ✅ Done |
| 40-run stress replay | ✅ Done |
| Project site and slides | ✅ Done |
| Solidity contracts on Sepolia + unit, fuzz and invariant tests + gas table | 🚧 By Dec 16 |
| C++ Monte Carlo engine (GBM, Merton, Heston, cascade) | 🚧 By Dec 16 |
| Python keeper bot, replay harness, oracle-attack script | 🚧 By Dec 16 |
| Next.js wallet dashboard and demo video | 🚧 By Dec 16 |
| Real-data replay (FRED, Bank of England, Binance, Dune) | 🚧 By Dec 16 |

Deployed contract addresses will be listed here once they are live on Sepolia.

---

## Repository layout

```
anti-procyclical-margin/
├── contracts/   # Foundry: Engine, Margin, Oracle, Liquidator, tokens, NaiveVault   (in progress)
├── sim/         # C++17 Monte Carlo engine                                          (in progress)
├── research/    # Python reference model, data snapshot, results
│   ├── margin_lab.py
│   ├── data/vix.csv
│   └── results/
├── keeper/      # Python keeper bot, replay harness, attack script                  (in progress)
├── web/         # Next.js + TypeScript dashboard                                    (in progress)
├── docs/        # GitHub Pages site, slides (PDF, PPTX, images)
└── README.md
```

## Reproduce the research

```bash
pip install numpy pandas scipy
cd research
python margin_lab.py results data/vix.csv
```

It takes about 2 minutes and rewrites the CSVs in `research/results/`:
`a3_monte_carlo.csv`, `a1_vix_haircuts.csv`, `a1_vix_episodes.csv`, `a4_replay_summary.csv`, `a4_replay_all_seeds.csv`.

## Tech stack (all free)

| Layer | Tools | Job |
|---|---|---|
| Contracts | Solidity 0.8, Foundry, OpenZeppelin, Solady, EIP-712, ERC-20 / ERC-4626 | Margin engine, tests, gas |
| Research | Python, pandas, NumPy, SciPy | Data, stress replay, figures |
| Simulation | C++17, CMake, std::thread | Monte Carlo and cascade simulation |
| Off-chain | Python, web3.py | Keeper bot, signed prices, attack script |
| Dashboard | Next.js, TypeScript, Tailwind, wagmi, viem | Wallet-connected UI on Vercel |
| Infra | Ethereum Sepolia, Alchemy / Infura free tier, Chainlink, Circle testnet USDC, GitHub Pages | $0 total |

---

## Sources

- Vlad Tenev, written congressional testimony (2021), via Stratrix and CNBC
- FIA, "Mobilising collateral key to avoiding liquidity crisis"; ESRB, "The macroprudential use of margins and haircuts" (2017)
- The Defiant, "The Ultimate 10/10 Crash Autopsy"; Cointelegraph; FTI Consulting, "The Crypto Crash of October 2025"
- Finance Magnates on Broadridge DLR ($351B/day, Aug 2026); J.P. Morgan Kinexys
- SIFMA and the Federal Register on the SEC Treasury clearing mandate
- CBOE VIX daily data
- Brunnermeier and Pedersen (2009); RiskMetrics technical document; Broadie, Glasserman and Kou (1997)

## Disclaimer

Educational project for MGT 4074. Runs on the Sepolia testnet only, with no real funds. Not financial advice.
