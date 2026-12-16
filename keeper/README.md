# PLIMSOLL Keeper

Python (web3.py) bot that keeps the system running: it signs and pushes EIP-712 prices, updates volatility, issues margin calls, starts auctions after the cure window, and bids. Anyone can call these functions, so the system never depends on this bot, and the bot never holds user funds.

## Setup
```bash
pip install -r keeper/requirements.txt
python keeper/main.py --stage export-abi
```
For Sepolia it reads `SEPOLIA_RPC_URL`, `PRIVATE_KEY` and optionally `KEEPER_PRIVATE_KEY` from `contracts/.env`.

## Run
| Command | What it does |
|---|---|
| `python keeper/main.py --stage status [--network sepolia]` | Prices, oracle status, haircut vs naive haircut |
| `python keeper/main.py --stage once` | One keeper pass |
| `python keeper/main.py --stage keeper` | Run forever (every 60 s) |
| `python keeper/main.py --stage demo` | Oracle attack: same 5 repos in each vault, thin pool pushed 35% down |
| `python keeper/main.py --stage attack` / `restore` | Push the pool down / back |
| `python keeper/main.py --stage crash` | Local only: real 15% crash, cure window, partial auctions, bids |
| `python keeper/test_keeper.py` | 4 unit tests |

Run results are saved to `keeper/runs/*.json`.

### Thank You!
