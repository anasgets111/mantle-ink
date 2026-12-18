# Gate before a commit to main: the engine's check, then LuaLS (it reports; add no new problems).
default: check types

check:
    mantle check -c .

types:
    #!/usr/bin/env bash
    set -euo pipefail
    luals=$(command -v lua-language-server 2>/dev/null || ls -d ~/.local/share/zed/extensions/work/lua/lua-language-server-*/bin/lua-language-server 2>/dev/null | sort -V | tail -1)
    log=$(mktemp -d); trap 'rm -rf "$log"' EXIT
    "$luals" --check "$PWD" --checklevel=Warning --logpath="$log" 2>&1 | tr '\r' '\n' | grep -E '\.lua:[0-9]+|Diagnosis complet' || true
