#!/bin/bash
# Usage: ci/watchdog.sh SECONDS command...
# Runs the command; if it is still running after SECONDS, prints a stack sample of every test
# process (macOS `sample`), then kills it and exits 124. Turns a silent hang into a log that
# says where it hung.
limit=$1; shift
"$@" &
pid=$!
for ((i = 0; i < limit; i++)); do
  if ! kill -0 "$pid" 2>/dev/null; then wait "$pid"; exit $?; fi
  sleep 1
done
echo "::error::watchdog: '$*' still running after ${limit}s; sampling test processes"
for p in $(pgrep -f 'xctest|swiftpm-testing-helper|PackageTests'); do
  echo "::group::process $p: $(ps -o command= -p "$p" | cut -c1-200)"
  if command -v sample >/dev/null; then
    sample "$p" 3 -file "/tmp/sample-$p.txt" >/dev/null 2>&1 && cat "/tmp/sample-$p.txt"
  fi
  echo "::endgroup::"
done
pkill -P "$pid" 2>/dev/null; kill "$pid" 2>/dev/null
pkill -f 'xctest|swiftpm-testing-helper' 2>/dev/null
exit 124
