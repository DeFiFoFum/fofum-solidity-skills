# Worked example: Forge on Bittensor EVM mainnet (chain 964), December 2026

## Scope and result

48 Forge contract addresses (proxies, implementations, a Venus Unitroller with a Diamond and 6
facets, oracle stack, vendor adapters, interest-rate models), at one pinned block, against one
source commit, forge 1.2.2, solc 0.8.25, OpenZeppelin 4.9.6 from the frozen lockfile.

| Result | Count |
|---|---|
| EXACT | 41 |
| MATCH-EXCL-METADATA | 7 |
| MISMATCH | 0 |
| NOT-CHECKED | 0 |

Read-only: `eth_getCode`, `eth_getStorageAt`, `eth_call`, `eth_getBlockByNumber`. Build outputs in a
scratch dir.

## Three build profiles

The repo deploys from three Foundry roots, and each contract matched only one:

- deploy package: via-IR, optimizer 200, cancun. All launch and oracle contracts.
- contracts package: no via-IR. One keeper-side batcher contract.
- admin package: no via-IR, `cbor_metadata = false`. Timelocks and proxy admins (CREATE2).

Each contract was compared against every profile that has an artifact of that name.

## Causes of the 7 metadata-only rows

- **5 rows: absolute paths.** The deploy package imports the contracts package through `../contracts`.
  Forge recorded some of those files by absolute path, so the metadata hash depends on the checkout
  directory. Every EXACT row had 0 absolute paths in metadata; these 5 had 3 to 16 each.
- **1 row: NatSpec only.** The only change in that contract's dependency closure after deploy was a
  NatSpec comment. NatSpec feeds metadata, not code.
- **1 row: via-IR compile-set dependence (RewardFacet).** First flagged as a MISMATCH (16537 B on
  chain, 15346 B built). The on-chain CBOR hash was byte-identical to the targeted build's hash, which
  proves identical sources and settings. A build with a larger compile set (316 files) reproduced
  16537 B with every executable byte equal. Only this contract's executable moved across compile sets;
  the other 47 moved only in metadata. The launch had used cached incremental artifacts, which is why
  no single clean build reproduced every byte at once. The repo's parity checker pins this one
  address by exact runtime codehash, with a pointer to the proof.

## Live topology checked in the same pass

- Unitroller `comptrollerImplementation()` = the Diamond; `facetAddresses()` = exactly the 6 facets,
  with selector counts recorded.
- Every EIP-1967 proxy's implementation slot equals the deployment record; every admin slot is the
  expected ProxyAdmin.
- Immutables decoded from chain equal the constructor arguments in the run files.
- Vendor contracts (out of scope for the proof) were checked against pinned codehashes.

## Deploy commits and tags

A per-chain JSON record lists each deploy event with its commit, status and evidence. One case: an
oracle deploy ran from a working tree before its tool commits existed. The record proved the source
by showing no file under the contracts package changed between the earlier commit and the tool
commit, and that the live contracts' source blobs are identical at the commit Sourcify matched. Tags
follow `deploy-<chain>-<what>`, annotated, no date unless a name repeats.

## Sourcify

The explorer was unreliable, so Sourcify v2 is the public record. Submission used
`POST /v2/verify/metadata/<chainId>/<address>` with each artifact's `rawMetadata` and the matching
sources. Results were recorded per address (match, creation match, runtime match, match id). One
contract failed submission and is listed as UNVERIFIED with the reason, and the proof above still
covers it.
