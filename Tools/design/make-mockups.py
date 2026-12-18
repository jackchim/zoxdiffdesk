#!/usr/bin/env python3
"""Writes the M1-19 high-fidelity mockups and the M1-20 icon directions (Design/hifi/).

Diff and syntax colours come from Packages/DiffUI/Sources/DiffUI/DiffPalette.swift, like the
M0-08 specimens. The design was approved at the M1-19 review on 2026-12-17 (icon direction A).

    python3 Tools/design/make-mockups.py [out_dir]
"""
import importlib.util, os, sys
from xml.sax.saxutils import escape

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
spec = importlib.util.spec_from_file_location("specimens", os.path.join(HERE, "make-specimens.py"))
specimens = importlib.util.module_from_spec(spec); spec.loader.exec_module(specimens)
PALETTES = specimens.palettes()

UI = "-apple-system, BlinkMacSystemFont, PingFang SC, Helvetica Neue, WenQuanYi Micro Hei, sans-serif"
MONO = "SF Mono, Menlo, DejaVu Sans Mono, PingFang SC, WenQuanYi Micro Hei, monospace"
ROW, CH, FS = 17, 7.22, 12

# Syntax colours (approved at the M1-19 review), read from SyntaxPalette in DiffPalette.swift.
def _syntax():
    import re
    src = open(os.path.join(ROOT, "Packages/DiffUI/Sources/DiffUI/DiffPalette.swift"), encoding="utf-8").read()
    out = {}
    for name in specimens.NAMES:
        body = src[src.index(f"public static let {name} = SyntaxPalette("):]
        body = body[:body.index("\n\n")]
        out[name] = {k: int(v, 16) >> 8 for k, v in re.findall(r"(\w+): RGBA\(0x([0-9A-Fa-f]{8})\)", body)}
    return out
SYNTAX = _syntax()

# Window chrome, modelled on macOS 15 (system colours, not part of the diff palette).
CHROME = {
    "light": dict(window=0xFFFFFF, sidebar=0xF2F1F6, toolbar=0xF6F6F6, list=0xFFFFFF, border=0xDCDCE0,
                  text=0x1D1D1F, secondary=0x6E6E73, tertiary=0xA1A1A6, accent=0x007AFF, selected=0xDCE9FD,
                  field=0xE9E9EB, card=0xFFFFFF, shadow="rgba(0,0,0,0.18)",
                  green=0x1A7F37, orange=0xBC4C00, blue=0x0969DA, red=0xCF222E, purple=0x8250DF),
    "dark": dict(window=0x1E1E20, sidebar=0x26262A, toolbar=0x2B2B2F, list=0x1E1E20, border=0x3A3A3E,
                 text=0xF2F2F7, secondary=0xA1A1A6, tertiary=0x6E6E73, accent=0x0A84FF, selected=0x0F3D73,
                 field=0x3A3A3E, card=0x1B1F24, shadow="rgba(0,0,0,0.5)",
                 green=0x3FB950, orange=0xF0883E, blue=0x58A6FF, red=0xF85149, purple=0xBC8CFF),
}

def hx(v): return f"#{v:06X}"
rgba = specimens.rgba

# ---------------------------------------------------------------- contrast

def lum(rgb):
    def ch(c):
        c /= 255
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255
    return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b)

def over(v, base):
    a = (v & 255) / 255
    out = 0
    for sh in (24, 16, 8):
        f, b = (v >> sh) & 255, (base >> (sh - 8)) & 255
        out = out << 8 | round(f * a + b * (1 - a))
    return out

def contrast(fg, bg):
    a, b = lum(fg), lum(bg)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)

# M2-18 targets for the "Increase contrast" palettes (design plan §7 asks for at least 4.5:1).
HC_TEXT, HC_SYNTAX_LINE, HC_SYNTAX_WORD = 7.0, 7.0, 5.0
HC_MODES = ("lightHighContrast", "darkHighContrast")

def hc_checks(name):
    """(label, ratio, target) for every colour pair an "Increase contrast" palette must meet."""
    p = PALETTES[name]
    base = p["background"] >> 8
    solid = lambda k: base if k == "background" else over(p[k], base)
    lines = ("background", "additionBackground", "deletionBackground", "hunkHeaderBackground")
    words = ("additionWord", "deletionWord")
    gutters = ("gutterBackground", "additionGutter", "deletionGutter", "fileHeaderBackground")
    def worst(col, keys):
        k = min(keys, key=lambda k: contrast(col, solid(k)))
        return k, contrast(col, solid(k))
    out = []
    k, r = worst(p["text"] >> 8, lines + words); out.append(("text", p["text"] >> 8, k, r, HC_TEXT))
    k, r = worst(p["secondaryText"] >> 8, gutters); out.append(("secondaryText", p["secondaryText"] >> 8, k, r, HC_TEXT))
    k, r = worst(p["hunkHeaderText"] >> 8, ("hunkHeaderBackground",)); out.append(("hunkHeaderText", p["hunkHeaderText"] >> 8, k, r, HC_TEXT))
    for tok, col in SYNTAX[name].items():
        k, r = worst(col, lines); out.append((tok, col, k, r, HC_SYNTAX_LINE))
        k, r = worst(col, words); out.append((tok, col, k, r, HC_SYNTAX_WORD))
    return out

def contrast_table():
    rows = []
    for name, p in PALETTES.items():
        base = p["background"] >> 8
        bgs = {k: over(p[k], base) if k != "background" else base
               for k in ("background", "additionBackground", "deletionBackground", "additionWord", "deletionWord",
                         "hunkHeaderBackground")}
        for tok, col in SYNTAX[name].items():
            worst = min(bgs.items(), key=lambda kv: contrast(col, kv[1]))
            rows.append((name, tok, col, worst[0], contrast(col, worst[1])))
    return rows

# ---------------------------------------------------------------- drawing helpers

class SVG:
    def __init__(self, w, h):
        self.w, self.h, self.o = w, h, []
    def add(self, s): self.o.append(s)
    def rect(self, x, y, w, h, fill, rx=0, stroke=None, extra=""):
        st = f' stroke="{stroke}"' if stroke else ""
        self.add(f'<rect x="{x:.1f}" y="{y:.1f}" width="{w:.1f}" height="{h:.1f}" rx="{rx}" fill="{fill}"{st} {extra}/>')
    def line(self, x1, y1, x2, y2, color, width=1):
        self.add(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{color}" stroke-width="{width}"/>')
    def text(self, x, y, s, size=13, color="#000", weight=400, family=UI, anchor="start", extra=""):
        self.add(f'<text x="{x:.1f}" y="{y:.1f}" font-family="{family}" font-size="{size}" font-weight="{weight}" '
                 f'fill="{color}" text-anchor="{anchor}" xml:space="preserve" {extra}>{s}</text>')
    def done(self, bg):
        head = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{self.w}" height="{self.h}" '
                f'viewBox="0 0 {self.w} {self.h}"><rect width="{self.w}" height="{self.h}" fill="{bg}"/>')
        return head + "\n" + "\n".join(self.o) + "\n</svg>\n"

def symbol(svg, kind, x, y, color, size=14):
    """Small line icons drawn in place of SF Symbols."""
    s = size
    c = f'stroke="{color}" fill="none" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"'
    if kind == "folder":
        svg.add(f'<path d="M{x} {y+3} h{s*.38} l{s*.12} {s*.14} h{s*.5} v{s*.62} h{-s} z" {c}/>')
    elif kind == "branch":
        svg.add(f'<circle cx="{x+3}" cy="{y+2}" r="2" {c}/><circle cx="{x+3}" cy="{y+s-2}" r="2" {c}/>'
                f'<circle cx="{x+s-3}" cy="{y+4}" r="2" {c}/><path d="M{x+3} {y+4} v{s-8} M{x+s-3} {y+6} q0 4 -{s-6} 5" {c}/>')
    elif kind == "tag":
        svg.add(f'<path d="M{x+1} {y+1} h{s*.5} l{s*.45} {s*.45} l{-s*.45} {s*.45} l{-s*.5} {-s*.5} z" {c}/>'
                f'<circle cx="{x+s*.28}" cy="{y+s*.28}" r="1.2" fill="{color}"/>')
    elif kind == "review":
        svg.add(f'<path d="M{x+1} {y+2} h{s-2} v{s*.6} h{-s*.5} l{-s*.25} {s*.25} v{-s*.25} h{-s*.25+2} z" {c}/>')
    elif kind == "changes":
        svg.add(f'<rect x="{x+1}" y="{y+1}" width="{s-2}" height="{s-2}" rx="2" {c}/>'
                f'<path d="M{x+s/2} {y+4} v{s-8} M{x+4} {y+s/2} h{s-8}" {c}/>')
    elif kind == "search":
        svg.add(f'<circle cx="{x+s*.42}" cy="{y+s*.42}" r="{s*.3}" {c}/><path d="M{x+s*.64} {y+s*.64} l{s*.28} {s*.28}" {c}/>')
    elif kind == "chevron":
        svg.add(f'<path d="M{x} {y} l4 4 l4 -4" {c}/>')
    elif kind == "check":
        svg.add(f'<path d="M{x} {y+s*.5} l{s*.3} {s*.3} l{s*.6} {-s*.7}" stroke="{color}" fill="none" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/>')
    elif kind == "sidebar":
        svg.add(f'<rect x="{x}" y="{y+1}" width="{s}" height="{s-2}" rx="3" {c}/><path d="M{x+s*.36} {y+1} v{s-2}" {c}/>')
    elif kind == "warning":
        svg.add(f'<path d="M{x+s/2} {y+1} l{s/2} {s-2} h{-s} z" {c}/><path d="M{x+s/2} {y+s*.4} v{s*.25}" {c}/>'
                f'<circle cx="{x+s/2}" cy="{y+s*.8}" r="0.9" fill="{color}"/>')

