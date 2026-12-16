# ==========================================================================
# Name: Anay A. Joshi
# Date: December 15, 2026
# Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
# File: prices.py
# So, the keeper signs prices from free public data. On testnet this signed feed
# is a trusted component, and I say so openly; in production it would be a
# regulated pricing source, still inside the median.
# ==========================================================================

import requests

from chain import PlimsollChain, WAD


class PublicPriceFeed:
    """Reads a reference price from free public sources, falling back to the on-chain feed."""

    COINBASE_SPOT_URL = "https://api.coinbase.com/v2/prices/ETH-USD/spot"

    def __init__(self, chain: PlimsollChain):
        self.chain = chain

    def eth_usd_wad(self) -> int:
        # Let's try Coinbase's public spot price first (no key needed); on Anvil use the local feed
        if not self.chain.settings.is_local:
            try:
                spot_response = requests.get(self.COINBASE_SPOT_URL, timeout=10)
                spot_response.raise_for_status()
                return int(float(spot_response.json()["data"]["amount"]) * WAD)
            except (requests.RequestException, KeyError, ValueError):
                pass
        return self._feed_price_wad("ethFeed")

    def tnote_usd_wad(self) -> int:
        return self._feed_price_wad("tnoteFeed")

    def _feed_price_wad(self, feed_label: str) -> int:
        feed = self.chain[feed_label]
        decimals = feed.functions.decimals().call()
        answer = feed.functions.latestRoundData().call()[1]
        return int(answer) * 10 ** (18 - decimals)
