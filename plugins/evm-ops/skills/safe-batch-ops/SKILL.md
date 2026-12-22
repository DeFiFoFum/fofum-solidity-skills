---
name: safe-batch-ops
description: Use when a Safe (Gnosis Safe) multisig must sign or execute something and the batch has to be proven before anyone signs it, for any protocol on any EVM chain. Trigger phrases include "safeTxHash", "check the Safe hash", "verify the batch before signing", "hash to check on the Ledger", "simulate the Safe tx on a fork", "approveHash", "pre-validated signature", "execTransaction reverted", "GS013", "GS020", "GS025", "GS026", "GS030", "add a signer to the Safe", "remove the deployer from the Safe", "removeOwner prev", "change threshold", "Safe owner rotation", "test that 2 of 3 works", "MultiSendCallOnly", "operation 1 delegatecall", "Safe nonce". Covers build from decoded calls, local EIP-712 hash vs the Safe's getTransactionHash, Anvil fork execution with impersonated owners, live execution and journalling, post-state checks and owner changes. Do NOT use to generate a plain ProxyAdmin upgrade JSON (use `safe-tx-builder`), for Tenderly simulation (use `tenderly-simulate`), for deciding what an upgrade should contain (use `upgrade-verification`), or for EOA-only transactions that no Safe executes.
---

# Safe batch operations

A Safe batch is safe to sign only when three independent things agree: the decoded calls you meant,
the hash your own code computes, and the hash the Safe contract itself returns at the nonce it will
execute at. Then a fork proves the batch does what the decoded calls say. Everything below serves
that chain of evidence.

## Outcomes we are looking for

### Outcome 1: signers sign what was reviewed
- *Signal:* every batch in the record has decoded calls, a local safeTxHash, and an equal
  `getTransactionHash` read from the Safe at the stated nonce.
- *Signal:* signers compare the domain hash, message hash and safeTxHash on the hardware wallet
  with the record, and the record says they did.

### Outcome 2: no batch reaches the chain unproven
- *Signal:* each batch has a fork run that executes it with the real threshold of impersonated
  owners and checks the expected state change.
- *Signal:* signer changes have a fork test that the new threshold works and one signer fewer fails.

### Outcome 3: execution is reproducible and auditable
- *Signal:* every sent tx is in a journal (hash, nonce, Safe nonce, safeTxHash, block, status)
  written before broadcast and updated after.
- *Signal:* a post-state read (owners, threshold, nonce, modules, guard, fallback handler) follows
  every Safe tx and matches the expected values.

## Principles

1. **Build from decoded calls, never from hand-typed calldata.** Produce `data` with
   `cast calldata "<sig>" <args>` or the repo's typed ABI package, then decode it back
   (`cast decode-calldata` or `cast 4byte-calldata`) into the review record. Hand-typed hex is the
   one input no reviewer can check.

2. **A safeTxHash is valid only at its nonce.** The nonce is inside the hash. Any other Safe tx that
   executes first changes the nonce and invalidates every queued hash. Record the nonce with each
   hash, and when several batches queue on one Safe, give each its own nonce (live nonce + position).

3. **Compute the hash locally, then make the Safe agree.** The local EIP-712 hash proves you know what
   is signed. The Safe's `getTransactionHash(...)` at the same nonce proves the chain agrees on the
   chain id, the Safe address and the encoding. A mismatch means one of: wrong chain id, wrong Safe,
   wrong nonce, wrong operation, or a different MultiSend address than the UI uses.

4. **One call is a call; several calls are a delegatecall.** The Safe UI sends a one-call batch as
   that call (operation 0). Several calls go to MultiSendCallOnly v1.4.1 `multiSend(bytes)`
   (operation 1). The packed format per call is `uint8 0 | address to | uint256 value |
   uint256 len | bytes data`. Your hash tool must make the same choice, or its hash is not the one
   the signers see.

5. **Fork execution uses pre-validated signatures.** On Anvil, impersonate `threshold` owners, have
   each call `approveHash(safeTxHash)`, then send `execTransaction` with v=1 signatures:
   `r = owner address left-padded to 32 bytes, s = 0, v = 0x01`, concatenated in ascending owner
   address order. This exercises the real threshold logic without any key.

6. **Chain-specific setup is a hook, not part of the method.** Some chains need fork preparation
   before a batch runs: precompile mocks etched with `anvil_setCode`, pool or stake state mirrored
   from live, oracle warm-up (TWAP pokes with `evm_increaseTime`). Keep those in a separate script
   that runs before the generic fork exec, and say in the record which hooks ran.

7. **Live execution signs from a keystore or hardware wallet, never a raw key in argv or env.**
   Use `--account <name> --password-file <0600 file>` or `--ledger`. Keyed RPC URLs come from the
   environment or a localhost proxy, never argv, because argv lands in shell history and process
   lists.

8. **Verify after, not only before.** After execution, read the post-state and compare with the
   expected end state: owners, threshold, nonce +1, modules, guard, fallback handler, singleton,
   and the decoded state change of each call.

## Workflow

1. **Build.** Write the Transaction Builder JSON (`{"version":"1.0","chainId":"<id>","meta":{...},
   "transactions":[{"to","value","data"}]}`) from `cast calldata` output. Decode each call back
   into the record.
2. **Hash.** `RPC_URL=<rpc> scripts/safe-tx-hash.py <batch.json> <safe> [nonce]`. It prints the
   owners, threshold, operation, domain hash, message hash and safeTxHash, and exits 1 if the local
   hash differs from `getTransactionHash`.
