---
name: bytecode-provenance
description: Use when you must prove that deployed contracts run the code at a specific commit, then publish that source, for any protocol on any EVM chain. Trigger phrases include "prove the bytecode", "bytecode parity", "does on-chain code match the repo", "which commit built this", "deploy commit", "tag the deploy commit", "verify on Sourcify", "Sourcify exact_match vs match", "partial match", "metadata hash differs", "CBOR metadata", "immutables differ", "via-IR bytecode differs", "codehash", "CREATE2 initcode", "verify the deployment". Covers runtime and initcode comparison with immutables and metadata masked, the build-profile search, deploy-commit records and tags, and Sourcify v2 submission. Do NOT use to fetch someone else's verified source (use `etherscan-source`), for storage-layout safety (use `upgrade-verification` or `validate-storage-upgrade`), or for a source diff between two versions (use `contract-diff`).
---

# Bytecode provenance

A verified badge on an explorer says that some source compiles to the code. Provenance says more:
the code at this address is what this repo produces at this commit, with these settings, and the
commit is tagged so anyone can rebuild it. The comparison is byte by byte. Only the bytes the
compiler itself says vary (immutables, library links) or that only carry metadata are masked, and
each masked byte has a stated reason.

## Outcomes we are looking for

### Outcome 1: every deployed address maps to a commit and a build profile
- *Signal:* a record per address with result (EXACT, MATCH-EXCL-METADATA, MISMATCH), commit,
  build profile, compiler version, on-chain codehash and pinned block.
- *Signal:* zero NOT-CHECKED rows. An address that could not be checked is a finding.

### Outcome 2: every non-EXACT result has a named cause
- *Signal:* each MATCH-EXCL-METADATA row says why the metadata differs (absolute paths, comment-only
  change, compile-set dependence), with evidence.

### Outcome 3: the public can verify it
- *Signal:* each address has a Sourcify (or explorer) result recorded with its match type, and the
  deploy commit has an annotated tag pushed to the repo.

## Result types

