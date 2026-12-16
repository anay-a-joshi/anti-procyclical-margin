# ==========================================================================
# Name: Anay A. Joshi
# Date: December 15, 2026
# Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
# File: keeper_bot.py
# So, the keeper does the chores the contracts allow anyone to do:
#   1. sign and push prices (EIP-712) to the oracle
#   2. update volatility (rate-limited on-chain)
#   3. call marginCall / liquidate when the contract permits it, and bid in auctions
# It never holds user funds, and it can be offline without anyone losing money.
# ==========================================================================

import time

from eth_account.messages import encode_typed_data

from chain import PlimsollChain, WAD
from prices import PublicPriceFeed

REPO_STATE_NAMES = {0: "None", 1: "Healthy", 2: "Called", 3: "InAuction", 4: "Closed"}


class KeeperBot:
    def __init__(self, chain: PlimsollChain, logger=print):
        self.chain = chain
        self.price_feed = PublicPriceFeed(chain)
        self.log = logger

    # --------------------------------------------------------------------------
    # 1. Signed prices
    # --------------------------------------------------------------------------

    def sign_price(self, asset_address: str, price_wad: int, timestamp: int) -> bytes:
        # Let's build the exact EIP-712 message the oracle checks
        typed_message = {
            "types": {
                "EIP712Domain": [
                    {"name": "name", "type": "string"},
                    {"name": "version", "type": "string"},
                    {"name": "chainId", "type": "uint256"},
                    {"name": "verifyingContract", "type": "address"},
                ],
                "PriceUpdate": [
                    {"name": "asset", "type": "address"},
                    {"name": "price", "type": "uint256"},
                    {"name": "timestamp", "type": "uint256"},
                ],
            },
            "primaryType": "PriceUpdate",
            "domain": {
                "name": "PlimsollOracle",
                "version": "1",
                "chainId": self.chain.settings.chain_id,
                "verifyingContract": self.chain["oracle"].address,
            },
            "message": {"asset": asset_address, "price": price_wad, "timestamp": timestamp},
        }
        signed_message = self.chain.keeper_account.sign_message(encode_typed_data(full_message=typed_message))
        return bytes(signed_message.signature)

    def push_price(self, asset_label: str, price_wad: int) -> None:
        asset_address = self.chain[asset_label].address
        last_signed_ts = self.chain["oracle"].functions.signedPriceOf(asset_address).call()[1]
        timestamp = max(self.chain.now(), last_signed_ts + 1)
        signature = self.sign_price(asset_address, price_wad, timestamp)
        self.chain.send(self.chain["oracle"].functions.pushSignedPrice(asset_address, price_wad, timestamp, signature))
        self.log(f"  signed price pushed = {asset_label} {price_wad / WAD:.6f}")

    def push_all_prices(self) -> None:
        self.push_price("weth", self.price_feed.eth_usd_wad())
        self.push_price("ktnote", self.price_feed.tnote_usd_wad())

    # --------------------------------------------------------------------------
    # 2. Volatility
    # --------------------------------------------------------------------------

    def update_vol(self, asset_label: str) -> None:
        margin = self.chain["margin"]
        asset_address = self.chain[asset_label].address
        try:
            self.chain.send(margin.functions.updateVol(asset_address))
            sigma_eff = margin.functions.riskStateOf(asset_address).call()[1]
            self.log(f"  sigma effective = {asset_label} {sigma_eff / WAD:.6f}")
        except Exception as error:  # rate limit or breaker: both are fine to skip
            self.log(f"  volatility update skipped = {asset_label} ({type(error).__name__})")

    # --------------------------------------------------------------------------
    # 3. Margin calls, liquidations and bids
    # --------------------------------------------------------------------------

    def scan_and_act(self) -> dict:
        # Now I will walk the open repos off-chain (the contracts never loop over users)
        engine = self.chain["engine"]
        liquidator = self.chain["liquidator"]
        actions = {"margin_calls": 0, "auctions": 0, "bids": 0, "cures": 0}
        now_ts = self.chain.now()
        for repo_id in range(1, engine.functions.nextRepoId().call()):
            _, _, health_wad, state, _, price_ok = engine.functions.healthOf(repo_id).call()
            if not price_ok or state in (0, 4):
                continue
            if state == 1 and health_wad < WAD:
                self.chain.send(liquidator.functions.marginCall(repo_id), self.chain.keeper_account)
                actions["margin_calls"] += 1
                self.log(f"  margin call = repo {repo_id}, health {health_wad / WAD:.6f}")
            elif state == 2 and health_wad >= WAD:
                self.chain.send(liquidator.functions.cure(repo_id), self.chain.keeper_account)
                actions["cures"] += 1
            elif state == 2:
                deadline = liquidator.functions.callDeadlineOf(repo_id).call()
                try:
                    self.chain.send(liquidator.functions.liquidate(repo_id), self.chain.keeper_account)
                    actions["auctions"] += 1
                    self.log(f"  auction started = repo {repo_id}")
                except Exception:
                    self.log(f"  cure window still open = repo {repo_id}, {max(0, deadline - now_ts)} seconds left")
            elif state == 3:
                actions["bids"] += self._bid_if_profitable(repo_id)
        return actions

    def _bid_if_profitable(self, repo_id: int) -> int:
        liquidator = self.chain["liquidator"]
        auction_id = liquidator.functions.activeAuctionOf(repo_id).call()
        if auction_id == 0:
            return 0
        auction = liquidator.functions.auctions(auction_id).call()
        units_left, end_time = auction[1], auction[3]
        if units_left == 0 or self.chain.now() >= end_time:
            self.chain.send(liquidator.functions.settleAuction(auction_id), self.chain.keeper_account)
            return 0
        auction_price = liquidator.functions.currentPrice(auction_id).call()
        asset_address = self.chain.contracts["engine"].functions.repoParties(repo_id).call()[2]
        oracle_price = self.chain["oracle"].functions.getPrice(asset_address).call()
        # So, the keeper buys once the falling price reaches the market price
        if auction_price > oracle_price:
            return 0
        self.chain.send(liquidator.functions.bid(auction_id, units_left), self.chain.keeper_account)
        self.log(f"  bid filled = auction {auction_id}, {units_left / WAD:.6f} units at {auction_price / WAD:.6f}")
        return 1

    def run_forever(self) -> None:
        self.log("Keeper running; press Ctrl+C to stop")
        while True:
            try:
                self.push_all_prices()
                self.update_vol("weth")
                self.update_vol("ktnote")
                self.scan_and_act()
            except Exception as error:
                self.log(f"Oops! Keeper loop error: {error}")
            time.sleep(self.chain.settings.poll_seconds)