3. **Snapshot.** `RPC_URL=<rpc> scripts/safe-state.sh <safe>` before anything changes.
4. **Fork.** `anvil --fork-url <localhost proxy or env> --port <p>`, run the chain hook if any,
   then `FORK=http://127.0.0.1:<p> scripts/safe-fork-exec.sh <safe> <to> <value> <data> <op>` with
   `to`, `data`, `op` from step 2. Check the decoded state change and `safe-state.sh` on the fork.
   Kill the fork when done (`trap 'kill $AP' EXIT`).
5. **Negative tests** for any signer or threshold change: one signer below threshold must revert
   GS020; a removed owner's `approveHash` must revert GS030, and the exec with its signature GS025.
6. **Preflight** right before signing: re-run step 2 against live. The nonce and owners must still
   be what the batch was built for.
7. **Execute.** Either N owners sign in the Safe UI, or (threshold 1, operator procedure) one owner
   sends `execTransaction` with its own v=1 signature or an EIP-712 signature. Journal before and
   after broadcast.
8. **Verify after** with `safe-state.sh` and the decoded state reads from step 4.

## Owner changes

- `addOwnerWithThreshold(owner, threshold)` appends to the head of the owner list.
- `removeOwner(prevOwner, owner, threshold)`: owners are a linked list. `prevOwner` is the entry
  before `owner` in `getOwners()` order, or the sentinel `0x...0001` if `owner` is first. Read
  `getOwners()` at the nonce the batch will run at; an earlier add or remove in the same batch
  changes the order.
- `swapOwner(prevOwner, oldOwner, newOwner)` uses the same `prevOwner` rule.
- `changeThreshold(n)` needs `1 <= n <= owners`.
- Order matters inside one batch: add the new signers before you remove the old one, and set the
  final threshold in the last call, so no intermediate state can lock the Safe.
- After the change, fork-test a no-op (the Safe calls itself with empty data and value 0, which
  changes only the nonce): the new threshold of signers succeeds, one fewer fails, and the removed
  owner cannot sign.

## Safe error codes seen most

| Code | Meaning | Usual cause |
|---|---|---|
| GS013 | Inner call failed with safeTxGas 0 and gasPrice 0 | The batched call reverted (wrong `prevOwner`, missing role, bad argument). Re-run the inner call alone with `cast call --from <safe>` to see the real revert. |
| GS020 | Signatures data too short | Fewer signatures than threshold. |
| GS025 | Hash has not been approved | A v=1 signature for an address that did not call `approveHash` (and is not `msg.sender`). A removed owner's `approveHash` reverts GS030, so its signature then fails here. |
| GS026 | Invalid owner provided | The recovered signer is not an owner, or signatures are not in strictly ascending owner address order (this also catches duplicates). |
| GS030 | Only owners can approve a hash | `approveHash` sent by a non-owner. |
| GS031 | Method can only be called from this contract | An owner-management call sent directly instead of through `execTransaction`. |

The full list is in the Safe contracts repo `docs/error_codes.md`.

## Anti-patterns

- **A queue of hashes built against one nonce.** The second batch's hash is wrong the moment the
  first executes. Each queued batch needs its own nonce, and the record must say the order.
- **The batch JSON says one thing, the signer's screen another.** Seen when a tool packs a two-call
  batch as two operation-0 transactions while the UI uses MultiSend, or uses a different MultiSend
  deployment. The local hash then never matches what the hardware wallet shows.
- **A fork run with one impersonated owner on a 2-of-3 Safe.** It proves nothing about the
  threshold. Use the real threshold of distinct owners.
- **`removeOwner` built from the owner list of an earlier block.** An add in between changes the
  linked list, and the call reverts GS013 at execution.
- **The fork is left running.** A forked Anvil keeps the upstream RPC busy and can hold a keyed
  connection. Kill it in a trap.
- **No post-state read.** The tx succeeded, but a module or guard was set by a call nobody decoded.

## Recommended tools and practices (as of 2026-12-22)

### Outcome: signers sign what was reviewed
- **`scripts/safe-tx-hash.py`** (cast only): local EIP-712 hash, domain and message hashes, and the
  Safe's own `getTransactionHash`, with the UI's one-call vs MultiSend choice. Proves the hash.
- **Safe UI Transaction Builder** for proposal. Signers read the safeTxHash in the UI and on the
  device and compare with the record.
- **`cast calldata` / `cast decode-calldata` / `cast 4byte-calldata`** to build and decode. Keeps
  calldata reviewable.

### Outcome: no batch reaches the chain unproven
- **Anvil fork + `scripts/safe-fork-exec.sh`**: approveHash by impersonated owners, v=1 signatures
  in ascending order, GS code on revert. Refuses to run on a non-Anvil node.
- **`tenderly-simulate`** (sibling skill) when a shareable trace is needed for reviewers.

### Outcome: execution is reproducible and auditable
- **A journalled sender** that writes each tx to a JSON journal before broadcast, refuses to resume
  past a reverted nonce, and checks every CREATE address. Model it on the Forge replay tool
  described in `references/forge-964-example.md`.
- **`scripts/safe-state.sh`**: owners, threshold, nonce, modules, guard, module guard, fallback
  handler, singleton, VERSION and proxy codehash, as one JSON line per Safe.

## References

- `references/forge-964-example.md`: the Forge 964 signer add, switch and open batches, with the
  fork tests and the error codes they hit.
- `scripts/safe-tx-hash.py`, `scripts/safe-state.sh`, `scripts/safe-fork-exec.sh`: tested
  2026-12-22 on an Anvil fork of Ethereum mainnet with a fresh SafeL2 1.4.1 (2-of-3): one-call and
  MultiSend hashes equal to `getTransactionHash`; GS020, GS025, GS030 and GS013 reproduced;
  `removeOwner` with the right and the wrong `prevOwner`.
