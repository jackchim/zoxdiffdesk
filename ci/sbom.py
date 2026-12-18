#!/usr/bin/env python3
"""M3-20: the software bill of materials and the acknowledgements check.

Every third-party component that ends up in the app is either a SwiftPM package (from
Package.resolved after `swift package resolve`) or a tree-sitter grammar vendored under
Packages/Highlight/Grammars (from npm, or PyPI for CMake). This script:

  - writes an SPDX 2.3 SBOM (JSON) listing each component with its version, source and licence;
  - checks that the in-app acknowledgements (AppFeature's Resources/Acknowledgements.json)
    list every component with the licence text it ships with, and nothing that is gone;
  - fails when a licence can't be identified or is not one the project accepts.

Usage:
  ci/sbom.py [--out build/sbom.spdx.json]        check, and write the SBOM
  ci/sbom.py --update                              rewrite Acknowledgements.json from the
                                                   checkouts (then review the diff)
Needs .build/checkouts, so run it after `swift build` or `swift package resolve`.
"""
import argparse
import datetime
import hashlib
import json
import pathlib
import re
import sys
import uuid

ROOT = pathlib.Path(__file__).resolve().parent.parent
ACK = ROOT / "Packages/AppFeature/Sources/AppFeature/Resources/Acknowledgements.json"
GRAMMARS = ROOT / "Packages/Highlight/Grammars"
# Licences the project accepts for code shipped in the app (permissive, no copyleft).
ACCEPTED = {"MIT", "BSD-2-Clause", "BSD-3-Clause", "Apache-2.0", "ISC", "Zlib"}
# Grammar folder -> (component name, registry, package); versions come from Grammars/README.md.
GRAMMAR_PACKAGES = {
    "c": ("tree-sitter-c", "npm", "tree-sitter-c"),
    "swift": ("tree-sitter-swift", "npm", "tree-sitter-swift"),
    "python": ("tree-sitter-python", "npm", "tree-sitter-python"),
    "javascript": ("tree-sitter-javascript", "npm", "tree-sitter-javascript"),
    "typescript": ("tree-sitter-typescript", "npm", "tree-sitter-typescript"),
    "json": ("tree-sitter-json", "npm", "tree-sitter-json"),
    "markdown": ("tree-sitter-markdown", "npm", "@tree-sitter-grammars/tree-sitter-markdown"),
    # M3-09
    "cpp": ("tree-sitter-cpp", "npm", "tree-sitter-cpp"),
    "rust": ("tree-sitter-rust", "npm", "tree-sitter-rust"),
    "go": ("tree-sitter-go", "npm", "tree-sitter-go"),
    "java": ("tree-sitter-java", "npm", "tree-sitter-java"),
    "kotlin": ("tree-sitter-kotlin", "npm", "tree-sitter-kotlin"),
    "bash": ("tree-sitter-bash", "npm", "tree-sitter-bash"),
    "yaml": ("tree-sitter-yaml", "npm", "@tree-sitter-grammars/tree-sitter-yaml"),
    "toml": ("tree-sitter-toml", "npm", "@tree-sitter-grammars/tree-sitter-toml"),
    "html": ("tree-sitter-html", "npm", "tree-sitter-html"),
    "css": ("tree-sitter-css", "npm", "tree-sitter-css"),
    "sql": ("tree-sitter-sql", "npm", "@derekstride/tree-sitter-sql"),
    "verilog": ("tree-sitter-verilog", "npm", "tree-sitter-verilog"),
    "make": ("tree-sitter-make", "npm", "tree-sitter-make"),
    "cmake": ("tree-sitter-cmake", "pypi", "tree-sitter-cmake"),
    "devicetree": ("tree-sitter-devicetree", "npm", "tree-sitter-devicetree"),
}
# Where each registry's package page is, and its purl type.
REGISTRY_URL = {"npm": "https://www.npmjs.com/package/{}", "pypi": "https://pypi.org/project/{}/"}


