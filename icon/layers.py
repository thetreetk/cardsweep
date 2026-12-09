#!/usr/bin/env python3
"""layers.py - generates the CardSweep Icon Composer files (vector layers + icon.json) from a few numbers.
What:    writes icon/CardSweep.icon (sparkle in the lens) and icon/CardSweep-eject.icon (eject symbol) with SVG layers
         on Apple's 1024 px canvas: a blue SD card, its contacts, and a Liquid Glass lens with a glyph, on the
         system-light background used by Apple's own utilities (Preview, Image Capture pattern: object + glass lens).
Reads:   nothing.  Writes: the two .icon bundles next to this file.
Deploy:  run by hand when the icon changes (python3 icon/layers.py), then open the .icon in Icon Composer to check.
"""
import json, os
HERE = os.path.dirname(os.path.abspath(__file__))

# --- geometry (1024 canvas) ---
CARD = dict(x0=226, y0=150, x1=716, y1=800, cut=170, r=76)
SLOTS = dict(x=298, y=226, w=50, h=160, gap=86, n=4)
LENS = dict(cx=700, cy=708, r=238)
STAR_R = 150
LENS_COLOR = "display-p3:0.12000,0.78000,0.72000,1.00000"
LENS_OPACITY = 0.62
CARD_TOP, CARD_BOTTOM = "display-p3:0.24000,0.58000,1.00000,1.00000", "display-p3:0.05000,0.27000,0.88000,1.00000"

def card_path(x0, y0, x1, y1, cut, r):
    rc = r * 0.55
    return (f"M{x0+r},{y0} L{x1-cut-rc},{y0} Q{x1-cut},{y0} {x1-cut+rc*0.7},{y0+rc*0.7} "
            f"L{x1-rc*0.7},{y0+cut-rc*0.7} Q{x1},{y0+cut} {x1},{y0+cut+rc} "
            f"L{x1},{y1-r} Q{x1},{y1} {x1-r},{y1} L{x0+r},{y1} Q{x0},{y1} {x0},{y1-r} "
            f"L{x0},{y0+r} Q{x0},{y0} {x0+r},{y0} Z")

def rrect(x, y, w, h, rr):
    return (f"M{x+rr},{y} H{x+w-rr} Q{x+w},{y} {x+w},{y+rr} V{y+h-rr} Q{x+w},{y+h} {x+w-rr},{y+h} "
            f"H{x+rr} Q{x},{y+h} {x},{y+h-rr} V{y+rr} Q{x},{y} {x+rr},{y} Z")

def circle(cx, cy, r):
    return f"M{cx-r},{cy} A{r},{r} 0 1,0 {cx+r},{cy} A{r},{r} 0 1,0 {cx-r},{cy} Z"

def star(cx, cy, R):
    """Four-point sparkle with rounded tips (no sharp corners, per the HIG)."""
    dirs = [(0, -1), (1, 0), (0, 1), (-1, 0)]
    t, w, k = 0.11 * R, 0.055 * R, 0.11 * R
    def near(dx, dy, side):
        px, py = -dy, dx
        return (cx + (R - t) * dx + side * w * px, cy + (R - t) * dy + side * w * py)
    p = ""
    for i, (dx, dy) in enumerate(dirs):
        a, b = near(dx, dy, -1), near(dx, dy, 1)
        if i == 0:
            p += f"M{a[0]:.1f},{a[1]:.1f} "
        else:
            pdx, pdy = dirs[i - 1]
            p += f"Q{cx+k*(pdx+dx):.1f},{cy+k*(pdy+dy):.1f} {a[0]:.1f},{a[1]:.1f} "
        p += f"Q{cx+R*dx:.1f},{cy+R*dy:.1f} {b[0]:.1f},{b[1]:.1f} "
    a = near(0, -1, -1)
    return p + f"Q{cx+k*(-1+0):.1f},{cy+k*(0-1):.1f} {a[0]:.1f},{a[1]:.1f} Z"

def eject(cx, cy, s=1.0):
    tw, th, r = 250 * s, 128 * s, 18 * s
    top = cy - 132 * s; base = top + th
    tri = (f"M{cx-r*0.9},{top+r*0.6} Q{cx},{top-r*0.5} {cx+r*0.9},{top+r*0.6} L{cx+tw/2-r*0.4},{base-r*1.1} "
           f"Q{cx+tw/2+r*0.3},{base} {cx+tw/2-r*1.4},{base} L{cx-tw/2+r*1.4},{base} "
           f"Q{cx-tw/2-r*0.3},{base} {cx-tw/2+r*0.4},{base-r*1.1} Z")
    return tri + " " + rrect(cx - tw / 2, base + 36 * s, tw, 58 * s, 24 * s)

def svg(path, d):
    with open(path, "w") as f:
        f.write('<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'
                f'<path fill="#FFFFFF" d="{d}"/></svg>\n')

def solid(c):
    return {"solid": c}

def write(name, glyph):
    d = os.path.join(HERE, name)
    os.makedirs(os.path.join(d, "Assets"), exist_ok=True)
    a = os.path.join(d, "Assets")
    svg(os.path.join(a, "card.svg"), card_path(**CARD))
    s = SLOTS
    svg(os.path.join(a, "contacts.svg"), " ".join(rrect(s["x"] + i * s["gap"], s["y"], s["w"], s["h"], s["w"] / 2) for i in range(s["n"])))
    svg(os.path.join(a, "lens.svg"), circle(LENS["cx"], LENS["cy"], LENS["r"]))
    svg(os.path.join(a, "glyph.svg"), glyph)
    icon = {
        "fill": "system-light",
        "groups": [
            {"name": "Lens", "layers": [
                {"name": "glyph", "image-name": "glyph.svg", "glass": True,
                 "fill-specializations": [{"value": solid("gray:1.00000,1.00000")}]},
                {"name": "lens", "image-name": "lens.svg", "glass": True, "opacity": LENS_OPACITY,
                 "fill-specializations": [{"value": solid(LENS_COLOR)}]}],
             "shadow": {"kind": "neutral", "opacity": 0.5}, "specular": True, "blur-material": 0.5,
             "translucency": {"enabled": True, "value": 0.45}},
            {"name": "Card", "layers": [
                {"name": "contacts", "image-name": "contacts.svg", "opacity": 0.55,
                 "fill-specializations": [{"value": solid("gray:1.00000,1.00000")}]},
                {"name": "card", "image-name": "card.svg",
                 "fill-specializations": [{"value": {"linear-gradient": [CARD_TOP, CARD_BOTTOM],
                     "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 1}}}}]}],
             "shadow": {"kind": "neutral", "opacity": 0.5}, "specular": True,
             "translucency": {"enabled": False, "value": 0.3}}],
        "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
    }
    with open(os.path.join(d, "icon.json"), "w") as f:
        json.dump(icon, f, indent=2)

write("CardSweep.icon", star(LENS["cx"], LENS["cy"], STAR_R))
write("CardSweep-eject.icon", eject(LENS["cx"], LENS["cy"] + 32, 1.18))
print("wrote CardSweep.icon and CardSweep-eject.icon")
