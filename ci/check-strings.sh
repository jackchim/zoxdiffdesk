#!/bin/sh
# Every L("…") key used by DiffUI and AppFeature exists in both the English and the
# Simplified Chinese table, and no table has a key nobody uses. L() must take a literal so
# this check can see it.
set -eu
cd "$(dirname "$0")/.."
python3 - <<'PY'
import re, sys, pathlib
bad = []
for module in ("DiffUI", "AppFeature"):
    src = pathlib.Path(f"Packages/{module}/Sources/{module}")
    used = set()
    for f in sorted(src.rglob("*.swift")):
        text = f.read_text()
        for m in re.finditer(r'(?<![A-Za-z0-9_.])L\(', text):
            rest = text[m.end():]
            lit = re.match(r'"((?:[^"\\]|\\.)*)"', rest)
            if f.name == "L10n.swift" and rest.startswith(("_ key", "key")):
                continue
            if not lit:
                bad.append(f"{f}: L() needs a string literal: L({rest[:30]}")
                continue
            used.add(lit.group(1))
    for lang in ("en", "zh-Hans"):
        table = src / "Resources" / f"{lang}.lproj" / "Localizable.strings"
        keys = set(re.findall(r'^"((?:[^"\\]|\\.)*)"\s*=', table.read_text(), re.M)) if table.exists() else set()
        for k in sorted(used - keys):
            bad.append(f"{module} {lang}: missing \"{k}\"")
        for k in sorted(keys - used):
            bad.append(f"{module} {lang}: unused \"{k}\"")
    print(f"{module}: {len(used)} strings")
if bad:
    print("\n".join(bad)); sys.exit(1)
print("strings OK")
PY
