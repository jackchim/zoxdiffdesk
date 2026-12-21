#!/bin/bash
# Usage: ci/select-xcode.sh 16.4|newest
# Picks the Xcode a regression leg builds with (M3-14). "16.4" is the toolchain we ship with and
# must be on the runner; "newest" is the highest-numbered Xcode_*.app that is not a beta or
# release candidate. Prints the choice; fails when the wanted Xcode is missing, so a leg never
# passes quietly on the wrong toolchain.
set -euo pipefail
want=${1:?usage: ci/select-xcode.sh 16.4|newest}
if [ "$want" = newest ]; then
  app=$(ls -d /Applications/Xcode_*.app 2>/dev/null | grep -viE 'beta|_rc|release.candidate' \
        | sed -E 's|.*/Xcode_([0-9.]+)\.app$|\1 &|' | grep -E '^[0-9.]+ ' \
        | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1 | cut -d' ' -f2-)
else
  app="/Applications/Xcode_${want}.app"
fi
if [ -z "${app:-}" ] || [ ! -d "$app" ]; then
  echo "::error::Xcode '$want' is not on this runner. Installed:"
  ls -d /Applications/Xcode*.app || true
  exit 1
fi
sudo xcode-select -s "$app"
echo "selected $app"
