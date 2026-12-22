#!/usr/bin/env python3
"""Compute the safeTxHash of a Safe Transaction Builder batch locally (EIP-712) and check it
against the Safe's own getTransactionHash at the same nonce. Read only.

usage: RPC_URL=<rpc> safe-tx-hash.py <batch.json> <safe> [nonce]

- One call in the batch: the Safe tx is that call (operation 0).
- Several calls: the Safe tx is MultiSendCallOnly v1.4.1 multiSend(packed) (operation 1), as the
  Safe UI proposes it. Set MULTISEND=<addr> if the chain uses another deployment.
- No nonce: the Safe's live nonce. A hash is valid only at its nonce.
- Prints the domain hash and message hash too: a hardware wallet shows these.

The RPC URL comes from the environment only, and is never printed. Needs cast (Foundry).
Exit 0 equal, 1 mismatch, 2 usage or read error.
"""
import json
import os
import subprocess
import sys

DOMAIN_TH = "0x47e79534a245952e8b16893a336b85a3d9ea9fa8c573f3d803afb92a79469218"  # EIP712Domain(uint256 chainId,address verifyingContract)
SAFE_TX_TH = "0xbb8310d486368db6bd6f849402fdd73ad53d316b5a4b2644ad6efe0f941286d8"  # SafeTx(...) v1.3+
ZERO = "0x0000000000000000000000000000000000000000"
MULTISEND = os.environ.get("MULTISEND", "0x9641d764fc13c8B624c04430C7356C1C7C8102e2")


def die(msg):
    print(f"safe-tx-hash: {msg}", file=sys.stderr)
    sys.exit(2)


def cast(*a):
    r = subprocess.run(["cast", *a], capture_output=True, text=True)
    if r.returncode != 0:
        die(f"cast {a[0]} failed: {r.stderr.strip().splitlines()[-1] if r.stderr.strip() else ''}")
    return r.stdout.strip()


def first(v):
    return v.split()[0]  # cast prints "123 [1.23e2]" for uints


def safe_tx(batch):
    txs = batch.get("transactions") or die("the batch has no transactions")
    if len(txs) == 1:
        t = txs[0]
        return cast("to-check-sum-address", t["to"]), str(int(t.get("value") or 0)), t.get("data") or "0x", 0
    packed = ""
    for t in txs:
        data = (t.get("data") or "0x")[2:]
        packed += "00" + t["to"][2:].lower().rjust(40, "0")
        packed += format(int(t.get("value") or 0), "064x") + format(len(data) // 2, "064x") + data
    return MULTISEND, "0", cast("calldata", "multiSend(bytes)", "0x" + packed), 1


def main():
    if len(sys.argv) < 3:
        die("usage: RPC_URL=<rpc> safe-tx-hash.py <batch.json> <safe> [nonce]")
    rpc = os.environ.get("RPC_URL") or die("set RPC_URL in the environment")
    batch = json.load(open(sys.argv[1]))
    safe = cast("to-check-sum-address", sys.argv[2])
    chain = cast("chain-id", "--rpc-url", rpc)
    if str(batch.get("chainId", chain)) != chain:
        die(f"the batch is for chain {batch.get('chainId')}, the RPC serves {chain}")
    nonce = sys.argv[3] if len(sys.argv) > 3 else first(cast("call", safe, "nonce()(uint256)", "--rpc-url", rpc))
    to, value, data, op = safe_tx(batch)

    domain = cast("keccak", cast("abi-encode", "f(bytes32,uint256,address)", DOMAIN_TH, chain, safe))
    message = cast("keccak", cast(
        "abi-encode", "f(bytes32,address,uint256,bytes32,uint8,uint256,uint256,uint256,address,address,uint256)",
        SAFE_TX_TH, to, value, cast("keccak", data), str(op), "0", "0", "0", ZERO, ZERO, nonce))
    local = cast("keccak", "0x1901" + domain[2:] + message[2:])
    live = cast("call", safe,
                "getTransactionHash(address,uint256,bytes,uint8,uint256,uint256,uint256,address,address,uint256)(bytes32)",
                to, value, data, str(op), "0", "0", "0", ZERO, ZERO, nonce, "--rpc-url", rpc)
    owners = cast("call", safe, "getOwners()(address[])", "--rpc-url", rpc)
    threshold = first(cast("call", safe, "getThreshold()(uint256)", "--rpc-url", rpc))
    out = {
        "chainId": int(chain), "safe": safe, "nonce": int(nonce), "threshold": int(threshold),
        "owners": owners.strip("[]").replace(" ", "").split(","),
        "calls": len(batch["transactions"]), "to": to, "operation": op, "value": value,
        "dataSelector": data[:10], "dataKeccak": cast("keccak", data), "data": data,
        "domainHash": domain, "messageHash": message, "safeTxHash": local,
        "safeGetTransactionHash": live, "equal": local.lower() == live.lower(),
    }
    print(json.dumps(out, indent=1))
    sys.exit(0 if out["equal"] else 1)


if __name__ == "__main__":
    main()
