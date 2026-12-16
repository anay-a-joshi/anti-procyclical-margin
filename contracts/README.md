# PLIMSOLL Contracts

Foundry project for the 4 core contracts (`PlimsollEngine`, `PlimsollMargin`, `PlimsollOracle`, `PlimsollLiquidator`), the `NaiveVault` baseline, the `ThinPool` TWAP venue and the test tokens.

## Setup
```bash
curl -L https://foundry.paradigm.xyz | bash && foundryup
forge build
```
OpenZeppelin 5.0.2, Solady and forge-std are already vendored in `lib/`, so no `forge install` is needed.

## Run
```bash
forge test                      # 34 unit, fuzz and invariant tests
forge test --gas-report         # gas table (saved copy: gas-report.txt)
anvil                           # local chain, then:
forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
```

## Deploy to Sepolia
Create `contracts/.env` (never commit it; it is in `.gitignore`):
```
SEPOLIA_RPC_URL=https://eth-sepolia.g.alchemy.com/v2/<your key>
PRIVATE_KEY=0x<testnet-only key>
ETHERSCAN_API_KEY=<your key>
```
```bash
source .env
forge script script/Deploy.s.sol --rpc-url sepolia --broadcast --verify
```
The script uses the real Chainlink ETH/USD feed on Sepolia, seeds both thin pools, sets the risk parameters, opens 5,000,000 USDC credit lines in both vaults, funds the auction reserve, and writes every address to `deployments/11155111.json`.

## Files
| File | What it is |
|---|---|
| `src/PlimsollEngine.sol` | Repos, atomic DvP, collateral management, health |
| `src/PlimsollMargin.sol` | Haircut h = z·σ_eff·√T, EWMA with floor and speed limit, weekend gap |
| `src/PlimsollOracle.sol` | Median of reference feed, EIP-712 signed feed and TWAP, with breaker |
| `src/PlimsollLiquidator.sol` | Margin call, cure window, partial Dutch auction, reserve |
| `src/NaiveVault.sol` | Baseline: spot EWMA, 1 venue, instant full liquidation |
| `src/ThinPool.sol` | x·y=k pool with a 32-slot TWAP ring buffer |
| `src/tokens/` | `MockUSDC` (6 decimals), `MockWETH`, `KTNote` (tokenized T-note) |
| `test/` | `OracleMargin.t.sol`, `EngineLiquidator.t.sol`, `Invariant.t.sol`, `Base.t.sol` |
| `script/Deploy.s.sol` | One-command deploy for Anvil or Sepolia |

### Thank You!
