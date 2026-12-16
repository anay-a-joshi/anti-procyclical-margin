"use client";
// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: page.tsx
// So, the whole dashboard is one page with 4 tabs:
//   Borrow        connect MetaMask, get test tokens, open and close a repo with a live haircut quote
//   Risk Monitor  every repo in both vaults: health, state and the cure-window countdown
//   Oracle Watch  the 3 price sources, the median, the deviation guard and the haircut breakdown
//   Side by Side  the NaiveVault vs PLIMSOLL result from the last on-chain demo run
// ==========================================================================

import { useCallback, useEffect, useMemo, useState } from "react";
import type { Address, PublicClient, WalletClient } from "viem";
import {
  REPO_STATES,
  USDC_UNIT,
  WAD,
  chooseNetwork,
  connectWallet,
  formatPct,
  formatUsdc,
  formatWad,
  loadContracts,
  makeReadClient,
  type AbiBook,
  type Deployment,
} from "@/lib/chain";

type TabName = "borrow" | "risk" | "oracle" | "replay";
type OracleView = { prices: bigint[]; ages: bigint[]; accepted: boolean[]; median: bigint; tripped: boolean };
type HaircutView = { haircut: bigint; logHaircut: bigint; sigmaEff: bigint; windowSecs: bigint; gap: bigint; naive: bigint };
type RepoRow = { vault: "PLIMSOLL" | "Naive"; id: number; borrower: string; collateral: bigint; debt: bigint; health: bigint; state: number; deadline: bigint };

const SOURCE_NAMES = ["Reference feed (Chainlink)", "Signed feed (EIP-712)", "Thin pool TWAP"];
const NEVER = 2n ** 255n;

