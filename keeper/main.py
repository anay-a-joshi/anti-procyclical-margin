# ==========================================================================
# Name: Anay A. Joshi
# Date: December 15, 2026
# Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
# File: main.py
# So, one entry point for everything off-chain:
#   python main.py --stage export-abi                 copy ABIs from Foundry's build
#   python main.py --stage status   --network local   oracle, haircut and repo summary
#   python main.py --stage keeper   --network sepolia run the keeper loop
#   python main.py --stage once     --network sepolia one keeper pass (prices, vol, actions)
#   python main.py --stage attack   --network local   push the thin pool 35% off-market
#   python main.py --stage restore  --network local   put the thin pool back
#   python main.py --stage demo     --network local   the full side-by-side demo
#   python main.py --stage demo-finish --network sepolia  finish a demo that was cut off after the attack
#   python main.py --stage crash    --network local   a real 15% crash: margin call, cure window, partial auction
# ==========================================================================

import argparse

from chain import PlimsollChain, WAD, export_abis
from config import build_settings
from keeper_bot import KeeperBot
from scenarios import OracleAttack, RealCrashDemo, SideBySideDemo


def banner(task_number: int, title: str) -> None:
    print("")
    print("*" * 20 + f" TASK {task_number}: {title} " + "*" * 20)


def show_status(chain: PlimsollChain) -> None:
    # Let's print what the dashboard would show
    weth_address = chain["weth"].address
    prices, ages, accepted, median_price, tripped = chain["oracle"].functions.oracleStatus(weth_address).call()
    haircut, log_haircut, sigma_eff, window_secs, gap = chain["margin"].functions.requiredHaircut(weth_address, chain.now()).call()
    print("Step-Number 1: Oracle Status")
    for label, price, age, ok in zip(("Reference", "Signed", "Thin Pool Twap"), prices, ages, accepted):
        age_text = "n/a" if age > 10**12 else str(age)
        print(f"  {label.lower()} = {price / WAD:.6f} (age {age_text} s, accepted {ok})")
    print(f"  median = {median_price / WAD:.6f}")
    print(f"  breaker tripped = {tripped}")
    print("Step-Number 2: Haircut Breakdown")
    print(f"  sigma effective = {sigma_eff / WAD:.6f}")
    print(f"  window seconds = {window_secs}")
    print(f"  log haircut h = {log_haircut / WAD:.6f}")
    print(f"  haircut = {haircut / WAD:.6f}")
    print(f"  naive haircut = {chain['margin'].functions.naiveHaircut(weth_address).call() / WAD:.6f}")
    print("Step-Number 3: Repos")
    print(f"  plimsoll repos opened = {chain['engine'].functions.nextRepoId().call() - 1}")
    print(f"  naive repos opened = {chain['naiveVault'].functions.nextRepoId().call() - 1}")


def main() -> None:
    parser = argparse.ArgumentParser(description="PLIMSOLL keeper, attack script and side-by-side demo")
    parser.add_argument("--stage", required=True, choices=["export-abi", "status", "keeper", "once", "attack", "restore", "demo", "demo-finish", "crash"])
    parser.add_argument("--network", default="local", choices=["local", "sepolia"])
    parser.add_argument("--repos", type=int, default=5, help="repo pairs in the demo")
    args = parser.parse_args()
    settings = build_settings(args.network)

    if args.stage == "export-abi":
        banner(1, "Export Contract ABIs")
        print(f"  abis exported = {export_abis(settings.abi_folder)}")
        print("Final Conclusion: Abis Ready For The Keeper And Dashboard")
        return

    chain = PlimsollChain(settings)
    if args.stage == "status":
        banner(1, "System Status")
        show_status(chain)
        print("Final Conclusion: Status Read From Chain")
    elif args.stage == "keeper":
        KeeperBot(chain).run_forever()
    elif args.stage == "once":
        banner(1, "One Keeper Pass")
        keeper = KeeperBot(chain)
        keeper.push_all_prices()
        keeper.update_vol("weth")
        keeper.update_vol("ktnote")
        print(f"  actions = {keeper.scan_and_act()}")
        print("Final Conclusion: Keeper Pass Complete")
    elif args.stage == "attack":
        banner(1, "Oracle Attack On The Thin Pool")
        attack = OracleAttack(chain)
        attack.push_pool_down(0.35)
        attack.wait_for_twap()
        print("Final Conclusion: Thin Pool Pushed 35 Percent Off-Market")
    elif args.stage == "restore":
        banner(1, "Restore The Thin Pool")
        OracleAttack(chain).restore_pool(KeeperBot(chain).price_feed.eth_usd_wad())
        print("Final Conclusion: Thin Pool Back At The Reference Price")
    elif args.stage in ("demo", "demo-finish"):
        banner(1, "Side-By-Side Oracle Attack Demo")
        demo = SideBySideDemo(chain, repo_count=args.repos)
        result = demo.run() if args.stage == "demo" else demo.resume()
        print(f"  naive vault liquidated = {result['naive_liquidated']} of {result['repos_per_vault']}")
        print(f"  plimsoll margin calls = {result['plimsoll_margin_called']} of {result['repos_per_vault']}")
        print(f"  plimsoll accepted bad twap = {result['twap_accepted_by_plimsoll']}")
        print(
            f"Final Conclusion: Naive Vault Liquidated {result['naive_liquidated']}, "
            f"Plimsoll Liquidated {result['plimsoll_margin_called']}"
        )

    elif args.stage == "crash":
        banner(1, "Real Market Crash: Margin Call, Cure Window, Partial Auction")
        result = RealCrashDemo(chain).run()
        print(f"  plimsoll repo states = {result['plimsoll_states']}")
        print("Final Conclusion: Calls, Cure Window And Partial Auctions Ran On-Chain")


if __name__ == "__main__":
    main()
