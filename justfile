# Gate before a commit to main: the engine's check, then LuaLS (it reports; add no new problems).
default: check types

check:
    mantle -c shell check

types:
    tools/luals.sh
