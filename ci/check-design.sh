#!/bin/sh
# M0-08: the specimen sheets must match the palette in DiffPalette.swift.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
python3 -I Tools/design/make-specimens.py "$tmp" >/dev/null
for n in light dark; do cmp "Design/specimen-$n.svg" "$tmp/specimen-$n.svg"; done
echo "design specimens OK"
