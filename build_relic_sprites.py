#!/usr/bin/env python3
"""Build the DEEPFALL relic-spine pedestal sprites (system 9).

No new AI images (standing rule): the pedestal + amber relic are
composed from existing staged art in this worktree, using the same
method as the WazHack wave's build_wazhack_sprites.py (exact 64x64
canvas, hard pixel edges, QC every output):
  - stone palette sampled from assets/items/altar.png (the wave's
    stone prop), drawn as a 3-tier pedestal;
  - the relic gem is assets/hero/loot/amber.png (the existing amber
    loot icon) upscaled NEAREST, floating above the pedestal.

Outputs (worktree only -- never the live tree):
  assets/items/relic_pedestal.png        (64x64, pedestal + amber gem)
  assets/items/relic_pedestal_empty.png  (64x64, pedestal only)

Re-runnable: `python3 build_relic_sprites.py`
No .import files are written -- Godot generates those on editor import.
"""
import os
from collections import Counter

from PIL import Image

ROOT = os.path.dirname(os.path.abspath(__file__))
ALTAR = os.path.join(ROOT, "assets/items/altar.png")
AMBER = os.path.join(ROOT, "assets/hero/loot/amber.png")
OUT_FULL = os.path.join(ROOT, "assets/items/relic_pedestal.png")
OUT_EMPTY = os.path.join(ROOT, "assets/items/relic_pedestal_empty.png")
SIZE = (64, 64)


def stone_palette():
    """Three stone greys from the altar's opaque pixels, by brightness."""
    im = Image.open(ALTAR).convert("RGBA")
    greys = []
    for r, g, b, a in im.getdata():
        if a < 128:
            continue
        # stone, not the flame: flame pixels are hot (r high, g mid, b low)
        if r > 180 and g < 150 and b < 80:
            continue
        if abs(r - g) < 24 and abs(g - b) < 24:
            greys.append((r + g + b) // 3)
    greys.sort()
    n = len(greys)
    assert n > 100, "altar.png has too few stone pixels: %d" % n
    dark = greys[n // 10]
    mid = greys[n // 2]
    light = greys[(9 * n) // 10]
    return (dark, dark, dark), (mid, mid, mid), (light, light, light)


def rect(px, x0, y0, x1, y1, color):
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            px[x, y] = color


def pedestal(dark, mid, light):
    """3-tier stone pedestal on a transparent 64x64 canvas."""
    img = Image.new("RGBA", SIZE, (0, 0, 0, 0))
    px = img.load()
    gold = (232, 164, 44, 255)
    gold_dark = (146, 96, 20, 255)
    # base tier y46-60, x12-52
    rect(px, 12, 46, 52, 60, mid)
    rect(px, 12, 46, 52, 46, light)  # top edge highlight
    rect(px, 12, 60, 52, 60, dark)  # bottom shadow
    rect(px, 12, 46, 12, 60, dark)
    rect(px, 52, 46, 52, 60, dark)
    for mx in (24, 36, 47):
        for y in range(48, 59):
            px[mx, y] = dark  # mortar joints
    # mid tier y36-46, x17-47
    rect(px, 17, 36, 47, 46, mid)
    rect(px, 17, 36, 47, 36, light)
    rect(px, 17, 36, 17, 46, dark)
    rect(px, 47, 36, 47, 46, dark)
    for y in range(38, 45):
        px[32, y] = dark
    # top slab y29-36, x14-50, gold rim on top
    rect(px, 14, 29, 50, 36, light)
    rect(px, 14, 29, 50, 30, gold)
    rect(px, 14, 29, 14, 36, dark)
    rect(px, 50, 29, 50, 36, dark)
    rect(px, 14, 36, 50, 36, dark)
    for x in range(15, 50):
        px[x, 31] = gold_dark
    return img


def build():
    dark, mid, light = stone_palette()
    print("stone palette dark=%s mid=%s light=%s" % (dark, mid, light))
    gem_src = Image.open(AMBER).convert("RGBA")
    print("amber icon %s" % (gem_src.size,))
    assert gem_src.size[0] == gem_src.size[1], "amber icon is not square"
    gem = gem_src.resize((gem_src.size[0] * 3, gem_src.size[1] * 3),
                         Image.NEAREST)
    base = pedestal(dark, mid, light)
    # empty pedestal first (no gem)
    base.save(OUT_EMPTY)
    full = base.copy()
    gx = (SIZE[0] - gem.size[0]) // 2
    gy = 29 - gem.size[1] - 2  # float 2px above the slab
    full.alpha_composite(gem, (gx, gy))
    full.save(OUT_FULL)
    print("wrote %s and %s" % (OUT_FULL, OUT_EMPTY))


def qc():
    for path in (OUT_FULL, OUT_EMPTY):
        im = Image.open(path)
        assert im.size == SIZE, "%s size %s" % (path, im.size)
        assert im.mode == "RGBA", "%s mode %s" % (path, im.mode)
        bbox = im.getbbox()
        assert bbox is not None, "%s fully transparent" % path
        print("QC %s size=%s bbox=%s" % (path, im.size, bbox))
    full = Image.open(OUT_FULL).convert("RGBA")
    amber_px = 0
    for r, g, b, a in full.getdata():
        if a > 128 and r > 180 and 90 < g < 200 and b < 90:
            amber_px += 1
    assert amber_px > 40, "full pedestal has no amber gem pixels: %d" % amber_px
    empty = Image.open(OUT_EMPTY).convert("RGBA")
    top_amber = 0
    for x in range(SIZE[0]):
        for y in range(0, 28):
            r, g, b, a = empty.getpixel((x, y))
            if a > 128 and r > 180 and 90 < g < 200 and b < 90:
                top_amber += 1
    assert top_amber == 0, "empty pedestal has amber pixels above slab: %d" % top_amber
    print("QC amber pixels full=%d empty-above-slab=%d" % (amber_px, top_amber))


if __name__ == "__main__":
    build()
    qc()
    print("RELIC_SPRITES_OK")
