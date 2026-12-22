#!/usr/bin/env bash
# Print a storage layout in a stable form, so that a diff shows only real layout changes.
#   forge inspect <path.sol:Name> storage-layout --json | layout-normalize.sh > old.norm.json
#   layout-normalize.sh layout.json
# Removes `astId` everywhere and the compiler's numeric suffixes on type ids
# (t_contract(IFoo)198, t_struct(S)2446_storage, t_enum(E)12), which renumber on any unrelated
# source edit. Keeps label, slot, offset, type, contract. Sorts keys. Needs jq 1.6+.
set -euo pipefail
jq -S '
  def stable: if type == "string" then
      gsub("(?<p>t_contract\\([^)]*\\))[0-9]+"; "\(.p)")
    | gsub("(?<p>t_struct\\([^)]*\\))[0-9]+"; "\(.p)")
    | gsub("(?<p>t_enum\\([^)]*\\))[0-9]+"; "\(.p)")
    else . end;
  walk(if type == "object" and has("astId") then del(.astId) else . end)
  | walk(stable)
  | .types = ((.types // {}) | to_entries | map(.key |= stable) | from_entries)
' "${1:--}"