def traffic_lights(svg, x, y):
    for i, c in enumerate(("#FF5F57", "#FEBC2E", "#28C840")):
        svg.add(f'<circle cx="{x + i * 20}" cy="{y}" r="6" fill="{c}" stroke="rgba(0,0,0,0.12)" stroke-width="0.5"/>')

def checkbox(svg, x, y, on, ch, label=None, label_color=None):
    if on:
        svg.rect(x, y, 14, 14, hx(ch["accent"]), rx=3.5)
        symbol(svg, "check", x + 2.5, y + 2, "#FFFFFF", 10)
    else:
        svg.rect(x, y, 14, 14, hx(ch["card"]), rx=3.5, stroke=hx(ch["border"]))
    if label:
        svg.text(x + 20, y + 11.5, label, 12, label_color or hx(ch["text"]))

def badge(svg, x, y, label, color, mode):
    w = 8 + len(label) * 12
    alpha = "26" if mode == "light" else "33"
    svg.rect(x, y, w, 18, f"#{color:06X}{alpha}", rx=9)
    svg.text(x + w / 2, y + 13, label, 11, hx(color), 600, anchor="middle")
    return w

# ---------------------------------------------------------------- sample content

COMMITS = [
    ("ChannelPipeline：修复 handler 移除时的竞态", "Lin Mei", "12 分钟前", "a3f9c21", ("审阅中", "blue")),
    ("Add NIOAsyncWriter backpressure tests", "Jonas Berg", "2 小时前", "9e04b7d", ("需修改", "orange")),
    ("ByteBuffer: 读取 UTF-8 时校验代理对", "Chen Hao", "昨天", "51d2e8a", ("已通过", "green")),
    ("Bump swift-atomics to 1.2.0", "dependabot", "昨天", "c7a1093", None),
    ("EventLoop：调度器改用最小堆", "Lin Mei", "2 天前", "0f6e2b4", ("已通过", "green")),
    ("Docs: clarify ChannelOption lifetimes", "Priya N.", "3 天前", "77ab310", None),
    ("HTTP1：拆分请求解码器状态机", "Chen Hao", "4 天前", "e2c9f58", None),
    ("CI: run sanitizers on Linux", "Jonas Berg", "5 天前", "3d81aa0", None),
    ("修复 Windows 上的路径分隔符", "Kenji Sato", "1 周前", "b9017fe", None),
]

FILES = [  # status, path, +, -, viewed
    ("M", "Sources/NIOCore/ChannelPipeline.swift", 12, 4, False),
    ("M", "Sources/NIOCore/ChannelHandler.swift", 3, 1, True),
    ("A", "Tests/NIOCoreTests/PipelineRaceTests.swift", 48, 0, False),
    ("R", "Sources/NIOCore/Internal/HandlerContext.swift", 2, 2, True),
    ("D", "Sources/NIOCore/Legacy/RemovalToken.swift", 0, 19, False),
]

# Each code line is a list of (text, token) pieces; token None = plain text.
def toks(*parts): return list(parts)
K, S, C, N, T, F, P = "keyword", "string", "comment", "number", "type", "function", "property"
HUNK1 = ("@@ -212,9 +212,14 @@", " public final class ChannelPipeline: ChannelInvoker {")
LINES1 = [
    ("ctx", 212, 212, toks(("    ", None), ("func", K), (" ", None), ("removeHandler", F), ("(", None), ("context", None), (": ", None), ("ChannelHandlerContext", T), (") {", None))),
    ("ctx", 213, 213, toks(("        ", None), ("self", K), (".", None), ("eventLoop", P), (".", None), ("assertInEventLoop", F), ("()", None))),
    ("del", 214, None, toks(("        ", None), ("guard", K), (" ", None), ("context", None), (".", None), ("removed", P), (" == ", None), ("false", K), (" ", None), ("else", K), (" { ", None), ("return", K), (" }", None)), [(22, 29), (33, 38)]),
    ("add", None, 214, toks(("        ", None), ("guard", K), (" ", None), ("context", None), (".", None), ("state", P), (" == .", None), ("active", P), (" ", None), ("else", K), (" {", None)), [(22, 27), (31, 38)]),
    ("add", None, 215, toks(("            ", None), ("// 已在移除中：第二次调用直接返回，避免重复回调 handlerRemoved", C)), []),
    ("add", None, 216, toks(("            ", None), ("return", K))),
    ("add", None, 217, toks(("        }", None))),
    ("add", None, 218, toks(("        ", None), ("context", None), (".", None), ("state", P), (" = .", None), ("removing", P))),
    ("ctx", 215, 219, toks(("        ", None), ("let", K), (" ", None), ("prev", None), (" = ", None), ("context", None), (".", None), ("prev", P))),
    ("del", 216, None, toks(("        ", None), ("prev", None), ("?.", None), ("next", P), (" = ", None), ("context", None), (".", None), ("next", P)), [(12, 13)]),
    ("add", None, 220, toks(("        ", None), ("prev", None), ("!.", None), ("next", P), (" = ", None), ("context", None), (".", None), ("next", P)), [(12, 13)]),
    ("ctx", 217, 221, toks(("        ", None), ("context", None), (".", None), ("next", P), ("?.", None), ("prev", P), (" = ", None), ("prev", None))),
]
COMMENT_AFTER = 3   # index in LINES1 after which the thread is shown
HUNK2 = ("@@ -260,6 +265,7 @@", " extension ChannelPipeline {")
LINES2 = [
    ("ctx", 260, 265, toks(("    ", None), ("/// 返回 handler 的数量（仅用于测试）", C))),
    ("ctx", 261, 266, toks(("    ", None), ("var", K), (" ", None), ("handlerCount", None), (": ", None), ("Int", T), (" {", None))),
    ("add", None, 267, toks(("        ", None), ("precondition", F), ("(", None), ("self", K), (".", None), ("eventLoop", P), (".", None), ("inEventLoop", P), (", ", None), ('"wrong thread"', S), (")", None))),
    ("ctx", 262, 268, toks(("        ", None), ("var", K), (" ", None), ("n", None), (" = ", None), ("0", N))),
]

def code_text(svg, x, y, pieces, mode, p):
    syn = SYNTAX[mode]
    spans = []
    for text, tok in pieces:
        col = hx(syn[tok]) if tok else rgba(p["text"])
        spans.append(f'<tspan fill="{col}">{escape(text)}</tspan>')
    svg.add(f'<text x="{x:.1f}" y="{y:.1f}" font-family="{MONO}" font-size="{FS}" xml:space="preserve">{"".join(spans)}</text>')

def diff_row(svg, x, y, w, kind, old, new, pieces, words, mode, p, gutter=40, split_side=None, marks=()):
    """One unified-view row. Returns nothing; draws at y (top)."""
    base = p["background"] >> 8
    line_bg = {"ctx": None, "del": p["deletionBackground"], "add": p["additionBackground"]}[kind]
    gut_bg = {"ctx": p["gutterBackground"], "del": p["deletionGutter"], "add": p["additionGutter"]}[kind]
    word_bg = {"del": p["deletionWord"], "add": p["additionWord"]}.get(kind)
    if line_bg is not None: svg.rect(x, y, w, ROW, rgba(line_bg))
    ncols = 2 if split_side is None else 1
    svg.rect(x, y, gutter * ncols, ROW, rgba(gut_bg))
    tx = x + gutter * ncols + 22
    for s, e in words:
        svg.rect(tx + s * CH, y + 1, (e - s) * CH, ROW - 2, rgba(word_bg), rx=2)
    for s, e, current in marks:   # M2-17 find-in-diff matches
        fill = FIND_CURRENT[mode] if current else FIND_MATCH[mode]
        svg.rect(tx + s * CH - 1, y + 1, (e - s) * CH + 2, ROW - 2, fill, rx=2,
                 stroke=FIND_STROKE[mode] if current else None)
    nums = (old, new) if split_side is None else ((old,) if split_side == "old" else (new,))
    for i, n in enumerate(nums):
        if n is not None:
            svg.text(x + (i + 1) * gutter - 8, y + 12.5, str(n), FS, rgba(p["secondaryText"]), family=MONO, anchor="end")
    sign = {"ctx": " ", "del": "−", "add": "+"}[kind]
    svg.text(tx - 13, y + 12.5, sign, FS, rgba(p["secondaryText"]), family=MONO)
    code_text(svg, tx, y + 12.5, pieces, mode, p)

