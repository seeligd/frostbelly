#!/usr/bin/env python3
"""Draws the icon ideas. Each is a few flat SVG layers, written as an Icon Composer document (<name>.icon) and as one
square drawing (<name>.svg) for Android. Usage: design/icons/make.py; then design/icons/render.sh for the PNGs."""
import json, math, shutil
from pathlib import Path

HERE = Path(__file__).resolve().parent
NAVY, DEEP, SLATE, WHITE, ICE, CORAL, RED, GOLD, AMBER = "#1b2d52", "#101d3a", "#34507f", "#ffffff", "#d5ecfb", "#ff6a45", "#e8432f", "#ffb53a", "#f08a1d"

def c(x, y, r, f): return f'<circle cx="{x}" cy="{y}" r="{r}" fill="{f}"/>'
def e(x, y, a, b, f, turn=0): return f'<ellipse cx="{x}" cy="{y}" rx="{a}" ry="{b}" fill="{f}"' + (f' transform="rotate({turn} {x} {y})"' if turn else "") + "/>"
def p(d, f): return f'<path d="{d}" fill="{f}"/>'
def line(d, s, w): return f'<path d="{d}" fill="none" stroke="{s}" stroke-width="{w}" stroke-linecap="round" stroke-linejoin="round"/>'
def g(body, t): return f'<g transform="{t}">{body}</g>'
def mirror(s): return s + g(s, "translate(1024 0) scale(-1 1)")

# 1. Sliding downhill at sunset
tilt = "translate(8 46) rotate(24 512 540) translate(512 540) scale(0.95) translate(-512 -540)"
slide = dict(sky=("#ffd9a0", "#ff7d5c"), night=("#5a72b8", "#27376f"), layers=[
    ("Penguin", True, [("penguin",
        g(p("M150 560 L62 500 Q50 486 70 484 L190 500 Z", GOLD) + p("M176 600 L84 582 Q66 574 86 562 L200 552 Z", AMBER)
          + p("M130 560 C190 420 380 338 560 350 C660 356 740 400 760 480 C776 590 690 690 520 700 C360 706 200 660 130 560 Z", NAVY)
          + p("M170 592 C300 640 520 640 690 520 C760 480 790 540 760 590 C700 690 600 706 510 704 C370 702 240 664 170 592 Z", WHITE)
          + c(752, 420, 142, NAVY)
          + p("M690 306 C740 282 800 296 822 330 C842 362 836 402 806 410 C776 418 760 392 748 372 C734 350 716 330 690 306 Z", WHITE)
          + c(800, 372, 23, DEEP) + c(807, 364, 8, WHITE)
          + p("M880 372 C930 380 972 408 980 440 C982 452 972 456 960 454 L872 452 Z", GOLD) + p("M872 452 L950 456 C930 476 900 484 862 480 Z", AMBER), tilt)),
      ]),
    ("Scarf and flipper", True, [("scarf",
        g(p("M612 330 C560 270 470 300 400 250 C330 204 250 236 190 196 C214 276 290 300 356 318 C300 330 250 330 206 312 C250 390 350 392 430 384 C500 378 560 384 604 404 Z", RED)
          + p("M600 326 C640 306 676 312 690 334 C650 400 654 500 706 566 C694 600 650 606 624 588 C566 520 560 400 600 326 Z", CORAL), tilt)),
      ("flipper", g(p("M560 500 C500 456 380 452 262 512 C244 522 250 540 270 542 C380 556 480 590 560 584 C606 578 606 528 560 500 Z", SLATE), tilt))]),
    ("Snow", False, [("spray", c(150, 560, 30, WHITE) + c(92, 640, 46, WHITE) + c(196, 634, 40, WHITE) + c(54, 540, 17, WHITE) + c(250, 690, 34, WHITE) + c(108, 470, 13, WHITE)),
      ("slope", p("M0 560 L1024 1016 L1024 1024 L0 1024 Z", WHITE) + line("M-20 700 L760 1048", ICE, 26) + line("M-20 830 L470 1048", ICE, 26))]),
    ("Sun", False, [("sun", c(650, 380, 330, "#fff0c9"))]),
])
slide["layers"][:2] = slide["layers"][1::-1]       # scarf and flipper in front

