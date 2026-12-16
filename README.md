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
- **σ_floor** = long-run volatility × a Monte Carlo jump multiplier (1.076 for a 5-hour window) = 0.8608, so the ETH haircut is 5.16%
- **Weekends:** trading-time variance plus an explicit gap term, h² = z²(σ²·T_trading + σ²_gap). Crypto trades 24/7, so for ETH calendar time is trading time.
- **Insolvency guard:** the auction starts early once collateral value < debt × e^(z·σ·√(auction time))

---

## Results

All seeded and reproducible. Every number below comes from a CSV or JSON file in this repo.

**1. Monte Carlo (Python reference + C++17 engine, 200,000 paths)**
- GBM breach rate 0.953% vs. a 1% target: the closed form is right.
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

**4. On-chain demo (same deploy script, local chain)**
- Oracle attack: thin pool pushed from $3,000 to $1,950. **Naive vault liquidated 5 of 5. PLIMSOLL: 0 of 5**; the bad print was rejected because the other 2 sources agreed.
- Real crash ($3,000 → $2,550): 4 margin calls, then 4 partial auctions only after the cure window, then 4 bids filled.

**5. C++ cascade model (simplified, no insolvency guard):** unnecessary liquidations 57.8% naive vs. 28.5% mine.

**My answer: mostly yes.** Unnecessary liquidations fall in all 4 scenarios (and in 155 of 160 runs). Lender losses are lower or within 1 bp in 3 of 4. A fast, one-way 2020-style crash costs lenders about 14 bps more, which is the measured price of a cure window.

**What the replay taught me:** my first design (a fixed 4-hour cure window) lost lenders 142 bps in scenario A. The fix uses the same formula: the cure window may spend only its own slice of the haircut, and once the cushion shrinks to what the 1-hour auction needs, the auction starts early. Losses fell to 15 bps.

**Real price paths:** `research/real_data_replay.py` replays both rules on real Binance ETHUSDT 15-minute candles (Mar 2020, Oct 2025) and FRED 10-year Treasury yields (2020, 2022). See [Reproduce](#reproduce-everything).

Scenarios A to D are stylized shapes of each episode, not tick data. Market-impact and cure parameters are assumptions, listed on the [Research page](https://anay-a-joshi.github.io/anti-procyclical-margin/#research).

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
| Real-data replay script (Binance + FRED) | ✅ Done |
| Sepolia deployment, demo video and final report PDF | Final step |

### Deployed contracts (Ethereum Sepolia)

Addresses are written by the deploy script to [`contracts/deployments/11155111.json`](contracts/deployments/11155111.json) and verified on Etherscan.

---

## Repository layout

```
anti-procyclical-margin/
├── contracts/   # Foundry: Engine, Margin, Oracle, Liquidator, NaiveVault, ThinPool, tokens, tests, Deploy script
├── keeper/      # Python web3.py keeper bot: signed prices, vol updates, margin calls, auctions, attack + crash demos
├── sim/         # C++17 multithreaded Monte Carlo (GBM, Merton, Heston) and cascade simulator
├── research/    # Python reference model, VIX data, stress replay, real-data replay (Binance + FRED)
├── web/         # Next.js + TypeScript + viem wallet dashboard (static export into docs/app)
├── docs/        # GitHub Pages site (8 tabs) + dashboard at docs/app
└── Presentation Slides/   # the slides I presented on Dec 7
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
