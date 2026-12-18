#!/bin/sh
# M2-20: fuzzes DiffCore (diff parser, serialiser, split view, word diff, encodings, anchors)
# with libFuzzer for the given number of seconds (default 120). The golden patches seed the
# corpus. On a crash, the input is printed in hex so it can be read from the CI log.
#   ci/fuzz.sh [seconds]
set -eu
cd "$(dirname "$0")/.."
secs=${1:-120}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p "$work/corpus" "$work/crash"
cp Tests/Fixtures/golden/*.zdiff "$work/corpus/"
# DiffCore is compiled into the fuzzer as one module, with the sanitizers on.
swiftc -sanitize=fuzzer,address -parse-as-library -O -g -module-name ZDDFuzz \
  $(find Packages/DiffCore/Sources/DiffCore -name '*.swift' | sort) Tools/fuzz/*.swift \
  -o "$work/zdd-fuzz"
status=0
"$work/zdd-fuzz" -max_total_time="$secs" -timeout=10 -rss_limit_mb=2048 -max_len=65536 \
  -print_final_stats=1 -artifact_prefix="$work/crash/" "$work/corpus" || status=$?
for f in "$work"/crash/*; do
  [ -e "$f" ] || continue
  echo "== crashing input $(basename "$f") ($(wc -c < "$f") bytes), hex:"
  od -An -tx1 -v "$f" | head -200
done
exit $status
