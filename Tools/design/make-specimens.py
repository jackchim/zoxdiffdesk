#!/usr/bin/env python3
"""Writes the M0-08 light and dark specimen sheets and the M2-18 "Increase contrast" ones
(Design/specimen-*.svg).

Colours are read from Packages/DiffUI/Sources/DiffUI/DiffPalette.swift, so the sheets always
show what the app draws; ci/check-design.sh fails when the committed sheets are stale.
"""
import os, re, sys
from xml.sax.saxutils import escape

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# Palette names in DiffPalette.swift and the file name of each specimen sheet.
NAMES = ("light", "dark", "lightHighContrast", "darkHighContrast")
FILES = {"light": "light", "dark": "dark", "lightHighContrast": "light-hc", "darkHighContrast": "dark-hc"}
TITLES = {"lightHighContrast": "M2-18 increased contrast · light", "darkHighContrast": "M2-18 increased contrast · dark"}

def palettes():
    src = open(os.path.join(ROOT, "Packages/DiffUI/Sources/DiffUI/DiffPalette.swift"), encoding="utf-8").read()
    out = {}
    for name in NAMES:
        body = src[src.index(f"public static let {name} = DiffPalette("):]
        body = body[:body.index("\n\n")]
        out[name] = {k: int(v, 16) for k, v in re.findall(r"(\w+): RGBA\(0x([0-9A-Fa-f]{8})\)", body)}
    return out

