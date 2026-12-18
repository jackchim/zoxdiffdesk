#!/usr/bin/env python3
"""Checks the privacy manifest against the code (M3-12, acceptance "隐私报告无缺项").

Xcode's privacy report needs an archive in Organizer, which CI can't open, so this does the
part that can go wrong between releases: every required-reason API category that the app's
own Swift and C code calls is declared in App/Resources/PrivacyInfo.xcprivacy with at least one
approved reason, no declared category is left unused, the app tracks nothing and collects
nothing, and the manifest is copied into the app (project.yml).

With --app PATH it also checks the built bundle has the manifest and that it parses.
Third-party packages ship their own manifests; Xcode merges them into the report.
"""
import pathlib, plistlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "App/Resources/PrivacyInfo.xcprivacy"

# Apple's list of required-reason APIs ("Describing use of required reason API"), as they
# appear in Swift and C source, and the reasons Apple allows for each.
CATEGORIES = {
    "NSPrivacyAccessedAPICategoryFileTimestamp": (
        [r"\bcreationDate\b", r"\bmodificationDate\b", r"\bfileModificationDate\b",
         r"\bcontentModificationDateKey\b", r"\bcreationDateKey\b", r"\battributesOfItem\b",
         r"\bNSFileCreationDate\b", r"\bNSFileModificationDate\b", r"\bgetattrlist(bulk|at)?\s*\(",
         r"\bfgetattrlist\s*\(", r"(?<![A-Za-z_.])(f|l)?stat(at)?\s*\("],
        {"DDA9.1", "C617.1", "3B52.1", "0A2A.1"}),
    "NSPrivacyAccessedAPICategorySystemBootTime": (
        [r"\bsystemUptime\b", r"\bmach_absolute_time\s*\(", r"\bKERN_BOOTTIME\b"],
        {"35F9.1", "8FFB.1", "3D61.1"}),
    "NSPrivacyAccessedAPICategoryDiskSpace": (
        [r"\bvolumeAvailableCapacity\w*Key\b", r"\bvolumeTotalCapacityKey\b", r"\bsystemFreeSize\b",
         r"\bsystemSize\b", r"\b(f)?statv?fs\s*\("],
        {"85F4.1", "E174.1", "7D9E.1", "B728.1"}),
    "NSPrivacyAccessedAPICategoryActiveKeyboards": (
        [r"\bactiveInputModes\b"], {"3EC4.1", "54BD.1"}),
    "NSPrivacyAccessedAPICategoryUserDefaults": (
        [r"\bUserDefaults\b", r"\bNSUserDefaults\b"], {"CA92.1", "1C8F.1", "C56D.1", "AC6B.1"}),
}

# The app's own code: shipped sources only, not tests, tools or benchmarks.
SOURCE_DIRS = ["App/Sources", "Packages"]
SKIP = re.compile(r"/(Tests|TestSupport|UITests)/")


def source_files():
    for d in SOURCE_DIRS:
        for f in sorted((ROOT / d).rglob("*")):
            if f.suffix in (".swift", ".c", ".h") and not SKIP.search(str(f.relative_to(ROOT))):
                yield f


def strip_comments(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return re.sub(r"//[^\n]*", "", text)


def main(argv):
    problems = []
    manifest = plistlib.loads(MANIFEST.read_bytes())
    if manifest.get("NSPrivacyTracking") is not False:
        problems.append("NSPrivacyTracking must be false")
    if manifest.get("NSPrivacyTrackingDomains"):
        problems.append("NSPrivacyTrackingDomains must be empty")
    if manifest.get("NSPrivacyCollectedDataTypes"):
        problems.append("NSPrivacyCollectedDataTypes must be empty: the app collects nothing")
    declared = {}
    for entry in manifest.get("NSPrivacyAccessedAPITypes", []):
        cat = entry.get("NSPrivacyAccessedAPIType")
        reasons = entry.get("NSPrivacyAccessedAPITypeReasons", [])
        if cat not in CATEGORIES:
            problems.append(f"unknown category {cat}")
            continue
        bad = [r for r in reasons if r not in CATEGORIES[cat][1]]
        if not reasons:
            problems.append(f"{cat}: no reason given")
        if bad:
            problems.append(f"{cat}: reasons not allowed for this category: {bad}")
        declared[cat] = reasons

    used = {}
    for f in source_files():
        text = strip_comments(f.read_text(errors="replace"))
        for cat, (patterns, _) in CATEGORIES.items():
            for p in patterns:
                m = re.search(p, text)
                if m:
                    line = text[:m.start()].count("\n") + 1
                    used.setdefault(cat, []).append(f"{f.relative_to(ROOT)}:{line} ({m.group(0).strip()})")
                    break
    for cat, where in used.items():
        if cat not in declared:
            problems.append(f"{cat} is used but not declared: " + ", ".join(where[:5]))
    for cat in declared:
        if cat not in used:
            problems.append(f"{cat} is declared but no code uses it any more")

    project = (ROOT / "project.yml").read_text()
    if "App/Resources/PrivacyInfo.xcprivacy" not in project:
        problems.append("project.yml does not copy App/Resources/PrivacyInfo.xcprivacy into the app")

    if "--app" in argv:
        app = pathlib.Path(argv[argv.index("--app") + 1])
        built = app / "Contents/Resources/PrivacyInfo.xcprivacy"
        if not built.exists():
            problems.append(f"{built} is missing from the built app")
        else:
            try:
                plistlib.loads(built.read_bytes())
            except Exception as e:  # noqa: BLE001
                problems.append(f"{built} does not parse: {e}")

    for cat in sorted(used):
        print(f"{cat}: {len(used[cat])} files, reasons {', '.join(declared.get(cat, []))}")
    if problems:
        print("\n".join("privacy: " + p for p in problems))
        return 1
    print("privacy manifest OK")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
