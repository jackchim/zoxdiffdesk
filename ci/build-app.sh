#!/bin/sh
# Generates the Xcode project with XcodeGen and builds the app without signing.
# Signing and notarisation (decision D6) need the owner's Apple developer account.
set -eu
cd "$(dirname "$0")/.."
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen generate --quiet
xcodebuild -project ZoxDiffDesk.xcodeproj -scheme ZoxDiffDesk -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build | tail -n 20
test -d build/DerivedData/Build/Products/Debug/ZoxDiffDesk.app
# M3-12: the privacy manifest is in the bundle and matches the code.
python3 ci/check-privacy.py --app build/DerivedData/Build/Products/Debug/ZoxDiffDesk.app
echo "app built"