def rgba(v):
    r, g, b, a = (v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255, v & 255
    return f"rgb({r},{g},{b})" if a == 255 else f"rgba({r},{g},{b},{a/255:.3f})"

FONT = "SF Mono, Menlo, DejaVu Sans Mono, PingFang SC, Noto Sans Mono CJK SC, monospace"
SIZE, ROW, CH = 12, 17, 7.22          # 12 pt, 1.45 line height (rounded), SF Mono advance
GUTTER = 46                            # per number column

# (kind, old, new, text, [(start, end) word highlights])
LINES = [
    ("hunk", None, None, "@@ -12,7 +12,8 @@ func render(_ file: FileDiff) -> [Row] {", []),
    ("ctx", 12, 12, "    var rows: [Row] = []", []),
    ("ctx", 13, 13, "    for hunk in file.hunks {", []),
    ("del", 14, None, "        rows.append(.header(hunk))", [(21, 27)]),
    ("add", None, 14, "        rows.append(.hunkHeader(hunk, collapsed: false))", [(21, 31), (36, 54)]),
    ("add", None, 15, "        // 中文注释：按侧复制只取该侧文本", []),
    ("ctx", 15, 16, "        for line in hunk.lines {", []),
    ("del", 16, None, "            rows.append(.line(line))", []),
    ("add", None, 17, "            rows.append(.line(line, side: .both))", [(34, 47)]),
    ("ctx", 17, 18, "        }", []),
]

def sheet(name, p):
    w, top = 760, 64
    h = top + ROW * (len(LINES) + 1) + 170
    bg = p["background"]
    o = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">',
         f'<rect width="{w}" height="{h}" fill="{rgba(bg)}"/>',
         f'<text x="16" y="28" font-family="-apple-system, Helvetica, sans-serif" font-size="15" font-weight="600" fill="{rgba(p["text"])}">ZoxDiffDesk · {TITLES.get(name, "M0-08 visual spec draft · " + name)}</text>']
    # file header
    y = top - ROW - 6
    o.append(f'<rect x="0" y="{y}" width="{w}" height="{ROW + 6}" fill="{rgba(p["fileHeaderBackground"])}"/>')
    o.append(f'<line x1="0" y1="{y + ROW + 6}" x2="{w}" y2="{y + ROW + 6}" stroke="{rgba(p["separator"])}"/>')
    o.append(f'<text x="12" y="{y + 16}" font-family="{FONT}" font-size="{SIZE}" fill="{rgba(p["text"])}">Sources/Render.swift  <tspan fill="{rgba(p["secondaryText"])}">+4 −2</tspan></text>')
    for i, (kind, old, new, text, words) in enumerate(LINES):
        y = top + i * ROW
        tx = 2 * GUTTER + 22
        if kind == "hunk":
            o.append(f'<rect x="0" y="{y}" width="{w}" height="{ROW}" fill="{rgba(p["hunkHeaderBackground"])}"/>')
            o.append(f'<text x="{tx}" y="{y + 12.5}" font-family="{FONT}" font-size="{SIZE}" fill="{rgba(p["hunkHeaderText"])}">{escape(text)}</text>')
            continue
        line_bg = {"ctx": None, "del": p["deletionBackground"], "add": p["additionBackground"]}[kind]
        gut_bg = {"ctx": p["gutterBackground"], "del": p["deletionGutter"], "add": p["additionGutter"]}[kind]
        word_bg = {"del": p.get("deletionWord"), "add": p.get("additionWord")}.get(kind)
        if line_bg: o.append(f'<rect x="0" y="{y}" width="{w}" height="{ROW}" fill="{rgba(line_bg)}"/>')
        o.append(f'<rect x="0" y="{y}" width="{2 * GUTTER}" height="{ROW}" fill="{rgba(gut_bg)}"/>')
        for s, e in words:
            o.append(f'<rect x="{tx + 8 + s * CH:.1f}" y="{y + 1}" width="{(e - s) * CH:.1f}" height="{ROW - 2}" rx="2" fill="{rgba(word_bg)}"/>')
        for col, num in ((0, old), (1, new)):
            if num is not None:
                o.append(f'<text x="{(col + 1) * GUTTER - 8}" y="{y + 12.5}" text-anchor="end" font-family="{FONT}" font-size="{SIZE}" fill="{rgba(p["secondaryText"])}">{num}</text>')
        sign = {"ctx": " ", "del": "−", "add": "+"}[kind]
        o.append(f'<text x="{tx - 10}" y="{y + 12.5}" font-family="{FONT}" font-size="{SIZE}" fill="{rgba(p["secondaryText"])}">{sign}</text>')
        o.append(f'<text x="{tx + 8}" y="{y + 12.5}" font-family="{FONT}" font-size="{SIZE}" xml:space="preserve" fill="{rgba(p["text"])}">{escape(text)}</text>')
    # swatches
    y = top + ROW * (len(LINES) + 1) + 8
    keys = ["additionBackground", "additionGutter", "additionWord", "deletionBackground", "deletionGutter",
            "deletionWord", "hunkHeaderBackground", "gutterBackground", "selection", "text", "secondaryText", "separator"]
    for i, k in enumerate(keys):
        x, yy = 16 + (i % 4) * 186, y + (i // 4) * 52
        o.append(f'<rect x="{x}" y="{yy}" width="36" height="36" rx="4" fill="{rgba(p[k])}" stroke="{rgba(p["separator"])}"/>')
        v = p[k]
        hx = f"#{v >> 8:06X}" + ("" if v & 255 == 255 else f" @{round((v & 255) / 2.55)}%")
        o.append(f'<text x="{x + 42}" y="{yy + 14}" font-family="-apple-system, Helvetica, sans-serif" font-size="10" fill="{rgba(p["text"])}">{k}</text>')
        o.append(f'<text x="{x + 42}" y="{yy + 28}" font-family="{FONT}" font-size="10" fill="{rgba(p["secondaryText"])}">{hx}</text>')
    o.append("</svg>")
    return "\n".join(o) + "\n"

if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "Design")
    os.makedirs(out, exist_ok=True)
    for name, p in palettes().items():
        with open(os.path.join(out, f"specimen-{FILES[name]}.svg"), "w", encoding="utf-8") as f:
            f.write(sheet(name, p))
    print("wrote specimens to", out)
