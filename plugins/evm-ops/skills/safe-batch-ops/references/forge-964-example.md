# Worked example: Forge on Bittensor EVM mainnet (chain 964), December 2026

Forge is a Venus-fork lending protocol. Its launch used five Safes (SafeL2 1.4.1, CompatibilityFallbackHandler
1.4.1, no modules, no guard), named here by role: SECURE (governance), GENERAL, TREASURY, INSECURE
(operator, always 1 of N) and FEE_RECEIVER. The deployer EOA was sole owner at threshold 1 during
deploy. Addresses and signer identities are left out of this public copy.

## Step A: add the signers (threshold stays 1)

- One run file of five `execTransaction` calls, one per Safe, each with the deployer's own v=1
  signature (it is `msg.sender`, so no `approveHash` is needed at threshold 1).
- Inner call per Safe: `addOwnerWithThreshold(signer, 1)` three times, batched.
- After: every Safe has 4 owners (deployer + 3 signers), threshold 1. `safe-state.sh` confirmed
  modules, guard and fallback handler unchanged.

## Step B: the switch (remove the deployer, set the final threshold)

- Inner call per Safe: `removeOwner(prev, deployer, finalThreshold)`. `prev` was the signer listed
  before the deployer in `getOwners()` after step A (adds go to the head of the list, so the
  deployer was last).
- Final thresholds: 2 of 3 on four Safes, 1 of 3 on INSECURE (an operator Safe by design).
- Hash check (`hashes.py`, the ancestor of `scripts/safe-tx-hash.py`): for each tx, nonce = live
  nonce + position among that Safe's txs in the run file; local EIP-712 hash equal to
  `getTransactionHash` on all five: `ALL_EQUAL`.
- Preconditions written into the record: the deployer's account nonce and each Safe's nonce.
  Any Safe tx before the switch invalidates the run file, and the record says how to regenerate it.

Fork rehearsal (`forkB.sh`, Anvil fork through a localhost key-injecting proxy, killed on exit):

| Test | Expected | Result |
|---|---|---|
| Replay the 5 switch txs as the impersonated deployer | status 1 | 5 of 5 |
| Owners after | exactly the 3 signers; `isOwner(deployer)` false | as expected on all 5 |
| 2-of-3 Safe, no-op with 1 signer | revert | GS020 |
| 2-of-3 Safe, no-op with deployer + 1 signer | revert | approveHash by deployer reverts (GS030), exec GS025 |
| 2-of-3 Safe, no-op with 2 signers | success, nonce +1 | success |
| INSECURE 1-of-3, no-op with 1 signer | success | success |

## Step C: the open (governance batches on SECURE, 2 of 3)

Four batches queued on SECURE at consecutive nonces, each hash recorded at its own nonce:

| Nonce | Batch | Content |
|---|---|---|
| n | test tx | SECURE calls itself, no data, no value: proves 2-of-3 signing, changes only the nonce |
| n+1 | G2 | flash loan enable, fee, reserve factor, executor whitelist (4 calls, MultiSend) |
| n+2 | G3 | collateral factors, then supply caps |
| n+3 | caps | supply cap, then borrow cap on the TAO market |

Chain hooks on the fork before G2/G3:
- `etch-fork.sh`: etch the repo's Bittensor precompile mocks (staking, alpha, subnet) and mirror
  each launch subnet pool and vault stake from live at a pinned block.
- `twap-fork.sh`: fill the TWAP window as the impersonated keeper, `evm_increaseTime` between pokes.

Findings that shaped the method:
- Without the TWAP warm-up, G3 reverted on the fork with the oracle's fail-closed error. The live
  order became: TWAP warm-up, then G3 in a later block. A fork run is what found this.
- G3's supply caps are sized from the pools at the block the tool runs, so the live G3 hash differs
  from the rehearsal hash. The record marks which batches are fixed files (test tx, caps) and which
  are regenerated at execution (G2, G3).
- Post-run verification on the fork: the protocol's own verification tool reported 200 of 200
  checks passed.

## Execution procedure (live, threshold-1 steps)

- Signer: a Foundry keystore account with a password file in a 0700 temp dir, removed after.
- Sender: a journalled replay tool that writes each tx to the journal before broadcast, refuses a
  start nonce that is not the live nonce, refuses to step over a reverted tx, and checks every CREATE
  address against the fork's prediction.
- RPC: a localhost proxy injects the API key, so no keyed URL appears in argv or logs.
- After: `safe-state.sh` on all five Safes; expected owners, thresholds 2/2/2/1/2, deployer not an
  owner.
