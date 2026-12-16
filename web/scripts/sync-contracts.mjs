// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: sync-contracts.mjs
// So, copy the ABIs and deployment addresses into public/ so the dashboard can fetch them at runtime
// ==========================================================================
import { cpSync, existsSync, mkdirSync, readdirSync } from "node:fs";
import { join } from "node:path";

const projectRoot = new URL("../..", import.meta.url).pathname;
const publicFolder = new URL("../public", import.meta.url).pathname;
mkdirSync(join(publicFolder, "abi"), { recursive: true });
mkdirSync(join(publicFolder, "deployments"), { recursive: true });
for (const abiFile of readdirSync(join(projectRoot, "keeper", "abi"))) {
  cpSync(join(projectRoot, "keeper", "abi", abiFile), join(publicFolder, "abi", abiFile));
}
const deploymentFolder = join(projectRoot, "contracts", "deployments");
if (existsSync(deploymentFolder)) {
  for (const deploymentFile of readdirSync(deploymentFolder)) {
    cpSync(join(deploymentFolder, deploymentFile), join(publicFolder, "deployments", deploymentFile));
  }
}
const runsFolder = join(projectRoot, "keeper", "runs");
if (existsSync(runsFolder)) {
  mkdirSync(join(publicFolder, "runs"), { recursive: true });
  for (const runFile of readdirSync(runsFolder)) {
    cpSync(join(runsFolder, runFile), join(publicFolder, "runs", runFile));
  }
}
console.log("Contracts, ABIs and demo runs synced into web/public");
