#!/usr/bin/env bash
# Read what an upgrade depends on, for one or more proxies. Read only.
#   RPC_URL=<rpc> proxy-slots.sh <proxy> [proxy...] [--block <n>]
# Per proxy: EIP-1967 implementation, admin and beacon slots; the admin's owner() if it has one;
# the initializer version on the proxy and on the implementation, for both OpenZeppelin layouts:
#   v4  `_initialized` is the low byte of slot 0 (when Initializable is first in the layout)
#   v5  ERC-7201 slot keccak(abi.encode(uint256(keccak("openzeppelin.storage.Initializable"))-1)) & ~0xff,
#       low 8 bytes `_initialized` (uint64), next byte `_initializing`
# A locked implementation (_disableInitializers) shows 255 (v4) or 18446744073709551615 (v5).
# The RPC URL comes from the environment only and is never printed. Needs cast and jq.
set -euo pipefail
: "${RPC_URL:?set RPC_URL in the environment}"
BLOCK=latest; P=()
while (($#)); do case "$1" in --block) BLOCK="$2"; shift 2;; *) P+=("$1"); shift;; esac; done
((${#P[@]})) || { echo "usage: RPC_URL=<rpc> proxy-slots.sh <proxy> [proxy...] [--block <n>]" >&2; exit 2; }

IMPL=0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc
ADMIN=0xb53127684a568b3173ae13b9f8a6016e243e63b6e8ee1178d6a717850b5d6103
BEACON=0xa3f0ad74e5423aebfd80d3ef4346578335a9a72aeaee59ff6cb3582b35133d50
INIT_V5=0xf0c57e16840df040f15088dc2f81fe391c3923bec73e23a9662efc9c229c6a00

st() { cast storage "$1" "$2" --rpc-url "$RPC_URL" --block "$BLOCK"; }
addr() { cast parse-bytes32-address "$(st "$1" "$2")"; }
v4() { local w; w=$(st "$1" 0); echo $((16#${w: -2})); }
v5() { local w; w=$(st "$1" $INIT_V5); cast to-dec "0x${w: -16}"; }
owner() { cast call "$1" 'owner()(address)' --rpc-url "$RPC_URL" --block "$BLOCK" 2>/dev/null || echo none; }
Z=0x0000000000000000000000000000000000000000

for p in "${P[@]}"; do
  impl=$(addr "$p" $IMPL); admin=$(addr "$p" $ADMIN); beacon=$(addr "$p" $BEACON)
  if [[ "$beacon" != "$Z" ]]; then impl=$(cast call "$beacon" 'implementation()(address)' --rpc-url "$RPC_URL" --block "$BLOCK"); fi
  adminOwner=none; [[ "$admin" != "$Z" ]] && adminOwner=$(owner "$admin")
  implInitV4=null; implInitV5=null; codehash=null
  if [[ "$impl" != "$Z" ]]; then
    implInitV4=$(v4 "$impl"); implInitV5=$(v5 "$impl")
    codehash=$(cast keccak "$(cast code "$impl" --rpc-url "$RPC_URL" --block "$BLOCK")")
  fi
  jq -nc --arg proxy "$p" --arg block "$BLOCK" --arg impl "$impl" --arg admin "$admin" --arg beacon "$beacon" \
    --arg adminOwner "$adminOwner" --arg pV4 "$(v4 "$p")" --arg pV5 "$(v5 "$p")" \
    --arg iV4 "$implInitV4" --arg iV5 "$implInitV5" --arg codehash "$codehash" \
    '{proxy:$proxy, block:$block, implementation:$impl, implCodehash:$codehash, admin:$admin, adminOwner:$adminOwner,
      beacon:$beacon, proxyInitialized:{ozV4slot0:$pV4, ozV5:$pV5}, implInitialized:{ozV4slot0:$iV4, ozV5:$iV5}}'
done