def hunk_row(svg, x, y, w, hunk, p, indent):
    svg.rect(x, y, w, ROW + 4, rgba(p["hunkHeaderBackground"]))
    svg.text(x + indent, y + 14.5, escape(hunk[0]) + f'<tspan>{escape(hunk[1])}</tspan>', FS, rgba(p["hunkHeaderText"]), family=MONO)

# ---------------------------------------------------------------- main window

def main_window(mode, layout="unified", variant=None):
    """variant: None (M1-19), "search" (M2-17 commit search and find in diff) or "palette"
    (M2-17 command palette over the window)."""
    p, ch = PALETTES[mode], CHROME[mode]
    W, H = 1440, 900
    svg = SVG(W, H)
    T = hx(ch["text"]); S2 = hx(ch["secondary"]); BORDER = hx(ch["border"])
    SB, CL, FT = 232, 316, 264          # sidebar, commit list, file tree widths
    TB = 52                            # toolbar height

    # sidebar (full height, translucent material)
    svg.rect(0, 0, SB, H, hx(ch["sidebar"]))
    traffic_lights(svg, 22, 26)
    symbol(svg, "sidebar", SB - 36, 19, S2, 16)
    y = 70
    def section(title):
        nonlocal y
        svg.text(18, y, title, 11, hx(ch["tertiary"]), 600)
        y += 10
    def item(icon, label, selected=False, trailing=None, dim=False):
        nonlocal y
        if selected: svg.rect(10, y, SB - 20, 26, hx(ch["selected"]) if mode == "light" else hx(ch["accent"]) + "55", rx=6)
        symbol(svg, icon, 22, y + 6, hx(ch["accent"]) if selected or icon in ("folder",) else S2, 14)
        svg.text(44, y + 17.5, label, 13, T if not dim else S2)
        if trailing: svg.text(SB - 22, y + 17.5, trailing, 12, S2, anchor="end")
        y += 28
    section("仓库")
    item("folder", "swift-nio", trailing="")
    item("folder", "zoxdiffdesk", dim=True)
    y += 12; section("分支")
    item("branch", "main", selected=True)
    item("branch", "release/2.x")
    item("branch", "lin/pipeline-race", trailing="↑2")
    y += 12; section("标签")
    item("tag", "2.78.0"); item("tag", "2.77.1")
    y += 12; section("审阅会话")
    item("review", "2.78 → main", trailing="3")
    y += 12; section("工作区")
    item("changes", "未提交的变更", trailing="4")
    svg.line(SB, 0, SB, H, BORDER)

    # toolbar across content
    svg.rect(SB, 0, W - SB, TB, hx(ch["toolbar"]))
    svg.line(SB, TB, W, TB, BORDER)
    svg.text(SB + 18, 24, "swift-nio", 14, T, 600)
    svg.text(SB + 18, 41, "main · 2,481 个提交", 11, S2)
    # range picker
    rx = SB + CL + 24
    svg.rect(rx, 13, 210, 26, hx(ch["field"]), rx=7)
    svg.text(rx + 12, 30.5, "a3f9c21  <tspan fill=\"" + S2 + "\">与父提交比较</tspan>", 12, T, family=UI)
    symbol(svg, "chevron", rx + 192, 23, S2)
    # segmented control
    sx = W - 470
    svg.rect(sx, 13, 132, 26, hx(ch["field"]), rx=7)
    on = 0 if layout == "unified" else 1
    svg.rect(sx + 2 + on * 64, 15, 64, 22, hx(ch["card"]), rx=6, extra=f'filter="url(#sh)"')
    svg.text(sx + 34, 30.5, "统一", 12, T if on == 0 else S2, 500, anchor="middle")
    svg.text(sx + 98, 30.5, "并排", 12, T if on == 1 else S2, 500, anchor="middle")
    # search field
    fx = W - 318
    if variant == "search":
        svg.rect(fx - 3, 10, 306, 32, hx(ch["accent"]) + "55", rx=9)
        svg.rect(fx, 13, 300, 26, hx(ch["card"]), rx=7)
        symbol(svg, "search", fx + 9, 19, S2, 14)
        svg.text(fx + 30, 30.5, "pipeline", 12, T)
        svg.add(f'<circle cx="{fx + 284}" cy="26" r="7" fill="{hx(ch["tertiary"])}"/>')
        svg.add(f'<path d="M{fx + 281} 23 l6 6 M{fx + 287} 23 l-6 6" stroke="{hx(ch["card"])}" stroke-width="1.5"/>')
    else:
        svg.rect(fx, 13, 300, 26, hx(ch["field"]), rx=7)
        symbol(svg, "search", fx + 9, 19, S2, 14)
        svg.text(fx + 30, 30.5, "搜索提交、作者、OID", 12, hx(ch["tertiary"]))
        svg.text(fx + 288, 30.5, "⌥⌘F" if variant else "⌘F", 11, hx(ch["tertiary"]), anchor="end")

    # commit list
    x0 = SB
    svg.rect(x0, TB + 1, CL, H - TB, hx(ch["list"]))
    y = TB + 1
    commits = COMMITS
    if variant == "search":
        y = search_header(svg, x0, y, CL, mode, ch)
        commits = SEARCH_COMMITS
    for i, (title, author, when, oid, status) in enumerate(commits):
        h = 62
        if i == 0:
            svg.rect(x0 + 8, y + 4, CL - 16, h - 8, hx(ch["accent"]), rx=7)
            tc, sc = "#FFFFFF", "rgba(255,255,255,0.78)"
        else:
            tc, sc = T, S2
        svg.text(x0 + 20, y + 25, emphasise(title, "pipeline") if variant == "search" else escape(title), 13, tc, 500)
        svg.text(x0 + 20, y + 44, f"{escape(author)} · {when} · <tspan font-family=\"{MONO}\">{oid}</tspan>", 11, sc)
        if status:
            label, colname = status
            col = 0xFFFFFF if i == 0 else ch[colname]
            w = 8 + len(label) * 12
            bx = x0 + CL - 20 - w
            if i == 0:
                svg.rect(bx, y + 33, w, 18, "rgba(255,255,255,0.22)", rx=9)
                svg.text(bx + w / 2, y + 46, label, 11, "#FFFFFF", 600, anchor="middle")
            else:
                badge(svg, bx, y + 33, label, col, mode)
        if i > 0: svg.line(x0 + 20, y, x0 + CL - 12, y, BORDER)
        y += h
    if variant == "search":
        svg.line(x0 + 20, y, x0 + CL - 12, y, BORDER)
        svg.text(x0 + CL / 2, y + 30, "已在最近 600 个提交中找到 4 个", 11.5, S2, anchor="middle")
        svg.rect(x0 + CL / 2 - 70, y + 44, 140, 26, hx(ch["field"]), rx=7)
        svg.text(x0 + CL / 2, y + 61.5, "搜索更早的提交", 12.5, T, 500, anchor="middle")
    svg.line(x0 + CL, TB, x0 + CL, H, BORDER)

    # detail: commit header
    dx = SB + CL
    DW = W - dx
    svg.rect(dx, TB + 1, DW, H - TB, rgba(p["background"]))
    hy = TB + 1
    svg.rect(dx, hy, DW, 92, hx(ch["window"]))
    svg.text(dx + 20, hy + 28, "ChannelPipeline：修复 handler 移除时的竞态", 17, T, 600)
    svg.text(dx + 20, hy + 50, f'Lin Mei 提交于 12 分钟前 · <tspan font-family="{MONO}">a3f9c21</tspan> · 父提交 <tspan font-family="{MONO}">9e04b7d</tspan>', 12, S2)
    # review status button
    bx = W - 150
    svg.rect(bx, hy + 14, 130, 28, hx(ch["field"]), rx=7)
    svg.add(f'<circle cx="{bx + 16}" cy="{hy + 28}" r="4.5" fill="{hx(ch["blue"])}"/>')
    svg.text(bx + 28, hy + 32.5, "审阅中", 13, T, 500)
    symbol(svg, "chevron", bx + 108, hy + 24, S2)
    # progress
    svg.text(dx + 20, hy + 76, "已查看 2 / 5 个文件", 12, S2)
    pw = 220
    svg.rect(dx + 140, hy + 68, pw, 8, hx(ch["field"]), rx=4)
    svg.rect(dx + 140, hy + 68, pw * 2 / 5, 8, hx(ch["green"]), rx=4)
    svg.text(dx + 376, hy + 76, f'<tspan fill="{hx(ch["green"])}">+65</tspan>  <tspan fill="{hx(ch["red"])}">−26</tspan>  · 2 条评论，1 条未解决', 12, S2)
    svg.line(dx, hy + 92, W, hy + 92, BORDER)

    # file tree
    fy = hy + 93
    svg.rect(dx, fy, FT, H - fy, hx(ch["sidebar"]) if mode == "light" else hx(ch["list"]))
    svg.rect(dx + 12, fy + 12, FT - 24, 26, hx(ch["field"]), rx=7)
    symbol(svg, "search", dx + 20, fy + 18, S2, 13)
    svg.text(dx + 40, fy + 29.5, "过滤文件", 12, hx(ch["tertiary"]))
    yy = fy + 56
    svg.text(dx + 16, yy, "Sources/NIOCore", 11, hx(ch["tertiary"]), 600); yy += 10
    status_col = {"M": ch["orange"], "A": ch["green"], "D": ch["red"], "R": ch["purple"]}
    order = [0, 1, 3, 4, 2]
    for n, idx in enumerate(order):
        st, path, add, dele, viewed = FILES[idx]
        if idx == 2:
            yy += 12; svg.text(dx + 16, yy, "Tests/NIOCoreTests", 11, hx(ch["tertiary"]), 600); yy += 10
        sel = idx == 0
        if sel: svg.rect(dx + 8, yy, FT - 16, 28, hx(ch["selected"]) if mode == "light" else hx(ch["accent"]) + "55", rx=6)
        name = path.split("/")[-1]
        dim = viewed and not sel
        svg.text(dx + 24, yy + 18.5, st, 11, hx(status_col[st]), 700, family=MONO, anchor="middle")
        svg.text(dx + 38, yy + 18.5, name if len(name) < 24 else name[:22] + "…", 12.5, S2 if dim else T)
        stat = (f'<tspan fill="{hx(ch["green"])}">+{add}</tspan>' if add else "") + (" " if add and dele else "") + \
               (f'<tspan fill="{hx(ch["red"])}">−{dele}</tspan>' if dele else "")
        if viewed:
            symbol(svg, "check", FT + dx - 26, yy + 8, hx(ch["green"]), 12)
        else:
            svg.text(dx + FT - 16, yy + 18.5, stat, 11, S2, family=MONO, anchor="end")
        yy += 30
    svg.line(dx + FT, fy, dx + FT, H, BORDER)

    # diff area
    ax = dx + FT + 1
    AW = W - ax
    ay = fy
    if variant == "search":
        ay = find_bar(svg, ax, ay, AW, mode, p, ch)
    # sticky file header
    svg.rect(ax, ay, AW, 36, rgba(p["fileHeaderBackground"]))
    svg.line(ax, ay + 36, W, ay + 36, rgba(p["separator"]))
    symbol(svg, "chevron", ax + 14, ay + 15, rgba(p["secondaryText"]))
    svg.text(ax + 32, ay + 23, "Sources/NIOCore/ChannelPipeline.swift", 12.5, rgba(p["text"]), 600, family=MONO)
    svg.text(ax + 330, ay + 23, f'<tspan fill="{hx(ch["green"])}">+12</tspan> <tspan fill="{hx(ch["red"])}">−4</tspan>', 12, rgba(p["secondaryText"]), family=MONO)
    checkbox(svg, W - 86, ay + 11, False, ch, "已查看", rgba(p["text"]))
    y = ay + 37

    if layout == "unified":
        hunk_row(svg, ax, y, AW, HUNK1, p, 102); y += ROW + 4
        for i, row in enumerate(LINES1):
            kind, old, new, pieces = row[:4]
            words = row[4] if len(row) > 4 else []
            marks = find_marks(pieces, "context", current=(i == 3)) if variant == "search" else ()
            diff_row(svg, ax, y, AW, kind, old, new, pieces, words, mode, p, marks=marks)
            y += ROW
            if i == COMMENT_AFTER and variant != "search":
                y = thread(svg, ax, y, AW, mode, p, ch) + 2
        # collapsed context
        svg.rect(ax, y, AW, 26, rgba(p["gutterBackground"]))
        svg.text(ax + 102, y + 17, "⋯  展开 43 行未改动的内容", 12, hx(ch["accent"]))
        y += 26
        hunk_row(svg, ax, y, AW, HUNK2, p, 102); y += ROW + 4
        for row in LINES2:
            kind, old, new, pieces = row[:4]
            diff_row(svg, ax, y, AW, kind, old, new, pieces, [], mode, p)
            y += ROW
        # next file header (collapsed because viewed)
        y += 10
        svg.rect(ax, y, AW, 36, rgba(p["fileHeaderBackground"]))
        svg.line(ax, y, W, y, rgba(p["separator"])); svg.line(ax, y + 36, W, y + 36, rgba(p["separator"]))
        svg.add(f'<path d="M{ax+14} {y+14} l4 4 l-4 4" stroke="{rgba(p["secondaryText"])}" fill="none" stroke-width="1.4"/>')
        svg.text(ax + 32, y + 23, "Sources/NIOCore/ChannelHandler.swift", 12.5, rgba(p["secondaryText"]), 600, family=MONO)
        checkbox(svg, W - 86, y + 11, True, ch, "已查看", rgba(p["secondaryText"]))
    else:
        split_body(svg, ax, y, AW, mode, p, ch)

    defs = ('<defs><filter id="sh" x="-20%" y="-20%" width="140%" height="160%">'
            f'<feDropShadow dx="0" dy="1" stdDeviation="1" flood-color="black" flood-opacity="{0.18 if mode == "light" else 0.5}"/>'
            '</filter></defs>')
    svg.o.insert(0, defs)
    if variant == "palette":
        command_palette(svg, W, mode, ch)
    return svg.done(hx(ch["window"]))

