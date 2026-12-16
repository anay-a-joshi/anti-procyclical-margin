# ==========================================================================
# Name: Anay A. Joshi
# Date: December 15, 2026
# Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
# File: chain.py
# So, this is the thin layer between Python and the contracts: it loads the
# deployed addresses and ABIs, and sends signed transactions.
# ==========================================================================

import json
import time
from pathlib import Path

import requests
from eth_account import Account
from web3 import Web3
from web3.contract import Contract
from web3.providers.rpc.utils import REQUEST_RETRY_ALLOWLIST, ExceptionRetryConfiguration

from config import KeeperSettings, PROJECT_ROOT

CONTRACT_ABI_NAMES = {
    "usdc": "MockUSDC",
    "weth": "MockWETH",
    "ktnote": "KTNote",
    "ethFeed": "MockAggregator",
    "tnoteFeed": "MockAggregator",
    "ethPool": "ThinPool",
    "tnotePool": "ThinPool",
    "oracle": "PlimsollOracle",
    "margin": "PlimsollMargin",
    "engine": "PlimsollEngine",
    "liquidator": "PlimsollLiquidator",
    "naiveVault": "NaiveVault",
}

WAD = 10**18
USDC_UNIT = 10**6


def export_abis(abi_folder: Path) -> int:
    # Let's copy just the ABIs out of Foundry's build folder, so the keeper doesn't need forge
    abi_folder.mkdir(parents=True, exist_ok=True)
    exported_count = 0
    for contract_name in sorted(set(CONTRACT_ABI_NAMES.values())):
        matches = list((PROJECT_ROOT / "contracts" / "out").glob(f"{contract_name}.sol/{contract_name}.json"))
        if not matches:
            raise SystemExit(f"Oops! Build artifact for {contract_name} not found; run forge build first")
        artifact = json.loads(matches[0].read_text())
        (abi_folder / f"{contract_name}.json").write_text(json.dumps(artifact["abi"], indent=1))
        exported_count += 1
    return exported_count


class PlimsollChain:
    """Connection to one deployment of PLIMSOLL (Anvil or Sepolia)."""

    def __init__(self, settings: KeeperSettings):
        self.settings = settings
        # So, a public RPC drops idle connections (for example during the 5-minute TWAP wait); I retry reads.
        # Sending is left out of the automatic retry on purpose: send() below handles it so a retry never double-sends.
        retry_policy = ExceptionRetryConfiguration(
            errors=(ConnectionError, requests.exceptions.ConnectionError, requests.exceptions.Timeout, requests.exceptions.HTTPError),
            retries=6,
            backoff_factor=0.5,
            method_allowlist=[method for method in REQUEST_RETRY_ALLOWLIST if method != "eth_sendRawTransaction"],
        )
        self.web3_client = Web3(
            Web3.HTTPProvider(settings.rpc_url, request_kwargs={"timeout": 60}, exception_retry_configuration=retry_policy)
        )
        if not self.web3_client.is_connected():
            raise SystemExit(f"Oops! Cannot reach the RPC at {settings.rpc_url}")
        if not settings.deployment_file.exists():
            raise SystemExit(f"Oops! No deployment file at {settings.deployment_file}; deploy first")
        self.addresses = json.loads(settings.deployment_file.read_text())
        self.contracts: dict[str, Contract] = {}
        for label, abi_name in CONTRACT_ABI_NAMES.items():
            abi = json.loads((settings.abi_folder / f"{abi_name}.json").read_text())
            self.contracts[label] = self.web3_client.eth.contract(
                address=Web3.to_checksum_address(self.addresses[label]), abi=abi
            )
        self.deployer_account = Account.from_key(settings.deployer_key)
        self.keeper_account = Account.from_key(settings.keeper_key)

    def __getitem__(self, label: str) -> Contract:
        return self.contracts[label]

    def now(self) -> int:
        return self.web3_client.eth.get_block("latest")["timestamp"]

    def send(self, contract_call, account=None, gas_cushion: float = 1.25):
        # Now I will build, sign and send one transaction, then wait for its receipt
        signer = account or self.deployer_account
        transaction = contract_call.build_transaction(
            {
                "from": signer.address,
                "nonce": self.web3_client.eth.get_transaction_count(signer.address, "pending"),
                "chainId": self.settings.chain_id,
            }
        )
        # So, gas can depend on the block a transaction lands in (a TWAP poke may open a new ring-buffer slot),
        # so I add a fixed 60k on top of the 25% cushion; on Sepolia this costs a fraction of a cent
        transaction["gas"] = int(self.web3_client.eth.estimate_gas(transaction) * gas_cushion) + 60_000
        signed_transaction = signer.sign_transaction(transaction)
        # Let's send it; if the connection drops, the same signed bytes are resent (same hash, so never a double-spend)
        tx_hash = signed_transaction.hash
        for attempt_number in range(4):
            try:
                self.web3_client.eth.send_raw_transaction(signed_transaction.raw_transaction)
                break
            except (ConnectionError, requests.exceptions.ConnectionError, requests.exceptions.Timeout):
                time.sleep(2 * (attempt_number + 1))
            except Exception as send_error:  # the first attempt already reached the node
                message = str(send_error).lower()
                if "already known" in message or "nonce too low" in message:
                    break
                raise
        receipt = self.web3_client.eth.wait_for_transaction_receipt(tx_hash, timeout=300)
        if receipt["status"] != 1:
            raise RuntimeError(f"Oops! Transaction failed: {tx_hash.hex()}")
        return receipt

    def advance_time(self, seconds: int) -> None:
        # So, on Anvil we can fast-forward the clock; on Sepolia we simply have to wait
        if not self.settings.is_local:
            raise RuntimeError("Oops! Time travel only works on a local Anvil chain")
        self.web3_client.provider.make_request("evm_increaseTime", [seconds])
        self.web3_client.provider.make_request("evm_mine", [])