def identify(text):
    """The SPDX id of a licence text, or None."""
    t = " ".join(text.split())
    if "Permission is hereby granted, free of charge" in t:
        return "MIT"
    if "Apache License" in t and "Version 2.0" in t:
        return "Apache-2.0"
    if "Redistribution and use in source and binary forms" in t:
        return "BSD-3-Clause" if "Neither the name" in t or "neither the name" in t else "BSD-2-Clause"
    if "Permission to use, copy, modify, and/or distribute" in t:
        return "ISC"
    if "This software is provided 'as-is'" in t:
        return "Zlib"
    return None


def licence_file(folder):
    for name in ("LICENSE", "LICENSE.md", "LICENSE.txt", "COPYING", "LICENCE"):
        f = folder / name
        if f.exists():
            return f
    return None


def swiftpm_components(errors):
    resolved = ROOT / "Package.resolved"
    if not resolved.exists():
        errors.append("no Package.resolved: run `swift package resolve` first")
        return []
    pins = json.loads(resolved.read_text())
    pins = pins.get("pins") or pins.get("object", {}).get("pins", [])
    out = []
    for pin in pins:
        location = pin.get("location") or pin.get("repositoryURL")
        name = location.rstrip("/").split("/")[-1].removesuffix(".git")
        state = pin.get("state", {})
        version = state.get("version") or state.get("revision", "")[:12]
        checkout = ROOT / ".build" / "checkouts" / name
        lic = licence_file(checkout)
        if lic is None:
            errors.append(f"{name}: no licence file in {checkout}")
            continue
        out.append({"name": name, "version": version, "url": location,
                    "revision": state.get("revision", ""), "text": lic.read_text(errors="replace"),
                    "kind": "swiftpm"})
    return out


def grammar_components(errors):
    readme = (GRAMMARS / "README.md").read_text()
    rows = re.findall(r"^\|[^|]+\|\s*(\S+)\s*\|\s*(\S+)\s*\|\s*(\S+)\s*\|$", readme, re.M)
    versions = {(registry.lower(), pkg): ver for registry, pkg, ver in rows}
    out = []
    folders = sorted(p for p in GRAMMARS.iterdir() if p.is_dir() and p.name != "include")
    for folder in folders:
        if folder.name not in GRAMMAR_PACKAGES:
            errors.append(f"grammar {folder.name}: not in GRAMMAR_PACKAGES in ci/sbom.py")
            continue
        name, registry, package = GRAMMAR_PACKAGES[folder.name]
        lic = licence_file(folder)
        if lic is None:
            errors.append(f"grammar {folder.name}: no LICENSE")
            continue
        if (registry, package) not in versions:
            errors.append(f"grammar {folder.name}: {registry} {package} has no version in Grammars/README.md")
        out.append({"name": name, "version": versions.get((registry, package), ""),
                    "url": REGISTRY_URL[registry].format(package),
                    "text": lic.read_text(errors="replace"), "kind": registry, "package": package})
    return out


def normalise(text):
    return " ".join(text.split())