def thread(svg, x, y, w, mode, p, ch):
    """Inline comment thread under a line; returns the new y."""
    T, S2 = hx(ch["text"]), hx(ch["secondary"])
    pad = 102
    cw = min(w - pad - 24, 640)
    h = 186
    svg.rect(x, y, w, h + 16, rgba(p["background"]))
    cx, cy = x + pad, y + 8
    svg.rect(cx, cy, cw, h, hx(ch["card"]), rx=8, stroke=rgba(p["separator"]))
    # comment 1
    svg.add(f'<circle cx="{cx + 22}" cy="{cy + 24}" r="11" fill="{hx(ch["purple"])}"/>')
    svg.text(cx + 22, cy + 28, "陈", 11, "#FFFFFF", 600, anchor="middle")
    svg.text(cx + 42, cy + 22, "Chen Hao", 12.5, T, 600)
    svg.text(cx + 104, cy + 22, "10 分钟前 · 第 214 行", 11.5, S2)
    svg.text(cx + 42, cy + 42, "这里改成状态枚举后，<tspan font-family=\"" + MONO + "\" fill=\"" + hx(SYNTAX[mode]["keyword"]) + "\">.removing</tspan> 期间再次调用会直接返回。", 12.5, T)
    svg.text(cx + 42, cy + 60, "能否补一个并发移除同一 handler 的测试？", 12.5, T)
    svg.line(cx, cy + 76, cx + cw, cy + 76, rgba(p["separator"]))
    # comment 2
    svg.add(f'<circle cx="{cx + 22}" cy="{cy + 98}" r="11" fill="{hx(ch["green"])}"/>')
    svg.text(cx + 22, cy + 102, "林", 11, "#FFFFFF", 600, anchor="middle")
    svg.text(cx + 42, cy + 96, "Lin Mei", 12.5, T, 600)
    svg.text(cx + 96, cy + 96, "刚刚", 11.5, S2)
    svg.text(cx + 42, cy + 116, "已加在 PipelineRaceTests.swift 里。", 12.5, T)
    # reply field and actions
    svg.rect(cx + 12, cy + 134, cw - 24, 30, hx(ch["field"]) if mode == "light" else hx(ch["window"]), rx=6, stroke=rgba(p["separator"]))
    svg.text(cx + 24, cy + 153.5, "回复…（支持 Markdown，⌘↩ 提交）", 12, hx(ch["tertiary"]))
    svg.rect(cx + cw - 96, cy + 138, 76, 22, hx(ch["card"]), rx=5, stroke=rgba(p["separator"]))
    svg.text(cx + cw - 58, cy + 153, "标记解决", 11.5, T, 500, anchor="middle")
    return y + h + 16

def split_body(svg, ax, y, AW, mode, p, ch):
    half = AW / 2
    hunk_row(svg, ax, y, AW, HUNK1, p, 62); y += ROW + 4
    # pair rows like SplitAligner: dels with following adds
    rows = []
    i = 0
    L = LINES1
    while i < len(L):
        if L[i][0] == "ctx":
            rows.append((L[i], L[i])); i += 1; continue
        dels, adds = [], []
        while i < len(L) and L[i][0] == "del": dels.append(L[i]); i += 1
        while i < len(L) and L[i][0] == "add": adds.append(L[i]); i += 1
        for k in range(max(len(dels), len(adds))):
            rows.append((dels[k] if k < len(dels) else None, adds[k] if k < len(adds) else None))
    for left, right in rows:
        for side, row, x in (("old", left, ax), ("new", right, ax + half)):
            if row is None:
                svg.rect(x, y, half, ROW, rgba(p["gutterBackground"]))
                continue
            kind, old, new, pieces = row[:4]
            words = row[4] if len(row) > 4 else []
            # each half clips its own code, as the real view does
            cid = f"clip{len(svg.o)}"
            svg.add(f'<clipPath id="{cid}"><rect x="{x}" y="{y}" width="{half - 1}" height="{ROW}"/></clipPath><g clip-path="url(#{cid})">')
            diff_row(svg, x, y, half, kind, old, new, pieces, words, mode, p, gutter=44, split_side=side)
            svg.add('</g>')
        y += ROW
    svg.line(ax + half, y - ROW * len(rows), ax + half, y, rgba(p["separator"]))
    return y

