---
name: access-control-audit
description: Use when you must enumerate who can change a deployed protocol and prove nothing unexpected holds power, for any protocol on any EVM chain. Trigger phrases include "ownership audit", "who owns these contracts", "who can upgrade", "list every admin", "privileged roles", "role audit", "hasRole check", "RoleGranted events", "AccessControl roles", "ACM permissions", "pending owner", "did the deployer keep any role", "revoke the deployer", "retired key still has access", "post-launch handover check", "Safe owners and thresholds", "privilege leak", "access control drift". Covers on-chain reads of owners, pending owners, admins and proxy admins, role replay from logs reconfirmed with hasRole, Safe and timelock hygiene, comparison with an expected map and a denylist, and the exact fix calls batched per Safe. Do NOT use to review access-control code in Solidity source before deploy (use the `solidity-audit` access-control agent), for building or signing the fix batch (use `safe-batch-ops`), or for proxy upgrade safety (use `upgrade-verification`).
---

# Access-control audit (deployed contracts)

The question is "who can change this protocol right now, and is each of them expected?" It is
answered from chain state at one pinned block, never from deploy scripts or docs, because ownership
moves after deploy. Events tell you where to look; direct reads (`owner()`, `hasRole`,
`hasPermission`) decide the answer, because log queries can silently drop pages.

## Outcomes we are looking for

### Outcome 1: every privilege is enumerated
- *Signal:* the record lists, per contract, every owner, pending owner, admin, proxy admin, role
  holder and Safe or timelock member, read at one pinned block.
- *Signal:* role sets from log replay equal role sets from direct `hasRole` reconcile; the record
  says how many calls the reconcile made and how many grants it found that the logs missed.

### Outcome 2: every privilege is expected
- *Signal:* each holder maps to an entry in an expected map (allowlist) with the functions it may
  hold; anything else is a finding.
- *Signal:* every denylist key (deployer EOAs, retired keys, old signers) has zero privileges, by
  direct check on every state-changing function.

### Outcome 3: every finding comes with its fix
- *Signal:* each leak has the exact revoke or transfer call, its calldata, and the Safe that must
  send it, ready for `safe-batch-ops`.

## Method: three passes and a sweep

### Pass 1: state reads
For each contract (and the implementation behind each proxy):
- Call every zero-argument view that returns an address or bool and looks privileged (`owner`,
  `pendingOwner`, `admin`, `pendingAdmin`, `guardian`, `accessControlManager`, `treasury`...). The
  easiest complete way: take the ABI and call every zero-argument view, then keep address results.
- Call every `bool f(address)` view (`isOwner`, `isOperator`, `isKeeper`...) for a candidate list:
  known protocol addresses, deployer and retired keys, Safe owners.
- Read EIP-1967 implementation, admin and beacon slots, and the admin's `owner()`.
- Simulate each implementation's `initialize` with `eth_call`: it must revert as already initialized.
- Resolve each address to a label from the expected map. An unlabeled address is a finding.

### Pass 2: roles from logs, then reconcile
- **OpenZeppelin AccessControl**: replay `RoleGranted`, `RoleRevoked`, `RoleAdminChanged` from the
  contract's deploy block. Decode role ids with a dictionary (`keccak256("MINTER_ROLE")`...).
  Enumerable variants allow `getRoleMemberCount` and `getRoleMember` as a direct check.
- **Function-level ACMs** (Venus AccessControlManager and similar): permission is
  `keccak256(abi.encodePacked(contract, functionSig))`. Replay `PermissionGranted` and
  `PermissionRevoked`, then build the dictionary from every (contract, function signature) of the
  set, plus the zero address for "any contract" grants.
- **Replay twice with different chunk sizes** and compare. RPCs drop or truncate `eth_getLogs`
  pages without an error.
