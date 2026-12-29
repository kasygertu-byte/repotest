#!/usr/bin/env bash
# Usage: GODOT=/path/to/godot tests/run.sh
cd "$(dirname "$0")/.." || exit 1
G=${GODOT:-godot}
T=$(mktemp -d)
"$G" --headless --import >"$T/import.log" 2>&1
pids=()
for t in test_level test_game test_monsters test_combat; do
	timeout 110 "$G" --headless --script "res://tests/$t.gd" >"$T/$t.log" 2>&1 & pids+=($!)
done
timeout 40 "$G" --headless -- --server >"$T/server.log" 2>&1 & server=$!
sleep 1.5
for r in a b; do
	timeout 35 "$G" --headless --script res://tests/net_client.gd -- $r >"$T/net_$r.log" 2>&1 & pids+=($!)
done
bad=0
for p in "${pids[@]}"; do wait "$p" || bad=1; done
kill $server 2>/dev/null; wait $server 2>/dev/null
for f in "$T"/*.log; do echo "== $(basename "$f")"; grep -vE '^$|\[|^Godot' "$f"; done
grep -lE 'SCRIPT ERROR|^ERROR|FAIL' "$T"/*.log && bad=1
[ $bad = 0 ] && echo "ALL PASSED" || echo "FAILURES"
exit $bad
