#!/usr/bin/env python3
"""Independent reference reader for `git diff-tree -p --raw -z` output (WBS M0-03).

Writes <case>.json next to every <case>.zdiff in the given directory. The Swift parser
(DiffCore.DiffStreamParser) must produce the same DiffSnapshot for each case; having two
implementations agree is the point, so this file deliberately shares no code with Swift.

    python3 -I Tools/golden/reference_parser.py Tests/Fixtures/golden
"""
import base64, json, os, re, sys

HUNK = re.compile(rb'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(.*)$', re.S)


def b(data):
    try:
        return {"t": data.decode("utf-8")}
    except UnicodeDecodeError:
        return {"b64": base64.b64encode(data).decode("ascii")}


def cquote(p):
    specials = {7: b"\\a", 8: b"\\b", 9: b"\\t", 10: b"\\n", 11: b"\\v", 12: b"\\f", 13: b"\\r",
                0x22: b'\\"', 0x5C: b"\\\\"}
    if not any(c < 0x20 or c in (0x22, 0x5C, 0x7F) for c in p):
        return p
    out = b'"'
    for c in p:
        if c in specials:
            out += specials[c]
        elif c < 0x20 or c == 0x7F:
            out += b"\\%03o" % c
        else:
            out += bytes([c])
    return out + b'"'


def parse(data):
    raws, files = [], []
    pos = 0
    if data.startswith(b":"):
        toks = data.split(b"\0")
        i = 0
        while i < len(toks) and toks[i]:
            meta = toks[i].decode()
            om, nm, oo, no, st = meta[1:].split(" ")
            paths = [toks[i + 1]]
            i += 2
            if st[0] in "RC":
                paths.append(toks[i]); i += 1
            raws.append({"oldMode": om, "newMode": nm, "oldOID": oo, "newOID": no, "status": st, "paths": paths})
        # the patch starts after the empty token that separates it from the summary
        pos = len(b"\0".join(toks[:i + 1])) + 1
    patch = data[pos:]
    lines = patch.split(b"\n")
    if lines and lines[-1] == b"":
        lines.pop()

    pending = list(range(len(raws)))
    tc_seen = set()
    cur = None
    left_old = left_new = 0
    o = n = 0

    def header_for(r):
        old = r["paths"][0]
        new = r["paths"][-1]
        return b"diff --git " + cquote(b"a/" + old) + b" " + cquote(b"b/" + new)

    def emit_orphans(upto):
        for ri in pending[:upto]:
            if ri not in tc_seen:
                files.append({"raw": ri, "headers": [], "binary": False, "hunks": []})

    for line in lines:
        in_hunk = left_old > 0 or left_new > 0
        if not in_hunk and line.startswith(b"diff --git "):
            raw_index = None
            for qi, ri in enumerate(pending):
                if header_for(raws[ri]) == line:
                    emit_orphans(qi)
                    if raws[ri]["status"] == "T" and ri not in tc_seen:
                        tc_seen.add(ri)
                        del pending[:qi]
                    else:
                        del pending[:qi + 1]
                    raw_index = ri
                    break
            cur = {"raw": raw_index, "header": b(line), "headers": [], "binary": False, "hunks": []}
            files.append(cur)
            continue
        if in_hunk:
            tag, text = line[:1], line[1:]
            h = cur["hunks"][-1]
            if tag == b"\\":
                h["lines"][-1]["nn"] = True
                continue
            if tag in (b" ", b""):
                h["lines"].append({"k": " ", "o": o, "n": n, "text": b(text)}); o += 1; n += 1
                left_old -= 1; left_new -= 1
            elif tag == b"-":
                h["lines"].append({"k": "-", "o": o, "text": b(text)}); o += 1; left_old -= 1
            elif tag == b"+":
                h["lines"].append({"k": "+", "n": n, "text": b(text)}); n += 1; left_new -= 1
            else:
                raise ValueError("unexpected line in hunk: %r" % line)
            continue
        m = HUNK.match(line)
        if m:
            os_, oc, ns, nc, sec = m.groups()
            oc = 1 if oc is None else int(oc)
            nc = 1 if nc is None else int(nc)
            cur["hunks"].append({"old": [int(os_), oc], "new": [int(ns), nc], "section": b(sec), "lines": []})
            o, n, left_old, left_new = int(os_), int(ns), oc, nc
        elif line.startswith(b"\\"):
            cur["hunks"][-1]["lines"][-1]["nn"] = True
        else:
            cur["headers"].append(b(line))
            if line.startswith(b"Binary files "):
                cur["binary"] = True
    emit_orphans(len(pending))
    for r in raws:
        r["paths"] = [b(p) for p in r["paths"]]
    for f in files:
        if f["raw"] is None:
            del f["raw"]
    return {"raw": raws, "files": files}


def main(directory):
    count = 0
    for name in sorted(os.listdir(directory)):
        if not name.endswith(".zdiff"):
            continue
        with open(os.path.join(directory, name), "rb") as fh:
            snap = parse(fh.read())
        with open(os.path.join(directory, name[:-6] + ".json"), "w", encoding="utf-8") as fh:
            json.dump(snap, fh, ensure_ascii=False, indent=1, sort_keys=True)
            fh.write("\n")
        count += 1
    print("wrote %d expected files" % count)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "Tests/Fixtures/golden")
