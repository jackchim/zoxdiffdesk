#!/bin/sh
# M0-04: parse and re-serialise the last 2000 commits of a real repository and require a
# byte-for-byte match with git's own output. BENCH_REPO_URL selects the repository.
set -eu
cd "$(dirname "$0")/.."
url=${BENCH_REPO_URL:-https://github.com/apple/swift-nio.git}
count=${BENCH_COUNT:-2000}
mkdir -p build
dest=build/bench-repo
if [ ! -d "$dest/.git" ]; then
  # One extra commit so the oldest compared commit still has its parent.
  git clone --quiet --no-checkout --single-branch --depth $((count + 1)) "$url" "$dest"
fi
swift build -c release --product zdd-bench
"$(swift build -c release --show-bin-path)/zdd-bench" compare --repo "$dest" --count "$count" --report build/bench-report.md
"$(swift build -c release --show-bin-path)/zdd-bench" micro
