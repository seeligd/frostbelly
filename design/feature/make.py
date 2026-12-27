#!/usr/bin/env python3
"""Draws the 1024x500 feature graphics for Google Play, using the drawings in design/icons. Needs Xcode and ImageMagick."""
import random, subprocess, sys, tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent; sys.path.insert(0, str(HERE.parent / "icons")); sys.dont_write_bytecode = True
from make import NAVY, WHITE, beyond, mark, p

def title(x, y, size, fill, edge): return f'<text x="{x}" y="{y}" font-family="Arial Rounded MT Bold" font-size="{size}" fill="{fill}" stroke="{edge}" stroke-width="{size * 0.16}" stroke-linejoin="round" paint-order="stroke" letter-spacing="-1">Frostbelly</text>'
def words(x, y, size, fill, text, more=""): return f'<text x="{x}" y="{y}" font-family="Arial Rounded MT Bold" font-size="{size}" fill="{fill}" {more}>{text}</text>'

def drawn():
    random.seed(4); parts = {n: b for _, _, layers in mark["layers"] for n, b in layers}; a, b = mark["sky"]
    flakes = "".join(f'<circle cx="{random.uniform(0, 1024):.0f}" cy="{random.uniform(0, 400):.0f}" r="{random.uniform(1.2, 3.4):.1f}" fill="#fff" opacity="{random.uniform(0.25, 0.8):.2f}"/>' for _ in range(80))
    far = p("M-10 420 L70 330 Q86 312 102 330 L170 404 L250 318 Q268 300 286 318 L420 452 L420 500 L-10 500 Z", "#34507f")
    near = p("M-10 446 C120 404 260 420 420 470 L560 500 L-10 500 Z", WHITE)
    def tree(x, y, k): return f'<g transform="translate({x} {y}) scale({k})">' + p("M0 -100 L34 -52 L18 -52 L46 -10 L-46 -10 L-18 -52 L-34 -52 Z M-7 -12 L7 -12 L7 12 L-7 12 Z", "#5b8fd0") + p("M0 -100 L20 -72 L4 -78 L-10 -68 L-20 -72 Z M-18 -52 L18 -52 L30 -34 L8 -42 L-12 -32 L-30 -34 Z", WHITE) + "</g>"
    return (f'<defs><linearGradient id="s" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#2c4a86"/><stop offset="1" stop-color="{b}"/></linearGradient></defs><rect width="1024" height="500" fill="url(#s)"/>'
            + far + flakes + f'<g transform="translate(446 -92) scale(0.62)">{beyond(parts)}{mark["shade"]["beak"]}{parts["beak"]}{parts["eyes"]}{parts["pupils"]}</g>' + near + tree(70, 424, 0.62) + tree(122, 418, 0.42)
            + title(56, 196, 92, WHITE, NAVY) + words(62, 250, 28, WHITE, "Slide fast. Flip big. Grab fish."))

OUTLINE = f'stroke="{NAVY}" stroke-width="5" stroke-linejoin="round" paint-order="stroke"'
def scene(): return (f'<defs><linearGradient id="d" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#0b1c36" stop-opacity="0.72"/><stop offset="0.5" stop-color="#0b1c36" stop-opacity="0"/></linearGradient></defs>'
    f'<image href="{(HERE / "scene.jpg").as_uri()}" x="-102" y="-20" width="1228" height="600" preserveAspectRatio="xMidYMid slice"/><rect width="1024" height="500" fill="url(#d)"/>'
    + f'<g transform="translate(512 0)" text-anchor="middle">{title(0, 128, 98, WHITE, NAVY)}{words(0, 180, 27, WHITE, "Slide fast. Flip big. Grab fish.", OUTLINE)}</g>')

for name, body in (("drawn", drawn()), ("game", scene())):
    with tempfile.TemporaryDirectory() as t:
        page = Path(t) / "p.html"; page.write_text(f'<body style="margin:0"><svg xmlns="http://www.w3.org/2000/svg" width="1024" height="500" viewBox="0 0 1024 500" style="display:block">{body}</svg>')
        subprocess.run(["swift", str(HERE / "snap.swift"), str(page), f"{t}/o.png", "1024", "500"], check=True, timeout=90)
        subprocess.run(["magick", f"{t}/o.png", "-resize", "1024x500!", "-background", "white", "-alpha", "remove", "-alpha", "off", f"PNG24:{HERE}/{name}.png"], check=True)