# 2. Coming straight at you
brow = p("M512 226 C420 214 330 262 306 350 C290 414 320 470 380 476 C446 480 480 430 482 372 C484 326 494 306 512 300 Z", WHITE)
headon = dict(sky=("#8fd6ff", "#2f8fe6"), night=("#4f78c4", "#26407f"), layers=[
    ("Face", True, [("eyes", mirror(c(398, 392, 44, DEEP) + c(412, 376, 15, WHITE))),
      ("beak", p("M512 398 C566 398 618 440 626 470 C606 500 560 520 512 520 C464 520 418 500 398 470 C406 440 458 398 512 398 Z", GOLD) + p("M412 484 C470 520 554 520 612 484 C600 540 556 572 512 572 C468 572 424 540 412 484 Z", AMBER)),
      ("brow", mirror(brow))]),
    ("Penguin", True, [("head", p("M512 130 C680 130 796 252 796 410 C796 560 690 660 512 660 C334 660 228 560 228 410 C228 252 344 130 512 130 Z", NAVY)),
      ("scarf", p("M250 566 C330 660 694 660 774 566 C812 588 818 650 782 688 C700 776 324 776 242 688 C206 650 212 588 250 566 Z", CORAL) + p("M742 610 C830 560 890 590 980 520 C986 600 930 650 870 664 C920 672 950 666 984 648 C960 730 850 750 756 700 Z", RED))]),
    ("Body", True, [("belly", e(512, 772, 262, 132, WHITE)),
      ("body", mirror(p("M300 640 C200 600 110 610 34 676 C16 694 30 716 56 712 C140 706 220 750 300 800 Z", SLATE)) + e(512, 736, 340, 200, NAVY))]),
    ("Snow", False, [("snow", mirror(c(150, 876, 92, WHITE) + c(270, 900, 84, WHITE) + c(52, 838, 60, WHITE) + c(118, 750, 26, WHITE) + c(52, 742, 14, WHITE)) + p("M0 880 C260 850 760 850 1024 880 L1024 1024 L0 1024 Z", WHITE))]),
])

# 3. The belly is the mountain
# Well inside the ridges all the way down, with snow on both sides.
TRACK = "M512 562 C562 596 612 640 600 694 C588 752 512 776 490 832 C468 892 536 956 640 1024 L372 1024 C310 930 312 846 366 780 C410 728 500 712 528 668 C548 634 534 596 512 562 Z"
mark = dict(sky=("#223a69", "#101c3b"), night=("#1a2c55", "#080f24"), layers=[
    ("Beak and eyes", True, [("beak", p("M512 330 C560 330 604 360 612 388 C594 426 552 462 512 474 C472 462 430 426 412 388 C420 360 464 330 512 330 Z", GOLD)),
      ("eyes", mirror(c(330, 300, 46, WHITE)))]),
    ("Track", False, [("track", p(TRACK, CORAL))]),
    ("Belly", True, [("belly", p("M512 512 C540 512 556 530 580 562 L700 716 C724 746 752 744 780 720 C808 698 836 704 860 736 L1024 940 L1024 1024 L0 1024 L0 900 L150 724 C176 694 206 690 236 716 C264 740 296 738 322 704 L444 562 C468 530 484 512 512 512 Z", WHITE))]),
    ("Far slope", True, [("far", p("M0 760 L180 560 C206 532 236 532 262 560 L420 740 L1024 1024 L0 1024 Z", "#5b8fd0") + p("M1024 740 L870 560 C842 530 812 530 786 560 L600 760 L700 1024 L1024 1024 Z", "#5b8fd0"))]),
])

