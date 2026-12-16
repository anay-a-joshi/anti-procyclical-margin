# ==========================================================================
# Name: Anay A. Joshi
# Date: December 15, 2026
# Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
# File: config.py
# So, every setting the keeper needs lives here, read from environment variables
# (or a local .env file that is never committed).
# ==========================================================================

import os
from dataclasses import dataclass
from pathlib import Path

PROJECT_ROOT = Path(__file__).resolve().parent.parent
ANVIL_DEFAULT_KEYS = [
    "0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80",
    "0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d",
    "0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a",
    "0x7c852118294e51e653712a81e05800f419141751be58f605c371e15141b007a6",
    "0x47e179ec197488593b187f80a00eb0da91f1b9d0b13f8733639f19c30a34926a",
    "0x8b3a350cf5c34c9194ca85829a2df0ec3153be0318b5e2d3348e872092edffba",
]


def load_dotenv_file(env_path: Path) -> None:
    # Let's read KEY=VALUE lines from .env without overriding real environment variables
    if not env_path.exists():
        return
    for raw_line in env_path.read_text().splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        os.environ.setdefault(key.strip(), value.strip().strip('"').strip("'"))


@dataclass(frozen=True)
class KeeperSettings:
    network: str
    rpc_url: str
    chain_id: int
    deployer_key: str
    keeper_key: str
    deployment_file: Path
    abi_folder: Path
    poll_seconds: int
    output_folder: Path

    @property
    def is_local(self) -> bool:
        return self.network == "local"


def build_settings(network: str) -> KeeperSettings:
    # Now I will pick sensible defaults for Anvil and read secrets from the environment for Sepolia
    load_dotenv_file(PROJECT_ROOT / "contracts" / ".env")
    load_dotenv_file(PROJECT_ROOT / ".env")
    if network == "local":
        rpc_url = os.environ.get("LOCAL_RPC_URL", "http://127.0.0.1:8545")
        chain_id = 31337
        deployer_key = ANVIL_DEFAULT_KEYS[0]
        keeper_key = ANVIL_DEFAULT_KEYS[0]
    else:
        rpc_url = os.environ.get("SEPOLIA_RPC_URL", "")
        chain_id = 11155111
        deployer_key = os.environ.get("PRIVATE_KEY", "")
        keeper_key = os.environ.get("KEEPER_PRIVATE_KEY", deployer_key)
        if not rpc_url or not deployer_key:
            raise SystemExit("Oops! Set SEPOLIA_RPC_URL and PRIVATE_KEY in contracts/.env first")
    return KeeperSettings(
        network=network,
        rpc_url=rpc_url,
        chain_id=chain_id,
        deployer_key=deployer_key,
        keeper_key=keeper_key,
        deployment_file=PROJECT_ROOT / "contracts" / "deployments" / f"{chain_id}.json",
        abi_folder=Path(__file__).resolve().parent / "abi",
        poll_seconds=int(os.environ.get("KEEPER_POLL_SECONDS", "15")),
        output_folder=PROJECT_ROOT / "keeper" / "runs",
    )
