# Worked example: Forge on Bittensor EVM mainnet (chain 964), December 2026

## Storage baseline in CI

Forge keeps a committed layout for each upgradeable contract (oracle feeds, registry, liquidator,
vendor adapter) in `.storage-layout/<Name>.json`. A CI script regenerates each layout with
`forge inspect`, normalizes both sides (the same filter as `scripts/layout-normalize.sh`), and fails
the PR on any diff. Two lessons from it:

- `astId` and the numeric suffixes on struct, enum and contract type ids renumbered after unrelated
  source edits (a new file, a changed import order). Before the normalizer, this produced false
  layout drift on PRs that did not touch storage.
- Forge's incremental cache sometimes returned an artifact with no storage layout, and
  `forge inspect` failed with "storage layout missing". The script removes the contract's `out/`
  entry before it inspects.

## The admin chain at launch

Read at one pinned block during the ownership audit:

- 10 EIP-1967 proxies (6 oracle contracts, 3 vendor adapters, the protocol liquidator): admin slot
  = one ACM-gated ProxyAdmin. That ProxyAdmin's `owner()` is the AccessControlManager, and its
  `upgrade`, `upgradeAndCall` and `changeProxyAdmin` permissions are held by the SECURE Safe only
  (checked with `hasPermission` per function, not only from events).
- The Venus Unitroller (a separate proxy pattern, `comptrollerImplementation()` pointing at a
  Diamond) has `admin()` = SECURE.
- Three plain ProxyAdmins and two timelocks (1 day, 3 days) were deployed for a later switch-over,
  but a chain-wide `AdminChanged` scan showed no proxy names them yet. The record says so, because a
  reader of the deploy files would assume the timelocks are in the path.

## Initializer locks

All 10 implementations: `initialize` simulated with `eth_call` reverts with
"Initializable: contract is already initialized", and slot 0 low byte is `0xff` (OpenZeppelin 4.9.6,
`_disableInitializers()` in each constructor). Diamond facets have no initializer.

## Implementation bytecode

Each implementation was compared with the build at a tagged commit (see `bytecode-provenance`'s
Forge example). One implementation was MATCH-EXCL-METADATA because the only source change after the
upgrade was NatSpec, which changes the metadata hash and not the code.
