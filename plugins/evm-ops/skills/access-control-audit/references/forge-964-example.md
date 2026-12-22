# Worked example: Forge on Bittensor EVM mainnet (chain 964), December 2026

Read only, one pinned block, RPC key through the environment. Scope: the 48 contracts of the
bytecode proof, 5 Safes, and an admin layer (2 timelocks, 3 proxy admins). Addresses are omitted
from this public copy; holders are named by role.

**Verdict: CLEAN.** No leak. One operator question raised.

## Pass 1: state reads

- Every zero-argument view of each contract's ABI was called (implementation ABI through the proxy;
  for the Unitroller, the Diamond and all facet ABIs). Every `bool f(address)` view was called for
  25 candidate accounts.
- Result shape, per contract: owner or admin = SECURE Safe, ACM pointer = the one AccessControlManager,
  proxy admin = the ACM-gated ProxyAdmin. All 22 ACM pointers named the same ACM. One pointer had no
  getter (the Comptroller's), so it was read from its storage slot.
- All 10 implementations: `initialize` by `eth_call` reverts as already initialized.
- One immutable field named the deployer (a market seeder's `seeder()`). The record explains why it
  is inert: its only function needs an empty market, the market has burned shares, and the seeder
  holds no ACM role.

## Pass 2: ACM from logs, then reconcile

- Replay from the ACM deploy block: 321 logs (role and permission events). Run twice with 5000-block
  and 997-block chunks: identical.
- Role ids decoded from `PermissionGranted` plus a dictionary of
  `keccak256(abi.encodePacked(contract, signature))` for every function and address in the set.
  Unknown roles: 0.
- Reconcile: `hasRole` for 99 roles by 64 accounts (6336 calls) found 0 grants missing from the
  replay. `hasPermission` for the deployer and two retired keys on every state-changing function of
  every contract and of the zero address (2355 calls): 0 hits.
- `DEFAULT_ADMIN_ROLE` history was listed grant by grant, to show the deployer and an old oracle
  deployer each received it and later had it revoked.

## Pass 3: Safe hygiene

5 Safes, same proxy codehash. Singleton codehash equal to the SafeL2 1.4.1 package build; fallback
handler codehash equal to the CompatibilityFallbackHandler 1.4.1 that Sourcify verifies on Ethereum.
No modules, no guard. Owners and thresholds recorded before and after the signer add.

Timelocks: min delay, and each role's member count and members. `TIMELOCK_ADMIN_ROLE` held only by
the timelock itself.

## Sweep outside the set

- Chain-wide scan from a block well before deploy: each 2000-block chunk fetched 3 times; 0 chunks
  disagreed. 63 key-related events, 0 from contracts outside the set.
- CREATE addresses of every nonce of each protocol key: the deployer created 34 contracts, all in the
  set. An old oracle deployer created 17, of which 3 were outside the set (two retired
  implementations and a probe contract); each was checked and holds nothing.

## Privileged EOAs, graded

| Holder | Privileges | Expected |
|---|---|---|
| deployer | sole Safe owner (pre-switch), one inert immutable | yes, until the Safe switch |
| TWAP keeper | ACM: TWAP update functions | yes |
| liquidator key | executor operator, and ACM: pause functions on the emergency pauser | operator to confirm: one key holds two roles |
| retired keys (2) | nothing | yes |

Optional fix given for the operator question, batched for SECURE:
`ACM.revokeCallPermission(pauser, "pauseAll()", liquidatorKey)`, the same for the other pause
functions, then `giveCallPermission` to a separate pause key.

## Cross-check

A second agent (Codex, sandboxed, read-only network) built passes 1 and 2 independently from the
address list at a block 5 later, without seeing the first result: the same 98 ACM pairs and 0
mismatches in 129 owner, admin and pending fields. Its extra notes (sole-owner Safes before the
switch, upgrades that bypass the timelocks until the planned switch-over, an unverified admin layer)
were recorded as expected states, not leaks.

## What Forge built from this

A per-chain validator (`validate-ownership.mjs`) with a committed config: records to load, allowlist
with allowed signatures, denylist, per-phase expected-owner rules, and exit codes 0 PASS, 1 FAIL,
2 could not run, 3 PENDING. Each run writes a JSON and Markdown report with block, time, git sha and
redacted RPCs.
