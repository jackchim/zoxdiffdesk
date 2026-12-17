#!/bin/sh
# M0-07: can a sandboxed app run git on a repository? Builds the probe, signs it ad hoc with
# and without the App Sandbox entitlement, and runs both against a repository outside the
# sandbox container. The written conclusion is docs/M0-07-sandbox.md.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/build/reports"; mkdir -p "$out"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo="$work/repo"
git init -q -b main "$repo"
git -C "$repo" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m probe
swiftc -O -o "$work/probe" "$root/Prototypes/SandboxProbe/main.swift"
cp "$work/probe" "$work/probe-sandboxed"
cat > "$work/sandbox.entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.security.app-sandbox</key><true/>
<key>com.apple.security.files.user-selected.read-only</key><true/>
</dict></plist>
PLIST
codesign -s - -f --identifier dev.zoxdiffdesk.sandboxprobe --entitlements "$work/sandbox.entitlements" "$work/probe-sandboxed"
codesign -s - -f "$work/probe"
gits="/usr/bin/git"
for g in /opt/homebrew/bin/git /usr/local/bin/git; do [ -x "$g" ] && gits="$gits $g"; done
{
  echo "# M0-07 sandbox probe ($(sw_vers -productVersion), $(uname -m))"
  echo
  echo "## Not sandboxed"; echo '```'
  "$work/probe" "$repo" $gits 2>&1 || true
  echo '```'; echo
  echo "## App Sandbox (ad-hoc signed)"; echo '```'
  "$work/probe-sandboxed" "$repo" $gits 2>&1 || echo "exit status $?"
  echo '```'
} | tee "$out/sandbox-probe.md"
