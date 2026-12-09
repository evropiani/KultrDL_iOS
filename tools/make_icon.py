#!/usr/bin/env python3
"""
Draws KultrDL's logo: the K of the other K apps (Kultr, Kinema, KTube), an
outline with round ends, whose stem ends in a download arrow. Writes the
app icon in the colours the K apps share (Cream, the default; Ember;
Night), their previews for the icon picker in Settings, and the logo (the
Cream icon, for the app's own screens and the AltStore source). Classic is
the blue icon KultrDL had before, kept as it was.

    pip install shapely pillow
    python3 tools/make_icon.py              # writes the icons and the logo
    python3 tools/make_icon.py preview x.png  # all four side by side

Geometry is in a 1024 square; the outline is 48 wide, like Kultr's K.
"""
import os, sys
from shapely.geometry import LineString, Polygon
from shapely.ops import unary_union
from shapely import affinity
from PIL import Image, ImageDraw

STROKE = 48
R = 82  # half-width of the K's strokes (to the middle of the outline)

def capsule(a, b, r):
    return LineString([a, b]).buffer(r, quad_segs=64)

def glyph(jy=440, arrow_top=630, wing=200, depth=190):
    """The K (arms meeting at height jy) with a download arrow for the foot of its stem."""
    sx = 339
    j = (500, jy)
    # The arrow's head: a triangle under the stem, its corners rounded like the K's.
    head = Polygon([(sx - wing, arrow_top), (sx + wing, arrow_top), (sx, arrow_top + depth)])
    head = head.buffer(-30, join_style=1).buffer(30 + 0.01, quad_segs=32)
    parts = [
        capsule((sx, jy - 182), (sx, arrow_top + 10), R),
        capsule((684, jy - 184), j, R),
        capsule((684, jy + 184), j, R),
        Polygon([(sx + 82, jy - 42), j, (sx + 82, jy + 42), (sx, jy)]),
        head,
    ]
    # Round the inside corners where strokes meet, as in Kultr's K.
    shape = unary_union(parts).buffer(26, quad_segs=32).buffer(-26, quad_segs=32)
    k = shape.buffer(STROKE / 2, quad_segs=64).difference(shape.buffer(-STROKE / 2, quad_segs=64))
    # Fit it in the same space as the other K icons (about 600 of 1024).
    minx, miny, maxx, maxy = k.bounds
    s = 600 / max(maxx - minx, maxy - miny)
    return affinity.scale(k, s, s, origin=(512, 512))

def render(geom, bg, fg, size=1024, scale=4, offset=(0, 0)):
    big = size * scale
    im = Image.new("RGBA" if len(bg) == 4 else "RGB", (big, big), bg)
    d = ImageDraw.Draw(im)
    for g in getattr(geom, "geoms", [geom]):
        ext = [((x + offset[0]) * scale * size / 1024, (y + offset[1]) * scale * size / 1024) for x, y in g.exterior.coords]
        d.polygon(ext, fill=fg)
        for hole in g.interiors:
            pts = [((x + offset[0]) * scale * size / 1024, (y + offset[1]) * scale * size / 1024) for x, y in hole.coords]
            d.polygon(pts, fill=bg)
    return im.resize((size, size), Image.LANCZOS)

def centered(geom):
    minx, miny, maxx, maxy = geom.bounds
    return (512 - (minx + maxx) / 2, 512 - (miny + maxy) / 2)

PALETTES = {
    "AppIcon": ((246, 240, 229), (232, 89, 12)),          # Cream
    "AppIcon-Ember": ((232, 89, 12), (246, 240, 229)),    # Ember
    "AppIcon-Night": ((20, 20, 20), (255, 122, 61)),      # Night
}
PREVIEW = 288  # the picker shows 96 points at most

if __name__ == "__main__":
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    g = glyph()
    off = centered(g)
    if len(sys.argv) > 2 and sys.argv[1] == "preview":
        sheet = Image.new("RGB", (512 * len(PALETTES), 512), (255, 255, 255))
        for i, (bg, fg) in enumerate(PALETTES.values()):
            sheet.paste(render(g, bg, fg, size=512, offset=off), (512 * i, 0))
        sheet.save(sys.argv[2])
        sys.exit(0)
    assets = os.path.join(root, "KultrDL", "Assets.xcassets")
    for name, (bg, fg) in PALETTES.items():
        im = render(g, bg, fg, offset=off)
        folder = os.path.join(assets, f"{name}.appiconset")
        os.makedirs(folder, exist_ok=True)
        im.save(os.path.join(folder, f"{name}.png"), optimize=True)
        preview = name.replace("AppIcon-", "IconPreview").replace("AppIcon", "IconPreviewCream")
        pfolder = os.path.join(assets, f"{preview}.imageset")
        os.makedirs(pfolder, exist_ok=True)
        im.resize((PREVIEW, PREVIEW), Image.LANCZOS).save(os.path.join(pfolder, f"{preview}.png"), optimize=True)
    classic = Image.open(os.path.join(assets, "AppIcon-Classic.appiconset", "AppIcon-Classic.png")).convert("RGB")
    classic.resize((PREVIEW, PREVIEW), Image.LANCZOS).save(os.path.join(assets, "IconPreviewClassic.imageset", "IconPreviewClassic.png"), optimize=True)
    # The logo: the Cream icon, for the app's own screens and the AltStore source (docs/icon.png).
    logo = render(g, *PALETTES["AppIcon"], offset=off)
    logo.save(os.path.join(assets, "KultrDLLogo.imageset", "KultrDLLogo.png"), optimize=True)
    logo.save(os.path.join(root, "docs", "icon.png"), optimize=True)
    print("icons written")