# ---------------------------------------------------------------- empty states

def empty_states(mode):
    p, ch = PALETTES[mode], CHROME[mode]
    T, S2 = hx(ch["text"]), hx(ch["secondary"])
    W, H = 1440, 560
    svg = SVG(W, H)
    # left: welcome window
    ww, wh = 680, 500
    x, y = 30, 30
    svg.rect(x, y, ww, wh, hx(ch["window"]), rx=12, stroke=hx(ch["border"]))
    traffic_lights(svg, x + 22, y + 22)
    svg.add(icon_glyph("a", x + 60, y + 70, 96, mode))
    svg.text(x + 108, y + 200, "ZoxDiffDesk", 22, T, 700, anchor="middle")
    svg.text(x + 108, y + 222, "版本 1.0 (M1)", 12, S2, anchor="middle")
    for i, (label, key) in enumerate((("打开仓库…", "⌘O"), ("克隆仓库…", "⇧⌘O"))):
        by = y + 260 + i * 40
        svg.rect(x + 28, by, 160, 30, hx(ch["field"]), rx=7)
        svg.text(x + 40, by + 19.5, label, 13, T, 500)
        svg.text(x + 176, by + 19.5, key, 11, S2, anchor="end")
    svg.text(x + 28, y + 370, "也可以把仓库文件夹拖到这个窗口。", 12, S2)
    # recent list
    lx = x + 220
    svg.rect(lx, y, ww - 220, wh, hx(ch["sidebar"]))
    svg.line(lx, y, lx, y + wh, hx(ch["border"]))
    svg.text(lx + 20, y + 40, "最近打开", 11, hx(ch["tertiary"]), 600)
    recent = [("swift-nio", "~/src/swift-nio", "main · 12 分钟前"), ("zoxdiffdesk", "~/src/zoxdiffdesk", "claude/project-thread · 昨天"),
              ("linux", "~/kernel/linux", "master · 上周"), ("legacy-app", "/Volumes/Work/legacy-app", "找不到文件夹")]
    for i, (name, path, meta) in enumerate(recent):
        ry = y + 54 + i * 58
        if i == 0: svg.rect(lx + 10, ry, ww - 240, 52, hx(ch["selected"]) if mode == "light" else hx(ch["accent"]) + "55", rx=7)
        symbol(svg, "folder", lx + 22, ry + 14, hx(ch["accent"]) if i < 3 else hx(ch["tertiary"]), 18)
        svg.text(lx + 50, ry + 22, name, 13, T if i < 3 else S2, 600)
        svg.text(lx + 50, ry + 39, f"{path} · {meta}", 11, S2 if i < 3 else hx(ch["orange"]))
    # right: diff area empty states
    rx0 = 740
    cards = [("选择一个提交", "在左侧列表中选择提交，或按 J / K 逐个浏览。", None),
             ("这个提交没有改动", "这是一个空提交或只改了文件权限以外的元数据。", None),
             ("安全模式", "这个仓库的配置会运行外部命令，ZoxDiffDesk 没有执行它们。部分文件可能显示为原始内容。", "warning")]
    for i, (title, body, icon) in enumerate(cards):
        cy = 30 + i * 172
        svg.rect(rx0, cy, 670, 156, rgba(p["background"]), rx=12, stroke=hx(ch["border"]))
        if icon == "warning":
            svg.rect(rx0 + 1, cy + 1, 668, 40, f"#{ch['orange']:06X}22", rx=11)
            symbol(svg, "warning", rx0 + 18, cy + 12, hx(ch["orange"]), 16)
            svg.text(rx0 + 44, cy + 26, "以安全模式打开 · 过滤器、textconv 与 diff 外部命令已停用", 12.5, hx(ch["orange"]), 600)
            svg.rect(rx0 + 530, cy + 9, 124, 24, hx(ch["card"]), rx=6, stroke=hx(ch["border"]))
            svg.text(rx0 + 592, cy + 25.5, "查看并信任…", 12, T, 500, anchor="middle")
            svg.text(rx0 + 335, cy + 86, title, 16, T, 600, anchor="middle")
            svg.text(rx0 + 335, cy + 112, body[:30], 12.5, S2, anchor="middle")
            svg.text(rx0 + 335, cy + 131, body[30:], 12.5, S2, anchor="middle")
        else:
            svg.text(rx0 + 335, cy + 72, title, 16, T, 600, anchor="middle")
            svg.text(rx0 + 335, cy + 98, body, 12.5, S2, anchor="middle")
    return svg.done(hx(ch["sidebar"]) if mode == "light" else "#141416")

# ---------------------------------------------------------------- trust alert

def trust_alert(mode):
    ch = CHROME[mode]
    T, S2 = hx(ch["text"]), hx(ch["secondary"])
    W, H = 560, 430
    svg = SVG(W, H)
    x, y, w, h = 40, 30, 480, 370
    svg.add(f'<defs><filter id="as" x="-20%" y="-20%" width="140%" height="140%"><feDropShadow dx="0" dy="8" stdDeviation="14" flood-color="black" flood-opacity="{0.25 if mode == "light" else 0.6}"/></filter></defs>')
    svg.rect(x, y, w, h, hx(ch["window"]) if mode == "light" else "#2C2C30", rx=14, extra='filter="url(#as)"')
    svg.add(icon_glyph("a", x + w / 2 - 32, y + 24, 64, mode))
    svg.text(x + w / 2, y + 116, "“legacy-app” 的配置会运行外部命令", 14, T, 700, anchor="middle")
    lines = ["这个仓库设置了 diff 过滤器和 textconv。ZoxDiffDesk 默认",
             "不执行它们：安全模式下只显示 git 存储的原始内容。",
             "只有在你信任仓库的来源时，才选择信任。"]
    for i, l in enumerate(lines):
        svg.text(x + w / 2, y + 142 + i * 19, l, 12, T, anchor="middle")
    svg.text(x + w / 2, y + 212, "filter.lfs.smudge · diff.png.textconv", 11, S2, family=MONO, anchor="middle")
    btns = [("以安全模式打开", True), ("信任这些过滤器", False), ("仅本次信任", False), ("取消", False)]
    for i, (label, primary) in enumerate(btns):
        by = y + 236 + i * 32
        svg.rect(x + 24, by, w - 48, 26, hx(ch["accent"]) if primary else hx(ch["field"]), rx=7)
        svg.text(x + w / 2, by + 17.5, label, 13, "#FFFFFF" if primary else T, 500, anchor="middle")
    return svg.done(hx(ch["sidebar"]) if mode == "light" else "#141416")

# ---------------------------------------------------------------- icon directions (M1-20)

