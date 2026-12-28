"""Draws the launcher icon, splash mark, notification mark and Play Store picture in the owner's colours (2026-12-28).

The shape is assets/brand/askodox_logo_source.svg, the same lines as lib/shared/widgets/askodox_logo.dart: only the colours
are his new ones (teal tile, cream brain, gold arrow). Run: python3 tool/launcher_icon.py   (needs Pillow)
"""
import pathlib

from PIL import Image, ImageDraw

ROOT = pathlib.Path(__file__).resolve().parents[1]
RES = ROOT / "android/app/src/main/res"
TILE, BRAIN, ARROW = (0x0B, 0x3F, 0x43, 255), (0xFF, 0xF6, 0xE8, 255), (0xF0, 0xBC, 0x3F, 255)
SS = 4  # drawn bigger, then made smaller: smooth edges

_CURVES = [((52, 26.5), (48.5, 23.5), (42.5, 23), (39, 26.5)), ((39, 26.5), (33.5, 24.5), (27.5, 28), (27, 33.5)),
           ((27, 33.5), (21.5, 35), (19, 40.5), (21, 45.5)), ((21, 45.5), (17, 49.5), (17, 56.5), (21, 60)),
           ((21, 60), (18.5, 65.5), (21.5, 71.5), (27.5, 72.5)), ((27.5, 72.5), (29, 78.5), (35, 82), (41, 80)),
           ((41, 80), (44.5, 82.5), (49.5, 82.5), (52, 80))]
_TRACES = [[(52, 34), (44, 34), (40, 30.5)], [(52, 42), (38, 42), (33, 37)], [(52, 50), (42, 50)],
           [(52, 57), (36, 57), (31, 52)], [(52, 65), (45, 65), (40, 70)], [(52, 73.5), (47, 73.5)]]
_NODES = [(38.6, 29.2), (31.4, 35.4), (39.6, 50), (29.4, 50.4), (38.4, 71.6), (44.7, 73.5)]
BOX = (17.0, 23.0, 87.0, 83.0)  # where the lines are, on the 108 x 108 sheet


def _cubic(p, n=24):
    for i in range(n + 1):
        t = i / n
        u = 1 - t
        yield tuple(u**3 * p[0][k] + 3 * u * u * t * p[1][k] + 3 * u * t * t * p[2][k] + t**3 * p[3][k] for k in (0, 1))


def _quad(a, b, c, n=12):
    return [tuple((1 - i / n) ** 2 * a[k] + 2 * (1 - i / n) * (i / n) * b[k] + (i / n) ** 2 * c[k] for k in (0, 1)) for i in range(n + 1)]


def mark(px, share, brain=BRAIN, arrow=ARROW, hole=None):
    """The bare mark on nothing, its width [share] of the picture, in the middle."""
    n = px * SS
    im = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    s = n * share / (BOX[2] - BOX[0])
    ox, oy = n / 2 - s * (BOX[0] + BOX[2]) / 2, n / 2 - s * (BOX[1] + BOX[3]) / 2
    at = lambda p: (ox + s * p[0], oy + s * p[1])

    def line(points, width):
        pts = [at(p) for p in points]
        d.line(pts, fill=brain, width=max(1, round(width * s)), joint="curve")
        r = width * s / 2
        for x, y in pts:  # every point: round corners, no cracks between the pieces
            d.ellipse((x - r, y - r, x + r, y + r), fill=brain)

    outline = [q for c in _CURVES for q in _cubic(c)]
    line(outline + [outline[0]], 3.4)
    for t in _TRACES:
        line(t, 2.4)
    for x, y in _NODES:
        for r, fill in ((3.2, brain), (1.4, hole or (0, 0, 0, 0))):
            a, b = at((x - r, y - r)), at((x + r, y + r))
            d.ellipse((*a, *b), fill=fill)
    d.polygon([at(p) for p in [(57.5, 26.5), *_quad((66, 26.5), (69, 26.5), (70.8, 29)), *_quad((86, 51), (88, 54), (86, 57)),
                               *_quad((70.8, 79), (69, 81.5), (66, 81.5)), (57.5, 81.5)]], fill=arrow)
    d.polygon([at(p) for p in [(64, 36.5), (64, 71.5), (76.5, 54)]], fill=(0, 0, 0, 0))
    return im.resize((px, px), Image.LANCZOS)


def tile(px, share, inset=0.0, radius=0.24, round_=False):
    n = px * SS
    im = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    e = n * inset
    box = (e, e, n - e - 1, n - e - 1)
    d = ImageDraw.Draw(im)
    d.ellipse(box, fill=TILE) if round_ else d.rounded_rectangle(box, radius * (n - 2 * e), fill=TILE)
    im = im.resize((px, px), Image.LANCZOS)
    im.alpha_composite(mark(px, share))
    return im


def main():
    for name, k in (("mdpi", 1), ("hdpi", 1.5), ("xhdpi", 2), ("xxhdpi", 3), ("xxxhdpi", 4)):
        out = RES / f"mipmap-{name}"
        big, small = round(108 * k), round(48 * k)
        Image.new("RGB", (big, big), TILE[:3]).save(out / "ic_launcher_background.png", optimize=True)
        mark(big, 0.5).save(out / "ic_launcher_foreground.png", optimize=True)
        mark(big, 0.5, (255, 255, 255, 255), (255, 255, 255, 255)).save(out / "ic_launcher_monochrome.png", optimize=True)
        tile(small, 0.66, 0.035).save(out / "ic_launcher.png", optimize=True)
        tile(small, 0.60, 0.035, round_=True).save(out / "ic_launcher_round.png", optimize=True)
        stat = RES / f"drawable-{name}"
        stat.mkdir(exist_ok=True)
        mark(round(24 * k), 0.94, (255, 255, 255, 255), (255, 255, 255, 255)).save(stat / "ic_stat_askodox.png", optimize=True)
    mark(432, 0.72).save(RES / "drawable-nodpi/askodox_splash_mark.png", optimize=True)
    tile(192, 0.66, 0.035).save(ROOT / "assets/brand/askodox_icon.png", optimize=True)
    mark(256, 0.72).save(ROOT / "assets/brand/askodox_mark.png", optimize=True)
    store = Image.new("RGBA", (512, 512), TILE)  # Play Store: a full square, the store rounds it
    store.alpha_composite(mark(512, 0.62))
    (ROOT / "docs/play-store").mkdir(parents=True, exist_ok=True)
    store.convert("RGB").save(ROOT / "docs/play-store/icon-512.png", optimize=True)


if __name__ == "__main__":
    main()