| Result | Meaning | Accept? |
|---|---|---|
| EXACT | Every byte equal after masking the artifact's `immutableReferences` ranges. On-chain immutable values decoded and checked against constructor arguments. | Yes |
| MATCH-EXCL-METADATA | Executable equal; only embedded CBOR IPFS hashes differ (trailer and any nested child code, for example a factory's embedded initcode). Solc version bytes still equal. | Yes, with the cause stated |
| MISMATCH | Length differs, or a byte differs outside immutables and metadata. | No. Find the right commit or profile, or report it. |

Sourcify uses its own words: `exact_match` (metadata hash equal, so sources and settings are
byte-identical) and `match` (partial: code equal, metadata differs). Record both vocabularies.

## Principles

1. **Equal length is not evidence.** `PUSH1 0x01` and `PUSH1 0x02` have the same length. Compare
   every byte outside the masked ranges.
2. **Mask only what the compiler declares.** Immutables come from
   `deployedBytecode.immutableReferences`, links from `linkReferences`. Every reference of one
   immutable must hold the same value on chain, and the values must match the constructor arguments
   in the deployment record.
3. **Try every build profile; never assume one.** Monorepos often build some contracts with via-IR
   and others without, or with `cbor_metadata = false`. Compare each address with every profile
   that has an artifact of that name, and record which profile matched.
4. **Metadata hashes move for reasons that do not change code.** Common causes: absolute source
   paths in the metadata (files imported from outside the Foundry root), NatSpec or comment edits,
   a different set of files in the solc job. Prove the cause: count absolute paths in the artifact
   metadata, or show `git log` has only comment changes in the dependency closure.
5. **Via-IR output can depend on the compile set.** Yul function names use AST ids, and AST ids
   depend on every source in the job, so the optimizer can make different choices with identical
   source. If one contract is a MISMATCH only under via-IR, rebuild with other compile sets
   (targeted, all of `src`, whole project) before you call it different source. If the CBOR hash on
   chain equals one your build produces, the sources and settings are identical by hash.
6. **CREATE2 deployments prove initcode too.** The address is a hash of the initcode, so compare the
   creation input (`bytecode.object` + ABI-encoded constructor args) with the deploy tx input or
   the factory call. Same masking rules, without immutables.
7. **Pin the block and the toolchain.** Record block number and hash, solc and forge versions, and
   dependency lockfile state, so the proof can be repeated.
8. **Tag the commit that built the deploy**, not the commit that submitted to Sourcify. These differ
   when a deploy ran from a working tree, and the record must say which commits have the same
   source blobs for the deployed contracts.

## Workflow

1. **Collect addresses** from the deployment records, then confirm the live topology on chain:
   proxy implementation slots, diamond facets (`facetAddresses()`), factory children.
2. **Check out the deploy commit** in a clean worktree (`git status` empty). Install with the frozen
   lockfile.
3. **Build every profile** into a scratch output dir, not the repo.
4. **Compare**: `RPC_URL=<rpc> node scripts/bytecode-compare.mjs <artifact.json> <address> --block <n>`
   per address and profile. Record the on-chain codehash with
   `cast keccak $(cast code <address> --block <n>)`.
5. **Explain** every MATCH-EXCL-METADATA. **Escalate** every MISMATCH.
6. **Tag**: annotated tag on the deploy commit (`deploy-<chain>-<what>`), pushed.
7. **Publish** on Sourcify v2: build the standard JSON input from the same commit and profile
   (`forge verify-contract --show-standard-json-input`), `POST /v2/verify/<chainId>/<address>`, poll
   the job, then check `GET /v2/contract/<chainId>/<address>`. For an exact match, the alternative is
   `POST /v2/verify/metadata/<chainId>/<address>` with the artifact's `rawMetadata` and each source
   whose keccak256 equals its metadata entry. Record match type and match id per address.

## Anti-patterns

- **"Verified on the explorer" taken as proof of our commit.** Explorer verification accepts any
  source that compiles to the code; it does not name a commit.
- **Metadata stripped and nothing else checked.** A strip-and-compare that ignores length can hide a
  changed constant inside a same-length push.
- **A MISMATCH reported after one build profile.** The contract was built with another profile; the
  record should list every profile tried.
- **The deploy commit guessed from the PR merge time.** Deploys run from working trees and cached
  artifacts; take the commit from the deployment record, or prove it from source-blob equality.
- **Build outputs written into the repo checkout under review.** The next `git status` is no longer
  clean, and the proof is not reproducible.

## Recommended tools and practices (as of 2026-12-22)

### Outcome: every deployed address maps to a commit and a build profile
- **`scripts/bytecode-compare.mjs`** (Node 18+, no dependencies): EXACT, MATCH-EXCL-METADATA or
  MISMATCH, immutables decoded, nested CBOR masked, solc version never masked.
- **`git worktree add --detach <dir> <commit>`** for a clean build tree per commit.
- **A deploy-commits record** (JSON) per chain: event, commit, status (PROVEN or not), evidence,
  tag name.

### Outcome: every non-EXACT result has a named cause
- **`jq '.metadata.sources | keys' out/<C>.sol/<C>.json`** to count absolute paths in metadata.
- **`git log <deploy>..<head> -- <dependency closure>`** to show comment-only changes.

### Outcome: the public can verify it
- **Sourcify v2 API** (`https://sourcify.dev/server/v2/...`). As of this date, Foundry's built-in
  Sourcify verifier still calls the v1 API, so call v2 directly for chains or features v1 lacks.
- **Annotated git tags** on deploy commits, pushed with the record.

## References

- `references/forge-964-example.md`: 48 Forge contracts on chain 964, 41 EXACT and 7
  MATCH-EXCL-METADATA with causes, the via-IR compile-set case, and Sourcify results.
- `scripts/bytecode-compare.mjs`: tested 2026-12-22 on a local Anvil with an immutable-bearing
  contract: EXACT, then MATCH-EXCL-METADATA after a comment-only edit, then MISMATCH after a code
  edit.
