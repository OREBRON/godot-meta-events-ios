#!/bin/bash
# Runs every tests/*_test.gd headless. A test passes when Godot exits with 0 and
# its log contains PASS and has no "SCRIPT ERROR:", "FAIL:" or line starting
# with "ERROR:". A failing test prints its log, or Godot's console output
# (<name>.out, which holds a crash report) when the log is empty.
cd "$(dirname "$0")/.." || exit 1

tmp_base="${TMPDIR:-/tmp}"
case "$tmp_base" in
	/*) ;;
	*) tmp_base="$PWD/$tmp_base" ;;
esac
if ! log_dir="$(mktemp -d "${tmp_base%/}/meta-sdk-tests.XXXXXXXXXX")"; then
	printf 'Could not create a test log directory under %s\n' "$tmp_base" >&2
	exit 1
fi

trap '
	if [ "$?" -ne 0 ] || ! rm -r -- "$log_dir"; then
		printf "Test logs are in %s\n" "$log_dir" >&2
	fi
' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

import_log="$log_dir/import.log"
if ! godot --headless --path . --import > "$import_log" 2>&1; then
	echo "FAIL import (log in $import_log)"
	cat "$import_log"
	exit 1
fi

failed=0
for test_file in tests/*_test.gd; do
	name="$(basename "$test_file" .gd)"
	log="$log_dir/$name.log"
	out="$log_dir/$name.out"
	status=0
	godot --headless --path . --log-file "$log" --script "res://tests/$name.gd" --quit-after 600 > "$out" 2>&1 || status=$?
	if [ "$status" = 0 ] && [ -f "$log" ] && grep -q "PASS" "$log" && ! grep -qE "SCRIPT ERROR:|FAIL:|^ERROR:" "$log"; then
		echo "ok $name"
	else
		echo "FAIL $name (exit $status, console output in $out)"
		if [ -s "$log" ]; then cat "$log"; else cat "$out"; fi
		failed=1
	fi
done

exit $failed
