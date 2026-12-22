#!/usr/bin/env bash
# Read the security state of one or more Safes. Read only.
#   RPC_URL=<rpc> safe-state.sh <safe> [safe...] [--block <n>]
# Prints one JSON line per Safe: owners, threshold, nonce, modules, guard, module guard (1.5+),
# fallback handler, singleton, VERSION, proxy codehash. Compare before and after every Safe tx.
# The RPC URL comes from the environment only and is never printed. Needs cast and jq.
set -euo pipefail
: "${RPC_URL:?set RPC_URL in the environment}"
BLOCK=latest; SAFES=()
while (($#)); do case "$1" in --block) BLOCK="$2"; shift 2;; *) SAFES+=("$1"); shift;; esac; done
((${#SAFES[@]})) || { echo "usage: RPC_URL=<rpc> safe-state.sh <safe> [safe...] [--block <n>]" >&2; exit 2; }

GUARD_SLOT=0x4a204f620c8c5ccdca3fd54d003badd85ba500436a431f0cbda4f558c93c34c8        # keccak("guard_manager.guard.address")
MODULE_GUARD_SLOT=0xb104e0b93118902c651344349b610029d694cfdec91c589c91ebafbcd0289947 # keccak("module_manager.module_guard.address")
HANDLER_SLOT=0x6c9a6c4a39284e37ed1cf53d337577d14212a4870fb976a4366c693b939918d5      # keccak("fallback_manager.handler.address")
SENTINEL=0x0000000000000000000000000000000000000001

c() { cast call "$1" "$2" "${@:3}" --rpc-url "$RPC_URL" --block "$BLOCK"; }
slot_addr() { cast parse-bytes32-address "$(cast storage "$1" "$2" --rpc-url "$RPC_URL" --block "$BLOCK")"; }
list() { tr -d '[] ' <<<"$1" | jq -Rc 'split(",") | map(select(length > 0))'; }

for s in "${SAFES[@]}"; do
  owners=$(c "$s" 'getOwners()(address[])')
  threshold=$(c "$s" 'getThreshold()(uint256)' | awk '{print $1}')
  nonce=$(c "$s" 'nonce()(uint256)' | awk '{print $1}')
  modules=$(c "$s" 'getModulesPaginated(address,uint256)(address[],address)' $SENTINEL 50 | head -1)
  version=$(c "$s" 'VERSION()(string)' 2>/dev/null || echo '"?"')
  jq -nc --arg safe "$s" --arg block "$BLOCK" --argjson owners "$(list "$owners")" \
    --argjson threshold "$threshold" --argjson nonce "$nonce" --argjson modules "$(list "$modules")" \
    --arg guard "$(slot_addr "$s" $GUARD_SLOT)" --arg moduleGuard "$(slot_addr "$s" $MODULE_GUARD_SLOT)" \
    --arg handler "$(slot_addr "$s" $HANDLER_SLOT)" --arg singleton "$(slot_addr "$s" 0)" \
    --arg version "$(tr -d '"' <<<"$version")" \
    --arg codehash "$(cast keccak "$(cast code "$s" --rpc-url "$RPC_URL" --block "$BLOCK")")" \
    '{safe:$safe, block:$block, version:$version, owners:$owners, threshold:$threshold, nonce:$nonce,
      modules:$modules, guard:$guard, moduleGuard:$moduleGuard, fallbackHandler:$handler,
      singleton:$singleton, proxyCodehash:$codehash}'
done
