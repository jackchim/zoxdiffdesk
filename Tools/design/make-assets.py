#!/usr/bin/env python3
"""Exports the approved M1-19 colours and the M1-20 icon (direction A) to the app's asset
catalog, App/Resources/Assets.xcassets.

    python3 Tools/design/make-assets.py [catalog_dir]

Colour sets and Contents.json files are always written. The icon PNGs are rendered from
Design/icon/AppIcon.svg with rsvg-convert when it is installed; ci/check-design.sh checks
the JSON, the colour sets and the SVG, and that every PNG named in AppIcon is present.
"""
import importlib.util, json, os, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))

def load(name, file):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, file))
    mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
    return mod

mockups = load("mockups", "make-mockups.py")
specimens = mockups.specimens

def dump(path, obj):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(json.dumps(obj, indent=2, ensure_ascii=False) + "\n")

INFO = {"author": "xcode", "version": 1}

def component(v, alpha=True):
    r, g, b = (v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255
    a = (v & 255) / 255 if alpha else 1.0
    return {"color-space": "srgb", "components": {
        "red": f"0x{r:02X}", "green": f"0x{g:02X}", "blue": f"0x{b:02X}", "alpha": f"{a:.3f}"}}

DARK = {"appearance": "luminosity", "value": "dark"}
HIGH = {"appearance": "contrast", "value": "high"}

def colorset(light, dark, light_hc, dark_hc):
    """Any and Dark, each with its "Increase contrast" (M2-18) variant."""
    return {"colors": [
        {"idiom": "universal", "color": component(light)},
        {"idiom": "universal", "appearances": [DARK], "color": component(dark)},
        {"idiom": "universal", "appearances": [HIGH], "color": component(light_hc)},
        {"idiom": "universal", "appearances": [DARK, HIGH], "color": component(dark_hc)},
    ], "info": INFO}

def icon_svg():
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'
            + mockups.icon_glyph("a", 0, 0, 1024) + "</svg>\n")

# macOS app icon sizes: (point size, scale)
SIZES = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]

def write(catalog):
    dump(os.path.join(catalog, "Contents.json"), {"info": INFO})
    # Named colours: diff palette (M0-08) and syntax palette (M1-19), light and dark, with the
    # M2-18 "Increase contrast" variants.
    diff = specimens.palettes()
    syntax = mockups.SYNTAX
    names = []
    for key in diff["light"]:
        names.append(f"Diff/{key}")
        dump(os.path.join(catalog, "Diff", f"{key}.colorset", "Contents.json"),
             colorset(*(diff[m][key] for m in specimens.NAMES)))
    for key in syntax["light"]:
        names.append(f"Syntax/{key}")
        dump(os.path.join(catalog, "Syntax", f"{key}.colorset", "Contents.json"),
             colorset(*(syntax[m][key] << 8 | 0xFF for m in specimens.NAMES)))
    for group in ("Diff", "Syntax"):
        dump(os.path.join(catalog, group, "Contents.json"), {"info": INFO, "properties": {"provides-namespace": True}})
    # App icon.
    icon_dir = os.path.join(catalog, "AppIcon.appiconset")
    images = []
    for pt, scale in SIZES:
        images.append({"idiom": "mac", "size": f"{pt}x{pt}", "scale": f"{scale}x", "filename": f"icon_{pt}x{pt}@{scale}x.png"})
    dump(os.path.join(icon_dir, "Contents.json"), {"images": images, "info": INFO})
    svg_path = os.path.join(ROOT, "Design", "icon", "AppIcon.svg")
    os.makedirs(os.path.dirname(svg_path), exist_ok=True)
    with open(svg_path, "w", encoding="utf-8") as f:
        f.write(icon_svg())
    return names, [os.path.join(icon_dir, i["filename"]) for i in images], svg_path, SIZES

def render_pngs(svg_path, pngs, sizes):
    tool = shutil.which("rsvg-convert")
    if not tool:
        print("rsvg-convert not found: icon PNGs left as they are")
        return
    for path, (pt, scale) in zip(pngs, sizes):
        px = pt * scale
        subprocess.run([tool, "-w", str(px), "-h", str(px), svg_path, "-o", path], check=True)

if __name__ == "__main__":
    catalog = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "App", "Resources", "Assets.xcassets")
    names, pngs, svg, sizes = write(catalog)
    if "--no-png" not in sys.argv:
        render_pngs(svg, pngs, sizes)
    print(f"wrote {len(names)} colours and the app icon to {catalog}")
