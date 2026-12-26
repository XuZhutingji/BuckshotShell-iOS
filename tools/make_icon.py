#!/usr/bin/env python3
"""Shell-drawn app icon (v16): dark red-brown backdrop, green-grey
table disc, red shotgun shell with brass base. Original drawing,
no game assets. Run in Codemagic before export (PNGs are binary
and cannot go through the text push path)."""
from PIL import Image, ImageDraw
import math
import os

S = 1024
SS = 4
W = S * SS
img = Image.new("RGB", (W, W), (38, 16, 18))
d = ImageDraw.Draw(img, "RGBA")
for i in range(60, 0, -1):
    t = i / 60
    r = int(W * 0.75 * t)
    col = (int(38 + 34 * (1 - t)), int(16 + 14 * (1 - t)),
           int(18 + 12 * (1 - t)))
    d.ellipse([W // 2 - r, W // 2 - r, W // 2 + r, W // 2 + r], fill=col)
cx, cy = W // 2, int(W * 0.54)
R = int(W * 0.36)
d.ellipse([cx - R, cy - R, cx + R, cy + R], fill=(74, 82, 62),
          outline=(216, 198, 144), width=10 * SS)
d.ellipse([cx - int(R * 0.72), cy - int(R * 0.72),
           cx + int(R * 0.72), cy + int(R * 0.72)],
          outline=(190, 186, 150), width=5 * SS)
ang = math.radians(38)
dx, dy = math.cos(ang), math.sin(ang)
px, py = -dy, dx


def pt(u, v):
    return (cx + dx * u + px * v, cy + dy * u + py * v)


L = int(W * 0.30)
hw = int(W * 0.075)
sh = [pt(-L + 14 * SS, -hw + 18 * SS), pt(L + 14 * SS, -hw + 18 * SS),
      pt(L + 14 * SS, hw + 18 * SS), pt(-L + 14 * SS, hw + 18 * SS)]
d.polygon(sh, fill=(0, 0, 0, 110))
body = [pt(-L, -hw), pt(int(L * 0.45), -hw),
        pt(int(L * 0.45), hw), pt(-L, hw)]
d.polygon(body, fill=(150, 32, 36), outline=(60, 10, 12), width=6 * SS)
base = [pt(int(L * 0.45), -hw), pt(L, -hw), pt(L, hw),
        pt(int(L * 0.45), hw)]
d.polygon(base, fill=(196, 154, 74), outline=(90, 64, 24), width=6 * SS)
rim = [pt(L, -hw - 10 * SS), pt(L + 22 * SS, -hw - 10 * SS),
       pt(L + 22 * SS, hw + 10 * SS), pt(L, hw + 10 * SS)]
d.polygon(rim, fill=(170, 128, 56), outline=(90, 64, 24), width=5 * SS)
pc = pt(L + 11 * SS, 0)
pr = 26 * SS
d.ellipse([pc[0] - pr, pc[1] - pr, pc[0] + pr, pc[1] + pr],
          fill=(120, 88, 38), outline=(70, 50, 18), width=4 * SS)
for u in (-0.82, -0.62, -0.42):
    d.line([pt(int(L * u), -hw), pt(int(L * u), hw)],
           fill=(105, 20, 24), width=7 * SS)
hl = [pt(-L, -hw + 18 * SS), pt(int(L * 0.45), -hw + 18 * SS),
      pt(int(L * 0.45), -hw + 44 * SS), pt(-L, -hw + 44 * SS)]
d.polygon(hl, fill=(255, 180, 160, 70))
img = img.resize((S, S), Image.LANCZOS)
root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "shell")
img.save(os.path.join(root, "icon-1024.png"))
img.resize((180, 180), Image.LANCZOS).save(os.path.join(root, "icon-180.png"))
img.resize((120, 120), Image.LANCZOS).save(os.path.join(root, "icon-120.png"))
img.resize((192, 192), Image.LANCZOS).save(os.path.join(root, "icon-192.png"))
img.resize((432, 432), Image.LANCZOS).save(os.path.join(root, "icon-432.png"))
print("icons written to", root)
