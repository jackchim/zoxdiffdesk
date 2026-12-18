#!/bin/bash
# Runs the XCUITest keyboard review flow (M2-19) against a fixture repository.
# The test runner gets ZDD_FIXTURE and ZDD_DATA through xcodebuild's TEST_RUNNER_ prefix, and
# passes them to the app as -ZDDOpenRepository and -ZDDDataDirectory, so the user's own
# review data is never touched. Ad-hoc signed: UI testing needs a signed runner.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${RUNNER_TEMP:-/tmp}/zdd-ui.XXXXXX")
mkdir -p "$work/data"
# ScreenshotUITests keeps each theme and layout's review data apart (M3-07).
for d in light-unified light-split dark-unified dark-split; do mkdir -p "$work/data/screenshots-$d"; done
sh ci/ui-fixture.sh "$work/repo"
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen generate --quiet
mkdir -p build/reports build/screenshots
result="build/reports/ui-$(date +%s).xcresult"
TEST_RUNNER_ZDD_FIXTURE="$work/repo" TEST_RUNNER_ZDD_DATA="$work/data" \
TEST_RUNNER_ZDD_SCREENSHOTS="$PWD/build/screenshots" \
  xcodebuild -project ZoxDiffDesk.xcodeproj -scheme ZoxDiffDeskUITests -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData-ui \
  -resultBundlePath "$result" \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  test 2>&1 | grep -v '^\s*$' | tail -n 120
# M3-07: the screenshots, also from the result bundle in case the runner could not write them.
xcrun xcresulttool export attachments --path "$result" --output-path build/screenshots >/dev/null 2>&1 || true
echo "UI tests passed"