def icon_glyph(direction, x, y, size, mode="light"):
    """Returns an SVG group for one icon direction, drawn in a size x size box."""
    s = size / 1024
    g = [f'<g transform="translate({x},{y}) scale({s})">']
    # macOS squircle-ish base (continuous corner approximated with a large radius)
    def base(fill):
        g.append(f'<rect x="100" y="100" width="824" height="824" rx="185" fill="{fill}"/>')
    if direction == "a":
        # A · Split page: two code columns, red left and green right, a check on the seam
        g.append('<defs><linearGradient id="ga" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#2B3440"/><stop offset="1" stop-color="#111418"/></linearGradient></defs>')
        base("url(#ga)")
        g.append('<rect x="200" y="230" width="290" height="560" rx="36" fill="#F85149" fill-opacity="0.20"/>')
        g.append('<rect x="534" y="230" width="290" height="560" rx="36" fill="#2EA043" fill-opacity="0.24"/>')
        for i, (wl, wr) in enumerate([(200, 230), (150, 250), (230, 170), (120, 220), (190, 240), (160, 130)]):
            yy = 290 + i * 80
            g.append(f'<rect x="240" y="{yy}" width="{wl}" height="30" rx="15" fill="#FF7B72" fill-opacity="{0.9 if i in (1, 3) else 0.45}"/>')
            g.append(f'<rect x="574" y="{yy}" width="{wr}" height="30" rx="15" fill="#3FB950" fill-opacity="{0.95 if i in (1, 3, 4) else 0.45}"/>')
        g.append('<circle cx="512" cy="760" r="118" fill="#0A84FF"/>')
        g.append('<path d="M455 762 l40 40 l78 -92" stroke="#FFFFFF" stroke-width="34" fill="none" stroke-linecap="round" stroke-linejoin="round"/>')
    elif direction == "b":
        # B · Lens over a diff: magnifier on +/− lines, light paper
        g.append('<defs><linearGradient id="gb" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#E9EEF4"/></linearGradient></defs>')
        base("url(#gb)")
        g.append('<rect x="100.5" y="100.5" width="823" height="823" rx="185" fill="none" stroke="#C9D1D9" stroke-width="3"/>')
        rows = [("ctx", 0), ("del", 1), ("del", 1), ("add", 2), ("add", 2), ("add", 2), ("ctx", 0)]
        for i, (k, _) in enumerate(rows):
            yy = 230 + i * 78
            if k == "del": g.append(f'<rect x="190" y="{yy - 18}" width="644" height="70" fill="#FFEBE9"/>')
            if k == "add": g.append(f'<rect x="190" y="{yy - 18}" width="644" height="70" fill="#E6FFEC"/>')
            mark = {"del": "#CF222E", "add": "#1A7F37", "ctx": "#8C959F"}[k]
            g.append(f'<rect x="220" y="{yy + 8}" width="{[300, 360, 260, 400, 330, 220, 280][i]}" height="22" rx="11" fill="{mark}" fill-opacity="{0.35 if k == "ctx" else 0.8}"/>')
        g.append('<circle cx="600" cy="540" r="170" fill="#FFFFFF" fill-opacity="0.35" stroke="#24292F" stroke-width="44"/>')
        g.append('<path d="M722 664 L850 792" stroke="#24292F" stroke-width="70" stroke-linecap="round"/>')
    else:
        # C · Monogram: a Z whose diagonal is the change, ± marks in the corners
        g.append('<defs><linearGradient id="gc" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#1F6FEB"/><stop offset="1" stop-color="#8250DF"/></linearGradient></defs>')
        base("url(#gc)")
        g.append('<path d="M300 320 H724 L330 704 H724" stroke="#FFFFFF" stroke-width="92" fill="none" stroke-linecap="round" stroke-linejoin="round"/>')
        g.append('<path d="M330 704 L724 320" stroke="#7EE787" stroke-width="92" stroke-linecap="round" stroke-opacity="0.95"/>')
        g.append('<path d="M256 236 h96 M304 188 v96" stroke="#7EE787" stroke-width="30" stroke-linecap="round"/>')
        g.append('<path d="M672 790 h96" stroke="#FF7B72" stroke-width="30" stroke-linecap="round"/>')
    g.append("</g>")
    return "".join(g)

def icon_sheet():
    W, H = 1440, 620
    svg = SVG(W, H)
    names = [("a", "A · 分栏页", "左红右绿的两栏代码，接缝处一个“已审阅”对勾。最贴近“比较 + 审阅”的用途，深色底在 Dock 里辨识度高。"),
             ("b", "B · 放大镜", "放大镜压在一页 diff 上，浅色纸面。最直观地表达“仔细看改动”，但与通用的预览、搜索类图标容易相似。"),
             ("c", "C · 字母 Z", "Z 的斜线就是那条改动，角上一加一减。最有品牌感、小尺寸最清楚，但不看名字时不太能看出是 diff 工具。")]
    for i, (d, title, desc) in enumerate(names):
        x = 40 + i * 470
        svg.rect(x, 30, 440, 560, "#F6F8FA", rx=16, stroke="#D0D7DE")
        svg.add(icon_glyph(d, x + 92, 50, 256))
        for j, sz in enumerate((128, 64, 32, 16)):
            sx = x + 40 + sum((128, 64, 32, 16)[:j]) + j * 34
            svg.add(icon_glyph(d, sx, 330 + (128 - sz) / 2, sz))
        svg.text(x + 24, 500, title, 18, "#1F2328", 700)
        words, line, ly = desc, "", 526
        for ch_ in words:
            line += ch_
            if len(line) >= 28:
                svg.text(x + 24, ly, line, 12.5, "#57606A"); ly += 19; line = ""
        if line: svg.text(x + 24, ly, line, 12.5, "#57606A")
    return svg.done("#FFFFFF")

# ---------------------------------------------------------------- syntax swatches

def syntax_sheet():
    rows = contrast_table()
    W, H = 1440, 80 + 26 * 13
    svg = SVG(W, H)
    svg.text(30, 36, "语法高亮配色（12 月 17 日已批准）与最差对比度：每种颜色在白底、增删行底与词级高亮底上都至少 4.5:1", 15, "#1F2328", 600)
    for col, mode in enumerate(("light", "dark")):
        p = PALETTES[mode]
        x = 30 + col * 700
        svg.rect(x, 54, 670, 26 * 13 + 8, rgba(p["background"]), rx=10, stroke="#D0D7DE")
        for i, (m, tok, c, worst, ratio) in enumerate(r for r in rows if r[0] == mode):
            y = 80 + i * 26
            svg.text(x + 20, y, tok, 13, hx(c), 600, family=MONO)
            svg.text(x + 140, y, f"#{c:06X}", 12, rgba(p["secondaryText"]), family=MONO)
            svg.text(x + 240, y, f"最差底色 {worst}", 12, rgba(p["secondaryText"]))
            svg.text(x + 600, y, f"{ratio:.2f}:1", 12, rgba(p["text"]) if ratio >= 4.5 else "#CF222E", 600, family=MONO, anchor="end")
    return svg.done("#FFFFFF")

# ---------------------------------------------------------------- M2-17 search, palette, settings

SEARCH_COMMITS = [
    ("ChannelPipeline：修复 handler 移除时的竞态", "Lin Mei", "12 分钟前", "a3f9c21", ("审阅中", "blue")),
    ("ChannelPipeline：允许 handler 移除自身", "Chen Hao", "3 天前", "4be81c0", None),
    ("Pipeline 测试：覆盖并发 add / remove", "Jonas Berg", "1 周前", "d03a77e", ("已通过", "green")),
    ("Docs: ChannelPipeline lifetime notes", "Priya N.", "2 周前", "8c51f2b", None),
]

# Find-in-diff highlights: every match, and the current one with an outline. Code text keeps
# at least 4.5:1 on both (checked in find_contrast()).
FIND_MATCH = {"light": "#FFF1A8", "dark": "rgba(187,128,9,0.25)"}
FIND_CURRENT = {"light": "#FFD33D", "dark": "rgba(187,128,9,0.42)"}
FIND_STROKE = {"light": "#BF8700", "dark": "#E3B341"}

def emphasise(title, query):
    """The title with each case-insensitive match of `query` in bold."""
    out, i, low = [], 0, title.lower()
    while True:
        j = low.find(query, i)
        if j < 0:
            out.append(escape(title[i:])); break
        out.append(escape(title[i:j]))
        out.append(f'<tspan font-weight="700">{escape(title[j:j + len(query)])}</tspan>')
        i = j + len(query)
    return "".join(out)

def search_header(svg, x, y, w, mode, ch):
    """Filters above the commit list: the path filter as a removable token, and status."""
    T, S2 = hx(ch["text"]), hx(ch["secondary"])
    svg.rect(x, y, w, 44, hx(ch["list"]))
    svg.rect(x + 12, y + 10, 196, 24, hx(ch["accent"]) + "22", rx=12)
    symbol(svg, "folder", x + 20, y + 15, hx(ch["accent"]), 13)
    svg.text(x + 40, y + 26.5, f'路径 <tspan font-family="{MONO}">Sources/NIOCore</tspan>', 11.5, T)
    svg.add(f'<path d="M{x + 192} {y + 18} l7 7 M{x + 199} {y + 18} l-7 7" stroke="{S2}" stroke-width="1.4"/>')
    svg.rect(x + w - 92, y + 10, 80, 24, hx(ch["field"]), rx=6)
    svg.text(x + w - 82, y + 26.5, "全部状态", 11.5, T)
    symbol(svg, "chevron", x + w - 28, y + 19, S2)
    svg.line(x, y + 44, x + w, y + 44, hx(ch["border"]))
    return y + 45

def find_bar(svg, x, y, w, mode, p, ch):
    """⌘F bar above the diff; returns the y under it."""
    T, S2 = hx(ch["text"]), hx(ch["secondary"])
    svg.rect(x, y, w, 40, hx(ch["toolbar"]))
    svg.line(x, y + 40, x + w, y + 40, hx(ch["border"]))
    symbol(svg, "search", x + 14, y + 13, S2, 14)
    svg.rect(x + 36, y + 7, 220, 26, hx(ch["card"]), rx=6, stroke=hx(ch["accent"]))
    svg.text(x + 46, y + 24.5, "context", 12.5, T)
    svg.text(x + 268, y + 24.5, "第 3 个，共 14 个", 12, S2)
    for i, d in enumerate(("M0 6 l5 -5 l5 5", "M0 0 l5 5 l5 -5")):
        bx = x + w - 140 + i * 30
        svg.rect(bx, y + 8, 26, 24, hx(ch["field"]), rx=6)
        svg.add(f'<path d="{d}" transform="translate({bx + 8} {y + 17})" stroke="{T}" fill="none" stroke-width="1.5"/>')
    svg.rect(x + w - 70, y + 8, 56, 24, hx(ch["field"]), rx=6)
    svg.text(x + w - 42, y + 24.5, "完成", 12.5, T, 500, anchor="middle")
    return y + 41