# 4. A capybara with a yuzu on its head
FUR, FURD, MUZ = "#b9763f", "#8a5229", "#d99a5f"
capy = dict(sky=("#a9ecdc", "#36b3a8"), night=("#1f5a66", "#0b2430"), layers=[
    ("Yuzu", True, [("leaf", p("M530 116 C560 50 640 40 690 74 C660 126 590 146 530 116 Z", "#3f9b52")), ("yuzu", c(512, 196, 104, "#ffd23e") + e(476, 160, 30, 18, "#fff0a8", -35))]),
    ("Face", True, [("nose", mirror(e(440, 566, 25, 34, "#3b2114", 20)) + line("M512 640 L512 690 M512 690 C480 730 440 732 416 712 M512 690 C544 730 584 732 608 712", "#3b2114", 17)),
      ("eyes", mirror(line("M268 432 C286 458 330 458 350 432", "#3b2114", 24))),
      ("muzzle", p("M512 462 C640 462 716 530 716 630 C716 740 630 800 512 800 C394 800 308 740 308 630 C308 530 384 462 512 462 Z", MUZ))]),
    ("Capybara", True, [("scarf", p("M200 730 C300 850 724 850 824 730 C868 760 872 830 832 868 C740 960 284 960 192 868 C152 830 156 760 200 730 Z", CORAL)),
      ("head", p("M512 262 C700 262 838 356 846 540 C854 740 730 850 512 850 C294 850 170 740 178 540 C186 356 324 262 512 262 Z", FUR)),
      ("ears", mirror(e(246, 318, 74, 84, FURD, -28) + e(254, 326, 38, 48, MUZ, -28)))]),
    ("Snow", False, [("snow", mirror(c(110, 912, 100, WHITE) + c(250, 960, 80, WHITE) + c(40, 790, 24, WHITE)) + p("M0 880 C260 850 760 850 1024 880 L1024 1024 L0 1024 Z", WHITE))]),
])

ICONS = {"1-downhill": slide, "2-head-on": headon, "3-snow-belly": mark, "4-capybara": capy}

def svg(body, defs=""): return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">{defs}{body}</svg>\n'
def rgb(h): return "srgb:" + ",".join(f"{int(h[i:i+2], 16) / 255:.5f}" for i in (1, 3, 5)) + ",1.00000"
def sky(colors): return {"linear-gradient": [rgb(colors[0]), rgb(colors[1])], "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 1}}}

def write(name, icon):
    # Front to back, as Icon Composer lists them.
    folder = HERE / f"{name}.icon"; shutil.rmtree(folder, ignore_errors=True); (folder / "Assets").mkdir(parents=True)
    groups = []
    for title, glass, layers in icon["layers"]:
        for n, body in layers: (folder / "Assets" / f"{n}.svg").write_text(svg(body))
        groups.append({"name": title, "layers": [{"name": n, "image-name": f"{n}.svg", "glass": glass} for n, _ in layers],
                       "shadow": {"kind": "neutral" if glass else "none", "opacity": 0.35}, "translucency": {"enabled": False, "value": 0.5}, "specular": glass})
    doc = {"fill-specializations": [{"value": sky(icon["sky"])}, {"appearance": "dark", "value": sky(icon["night"])}], "groups": groups, "supported-platforms": {"squares": "shared"}}
    (folder / "icon.json").write_text(json.dumps(doc, indent=2) + "\n")
    a, b = icon["sky"]
    defs = f'<defs><linearGradient id="sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{a}"/><stop offset="1" stop-color="{b}"/></linearGradient></defs>'
    art = "".join(body for _, _, layers in reversed(icon["layers"]) for _, body in reversed(layers))
    (HERE / f"{name}.svg").write_text(svg('<rect width="1024" height="1024" fill="url(#sky)"/>' + art, defs))

def beyond(body):
    """The Snow belly slopes and track carried on past the edges of the square, for wider pictures."""
    return (p("M0 760 L-900 1760 L1924 1760 L1024 740 L512 1000 Z", "#5b8fd0") + body["far"] + p("M0 900 L-760 1800 L1784 1800 L1024 940 L512 1000 Z", WHITE) + body["belly"]
            + p("M372 1024 L640 1024 L1215 1400 L620 1400 Z", CORAL) + body["track"])

def android():
    """The chosen icon as Android's two layers. A phone shows the middle two thirds, cut to a circle or another shape."""
    parts = {n: b for _, _, layers in mark["layers"] for n, b in layers}; a, b = mark["sky"]
    def wide(body, defs=""): return f'<svg xmlns="http://www.w3.org/2000/svg" width="1536" height="1536" viewBox="-256 -256 1536 1536">{defs}{body}</svg>\n'
    def fit(body): return g(body, "translate(512 512) scale(0.92) translate(-512 -540)")
    defs = f'<defs><linearGradient id="sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0.17" stop-color="{a}"/><stop offset="0.83" stop-color="{b}"/></linearGradient></defs>'
    (HERE / "android-back.svg").write_text(wide('<rect x="-256" y="-256" width="1536" height="1536" fill="url(#sky)"/>' + fit(beyond(parts)), defs))
    (HERE / "android-front.svg").write_text(wide(fit(parts["beak"] + parts["eyes"])))

if __name__ == "__main__":
    for name, icon in ICONS.items(): write(name, icon)
    android()
