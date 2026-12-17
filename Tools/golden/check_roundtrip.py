#!/usr/bin/env python3
"""Checks that the expected JSON files re-serialize to the exact .zdiff bytes (validates the reference reader)."""
import json, base64, glob, sys
def u(x): return x["t"].encode() if "t" in x else base64.b64decode(x["b64"])
bad=0
for z in sorted(glob.glob((sys.argv[1] if len(sys.argv)>1 else "Tests/Fixtures/golden")+"/*.zdiff")):
    d=json.load(open(z[:-6]+".json")); out=b""
    for r in d["raw"]:
        out+=(":%s %s %s %s %s"%(r["oldMode"],r["newMode"],r["oldOID"],r["newOID"],r["status"])).encode()+b"\0"
        for p in r["paths"]: out+=u(p)+b"\0"
    if d["raw"]: out+=b"\0"
    for f in d["files"]:
        if "header" not in f: continue
        out+=u(f["header"])+b"\n"
        for h in f["headers"]: out+=u(h)+b"\n"
        for h in f["hunks"]:
            rg=lambda s,c: "%d"%s if c==1 else "%d,%d"%(s,c)
            out+=("@@ -%s +%s @@"%(rg(*h["old"]),rg(*h["new"]))).encode()+u(h["section"])+b"\n"
            for l in h["lines"]:
                out+=l["k"].encode()+u(l["text"])+b"\n"
                if l.get("nn"): out+=b"\\ No newline at end of file\n"
    ok = out==open(z,"rb").read(); bad+= not ok
    print(("OK  " if ok else "BAD ")+z)
sys.exit(bad)
