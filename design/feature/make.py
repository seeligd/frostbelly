#!/usr/bin/env python3
"""Draws the 1024x500 feature graphics for Google Play, using the drawings in design/icons. Needs Xcode and ImageMagick."""
import random, subprocess, sys, tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent; sys.path.insert(0, str(HERE.parent / "icons")); sys.dont_write_bytecode = True
from make import CORAL, ICE, NAVY, WHITE, slide, c, line, p

def title(x, y, size, fill, edge): return f'<text x="{x}" y="{y}" font-family="Arial Rounded MT Bold" font-size="{size}" fill="{fill}" stroke="{edge}" stroke-width="{size * 0.16}" stroke-linejoin="round" paint-order="stroke" letter-spacing="-1">Frostbelly</text>'
def words(x, y, size, fill, text, more=""): return f'<text x="{x}" y="{y}" font-family="Arial Rounded MT Bold" font-size="{size}" fill="{fill}" {more}>{text}</text>'

def drawn():
    random.seed(4); parts = {n: b for _, _, layers in slide["layers"] for n, b in layers}
    flakes = "".join(f'<circle cx="{random.uniform(0, 1024):.0f}" cy="{random.uniform(0, 420):.0f}" r="{random.uniform(1.5, 4):.1f}" fill="#fff" opacity="{random.uniform(0.4, 0.9):.2f}"/>' for _ in range(70))
    animal = "".join(parts[n] for n in ("penguin", "flipper", "scarf"))
    far = p("M0 330 L120 210 L200 280 L330 150 L450 290 L560 236 L660 300 L800 214 L910 290 L1024 226 L1024 500 L0 500 Z", "#f08a78") + p("M330 150 L292 188 L318 182 L336 200 L352 178 L370 196 Z M120 210 L92 238 L116 232 L132 244 L148 234 Z", "#ffe6d2")
    def tree(x, y, k): return f'<g transform="translate({x} {y}) scale({k})">' + p("M0 -100 L34 -52 L18 -52 L46 -10 L-46 -10 L-18 -52 L-34 -52 Z", NAVY) + p("M0 -100 L20 -72 L4 -78 L-10 -68 L-20 -72 Z M-18 -52 L18 -52 L30 -34 L8 -42 L-12 -32 L-30 -34 Z", WHITE) + p("M-7 -10 L7 -10 L7 12 L-7 12 Z", NAVY) + "</g>"
    snow = p("M0 318 C200 330 420 372 1024 486 L1024 500 L0 500 Z", WHITE) + line("M-10 388 C220 400 420 440 640 506", ICE, 11) + line("M-10 446 C120 450 240 474 330 506", ICE, 11)
    return ('<defs><linearGradient id="s" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ffd9a0"/><stop offset="1" stop-color="#ff7d5c"/></linearGradient></defs><rect width="1024" height="500" fill="url(#s)"/>'
            + c(770, 196, 172, "#fff0c9") + far + flakes + tree(60, 322, 0.8) + tree(128, 330, 0.55) + snow
            + f'<g transform="translate(452 26) rotate(-13 260 260) scale(0.52)">{parts["spray"]}{animal}</g>'
            + title(62, 172, 92, WHITE, NAVY) + words(68, 226, 28, NAVY, "Slide fast. Flip big. Grab fish."))

OUTLINE = f'stroke="{NAVY}" stroke-width="5" stroke-linejoin="round" paint-order="stroke"'
def scene(): return (f'<defs><linearGradient id="d" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#0b1c36" stop-opacity="0.72"/><stop offset="0.5" stop-color="#0b1c36" stop-opacity="0"/></linearGradient></defs>'
    f'<image href="{(HERE / "scene.jpg").as_uri()}" x="-102" y="-20" width="1228" height="600" preserveAspectRatio="xMidYMid slice"/><rect width="1024" height="500" fill="url(#d)"/>'
    + f'<g transform="translate(512 0)" text-anchor="middle">{title(0, 128, 98, WHITE, NAVY)}{words(0, 180, 27, WHITE, "Slide fast. Flip big. Grab fish.", OUTLINE)}</g>')

for name, body in (("drawn", drawn()), ("game", scene())):
    with tempfile.TemporaryDirectory() as t:
        page = Path(t) / "p.html"; page.write_text(f'<body style="margin:0"><svg xmlns="http://www.w3.org/2000/svg" width="1024" height="500" viewBox="0 0 1024 500" style="display:block">{body}</svg>')
        subprocess.run(["swift", str(HERE / "snap.swift"), str(page), f"{t}/o.png", "1024", "500"], check=True, timeout=90)
        subprocess.run(["magick", f"{t}/o.png", "-resize", "1024x500!", "-background", "white", "-alpha", "remove", "-alpha", "off", f"PNG24:{HERE}/{name}.png"], check=True)
