---
name: upgrade-verification
description: Use when a proxy upgrade must be proven safe before a Safe or timelock executes it, for any protocol on any EVM chain. Trigger phrases include "is this upgrade safe", "verify the upgrade tx", "storage layout diff", "__gap math", "ERC-7201 namespaced storage", "inheritance order changed", "is the implementation initializer locked", "_disableInitializers", "reinitializer version", "which ProxyAdmin owns this proxy", "EIP-1967 slots", "read the implementation slot", "upgradeToAndCall", "beacon proxy", "upgrade call path". Covers the storage-layout pass rules, the new implementation's bytecode against a tagged build, the initializer lock, the reinitializer version, and the admin chain from proxy to ProxyAdmin to Safe or timelock. Do NOT use to run the existing layout diff tool by itself (use `validate-storage-upgrade`), for the full diff, Safe JSON and Tenderly run (use `upgrade-pipeline`), for proving non-upgrade deployments (use `bytecode-provenance`), or for hashing and signing the Safe batch (use `safe-batch-ops`).
---

# Upgrade verification

An upgrade is three claims, and each needs its own evidence: the new implementation keeps every
existing storage slot meaning the same thing; the new implementation is the code at a known commit
and cannot be taken over through its initializer; and the upgrade call goes through the admin
chain the protocol says it does. A failed upgrade corrupts live state, and a second upgrade cannot
always repair it.

## Outcomes we are looking for

### Outcome 1: no live storage changes meaning
- *Signal:* the record has the old and new normalized layouts and a per-slot verdict, and every
  existing variable keeps label (or a documented rename), type, slot and offset.
- *Signal:* namespaced (ERC-7201) structs are checked member by member, not only the top level.

### Outcome 2: the new implementation is the reviewed code, and locked
- *Signal:* runtime bytecode equals the build at a tagged commit (EXACT or MATCH-EXCL-METADATA with
  the reason stated).
- *Signal:* the implementation's initializer version reads as the locked value, and calling
  `initialize` on it reverts.

### Outcome 3: the upgrade goes through the expected admin chain
- *Signal:* the record names each hop with an on-chain read at a pinned block: proxy admin slot,
  ProxyAdmin owner (or ACM role holder), Safe or timelock, and timelock delay if any.

## Storage layout pass rules

Generate both layouts with `forge inspect <path.sol:Name> storage-layout --json` (old from the
deployed commit or verified source, new from the candidate), normalize with
`scripts/layout-normalize.sh`, then diff. PASS only if all of these hold:

1. **Every existing entry keeps slot, offset and type.** Label changes pass only as a documented
   deprecation rename (`x` to `__deprecated_x`) with the same type.
2. **New variables are appended** after the last existing entry, or take slots that a `__gap` gave
   up. Nothing is inserted between existing entries.
3. **`__gap` shrinks by exactly the slots added in front of it.** Gap end slot stays the same: old
   `gap.slot + gap.length == new gap.slot + new gap.length`. Count packing: two `uint128` added
   together use one slot, so the gap shrinks by 1, not 2.
4. **Inheritance order is unchanged.** C3 linearization decides layout order. A reordered `is A, B`
   moves whole parents. Compare the `contract` field sequence of the layout, not only the source.
5. **Struct and mapping value types are unchanged.** A member added to the end of a struct stored
   in a mapping is safe; in a fixed array or in a struct followed by other state it is not.
6. **ERC-7201 namespaced storage.** The top-level layout does not show these variables. Check that
   the namespace id string is unchanged (the `@custom:storage-location erc7201:<id>` annotation),
   the slot constant equals
   `keccak256(abi.encode(uint256(keccak256(id)) - 1)) & ~bytes32(uint256(0xff))`, and the struct
   members follow rules 1 to 5 inside the struct. `cast index-erc7201 <id>` gives the slot.
7. **Types renumbered by the compiler are not changes.** `t_struct(S)2446_storage` and
   `t_contract(I)198` suffixes renumber on unrelated edits; the normalizer strips them.

The sibling `validate-storage-upgrade` tool reports these as SLOT SHIFTED, TYPE CHANGED, GAP GREW,
GAP END SLOT CHANGED and similar. Use it for the diff, and this section for the reasoning.

## Implementation checks

1. **Bytecode equals the tagged build.** Use `bytecode-provenance` with the implementation address
   and the artifact built at the tag. Record EXACT or MATCH-EXCL-METADATA and why.
