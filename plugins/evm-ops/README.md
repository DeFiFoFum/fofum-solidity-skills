# evm-ops

EVM smart contract operations toolkit for Claude Code. Provides skills and tools for managing live smart contracts: fetching verified source, generating upgrade diffs, validating storage layouts, building Gnosis Safe transactions, and simulating on Tenderly.

## Skills

| Skill | Purpose |
|-------|---------|
| `etherscan-source` | Fetch verified source from Etherscan V2 API |
| `contract-diff` | Generate side-by-side HTML diffs for upgrade review |
| `validate-storage-upgrade` | Validate storage layout safety before proxy upgrades |
| `safe-tx-builder` | Generate Gnosis Safe Transaction Builder JSON files |
| `tenderly-simulate` | Simulate Safe transaction batches on Tenderly |
| `safe-batch-ops` | Prove a Safe batch before signing: local safeTxHash vs `getTransactionHash`, Anvil fork execution with impersonated owners, owner changes, GS error codes, post-state checks |
| `upgrade-verification` | Prove a proxy upgrade: storage layout rules (gaps, ERC-7201, inheritance), implementation bytecode, initializer lock, admin call path |
| `bytecode-provenance` | Prove deployed code equals a tagged commit (immutables and metadata masked), then publish on Sourcify v2 |
| `access-control-audit` | Enumerate every owner, admin and role on deployed contracts, reconcile logs with direct reads, report leaks with fix calls |

## Scripts (no install step)

The four on-chain ops skills above ship small scripts under `skills/<skill>/scripts/`. They need only Foundry (`cast`, `anvil`, `forge`), `jq`, Python 3 and Node 18+. They read the RPC URL from the `RPC_URL` (or `FORK`) environment variable and never print it.

| Script | Purpose |
|---|---|
| `safe-batch-ops/scripts/safe-tx-hash.py` | Local EIP-712 safeTxHash of a Transaction Builder batch, checked against the Safe |
| `safe-batch-ops/scripts/safe-state.sh` | Owners, threshold, nonce, modules, guard, fallback handler, singleton |
| `safe-batch-ops/scripts/safe-fork-exec.sh` | Anvil only: approveHash by impersonated owners, execute with v=1 signatures |
| `upgrade-verification/scripts/proxy-slots.sh` | EIP-1967 slots, admin owner, initializer versions (OZ v4 and v5) |
| `upgrade-verification/scripts/layout-normalize.sh` | Stable storage layout JSON for diffs |
| `bytecode-provenance/scripts/bytecode-compare.mjs` | EXACT / MATCH-EXCL-METADATA / MISMATCH against a build artifact |

## Prerequisites

- [Bun](https://bun.sh) (for running TypeScript tools)
- [Foundry](https://getfoundry.sh) (for `validate-storage-upgrade`)
- Etherscan V2 API key (`ETHERSCAN_V2_API_KEY` in `.env`)
- Tenderly credentials (`TENDERLY_USER`, `TENDERLY_PROJECT`, `TENDERLY_ACCESS_KEY` in `.env`)

## Quick Start

See [QUICKSTART.md](./QUICKSTART.md) for setup and first-run instructions.

## Commands

- `/upgrade-pipeline`: Orchestrate a full upgrade: diff, validate storage, build Safe TX, simulate
- `/validate-env`: Check that all required tools and env vars are present

## Supply Chain Note

This plugin includes TypeScript tools (Bun-runnable). Review `tools/` before installing if supply chain is a concern. The `lib/d_code-diff/` directory is a vendored copy of a diff rendering library (depends on `diff2html`).