def find_marks(pieces, query, current=False):
    """(start, end, current) character ranges of `query` in a code line."""
    text = "".join(t for t, _ in pieces)
    out, i = [], text.find(query)
    while i >= 0:
        out.append((i, i + len(query), current and not out))
        i = text.find(query, i + len(query))
    return out

def find_contrast():
    """Worst contrast of code text on the find highlights, per appearance."""
    def parse(c, base):
        if c.startswith("#"): return int(c[1:], 16)
        r, g, b, a = c[5:-1].split(",")
        return over(int(r) << 24 | int(g) << 16 | int(b) << 8 | round(float(a) * 255), base)
    out = []
    for mode in ("light", "dark"):
        p = PALETTES[mode]
        base = p["background"] >> 8
        for name, c in (("match", FIND_MATCH[mode]), ("current", FIND_CURRENT[mode])):
            bg = parse(c, base)
            out.append((mode, name, min(contrast(col, bg) for col in [p["text"] >> 8] + list(SYNTAX[mode].values()))))
    return out

PALETTE_RESULTS = [  # query "提交": title with the match, shortcut, enabled
    ("下一个提交", "J", True), ("上一个提交", "K", True), ("搜索提交", "⌥⌘F", True),
]

def command_palette(svg, W, mode, ch):
    """⇧⌘P over the main window: a field, results with their shortcuts, and key hints."""
    T, S2, BORDER = hx(ch["text"]), hx(ch["secondary"]), hx(ch["border"])
    svg.rect(0, 0, W, 900, "rgba(0,0,0,0.10)" if mode == "light" else "rgba(0,0,0,0.35)")
    pw, px, py = 600, (W - 600) / 2, 92
    rows = PALETTE_RESULTS
    ph = 56 + len(rows) * 36 + 16 + 34
    svg.rect(px, py, pw, ph, hx(ch["card"]), rx=12, stroke=BORDER, extra='filter="url(#pal)"')
    symbol(svg, "search", px + 18, py + 19, S2, 18)
    svg.text(px + 48, py + 34, "提交", 18, T)
    svg.add(f'<line x1="{px + 85}" y1="{py + 18}" x2="{px + 85}" y2="{py + 40}" stroke="{hx(ch["accent"])}" stroke-width="1.5"/>')
    svg.text(px + pw - 18, py + 34, "⇧⌘P", 11, hx(ch["tertiary"]), anchor="end")
    svg.line(px, py + 56, px + pw, py + 56, BORDER)
    y = py + 64
    for i, (title, key, enabled) in enumerate(rows):
        sel = i == 0
        if sel: svg.rect(px + 8, y, pw - 16, 32, hx(ch["accent"]), rx=7)
        tc = "#FFFFFF" if sel else (T if enabled else S2)
        kc = "rgba(255,255,255,0.8)" if sel else S2
        svg.text(px + 22, y + 21, emphasise(title, "提交"), 13.5, tc)
        if key:
            kw = 12 + len(key) * 8
            svg.rect(px + pw - 22 - kw, y + 7, kw, 18, "rgba(255,255,255,0.18)" if sel else hx(ch["field"]), rx=4)
            svg.text(px + pw - 22 - kw / 2, y + 20, key, 11, kc, 500, family=MONO, anchor="middle")
        y += 36
    y += 8
    svg.line(px, y, px + pw, y, BORDER)
    svg.text(px + 18, y + 22, "↑ ↓ 选择 · ↩ 运行 · esc 关闭 · 输入 : 加行号跳转到行", 11.5, S2)
    svg.o.insert(0, '<defs><filter id="pal" x="-10%" y="-10%" width="120%" height="140%">'
                    f'<feDropShadow dx="0" dy="12" stdDeviation="16" flood-color="black" flood-opacity="{0.25 if mode == "light" else 0.6}"/>'
                    '</filter></defs>')

def settings_glyph(svg, kind, x, y, color):
    c = f'stroke="{color}" fill="none" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"'
    if kind == "gear":
        svg.add(f'<circle cx="{x + 10}" cy="{y + 10}" r="7" {c}/><circle cx="{x + 10}" cy="{y + 10}" r="2.5" {c}/>')
        for a in range(0, 360, 45):
            import math
            dx, dy = math.cos(math.radians(a)), math.sin(math.radians(a))
            svg.add(f'<path d="M{x + 10 + 7 * dx:.1f} {y + 10 + 7 * dy:.1f} L{x + 10 + 9.5 * dx:.1f} {y + 10 + 9.5 * dy:.1f}" {c}/>')
    elif kind == "palette":
        svg.add(f'<path d="M{x + 10} {y + 1} a9 9 0 1 0 0 18 c2 0 2 -3 0 -4 c-2 -2 0 -4 3 -4 h3 a3 3 0 0 0 3 -3 a8 8 0 0 0 -9 -7 z" {c}/>')
        for cx, cy in ((6, 8), (10, 5), (14, 8)):
            svg.add(f'<circle cx="{x + cx}" cy="{y + cy}" r="1.3" fill="{color}"/>')
    elif kind == "branch":
        symbol(svg, "branch", x + 2, y + 2, color, 16)
    elif kind == "review":
        symbol(svg, "review", x + 1, y + 2, color, 18)
    elif kind == "lock":
        svg.add(f'<rect x="{x + 3}" y="{y + 9}" width="14" height="10" rx="2" {c}/><path d="M{x + 6} {y + 9} v-3 a4 4 0 0 1 8 0 v3" {c}/>')
    elif kind == "disk":
        svg.add(f'<ellipse cx="{x + 10}" cy="{y + 4}" rx="7" ry="3" {c}/><path d="M{x + 3} {y + 4} v12 a7 3 0 0 0 14 0 v-12 M{x + 3} {y + 10} a7 3 0 0 0 14 0" {c}/>')

SETTINGS_TABS = [("gear", "常规"), ("palette", "外观"), ("branch", "Git"), ("review", "审阅"), ("lock", "隐私"), ("disk", "数据")]

def popup(svg, x, y, w, label, ch):
    svg.rect(x, y, w, 22, hx(ch["card"]), rx=5, stroke=hx(ch["border"]))
    svg.text(x + 9, y + 15.5, label, 12.5, hx(ch["text"]))
    svg.add(f'<path d="M{x + w - 14} {y + 9} l3 -3 l3 3 M{x + w - 14} {y + 13} l3 3 l3 -3" stroke="{hx(ch["secondary"])}" fill="none" stroke-width="1.2"/>')

def stepper(svg, x, y, ch):
    svg.rect(x, y, 16, 22, hx(ch["card"]), rx=4, stroke=hx(ch["border"]))
    svg.line(x, y + 11, x + 16, y + 11, hx(ch["border"]))
    svg.add(f'<path d="M{x + 5} {y + 7} l3 -3 l3 3 M{x + 5} {y + 15} l3 3 l3 -3" stroke="{hx(ch["secondary"])}" fill="none" stroke-width="1.2"/>')

def toggle(svg, x, y, on, ch):
    svg.rect(x, y, 32, 18, hx(ch["accent"]) if on else hx(ch["field"]), rx=9, stroke=None if on else hx(ch["border"]))
    svg.add(f'<circle cx="{x + (23 if on else 9)}" cy="{y + 9}" r="7.5" fill="#FFFFFF" stroke="rgba(0,0,0,0.12)"/>')

def settings_window(svg, x, y, tab, mode, body):
    """A Settings window (⌘,) with its tab toolbar; `body(svg, x, y, w, ch)` draws the form."""
    ch = CHROME[mode]
    T, S2 = hx(ch["text"]), hx(ch["secondary"])
    w, h = 640, 520
    svg.rect(x, y, w, h, hx(ch["window"]), rx=12, stroke=hx(ch["border"]), extra='filter="url(#win)"')
    svg.rect(x, y, w, 92, hx(ch["toolbar"]), rx=12)
    svg.rect(x, y + 80, w, 12, hx(ch["toolbar"]))
    svg.line(x, y + 92, x + w, y + 92, hx(ch["border"]))
    traffic_lights(svg, x + 22, y + 20)
    svg.text(x + w / 2, y + 24, tab, 13, T, 600, anchor="middle")
    tw = 62
    tx = x + (w - tw * len(SETTINGS_TABS)) / 2
    for i, (glyph, label) in enumerate(SETTINGS_TABS):
        cx = tx + i * tw
        on = label == tab
        if on: svg.rect(cx + 4, y + 38, tw - 8, 48, hx(ch["field"]), rx=7)
        settings_glyph(svg, glyph, cx + tw / 2 - 10, y + 43, hx(ch["accent"]) if on else S2)
        svg.text(cx + tw / 2, y + 79, label, 11, T if on else S2, 500 if on else 400, anchor="middle")
    svg.rect(x, y + 93, w, h - 93 - 12, hx(ch["sidebar"]) if mode == "light" else hx(ch["window"]))
    svg.rect(x, y + h - 24, w, 24, hx(ch["sidebar"]) if mode == "light" else hx(ch["window"]), rx=12)
    body(svg, x + 24, y + 113, w - 48, mode, ch)