def spdx(components):
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    packages = [{
        "SPDXID": "SPDXRef-App",
        "name": "ZoxDiffDesk",
        "downloadLocation": "https://github.com/jackchim/zoxdiffdesk",
        "filesAnalyzed": False,
        "licenseConcluded": "NOASSERTION",
        "licenseDeclared": "NOASSERTION",
        "copyrightText": "NOASSERTION",
        "primaryPackagePurpose": "APPLICATION",
    }]
    relationships = [{"spdxElementId": "SPDXRef-DOCUMENT", "relationshipType": "DESCRIBES",
                      "relatedSpdxElement": "SPDXRef-App"}]
    for c in components:
        ref = "SPDXRef-" + re.sub(r"[^A-Za-z0-9.-]", "-", c["name"])
        p = {
            "SPDXID": ref,
            "name": c["name"],
            "versionInfo": c["version"],
            "downloadLocation": c["url"] if c["kind"] == "swiftpm" else "NOASSERTION",
            "homepage": c["url"],
            "filesAnalyzed": False,
            "licenseConcluded": c["license"],
            "licenseDeclared": c["license"],
            "copyrightText": next((l.strip() for l in c["text"].splitlines() if "Copyright" in l), "NOASSERTION"),
            "checksums": [{"algorithm": "SHA256", "checksumValue": hashlib.sha256(c["text"].encode()).hexdigest()}],
            "comment": "SHA256 of the licence text" if c["kind"] == "swiftpm" else
                       f"Vendored under Packages/Highlight/Grammars ({c['kind']} {c['package']}); SHA256 of the licence text",
        }
        if c["kind"] == "swiftpm":
            p["externalRefs"] = [{"referenceCategory": "PACKAGE-MANAGER", "referenceType": "purl",
                                  "referenceLocator": f"pkg:swift/{c['url'].removeprefix('https://')}@{c['version']}"}]
        else:
            p["externalRefs"] = [{"referenceCategory": "PACKAGE-MANAGER", "referenceType": "purl",
                                  "referenceLocator": f"pkg:{c['kind']}/{c['package'].replace('@', '%40')}@{c['version']}"}]
        packages.append(p)
        relationships.append({"spdxElementId": "SPDXRef-App", "relationshipType": "CONTAINS",
                              "relatedSpdxElement": ref})
    return {
        "spdxVersion": "SPDX-2.3",
        "dataLicense": "CC0-1.0",
        "SPDXID": "SPDXRef-DOCUMENT",
        "name": "ZoxDiffDesk",
        "documentNamespace": f"https://github.com/jackchim/zoxdiffdesk/spdx/{uuid.uuid4()}",
        "creationInfo": {"created": now, "creators": ["Tool: ci/sbom.py"]},
        "packages": packages,
        "relationships": relationships,
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="build/sbom.spdx.json")
    ap.add_argument("--update", action="store_true", help="rewrite Acknowledgements.json")
    args = ap.parse_args()
    errors = []
    components = swiftpm_components(errors) + grammar_components(errors)
    for c in components:
        c["license"] = identify(c["text"]) or "UNKNOWN"
        if c["license"] not in ACCEPTED:
            errors.append(f"{c['name']}: licence {c['license']} is not one the project accepts ({', '.join(sorted(ACCEPTED))})")
    components.sort(key=lambda c: c["name"].lower())

    wanted = [{"name": c["name"], "url": c["url"], "license": c["license"], "text": c["text"].strip() + "\n"}
              for c in components]
    if args.update:
        ACK.write_text(json.dumps(wanted, indent=2, ensure_ascii=False) + "\n")
        print(f"wrote {ACK.relative_to(ROOT)} ({len(wanted)} components)")
    else:
        shipped = json.loads(ACK.read_text()) if ACK.exists() else []
        by_name = {a["name"]: a for a in shipped}
        for w in wanted:
            a = by_name.pop(w["name"], None)
            if a is None:
                errors.append(f"{w['name']} is missing from the acknowledgements (ci/sbom.py --update)")
            elif a["license"] != w["license"] or normalise(a["text"]) != normalise(w["text"]):
                errors.append(f"{w['name']}: the acknowledged licence differs from the shipped one (ci/sbom.py --update)")
        for name in by_name:
            errors.append(f"{name} is acknowledged but no longer shipped (ci/sbom.py --update)")

    if errors:
        print("\n".join(errors))
        sys.exit(1)
    out = ROOT / args.out
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(spdx(components), indent=2) + "\n")
    for c in components:
        print(f"{c['name']} {c['version']} {c['license']}")
    print(f"SBOM: {out.relative_to(ROOT)} ({len(components)} components); acknowledgements OK")


if __name__ == "__main__":
    main()