- **Reconcile by direct reads**: `hasRole(role, account)` for every known role and every candidate
  account, and `hasPermission(account, contract, sig)` for every denylist key on every
  state-changing function. A grant the direct read finds that the logs did not is a finding about
  the log source as well.

### Pass 3: Safe and timelock hygiene
- Safes: owners, threshold, nonce, modules, guard, fallback handler, singleton and proxy codehash
  (`safe-batch-ops/scripts/safe-state.sh`). Compare singleton and handler codehashes with the
  official release builds.
- Timelocks: `getMinDelay()`, proposer, executor, canceller and admin role members. An admin role
  held by anything but the timelock itself is a finding.

### Sweep: outside the known set
- Chain-wide scan of `OwnershipTransferred`, `OwnershipTransferStarted`, `RoleGranted` and
  `AdminChanged` events that name a protocol key or admin, from any contract. Fetch each chunk more
  than once.
- Every contract created by a protocol key: compute the CREATE address of each nonce
  (`cast compute-address <key> --nonce <n>`), and check the ones outside the set.

## Compare and report

- **Expected map**: holder label to the exact list of contracts and functions it may hold, per
  phase (deploy, launch, post-timelock). Holders that should be idle fail on any privilege.
- **Denylist**: deployer EOAs and retired keys. Any hit is a leak.
- **Verdict**: CLEAN, LEAK (with findings), or PENDING (a planned handover is not done yet: a
  pending owner, a threshold below its final value).
- **Fix calls**: for each leak, the call (`revokeRole`, `revokeCallPermission`, `transferOwnership`,
  `acceptOwnership`, `removeOwner`), its calldata from `cast calldata`, and which Safe sends it.
  Group by Safe so each Safe gets one batch.
- **Cross-check**: an independent second run (another agent or tool, without access to the first
  result) on a nearby block. Equal role sets and zero field mismatches raise confidence that a pass
  did not miss a source.

## Anti-patterns

- **Roles taken from events only.** A dropped `getLogs` page hides a grant, and the audit reports
  CLEAN. Seen with public RPCs that cap ranges or results quietly.
- **Only `owner()` checked.** Two-step ownership leaves `pendingOwner` set; whoever holds it can
  take ownership later.
- **Implementations skipped because "the proxy is what matters".** An uninitialized implementation
  can be initialized by anyone, and some implementations hold their own roles.
- **The deployer is checked for roles it was given, not for every function.** A wildcard grant (zero
  address contract) or a grant on a contract outside the list is missed.
- **Immutable privileged fields ignored.** They cannot be revoked; the record must say whether each
  is inert and why.
- **Fix advice without the sending Safe.** The reader still has to work out who can call
  `revokeRole`, which is where mistakes happen.

## Recommended tools and practices (as of 2026-12-22)

### Outcome: every privilege is enumerated
- **`cast call` / `cast storage` at `--block <n>`** for all reads at one pinned block.
- **An archive RPC for log replay**, with chunked queries (a few thousand blocks) run twice at
  different sizes. Pruned or "lite" endpoints return partial history.
- **`safe-batch-ops/scripts/safe-state.sh`** for Safe hygiene.
- **`upgrade-verification/scripts/proxy-slots.sh`** for proxy admin hops and initializer locks.

### Outcome: every privilege is expected
- **A committed expected-map config per chain** (records to load, allowlist with allowed
  function signatures, denylist, per-phase rules), and a validator with exit codes PASS, FAIL,
  could-not-run and PENDING, so CI and monitors can run the same check. Forge's validator is the
  model; a generic script will be extracted here once it stabilizes.

### Outcome: every finding comes with its fix
- **`cast calldata`** for each fix call, and **`safe-batch-ops`** to batch, hash, fork-test and
  execute them.

## References

- `references/forge-964-example.md`: the Forge 964 audit (48 contracts, 5 Safes, admin layer),
  98 ACM pairs reconciled, a cross-check by a second agent, and one operator question about a key
  holding two roles.