2. **Initializer locked.** The implementation constructor calls `_disableInitializers()`.
   `scripts/proxy-slots.sh <proxy>` shows `implInitialized`: 255 for OpenZeppelin v4 (low byte of
   slot 0, only when Initializable is first in the layout) or `2^64 - 1` for v5 (ERC-7201 slot).
   Also simulate: `cast call <impl> "initialize(...)" <args>` must revert.
3. **Reinitializer version.** If the upgrade calls `upgradeToAndCall(impl, reinitializeV2(...))`,
   the function is `reinitializer(N)` with N greater than the proxy's current version (read from
   the proxy, not the implementation). After the fork run the proxy's version reads N.
4. **No selector clash** between the proxy admin interface and the new implementation, for
   transparent proxies: `forge inspect <Impl> methodIdentifiers` must not contain the admin's
   selectors.

## Upgrade call path

Read every hop at one pinned block with `scripts/proxy-slots.sh` and `cast call`:

| Proxy kind | Who can upgrade | Read |
|---|---|---|
| Transparent (OZ v4) | ProxyAdmin at the EIP-1967 admin slot, via `upgrade` or `upgradeAndCall` | admin slot, `ProxyAdmin.owner()` |
| Transparent (OZ v5) | ProxyAdmin created by the proxy constructor, via `upgradeAndCall` only | admin slot, `ProxyAdmin.owner()` |
| UUPS | whoever `_authorizeUpgrade` allows on the implementation | the implementation's role or owner check |
| Beacon | the beacon owner, via `UpgradeableBeacon.upgradeTo` | beacon slot, `beacon.owner()`, `beacon.implementation()` |
| Custom admin (for example an ACM-gated ProxyAdmin) | the role holder of the upgrade function | `hasRole` or `hasPermission` for each function |

Then the owner hop: a Safe (owners and threshold from `safe-batch-ops`) or a timelock
(`getMinDelay()`, proposer and executor roles). Compare each hop with the expected map. An admin
that is immutable in the proxy bytecode (some custom proxies) reads as zero in the admin slot:
read it from the proxy's own getter or bytecode instead.

## Anti-patterns

- **The layout diff ran against the previous commit, not the deployed one.** The deployed build may
  be older than the last commit that touched the contract. Take the old layout from the commit the
  deployment record names, or from verified source.
- **`__gap` reduced by the count of new variables, ignoring packing.** Rule 3 counts slots.
- **ERC-7201 contracts pass the top-level diff with nothing to compare.** The namespaced struct was
  never checked.
- **Implementation left initializable.** The proxy was initialized, but the implementation was not
  locked. On UUPS this has let an attacker initialize the implementation and self-destruct or
  upgrade it.
- **The call path was taken from the deploy script, not from chain.** Ownership moved after deploy;
  only a read at a pinned block says who can upgrade now.
- **"Compiles the same" with no commit tag.** Without a tag, nobody can rebuild the evidence.

## Recommended tools and practices (as of 2026-12-22)

### Outcome: no live storage changes meaning
- **`forge inspect ... storage-layout --json` + `scripts/layout-normalize.sh` + `diff -u`**: stable
  diffs that show only semantic changes. Delete the contract's `out/` entry first, because Forge's
  incremental cache can return an artifact without the layout.
- **A committed layout baseline per upgradeable contract**, checked in CI with the same normalizer.
  Drift fails the PR before anyone builds an upgrade.
- **`validate-storage-upgrade` (sibling tool)** for the rule-by-rule verdict.
- **OpenZeppelin Upgrades `validate`** (Foundry plugin) as a second opinion where the project already
  uses it.

### Outcome: the new implementation is the reviewed code, and locked
- **`bytecode-provenance`** for the bytecode match and the tag.
- **`scripts/proxy-slots.sh`** for initializer versions on the proxy and the implementation.

### Outcome: the upgrade goes through the expected admin chain
- **`scripts/proxy-slots.sh`** (EIP-1967 implementation, admin and beacon slots, admin `owner()`).
- **`safe-batch-ops`** for the Safe hop, its hash and the fork run of the upgrade batch.

## References

- `references/forge-964-example.md`: the Forge 964 storage baseline check and the
  ACM-gated ProxyAdmin upgrade path.
- `scripts/proxy-slots.sh`: tested read-only 2026-12-22 against Ethereum mainnet proxies.
- `scripts/layout-normalize.sh`: tested on `forge inspect` output (forge 1.2.2).
