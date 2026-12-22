#!/usr/bin/env bash
# ANVIL FORK ONLY. Execute a Safe transaction the way N owners would, with pre-validated (v=1)
# signatures: each signer calls approveHash(safeTxHash), then one sends execTransaction with the
# signatures sorted by ascending owner address.
#
#   FORK=http://127.0.0.1:8545 safe-fork-exec.sh <safe> <to> <value> <data> <operation> [signer...]
#
# No signers: the first `threshold` owners in ascending order. Give signers to test a negative case
# (one signer below threshold: GS020; a non-owner: approveHash reverts GS030, exec GS025 "hash not approved").
# Prints SUCCESS or REVERT <GS code>, the safeTxHash and the nonce. Exit 0 success, 1 revert.
# Refuses to run unless the node answers as Anvil. Needs cast.
set -uo pipefail
F="${FORK:?set FORK to the Anvil fork URL}"
(($# >= 5)) || { echo "usage: FORK=<anvil> safe-fork-exec.sh <safe> <to> <value> <data> <op> [signer...]" >&2; exit 2; }
cast rpc web3_clientVersion --rpc-url "$F" 2>/dev/null | grep -qi anvil || { echo "not an Anvil node: refused" >&2; exit 2; }
SAFE=$1 TO=$2 VAL=$3 DATA=$4 OP=$5; shift 5
Z=0x0000000000000000000000000000000000000000
n=$(cast call "$SAFE" 'nonce()(uint256)' --rpc-url "$F" | awk '{print $1}')
h=$(cast call "$SAFE" 'getTransactionHash(address,uint256,bytes,uint8,uint256,uint256,uint256,address,address,uint256)(bytes32)' \
    "$TO" "$VAL" "$DATA" "$OP" 0 0 0 $Z $Z "$n" --rpc-url "$F")
if (($#)); then signers=("$@"); else
  thr=$(cast call "$SAFE" 'getThreshold()(uint256)' --rpc-url "$F" | awk '{print $1}')
  read -r -a signers <<<"$(cast call "$SAFE" 'getOwners()(address[])' --rpc-url "$F" | tr -d '[],')"
  keep=$thr
fi
# Ascending numeric order is required: execTransaction rejects unsorted, duplicate or non-owner signers (GS026).
read -r -a sorted <<<"$(printf '%s\n' "${signers[@]}" | python3 -c 'import sys;print(" ".join(sorted(set(sys.stdin.read().split()), key=lambda a:int(a,16))))')"
[[ -n "${keep:-}" ]] && sorted=("${sorted[@]:0:$keep}")
sigs=0x
for s in "${sorted[@]}"; do
  cast rpc anvil_impersonateAccount "$s" --rpc-url "$F" >/dev/null
  cast rpc anvil_setBalance "$s" 0x56BC75E2D63100000 --rpc-url "$F" >/dev/null
  cast send --unlocked --from "$s" "$SAFE" 'approveHash(bytes32)' "$h" --rpc-url "$F" >/dev/null 2>&1 \
    || echo "  approveHash by $s reverted (GS030: not an owner)"
  # v=1 signature: r = owner address left-padded to 32 bytes, s = 0, v = 0x01.
  sigs+="$(printf '%064s' "${s:2}" | tr ' ' 0 | tr 'A-F' 'a-f')$(printf '%064d' 0)01"
done
exe=${sorted[0]}
r=$(cast send --unlocked --from "$exe" "$SAFE" \
    'execTransaction(address,uint256,bytes,uint8,uint256,uint256,uint256,address,address,bytes)(bool)' \
    "$TO" "$VAL" "$DATA" "$OP" 0 0 0 $Z $Z "$sigs" --rpc-url "$F" --json 2>&1)
if grep -q '"status":"0x1"' <<<"$r"; then
  echo "SUCCESS safeTxHash $h nonce $n -> $(cast call "$SAFE" 'nonce()(uint256)' --rpc-url "$F" | awk '{print $1}') signers ${sorted[*]}"
else
  echo "REVERT $(grep -o 'GS[0-9][0-9][0-9]' <<<"$r" | head -1) safeTxHash $h nonce $n signers ${sorted[*]}"; exit 1
fi
