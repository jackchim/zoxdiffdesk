#!/bin/sh
# M0-08: the specimen sheets must match the palette in DiffPalette.swift.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
python3 -I Tools/design/make-specimens.py "$tmp" >/dev/null
for n in light dark light-hc dark-hc; do cmp "Design/specimen-$n.svg" "$tmp/specimen-$n.svg"; done
echo "design specimens OK"
# M1-19/M1-20/M2-18: the hi-fi mockups must match their generator, which also fails on any
# syntax colour below 4.5:1, and on any "Increase contrast" colour below its target.
mkdir "$tmp/hifi"
python3 -I Tools/design/make-mockups.py "$tmp/hifi" >/dev/null
for f in Design/hifi/*.svg; do cmp "$f" "$tmp/hifi/$(basename "$f")"; done
[ "$(ls "$tmp/hifi" | wc -l)" -eq "$(ls Design/hifi/*.svg | wc -l)" ]
echo "hi-fi mockups OK"
# M1-19/M1-20 export: colour sets, catalog JSON and the icon master must match the generator.
python3 -I Tools/design/make-assets.py "$tmp/Assets.xcassets" --no-png >/dev/null
git diff --exit-code -- Design/icon/AppIcon.svg
(cd "$tmp/Assets.xcassets" && find . -name '*.json' | sort) > "$tmp/want"
(cd App/Resources/Assets.xcassets && find . -name '*.json' | sort) > "$tmp/have"
cmp "$tmp/want" "$tmp/have"
while read -r f; do cmp "$tmp/Assets.xcassets/$f" "App/Resources/Assets.xcassets/$f"; done < "$tmp/want"
for png in $(python3 -I -c 'import json,sys; print(" ".join(i["filename"] for i in json.load(open(sys.argv[1]))["images"]))' App/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json); do
  test -s "App/Resources/Assets.xcassets/AppIcon.appiconset/$png"
done
echo "asset catalog OK"
