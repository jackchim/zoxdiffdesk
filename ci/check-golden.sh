#!/bin/sh
# Golden corpus checks (M0-03):
#  1. regenerating the patches with the current git reproduces the committed bytes;
#  2. the independent reference reader reproduces the committed expected JSON;
#  3. the expected JSON re-serialises to the patch bytes.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
git --version
Tools/golden/make-golden.sh "$tmp"
python3 -I Tools/golden/reference_parser.py "$tmp"
diff -r Tests/Fixtures/golden "$tmp" -x README.md
python3 -I Tools/golden/check_roundtrip.py Tests/Fixtures/golden
echo "golden corpus OK"
