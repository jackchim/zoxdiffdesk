#!/bin/sh
# Diagnostics after a failed or crashed test run: runs each suite on its own so the log
# names the one that crashes or hangs. Never replaces the normal test step.
cd "$(dirname "$0")/.."
for s in $(grep -rhoE '^(final class|struct) [A-Za-z]+Tests\b' Packages/*/Tests | awk '{print $NF}' | sort -u); do
  echo "::group::$s"
  if command -v timeout >/dev/null; then t="timeout 180"; else t=""; fi
  $t swift test --skip-build --filter "\b$s\b"; rc=$?
  echo "::endgroup::"
  echo "$s -> exit $rc"
done
exit 1