def form_section(svg, x, y, w, rows, ch, header=None, footer=None):
    """Grouped form: rows of (label, draw_control or None, detail). Returns the y under it."""
    T, S2 = hx(ch["text"]), hx(ch["secondary"])
    if header:
        svg.text(x + 10, y + 12, header, 12, S2, 600); y += 22
    rh = [44 if r[2] else 36 for r in rows]
    svg.rect(x, y, w, sum(rh), hx(ch["card"]), rx=8, stroke=hx(ch["border"]))
    yy = y
    for i, ((label, draw, detail), hh) in enumerate(zip(rows, rh)):
        if i: svg.line(x + 12, yy, x + w - 12, yy, hx(ch["border"]))
        if detail:
            svg.text(x + 14, yy + 19, label, 13, T)
            svg.text(x + 14, yy + 35, detail, 11, S2)
        else:
            svg.text(x + 14, yy + 23, label, 13, T if draw is not None or not label.startswith("删除") else hx(ch["red"]))
        if draw: draw(x + w - 14, yy + hh / 2)
        yy += hh
    y = yy
    if footer:
        for j, line in enumerate(footer):
            svg.text(x + 10, y + 18 + j * 16, line, 11.5, S2)
        y += 10 + 16 * len(footer)
    return y + 14

def appearance_body(svg, x, y, w, mode, ch):
    T, S2 = hx(ch["text"]), hx(ch["secondary"])
    y = form_section(svg, x, y, w, [
        ("主题", lambda rx, cy: popup(svg, rx - 120, cy - 11, 120, "跟随系统", ch), None),
        ("增强对比度", lambda rx, cy: svg.text(rx, cy + 4.5, "跟随系统", 12.5, S2, anchor="end"),
         "在“系统设置 > 辅助功能 > 显示”中打开，对比度 ≥7:1"),
    ], ch)
    y = form_section(svg, x, y, w, [
        ("字体", lambda rx, cy: popup(svg, rx - 160, cy - 11, 160, "SF Mono", ch), None),
        ("差异字号：12 pt", lambda rx, cy: stepper(svg, rx - 16, cy - 11, ch), None),
        ("Tab 宽度：4 个空格", lambda rx, cy: stepper(svg, rx - 16, cy - 11, ch), None),
        ("自动换行", lambda rx, cy: toggle(svg, rx - 32, cy - 9, False, ch), "关闭时，左右对比视图的两栏各自横向滚动"),
    ], ch)
    svg.text(x + 10, y + 4, "预览", 12, S2, 600)
    p = PALETTES[mode]
    py = y + 14
    svg.rect(x, py, w, ROW * 3 + 2, rgba(p["background"]), rx=6, stroke=hx(ch["border"]))
    for i, row in enumerate(LINES1[2:5]):
        kind, old, new, pieces = row[:4]
        diff_row(svg, x + 1, py + 1 + i * ROW, w - 2, kind, old, new, pieces, row[4] if len(row) > 4 else [], mode, p)

def data_body(svg, x, y, w, mode, ch):
    T, S2 = hx(ch["text"]), hx(ch["secondary"])
    def restore(rx, cy):
        svg.rect(rx - 64, cy - 11, 64, 22, hx(ch["card"]), rx=5, stroke=hx(ch["border"]))
        svg.text(rx - 32, cy + 4.5, "恢复…", 12.5, T, anchor="middle")
    y = form_section(svg, x, y, w, [
        ("每日备份，2026年12月17日 09:02", restore, "3 个仓库 · 41 条评论 · 1.2 MB"),
        ("每日备份，2026年12月16日 08:55", restore, "3 个仓库 · 37 条评论 · 1.1 MB"),
        ("升级前备份，2026年12月15日 18:40", restore, "2 个仓库 · 30 条评论 · 0.9 MB"),
    ], ch, header="从备份恢复", footer=["当前的审阅会保留为备份，所以恢复可以撤销。"])
    y = form_section(svg, x, y, w, [
        ("导出全部审阅…", lambda rx, cy: None, None),
        ("删除所有审阅数据…", None, None),
    ], ch, footer=["删除会清除所有仓库的评论、状态和已查看标记；备份会保留。"])
    svg.text(x + 10, y + 10, f'审阅数据保存在 <tspan font-family="{MONO}">~/Library/Application Support/ZoxDiffDesk</tspan>', 11.5, S2)

def settings_sheet(mode):
    ch = CHROME[mode]
    W, H = 1440, 600
    svg = SVG(W, H)
    svg.add('<defs><filter id="win" x="-10%" y="-10%" width="120%" height="130%">'
            f'<feDropShadow dx="0" dy="10" stdDeviation="14" flood-color="black" flood-opacity="{0.2 if mode == "light" else 0.55}"/>'
            '</filter></defs>')
    settings_window(svg, 40, 40, "外观", mode, appearance_body)
    settings_window(svg, 760, 40, "数据", mode, data_body)
    return svg.done("#E8E8ED" if mode == "light" else "#0B0B0D")

# ---------------------------------------------------------------- M2-18 increased contrast

def contrast_sheet():
    """Both "Increase contrast" palettes: a diff sample and every checked pair."""
    checks = {m: hc_checks(m) for m in HC_MODES}
    n = max(len(c) for c in checks.values())
    sample_h = ROW * (len(LINES1) + 1) + 10
    W, H = 1440, 100 + sample_h + 20 + 22 * n + 30
    svg = SVG(W, H)
    svg.text(30, 36, "增强对比度色板（M2-18）：正文与行号 ≥7:1；语法色在行底 ≥7:1、在词级高亮底 ≥5:1（设计规划 §7 要求 ≥4.5:1）", 15, "#1F2328", 600)
    for col, mode in enumerate(HC_MODES):
        p = PALETTES[mode]
        x = 30 + col * 700
        title = "浅色 · 增强对比度" if col == 0 else "深色 · 增强对比度"
        svg.rect(x, 54, 670, H - 74, rgba(p["background"]), rx=10, stroke="#D0D7DE")
        svg.text(x + 20, 80, title, 14, rgba(p["text"]), 600)
        y = 92
        hunk_row(svg, x + 1, y, 668, HUNK1, p, 2 * 40 + 22)
        y += ROW + 4
        for row in LINES1:
            kind, old, new, pieces = row[:4]
            words = row[4] if len(row) > 4 else []
            diff_row(svg, x + 1, y, 668, kind, old, new, pieces, words, mode, p)
            y += ROW
        y += 30
        svg.text(x + 20, y - 8, "颜色", 11, rgba(p["secondaryText"]), 600)
        svg.text(x + 240, y - 8, "最差底色", 11, rgba(p["secondaryText"]), 600)
        svg.text(x + 600, y - 8, "对比度 / 目标", 11, rgba(p["secondaryText"]), 600, anchor="end")
        for i, (label, c, worst, ratio, target) in enumerate(checks[mode]):
            yy = y + 12 + i * 22
            svg.text(x + 20, yy, label, 12, hx(c), 600, family=MONO)
            svg.text(x + 140, yy, f"#{c:06X}", 12, rgba(p["secondaryText"]), family=MONO)
            svg.text(x + 240, yy, worst, 12, rgba(p["secondaryText"]))
            ok = ratio >= target
            svg.text(x + 600, yy, f"{ratio:.2f}:1 / {target:g}", 12, rgba(p["text"]) if ok else "#CF222E", 600, family=MONO, anchor="end")
    return svg.done("#FFFFFF")

if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "Design", "hifi")
    os.makedirs(out, exist_ok=True)
    files = {}
    for mode in ("light", "dark"):
        files[f"main-unified-{mode}.svg"] = main_window(mode, "unified")
        files[f"main-split-{mode}.svg"] = main_window(mode, "split")
        files[f"empty-states-{mode}.svg"] = empty_states(mode)
        files[f"trust-alert-{mode}.svg"] = trust_alert(mode)
    files["icon-directions.svg"] = icon_sheet()
    files["syntax-colours.svg"] = syntax_sheet()
    files["high-contrast.svg"] = contrast_sheet()
    for mode in ("light", "dark"):
        files[f"search-{mode}.svg"] = main_window(mode, "unified", "search")
        files[f"command-palette-{mode}.svg"] = main_window(mode, "unified", "palette")
        files[f"settings-{mode}.svg"] = settings_sheet(mode)
    for name, body in files.items():
        with open(os.path.join(out, name), "w", encoding="utf-8") as f:
            f.write(body)
    bad = [r for r in contrast_table() if r[4] < 4.5]
    bad += [(m,) + c for m in HC_MODES for c in hc_checks(m) if c[3] < c[4]]
    bad += [r for r in find_contrast() if r[2] < 4.5]
    for r in bad: print("LOW CONTRAST", r)
    print("wrote", len(files), "files to", out)
    sys.exit(1 if bad else 0)
