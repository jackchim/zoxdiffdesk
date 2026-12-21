#!/bin/sh
# M3-08: no untranslated strings. DiffUI and AppFeature keep their text in a String Catalog
# (Strings/Localizable.xcstrings, English and Simplified Chinese), which is the file to edit.
# `swift build` copies a catalog without compiling it, so the bundle ships tables generated
# from it: Resources/<lang>.lproj/Localizable.strings. `ci/check-strings.sh --write` writes
# them; this check fails when they differ from the catalog. It also fails when:
#   - an L("…") key is missing from the catalog, or the catalog has a key nobody uses;
#   - a key lacks an English or Chinese value, or its state is not "translated";
#   - a Chinese value has no Chinese characters (an English string left in place), unless the
#     key is listed in KEEP below as a name that stays as it is;
#   - the Chinese value's format specifiers (%@, %d, …) differ from the English ones, which
#     would crash or garble String(format:).
# L() must take a literal so this check can see it.
set -eu
cd "$(dirname "$0")/.."
python3 - "$@" <<'PY'
import json, re, sys, pathlib

# Words that are the same in Chinese: product names and git's own terms.
KEEP = {"Git", "Homebrew", "Base", "Head", "head %@", "%@, %@: %@"}
LANGS = ("en", "zh-Hans")
SPEC = re.compile(r'%(?:(\d+)\$)?[-+ #0]*\d*(?:\.\d+)?(?:hh|h|ll|l|q|z|t|j)?([@dDiuUxXoOfeEgGcCsSp%])')

def specs(s):
    """The format specifiers in argument order, so %1$@ %2$d equals %@ %d."""
    out, i = {}, 0
    for m in SPEC.finditer(s):
        if m.group(2) == "%":
            continue
        i += 1
        pos = int(m.group(1)) if m.group(1) else i
        kind = m.group(2).lower().replace("i", "d").replace("u", "d")
        out[pos] = kind
    return [out[k] for k in sorted(out)]

WRITE = "--write" in sys.argv[1:]

def quote(v):
    return '"' + v.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t") + '"'

def table(strings, lang):
    """The .strings table for one language, keys sorted, generated from the catalog."""
    lines = ["/* Generated from Strings/Localizable.xcstrings by ci/check-strings.sh --write. Do not edit. */", ""]
    for k in sorted(strings):
        unit = strings[k].get("localizations", {}).get(lang, {}).get("stringUnit", {})
        if unit.get("value"):
            lines.append(f"{quote(k)} = {quote(unit['value'])};")
    return "\n".join(lines) + "\n"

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
            used.add(lit.group(1).encode().decode("unicode_escape").encode("latin-1").decode("utf-8"))
    catalog = src / "Strings" / "Localizable.xcstrings"
    if not catalog.exists():
        bad.append(f"{module}: no {catalog}")
        continue
    doc = json.loads(catalog.read_text())
    if doc.get("sourceLanguage") != "en":
        bad.append(f"{module}: the catalog's source language should be en")
    strings = doc.get("strings", {})
    for lang in LANGS:
        out = src / "Resources" / f"{lang}.lproj" / "Localizable.strings"
        want = table(strings, lang)
        if WRITE:
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_text(want)
        elif not out.exists() or out.read_text() != want:
            bad.append(f"{module}: {out} differs from the catalog; run ci/check-strings.sh --write")
    for extra in (src / "Resources").glob("*.lproj"):
        if extra.name[:-len(".lproj")] not in LANGS:
            bad.append(f"{module}: {extra} is not a language the catalog has")
    for k in sorted(used - set(strings)):
        bad.append(f"{module}: missing \"{k}\"")
    for k in sorted(set(strings) - used):
        bad.append(f"{module}: unused \"{k}\"")
    for k in sorted(set(strings) & used):
        locs = strings[k].get("localizations", {})
        values = {}
        for lang in LANGS:
            unit = locs.get(lang, {}).get("stringUnit")
            if not unit or not unit.get("value"):
                bad.append(f"{module} {lang}: no value for \"{k}\"")
            elif unit.get("state") != "translated":
                bad.append(f"{module} {lang}: \"{k}\" is {unit.get('state')}, not translated")
            else:
                values[lang] = unit["value"]
        if len(values) < 2:
            continue
        zh = values["zh-Hans"]
        if not re.search(r'[\u3400-\u9fff]', zh) and k not in KEEP:
            bad.append(f"{module} zh-Hans: \"{k}\" has no Chinese text (\"{zh}\")")
        if specs(values["en"]) != specs(k):
            bad.append(f"{module} en: \"{k}\" changes the format specifiers")
        if specs(zh) != specs(k):
            bad.append(f"{module} zh-Hans: \"{k}\" has specifiers {specs(zh)}, the key has {specs(k)}")
    print(f"{module}: {len(used)} strings")
if bad:
    print("\n".join(bad)); sys.exit(1)
print("strings OK")
PY
