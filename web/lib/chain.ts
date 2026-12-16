// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: chain.ts
// So, everything the dashboard needs to talk to the contracts: network choice,
// addresses and ABIs (fetched at runtime), a read client and a wallet client.
// ==========================================================================

import {
  createPublicClient,
  createWalletClient,
  custom,
  http,
  type Abi,
  type Address,
  type Chain,
  type PublicClient,
  type WalletClient,
} from "viem";
import { foundry, sepolia } from "viem/chains";

export const WAD = 10n ** 18n;
export const USDC_UNIT = 10n ** 6n;
export const REPO_STATES = ["None", "Healthy", "Called", "InAuction", "Closed"] as const;

export type Deployment = Record<string, string> & { chainId: number };
export type AbiBook = Record<string, Abi>;

const ABI_FILES: Record<string, string> = {
  usdc: "MockUSDC",
  weth: "MockWETH",
  ktnote: "KTNote",
  ethPool: "ThinPool",
  oracle: "PlimsollOracle",
  margin: "PlimsollMargin",
  engine: "PlimsollEngine",
  liquidator: "PlimsollLiquidator",
  naiveVault: "NaiveVault",
};

export type NetworkChoice = { chain: Chain; rpcUrl: string; label: string };

/** Let's pick the network from the URL: ?network=local for Anvil, Sepolia otherwise */
export function chooseNetwork(): NetworkChoice {
  const params = typeof window === "undefined" ? new URLSearchParams() : new URLSearchParams(window.location.search);
  if (params.get("network") === "local") {
    return { chain: foundry, rpcUrl: params.get("rpc") ?? "http://127.0.0.1:8545", label: "Local Anvil" };
  }
  return {
    chain: sepolia,
    rpcUrl: params.get("rpc") ?? "https://ethereum-sepolia-rpc.publicnode.com",
    label: "Ethereum Sepolia",
  };
}

const basePath = process.env.NEXT_PUBLIC_BASE_PATH ?? "";

export async function loadContracts(chainId: number): Promise<{ deployment: Deployment; abis: AbiBook }> {
  const deploymentResponse = await fetch(`${basePath}/deployments/${chainId}.json`, { cache: "no-store" });
  if (!deploymentResponse.ok) throw new Error(`No deployment found for chain ${chainId} yet`);
  const deployment = (await deploymentResponse.json()) as Deployment;
  const abis: AbiBook = {};
  await Promise.all(
    Object.entries(ABI_FILES).map(async ([label, fileName]) => {
      const abiResponse = await fetch(`${basePath}/abi/${fileName}.json`);
      abis[label] = (await abiResponse.json()) as Abi;
    }),
  );
  return { deployment, abis };
}

export function makeReadClient(network: NetworkChoice): PublicClient {
  return createPublicClient({ chain: network.chain, transport: http(network.rpcUrl) }) as PublicClient;
}

/** Now I will connect MetaMask (or any injected wallet) and switch it to the right chain */
export async function connectWallet(network: NetworkChoice): Promise<{ wallet: WalletClient; account: Address }> {
  const injected = (window as unknown as { ethereum?: { request: (args: unknown) => Promise<unknown> } }).ethereum;
  if (!injected) throw new Error("No wallet found. Install MetaMask to send transactions.");
  const wallet = createWalletClient({ chain: network.chain, transport: custom(injected) });
  const [account] = await wallet.requestAddresses();
  try {
    await wallet.switchChain({ id: network.chain.id });
  } catch {
    await wallet.addChain({ chain: network.chain });
  }
  return { wallet, account };
}

export function formatWad(value: bigint, digits = 4): string {
  const sign = value < 0n ? "-" : "";
  const absolute = value < 0n ? -value : value;
  const whole = absolute / WAD;
  const fraction = (absolute % WAD).toString().padStart(18, "0").slice(0, digits);
  return `${sign}${whole.toLocaleString("en-US")}.${fraction}`;
}

export function formatUsdc(value: bigint): string {
  return formatWad(value * 10n ** 12n, 2);
}

export function formatPct(valueWad: bigint, digits = 2): string {
  return `${(Number(valueWad) / 1e16).toFixed(digits)}%`;
}
