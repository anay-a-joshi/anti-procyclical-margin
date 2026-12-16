# ==========================================================================
# Name: Anay A. Joshi
# Date: December 15, 2026
# Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
# File: scenarios.py
# So, two scripted scenarios for the demo:
#   OracleAttack     pushes the thin pool's price far off-market (the October 10 print)
#   SideBySideDemo   same borrowers, same attack, NaiveVault vs PLIMSOLL, all on-chain
# ==========================================================================

import json
import math
import time

from eth_account import Account
from web3.logs import DISCARD

from chain import PlimsollChain, WAD, USDC_UNIT
from config import ANVIL_DEFAULT_KEYS
from keeper_bot import KeeperBot, REPO_STATE_NAMES


class OracleAttack:
    def __init__(self, chain: PlimsollChain, logger=print):
        self.chain = chain
        self.log = logger
        self.attacker = Account.from_key(ANVIL_DEFAULT_KEYS[5]) if chain.settings.is_local else chain.deployer_account

    def push_pool_down(self, drop_fraction: float = 0.35) -> int:
        # Let's dump tWETH into the thin pool: on x * y = k, new base reserve = old / sqrt(1 - drop)
        pool = self.chain["ethPool"]
        reserve_base = pool.functions.reserveBase().call()
        base_in = int(reserve_base * (1 / math.sqrt(1 - drop_fraction) - 1))
        weth = self.chain["weth"]
        self.chain.send(weth.functions.faucet(self.attacker.address, base_in), self.attacker)
        self.chain.send(weth.functions.approve(pool.address, 2**256 - 1), self.attacker)
        spot_before = pool.functions.spotPriceWad().call()
        self.chain.send(pool.functions.swap(True, base_in), self.attacker)
        spot_after = pool.functions.spotPriceWad().call()
        self.log(f"  thin pool spot before = {spot_before / WAD:.6f}")
        self.log(f"  thin pool spot after = {spot_after / WAD:.6f}")
        return base_in

    def restore_pool(self, reference_price_wad: int) -> None:
        # Now I will buy back tWETH with test dollars until the pool is back at the reference price
        pool = self.chain["ethPool"]
        reserve_base = pool.functions.reserveBase().call()
        reserve_quote = pool.functions.reserveQuote().call()
        k_product = reserve_base * reserve_quote
        target_base = math.isqrt(k_product * WAD // (reference_price_wad // 10**12))
        if target_base >= reserve_base:
            return
        quote_in = k_product // target_base - reserve_quote
        # So, if the pool is already within 0.5% of the reference, there is nothing to restore
        if quote_in <= reserve_quote // 200:
            self.log(f"  thin pool already at reference = {pool.functions.spotPriceWad().call() / WAD:.6f}")
            return
        usdc = self.chain["usdc"]
        self.chain.send(usdc.functions.faucet(self.attacker.address, min(quote_in, 1_000_000 * USDC_UNIT)), self.attacker)
        self.chain.send(usdc.functions.approve(pool.address, 2**256 - 1), self.attacker)
        self.chain.send(pool.functions.swap(False, min(quote_in, 1_000_000 * USDC_UNIT)), self.attacker)
        self.log(f"  thin pool restored = {pool.functions.spotPriceWad().call() / WAD:.6f}")

    def wait_for_twap(self, window_secs: int = 305) -> None:
        if self.chain.settings.is_local:
            self.chain.advance_time(window_secs)
        else:
            self.log(f"  waiting {window_secs} seconds for the TWAP window to fill")
            time.sleep(window_secs)
        self.chain.send(self.chain["ethPool"].functions.poke(), self.attacker)


class SideBySideDemo:
    def __init__(self, chain: PlimsollChain, repo_count: int = 5, logger=print):
        self.chain = chain
        self.repo_count = repo_count
        self.log = logger
        self.keeper = KeeperBot(chain, logger)
        self.attack = OracleAttack(chain, logger)
        if chain.settings.is_local:
            self.borrowers = [Account.from_key(key) for key in ANVIL_DEFAULT_KEYS[1 : 1 + repo_count]]
        else:
            self.borrowers = [chain.deployer_account] * repo_count
        self.lender = chain.deployer_account

    def _prepare_borrower(self, borrower) -> None:
        weth = self.chain["weth"]
        usdc = self.chain["usdc"]
        self.chain.send(weth.functions.faucet(borrower.address, 20 * WAD), borrower)
        self.chain.send(usdc.functions.faucet(borrower.address, 500_000 * USDC_UNIT), borrower)
        for spender_label in ("engine", "naiveVault", "liquidator"):
            spender = self.chain[spender_label].address
            self.chain.send(weth.functions.approve(spender, 2**256 - 1), borrower)
            self.chain.send(usdc.functions.approve(spender, 2**256 - 1), borrower)

    def run(self) -> dict:
        engine, naive, liquidator = self.chain["engine"], self.chain["naiveVault"], self.chain["liquidator"]
        weth_address = self.chain["weth"].address

        # Step 1: honest prices on all 3 sources
        self.keeper.push_all_prices()
        market_price = self.chain["oracle"].functions.getPrice(weth_address).call()
        haircut_mine = self.chain["margin"].functions.requiredHaircut(weth_address, self.chain.now()).call()[0]
        self.log(f"  median price = {market_price / WAD:.6f}")
        self.log(f"  haircut plimsoll = {haircut_mine / WAD:.6f}")
        self.log(f"  haircut naive = {self.chain['margin'].functions.naiveHaircut(weth_address).call() / WAD:.6f}")

        # Step 2: the same borrowers open the same loans in both vaults (1 tWETH each, 80% to 92% of my limit)
        prepared = set()
        engine_repo_ids, naive_repo_ids = [], []
        for index, borrower in enumerate(self.borrowers):
            if borrower.address not in prepared:
                self._prepare_borrower(borrower)
                prepared.add(borrower.address)
            utilization = 0.80 + 0.03 * index
            loan_cash = int(market_price * (WAD - haircut_mine) // WAD * utilization) // 10**12
            maturity = self.chain.now() + 7 * 24 * 3600
            engine_receipt = self.chain.send(
                engine.functions.openRepo(weth_address, WAD, loan_cash, maturity, self.lender.address), borrower
            )
            naive_receipt = self.chain.send(
                naive.functions.openRepo(weth_address, WAD, loan_cash, maturity, self.lender.address), borrower
            )
            engine_repo_ids.append(engine.events.RepoOpened().process_receipt(engine_receipt, errors=DISCARD)[0]["args"]["repoId"])
            naive_repo_ids.append(naive.events.RepoOpened().process_receipt(naive_receipt, errors=DISCARD)[0]["args"]["repoId"])
            self.log(f"  loans opened = borrower {index + 1}, {loan_cash / USDC_UNIT:.6f} USDC in each vault")

        # Step 3: the attack, then let the TWAP window fill
        self.attack.push_pool_down(0.35)
        self.attack.wait_for_twap()
        return self.finish(market_price, engine_repo_ids, naive_repo_ids)

    def resume(self) -> dict:
        # So, if the run was cut off after the loans and the attack, I pick up the last repo_count repos in each vault
        engine, naive = self.chain["engine"], self.chain["naiveVault"]
        engine_last, naive_last = engine.functions.nextRepoId().call() - 1, naive.functions.nextRepoId().call() - 1
        if engine_last < self.repo_count or naive_last < self.repo_count:
            raise SystemExit("Oops! Not enough repos to resume; run --stage demo first")
        engine_repo_ids = list(range(engine_last - self.repo_count + 1, engine_last + 1))
        naive_repo_ids = list(range(naive_last - self.repo_count + 1, naive_last + 1))
        self.log(f"  resuming with plimsoll repos {engine_repo_ids} and naive repos {naive_repo_ids}")
        # Now I will make sure the pool has a fresh observation, so the TWAP covers the attacked price
        self.chain.send(self.chain["ethPool"].functions.poke(), self.attack.attacker)
        market_price = self.chain["ethFeed"].functions.latestRoundData().call()[1] * 10**10
        return self.finish(market_price, engine_repo_ids, naive_repo_ids)

    def finish(self, market_price: int, engine_repo_ids: list, naive_repo_ids: list) -> dict:
        engine, naive, liquidator = self.chain["engine"], self.chain["naiveVault"], self.chain["liquidator"]
        weth_address = self.chain["weth"].address
        # Let's keep the honest signed feed fresh, then read what each source says
        self.keeper.push_price("weth", self.keeper.price_feed.eth_usd_wad())
        status = self.chain["oracle"].functions.oracleStatus(weth_address).call()
        self.log(f"  oracle sources = {[round(p / WAD, 2) for p in status[0]]}, accepted {status[2]}")

        # Step 4: each vault applies its own rules
        naive_liquidated, plimsoll_called = 0, 0
        liquidator_account = self.lender
        for engine_repo_id, naive_repo_id in zip(engine_repo_ids, naive_repo_ids):
            # So, only a still-Healthy repo can be acted on (this makes a resumed run safe to repeat)
            naive_view = naive.functions.healthOf(naive_repo_id).call()
            naive_health = naive_view[2]
            if naive_view[3] == 1 and naive_health < WAD:
                self.chain.send(naive.functions.liquidate(naive_repo_id), liquidator_account)
                naive_liquidated += 1
            engine_view = engine.functions.healthOf(engine_repo_id).call()
            engine_health = engine_view[2]
            if engine_view[3] == 1 and engine_health < WAD:
                self.chain.send(liquidator.functions.marginCall(engine_repo_id), liquidator_account)
                plimsoll_called += 1
            self.log(
                f"  repo pair = naive health {naive_health / WAD:.6f} vs plimsoll health {engine_health / WAD:.6f}"
            )

        result = {
            "network": self.chain.settings.network,
            "median_price": market_price / WAD,
            "attacked_twap": status[0][2] / WAD,
            "twap_accepted_by_plimsoll": bool(status[2][2]),
            "repos_per_vault": len(engine_repo_ids),
            "naive_liquidated": naive_liquidated,
            "plimsoll_margin_called": plimsoll_called,
            "engine_repo_ids": engine_repo_ids,
            "naive_repo_ids": naive_repo_ids,
            "plimsoll_states": [REPO_STATE_NAMES[engine.functions.healthOf(r).call()[3]] for r in engine_repo_ids],
        }
        self.chain.settings.output_folder.mkdir(parents=True, exist_ok=True)
        out_path = self.chain.settings.output_folder / f"side_by_side_{self.chain.settings.network}.json"
        already_finished = naive_liquidated == 0 and all(naive.functions.healthOf(r).call()[3] == 4 for r in naive_repo_ids)
        if already_finished and out_path.exists():
            # So, a repeated run found these repos already handled; I keep the original result file
            self.log(f"  these repos were already handled earlier; keeping {out_path.name}")
            result = json.loads(out_path.read_text())
        else:
            out_path.write_text(json.dumps(result, indent=2))

        # Finally, put the pool back so the system is ready for the next run
        self.attack.restore_pool(market_price)
        return result


class RealCrashDemo:
    """Local only: a REAL market move on all 3 sources, to show margin call -> cure window -> partial auction."""

    def __init__(self, chain: PlimsollChain, drop_fraction: float = 0.15, logger=print):
        if not chain.settings.is_local:
            raise SystemExit("Oops! The crash demo moves the reference feed, which only exists as a mock on Anvil")
        self.chain = chain
        self.drop_fraction = drop_fraction
        self.log = logger
        self.keeper = KeeperBot(chain, logger)
        self.attack = OracleAttack(chain, logger)

    def run(self) -> dict:
        weth_address = self.chain["weth"].address
        old_price = self.chain["oracle"].functions.getPrice(weth_address).call()
        new_price = int(old_price * (1 - self.drop_fraction))
        # Let's move every honest source: reference feed, signed feed and the pool itself
        self.chain.send(self.chain["ethFeed"].functions.updateAnswer(new_price // 10**10))
        self.attack.push_pool_down(self.drop_fraction)
        self.attack.wait_for_twap()
        self.keeper.push_price("weth", new_price)
        self.log(f"  real market move = {old_price / WAD:.6f} -> {new_price / WAD:.6f}")
        first_pass = self.keeper.scan_and_act()
        self.log(f"  keeper pass 1 = {first_pass}")
        # Now I will let the 4-hour cure window run out, refresh prices, and let the keeper act again
        self.chain.advance_time(4 * 3600 + 60)
        self.chain.send(self.chain["ethFeed"].functions.updateAnswer(new_price // 10**10))
        self.chain.send(self.chain["ethPool"].functions.poke())
        self.keeper.push_price("weth", new_price)
        second_pass = self.keeper.scan_and_act()
        self.log(f"  keeper pass 2 = {second_pass}")
        # Finally, wait for the Dutch auction price to fall to the market, then the keeper bids
        self.chain.advance_time(20 * 60)
        self.keeper.push_price("weth", new_price)
        third_pass = self.keeper.scan_and_act()
        self.log(f"  keeper pass 3 = {third_pass}")
        engine = self.chain["engine"]
        states = [REPO_STATE_NAMES[engine.functions.healthOf(r).call()[3]] for r in range(1, engine.functions.nextRepoId().call())]
        result = {"old_price": old_price / WAD, "new_price": new_price / WAD, "passes": [first_pass, second_pass, third_pass], "plimsoll_states": states}
        self.chain.settings.output_folder.mkdir(parents=True, exist_ok=True)
        (self.chain.settings.output_folder / "real_crash_local.json").write_text(json.dumps(result, indent=2))
        return result
