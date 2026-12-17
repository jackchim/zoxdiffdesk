#!/bin/sh
set -eu
cd "$(dirname "$0")/../Prototypes/ScrollProto"
swift build --build-tests -Xswiftc -warnings-as-errors
swift test --skip-build
mkdir -p ../../build/reports
# Headless benchmark: renders frames offscreen and reports layout/draw cost per frame.
swift run -c release scroll-proto --bench --rows 100000 --report ../../build/reports/scroll-bench.md
