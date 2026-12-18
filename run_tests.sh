#!/bin/sh
# Runs every test in the project: the tracker tests (Python) and the Godot tests.
# Run from the repository root:  ./run_tests.sh
# If Godot is not on your PATH, say where it is:
#   GODOT=/Applications/Godot.app/Contents/MacOS/Godot ./run_tests.sh

cd "$(dirname "$0")" || exit 1
GODOT="${GODOT:-godot}"
PYTHON="${PYTHON:-python3}"
failed=0

echo "== Tracker tests"
"$PYTHON" tracker/tests/run_all.py || failed=$((failed + 1))

if command -v "$GODOT" >/dev/null 2>&1; then
    # Godot has to import the project once before scripts can be run headless.
    "$GODOT" --headless --path godot --import >/dev/null 2>&1
    for test in test_planner test_store test_wording test_punches test_menu test_setup eval_players; do
        echo ""
        echo "== godot/tests/$test.gd"
        output=$("$GODOT" --headless --path godot --script "res://tests/$test.gd" 2>&1)
        status=$?
        echo "$output" | grep -E "^(ok|FAIL)|passed|Problems found|SCRIPT ERROR"
        # A test that crashes part way can still print "passed", so an error line fails it.
        if echo "$output" | grep -q "SCRIPT ERROR"; then status=1; fi
        [ "$status" -eq 0 ] || failed=$((failed + 1))
    done
else
    echo ""
    echo "Godot not found, so the Godot tests were skipped. Set GODOT to its path."
    failed=$((failed + 1))
fi

echo ""
if [ "$failed" -eq 0 ]; then echo "Everything passed."; else echo "$failed test group(s) failed or were skipped."; fi
exit "$failed"
