#!/bin/bash
# Runs the XCUITest keyboard review flow (M2-19) against a fixture repository.
# The test runner gets ZDD_FIXTURE and ZDD_DATA through xcodebuild's TEST_RUNNER_ prefix, and
# passes them to the app as -ZDDOpenRepository and -ZDDDataDirectory, so the user's own
# review data is never touched. Ad-hoc signed: UI testing needs a signed runner.
#
# Usage: ci/ui-test.sh            build and run (the UI workflow)
#        ci/ui-test.sh build      build for testing and pack build/ui-products.tgz
#        ci/ui-test.sh run [tgz]  unpack a build made elsewhere and run it (M3-14: the app built
#                                 with the shipping Xcode, tested on a newer macOS)
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:-all}
pack=${2:-build/ui-products.tgz}
derived=build/DerivedData-ui
signing=(CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=)
mkdir -p build/reports build/screenshots

if [ "$mode" = all ] || [ "$mode" = build ]; then
  command -v xcodegen >/dev/null || brew install xcodegen
  xcodegen generate --quiet
fi
if [ "$mode" = build ]; then
  xcodebuild -project ZoxDiffDesk.xcodeproj -scheme ZoxDiffDeskUITests -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath "$derived" "${signing[@]}" \
    build-for-testing 2>&1 | grep -v '^\s*$' | tail -n 40
  # tar keeps the executable bits and signatures that an artifact upload would lose.
  tar -czf "$pack" -C "$derived/Build" Products
  echo "packed $pack"
  exit 0
fi

work=$(mktemp -d "${RUNNER_TEMP:-/tmp}/zdd-ui.XXXXXX")
mkdir -p "$work/data"
# ScreenshotUITests keeps each theme and layout's review data apart (M3-07).
for d in light-unified light-split dark-unified dark-split; do mkdir -p "$work/data/screenshots-$d"; done
sh ci/ui-fixture.sh "$work/repo"
# One commit whose parents are missing, for the commit list's shortest case.
git clone -q --depth 1 "file://$work/repo" "$work/shallow"
# The app under test keeps its preferences where the user's own copy does. Start from none, so
# a saved layout or window size can't change a test, and put the user's back at the end.
domain=dev.zoxdiffdesk.app
prefs="$work/preferences.plist"
if defaults read "$domain" >/dev/null 2>&1; then
  defaults export "$domain" "$prefs"
  defaults delete "$domain"
fi
restore_preferences() {
  defaults delete "$domain" >/dev/null 2>&1 || true
  if [ -f "$prefs" ]; then defaults import "$domain" "$prefs"; fi
}
trap restore_preferences EXIT
result="build/reports/ui-$(date +%s).xcresult"
export TEST_RUNNER_ZDD_FIXTURE="$work/repo" TEST_RUNNER_ZDD_DATA="$work/data" \
       TEST_RUNNER_ZDD_SHALLOW_FIXTURE="$work/shallow" \
       TEST_RUNNER_ZDD_SCREENSHOTS="$PWD/build/screenshots"

if [ "$mode" = run ]; then
  products="$work/products"
  mkdir -p "$products"
  tar -xzf "$pack" -C "$products"
  xctestrun=$(ls "$products"/Products/*.xctestrun | head -n 1)
  cmd=(xcodebuild test-without-building -xctestrun "$xctestrun" -destination 'platform=macOS'
       -resultBundlePath "$result")
else
  cmd=(xcodebuild -project ZoxDiffDesk.xcodeproj -scheme ZoxDiffDeskUITests -configuration Debug
       -destination 'platform=macOS' -derivedDataPath "$derived"
       -resultBundlePath "$result" "${signing[@]}" test)
fi
# The whole log goes to a file; the job log shows its end, and on a failure every failing line
# and the result bundle's summary, which a long element dump would otherwise push out of view.
log="build/reports/ui-xcodebuild.log"
status=0
"${cmd[@]}" > "$log" 2>&1 || status=$?
grep -v '^\s*$' "$log" | tail -n 60
if [ "$status" -ne 0 ]; then
  echo "::group::failing lines"
  grep -nE 'error: -\[|: error: |Test Case .*(passed|failed)|should show|did not' "$log" | cut -c1-400 || true
  echo "::endgroup::"
  xcrun xcresulttool get test-results tests --path "$result" 2>/dev/null \
    | python3 -c 'import json,sys
def walk(n, path):
    for c in n.get("children", []):
        if c.get("nodeType") == "Failure Message":
            print("FAIL", " > ".join(path), ":", c.get("name"))
        walk(c, path + [c.get("name", "")])
walk({"children": json.load(sys.stdin).get("testNodes", [])}, [])' || true
  exit "$status"
fi
# M3-07: the screenshots, also from the result bundle in case the runner could not write them.
xcrun xcresulttool export attachments --path "$result" --output-path build/screenshots >/dev/null 2>&1 || true
echo "UI tests passed"