export default function DashboardPage() {
  // So, the network comes from the URL, which only exists in the browser; I wait for mount to avoid a hydration mismatch
  const [mounted, setMounted] = useState(false);
  useEffect(() => setMounted(true), []);
  const network = useMemo(() => chooseNetwork(), [mounted]);
  const [tab, setTab] = useState<TabName>("borrow");
  const [reader, setReader] = useState<PublicClient | null>(null);
  const [deployment, setDeployment] = useState<Deployment | null>(null);
  const [abis, setAbis] = useState<AbiBook>({});
  const [loadError, setLoadError] = useState<string>("");
  const [wallet, setWallet] = useState<WalletClient | null>(null);
  const [account, setAccount] = useState<Address | null>(null);
  const [oracleView, setOracleView] = useState<OracleView | null>(null);
  const [haircutView, setHaircutView] = useState<HaircutView | null>(null);
  const [repoRows, setRepoRows] = useState<RepoRow[]>([]);
  const [balances, setBalances] = useState<{ weth: bigint; usdc: bigint }>({ weth: 0n, usdc: 0n });
  const [collateralInput, setCollateralInput] = useState("1");
  const [loanInput, setLoanInput] = useState("");
  const [activity, setActivity] = useState<string[]>([]);
  const [busy, setBusy] = useState(false);
  const [replayRun, setReplayRun] = useState<Record<string, unknown> | null>(null);
  const [nowTs, setNowTs] = useState<bigint>(0n);

  const log = useCallback((line: string) => setActivity((previous) => [`${new Date().toLocaleTimeString()}  ${line}`, ...previous].slice(0, 40)), []);

  // --------------------------------------------------------------------------
  // Loading
  // --------------------------------------------------------------------------

  useEffect(() => {
    if (!mounted) return;
    // Let's fetch the addresses and ABIs for the chosen network
    const client = makeReadClient(network);
    setReader(client);
    loadContracts(network.chain.id)
      .then(({ deployment: loaded, abis: loadedAbis }) => {
        setDeployment(loaded);
        setAbis(loadedAbis);
      })
      .catch((error: Error) => setLoadError(error.message));
    fetch(`${process.env.NEXT_PUBLIC_BASE_PATH ?? ""}/runs/side_by_side_${network.chain.id === 31337 ? "local" : "sepolia"}.json`, { cache: "no-store" })
      .then((response) => (response.ok ? response.json() : null))
      .then((run) => setReplayRun(run))
      .catch(() => setReplayRun(null));
  }, [network, mounted]);

  const read = useCallback(
    async (label: string, functionName: string, args: unknown[] = []) => {
      if (!reader || !deployment) throw new Error("not ready");
      return reader.readContract({ address: deployment[label] as Address, abi: abis[label], functionName, args } as never);
    },
    [reader, deployment, abis],
  );

  const refresh = useCallback(async () => {
    if (!reader || !deployment || !abis.oracle) return;
    try {
      const block = await reader.getBlock();
      setNowTs(block.timestamp);
      const weth = deployment.weth as Address;
      const status = (await read("oracle", "oracleStatus", [weth])) as [bigint[], bigint[], boolean[], bigint, boolean];
      setOracleView({ prices: status[0], ages: status[1], accepted: status[2], median: status[3], tripped: status[4] });
      const haircut = (await read("margin", "requiredHaircut", [weth, block.timestamp])) as bigint[];
      const naive = (await read("margin", "naiveHaircut", [weth])) as bigint;
      setHaircutView({ haircut: haircut[0], logHaircut: haircut[1], sigmaEff: haircut[2], windowSecs: haircut[3], gap: haircut[4], naive });
      // Now I will read every repo in both vaults (fine for a demo-sized book; the contracts never loop)
      const rows: RepoRow[] = [];
      const engineCount = Number((await read("engine", "nextRepoId")) as bigint) - 1;
      for (let id = 1; id <= engineCount; id++) {
        const health = (await read("engine", "healthOf", [BigInt(id)])) as [bigint, bigint, bigint, number, bigint, boolean];
        const parties = (await read("engine", "repoParties", [BigInt(id)])) as [string, string, string, bigint];
        const deadline = (await read("liquidator", "callDeadlineOf", [BigInt(id)])) as bigint;
        rows.push({ vault: "PLIMSOLL", id, borrower: parties[0], collateral: parties[3], debt: health[4], health: health[2], state: Number(health[3]), deadline });
      }
      const naiveCount = Number((await read("naiveVault", "nextRepoId")) as bigint) - 1;
      for (let id = 1; id <= naiveCount; id++) {
        const health = (await read("naiveVault", "healthOf", [BigInt(id)])) as [bigint, bigint, bigint, number, bigint];
        const repo = (await read("naiveVault", "repos", [BigInt(id)])) as unknown[];
        rows.push({ vault: "Naive", id, borrower: String(repo[0]), collateral: repo[8] as bigint, debt: health[4], health: health[2], state: Number(health[3]), deadline: 0n });
      }
      setRepoRows(rows);
      if (account) {
        setBalances({
          weth: (await read("weth", "balanceOf", [account])) as bigint,
          usdc: (await read("usdc", "balanceOf", [account])) as bigint,
        });
      }
    } catch (error) {
      setLoadError((error as Error).message.split("\n")[0]);
    }
  }, [reader, deployment, abis, read, account]);

  useEffect(() => {
    refresh();
    const timer = setInterval(refresh, 12_000);
    return () => clearInterval(timer);
  }, [refresh]);

  // --------------------------------------------------------------------------
  // Transactions
  // --------------------------------------------------------------------------

  const send = useCallback(
    async (label: string, functionName: string, args: unknown[], note: string) => {
      if (!wallet || !account || !reader || !deployment) throw new Error("Connect your wallet first");
      log(`${note}...`);
      const hash = await wallet.writeContract({ address: deployment[label] as Address, abi: abis[label], functionName, args, account, chain: network.chain } as never);
      await reader.waitForTransactionReceipt({ hash });
      log(`${note} confirmed (${hash.slice(0, 10)}...)`);
    },
    [wallet, account, reader, deployment, abis, network, log],
  );

  const runAction = useCallback(
    async (action: () => Promise<void>) => {
      setBusy(true);
      try {
        await action();
        await refresh();
      } catch (error) {
        log(`Oops! ${(error as Error).message.split("\n")[0]}`);
      } finally {
        setBusy(false);
      }
    },
    [refresh, log],
  );

  const onConnect = () =>
    runAction(async () => {
      const connected = await connectWallet(network);
      setWallet(connected.wallet);
      setAccount(connected.account);
      log(`Wallet connected: ${connected.account}`);
    });

  const onFaucet = () =>
    runAction(async () => {
      await send("weth", "faucet", [account, 5n * WAD], "Minting 5 test WETH");
      await send("usdc", "faucet", [account, 20_000n * USDC_UNIT], "Minting 20,000 test USDC");
    });

  const collateralWad = useMemo(() => {
    const parsed = Number(collateralInput);
    return Number.isFinite(parsed) && parsed > 0 ? BigInt(Math.round(parsed * 1e6)) * 10n ** 12n : 0n;
  }, [collateralInput]);
  const maxLoanUsdc = useMemo(() => {
    if (!oracleView || !haircutView || collateralWad === 0n) return 0n;
    return (((collateralWad * oracleView.median) / WAD) * (WAD - haircutView.haircut)) / WAD / 10n ** 12n;
  }, [oracleView, haircutView, collateralWad]);

  const onOpen = () =>
    runAction(async () => {
      if (!deployment) return;
      const loanUsdc = loanInput ? BigInt(Math.round(Number(loanInput) * 1e6)) : (maxLoanUsdc * 90n) / 100n;
      await send("weth", "approve", [deployment.engine, collateralWad], "Approving collateral");
      const maturity = nowTs + 7n * 86_400n;
      await send("engine", "openRepo", [deployment.weth, collateralWad, loanUsdc, maturity, deployment.deployer], `Opening repo: ${formatUsdc(loanUsdc)} USDC against ${collateralInput} WETH`);
    });

  const onClose = (repoId: number, debt: bigint) =>
    runAction(async () => {
      if (!deployment) return;
      await send("usdc", "approve", [deployment.engine, debt + debt / 100n + USDC_UNIT], "Approving repayment");
      await send("engine", "closeRepo", [BigInt(repoId)], `Closing repo ${repoId}`);
    });

  const onTopUp = (repoId: number) =>
    runAction(async () => {
      if (!deployment) return;
      await send("weth", "approve", [deployment.engine, WAD / 2n], "Approving top-up");
      await send("engine", "addCollateral", [BigInt(repoId), WAD / 2n], `Adding 0.5 WETH to repo ${repoId}`);
    });

  const myRows = repoRows.filter((row) => row.vault === "PLIMSOLL" && account && row.borrower.toLowerCase() === account.toLowerCase() && row.state !== 4);

  // --------------------------------------------------------------------------
  // Rendering
  // --------------------------------------------------------------------------

  if (!mounted) return null;

  return (
    <>
      <header>
        <div className="wrap nav">
          <div className="brand"><span className="mark" />PLIMSOLL</div>
          <div className="tabs">
            {(["borrow", "risk", "oracle", "replay"] as TabName[]).map((name) => (
              <button key={name} className={`tab ${tab === name ? "active" : ""}`} onClick={() => setTab(name)}>
                {{ borrow: "Borrow", risk: "Risk Monitor", oracle: "Oracle Watch", replay: "Side by Side" }[name]}
              </button>
            ))}
            {/* So, let's give a way back to the project site from the dashboard */}
            <a className="tab" href="https://anay-a-joshi.github.io/anti-procyclical-margin/" style={{ textDecoration: "none", color: "var(--green)" }}>Project site ↗</a>
          </div>
          <span className="pill">{network.label}</span>
          {account ? <span className="pill ok mono">{account.slice(0, 6)}...{account.slice(-4)}</span> : <button className="btn primary" onClick={onConnect} disabled={busy}>Connect wallet</button>}
        </div>
      </header>
      <main className="wrap">
        {loadError && <div className="card" style={{ marginBottom: 16, borderColor: "rgba(255,181,71,.5)" }}><b className="c-amber">Note:</b> {loadError}</div>}

        {tab === "borrow" && (
          <div className="grid g2">
            <div className="card lit">
              <h2>Open a repo (atomic DvP)</h2>
              <p className="muted">Post test WETH as collateral and receive test USDC from the lender in one transaction. The haircut below is read live from <code>requiredHaircut()</code>.</p>
              <div className="row" style={{ marginTop: 12 }}>
                <button className="btn" onClick={onFaucet} disabled={!account || busy} title={account ? "Mint 5 test WETH and 20,000 test USDC" : "Connect your wallet first (top right)"}>Get test tokens</button>
                <span className="muted mono">WETH {formatWad(balances.weth, 3)} · USDC {formatUsdc(balances.usdc)}</span>
              </div>
              {/* So, let's tell visitors why the buttons are grey until a wallet is connected */}
              {!account && <div className="connect-note">Connect your wallet (top right, MetaMask on Sepolia) to activate Get test tokens and Open repo.</div>}
              <label>Collateral (WETH)</label>
              <input value={collateralInput} onChange={(event) => setCollateralInput(event.target.value)} />
              <label>Loan (USDC), leave empty for 90% of the maximum</label>
              <input value={loanInput} placeholder={maxLoanUsdc ? `max ${formatUsdc(maxLoanUsdc)}` : ""} onChange={(event) => setLoanInput(event.target.value)} />
              <div className="grid g3" style={{ marginTop: 14 }}>
                <div className="stat"><b className="c-green">{haircutView ? formatPct(haircutView.haircut) : "..."}</b><span>Haircut (mine)</span></div>
                <div className="stat"><b className="c-pink">{haircutView ? formatPct(haircutView.naive) : "..."}</b><span>Naive haircut</span></div>
                <div className="stat"><b className="c-cyan">{maxLoanUsdc ? formatUsdc(maxLoanUsdc) : "..."}</b><span>Max loan (USDC)</span></div>
              </div>
              <div className="row" style={{ marginTop: 16 }}>
                <button className="btn primary" onClick={onOpen} disabled={!account || busy || collateralWad === 0n || oracleView?.tripped}>Open repo</button>
                {oracleView?.tripped && <span className="pill bad">Breaker tripped: new repos paused</span>}
              </div>
            </div>
            <div className="card">
              <h2>My repos</h2>
              {myRows.length === 0 ? <p className="muted">No open repos for this wallet yet.</p> : (
                <table>
                  <thead><tr><th>Repo</th><th className="num">Debt</th><th className="num">Health</th><th>State</th><th></th></tr></thead>
                  <tbody>
                    {myRows.map((row) => (
                      <tr key={row.id}>
                        <td>#{row.id}</td>
                        <td className="num">{formatUsdc(row.debt)}</td>
                        <td className={`num ${row.health < WAD ? "c-pink" : "c-green"}`}>{formatWad(row.health, 3)}</td>
                        <td>{REPO_STATES[row.state]}</td>
                        <td><div className="row"><button className="btn" onClick={() => onTopUp(row.id)} disabled={busy}>+0.5</button><button className="btn" onClick={() => onClose(row.id, row.debt)} disabled={busy}>Close</button></div></td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              )}
              <h2 style={{ marginTop: 20 }}>Activity</h2>
              <div className="log">{activity.length === 0 ? "Waiting for your first transaction..." : activity.map((line, index) => <div key={index}>{line}</div>)}</div>
            </div>
          </div>
        )}

        {tab === "risk" && (
          <div className="card">
            <h2>Risk monitor · every repo in both vaults</h2>
            <p className="muted" style={{ marginBottom: 12 }}>Health = collateral × price × (1 − haircut) / debt. Below 1.0, PLIMSOLL starts a 4-hour cure window; the naive vault liquidates everything at once.</p>
            <table>
              <thead><tr><th>Vault</th><th>Repo</th><th className="num">Collateral</th><th className="num">Debt</th><th className="num">Health</th><th>State</th><th>Cure window</th></tr></thead>
              <tbody>
                {repoRows.map((row) => (
                  <tr key={`${row.vault}-${row.id}`}>
                    <td className={row.vault === "PLIMSOLL" ? "c-green" : "c-pink"}>{row.vault}</td>
                    <td>#{row.id}</td>
                    <td className="num">{formatWad(row.collateral, 3)}</td>
                    <td className="num">{formatUsdc(row.debt)}</td>
                    <td className={`num ${row.state === 1 && row.health < WAD ? "c-pink" : ""}`}>{row.state === 1 || row.state === 2 || row.state === 3 ? formatWad(row.health, 3) : "-"}</td>
                    <td>{REPO_STATES[row.state]}</td>
                    <td className="mono">{row.state === 2 && row.deadline > nowTs ? `${Math.floor(Number(row.deadline - nowTs) / 60)} min left` : row.state === 2 ? "expired" : "-"}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}

        {tab === "oracle" && (
          <div className="grid g2">
            <div className="card lit">
              <h2>Oracle watch · tWETH</h2>
              <div className="row" style={{ marginBottom: 12 }}>
                <span className="mono" style={{ fontSize: 26, fontWeight: 800 }}>${oracleView ? formatWad(oracleView.median, 2) : "..."}</span>
                {oracleView && <span className={`pill ${oracleView.tripped ? "bad" : "ok"}`}>{oracleView.tripped ? "Circuit breaker tripped" : "Median accepted"}</span>}
              </div>
              <table>
                <thead><tr><th>Source</th><th className="num">Price</th><th className="num">Age</th><th>Used?</th></tr></thead>
                <tbody>
                  {oracleView?.prices.map((price, index) => (
                    <tr key={index}>
                      <td>{SOURCE_NAMES[index]}</td>
                      <td className="num">{price === 0n ? "-" : formatWad(price, 2)}</td>
                      <td className="num">{oracleView.ages[index] >= NEVER ? "-" : `${oracleView.ages[index]} s`}</td>
                      <td><span className={`pill ${oracleView.accepted[index] ? "ok" : "bad"}`}>{oracleView.accepted[index] ? "accepted" : "rejected"}</span></td>
                    </tr>
                  ))}
                </tbody>
              </table>
              <p className="muted" style={{ marginTop: 12 }}>Any source more than 3% from the median is ignored. Fewer than 2 agreeing sources trips the breaker: no new repos, no margin calls, but repayment and top-ups always work.</p>
            </div>
            <div className="card">
              <h2>Haircut breakdown</h2>
              <p className="muted mono" style={{ marginBottom: 12 }}>h = z · σ_eff · √T, haircut = 1 − e^(−h)</p>
              <div className="grid g2">
                <div className="stat"><b className="c-violet">{haircutView ? formatPct(haircutView.sigmaEff) : "..."}</b><span>σ_eff (floored, speed-limited)</span></div>
                <div className="stat"><b className="c-cyan">{haircutView ? `${Number(haircutView.windowSecs) / 3600} h` : "..."}</b><span>T = cure + auction + wait</span></div>
                <div className="stat"><b>{haircutView ? formatWad(haircutView.logHaircut, 4) : "..."}</b><span>h (log-haircut)</span></div>
                <div className="stat"><b className="c-green">{haircutView ? formatPct(haircutView.haircut) : "..."}</b><span>Haircut · max LTV {haircutView ? formatPct(WAD - haircutView.haircut) : ""}</span></div>
              </div>
              <p className="muted" style={{ marginTop: 14 }}>The naive vault charges <b className="c-pink">{haircutView ? formatPct(haircutView.naive) : "..."}</b>: spot EWMA volatility, no floor, a 1-hour window, and one price venue.</p>
            </div>
          </div>
        )}

        {tab === "replay" && (
          <div className="card lit">
            <h2>Side by side · the October 10 test, run on-chain</h2>
            {replayRun ? (
              <div className="grid g4" style={{ marginTop: 10 }}>
                <div className="stat"><b className="c-pink">{String(replayRun.naive_liquidated)} / {String(replayRun.repos_per_vault)}</b><span>Naive vault liquidated</span></div>
                <div className="stat"><b className="c-green">{String(replayRun.plimsoll_margin_called)} / {String(replayRun.repos_per_vault)}</b><span>PLIMSOLL margin calls</span></div>
                <div className="stat"><b>${Number(replayRun.median_price).toFixed(2)}</b><span>Honest median price</span></div>
                <div className="stat"><b className="c-amber">${Number(replayRun.attacked_twap).toFixed(2)}</b><span>Manipulated pool TWAP (rejected)</span></div>
              </div>
            ) : (
              <p className="muted">No demo run published yet. Run <code>python keeper/main.py --stage demo</code>, then copy <code>keeper/runs/</code> into <code>web/public/runs/</code>.</p>
            )}
            <p className="muted" style={{ marginTop: 16 }}>Same borrowers, same loans, same attack: a thin pool pushed 35% below the market. The naive vault reads that one venue and liquidates everyone; PLIMSOLL's median-of-3 oracle rejects the bad print. Full research charts are on the <a href="../#research">project site</a>.</p>
          </div>
        )}
      </main>
    </>
  );
}
