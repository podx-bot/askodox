"""Videos of drawn things for the look at `turn_view`: somebody walks round a small table in a room, a pot turns on a plate, nobody moves.
No library but Pillow and our ffmpeg. `python3 tool/turn_view/drawn.py OUT` writes them."""
import math
import os
import random
import subprocess
import sys

from PIL import Image, ImageDraw

W, H, FPS = 1280, 960, 15


def box(x0, y0, z0, x1, y1, z1, colours):
    c = [(x, y, z) for x in (x0, x1) for y in (y0, y1) for z in (z0, z1)]
    sides = [(0, 1, 3, 2), (4, 5, 7, 6), (0, 1, 5, 4), (2, 3, 7, 6), (0, 2, 6, 4), (1, 3, 7, 5)]  # -x +x -y +y bottom top
    return [([c[i] for i in side], colours[k % len(colours)]) for k, side in enumerate(sides)]


def room():
    faces = []
    for wall in range(4):  # different pictures on each wall, so every side looks its own way
        for k in range(6):
            a, z = -3 + k, 0.6 + (k * 7 + wall * 3) % 3 * .6
            pts = [(a, 3, z), (a + .7, 3, z), (a + .7, 3, z + .5), (a, 3, z + .5)]
            t = wall * math.pi / 2
            colour = ((60 + 47 * k + 31 * wall) % 200 + 40, (90 + 83 * wall + 17 * k) % 200 + 30, (130 + 29 * k * wall) % 200 + 30)
            faces.append(([(x * math.cos(t) - y * math.sin(t), x * math.sin(t) + y * math.cos(t), zz) for x, y, zz in pts], colour))
    return faces


def table():
    wood = [(150, 98, 52), (120, 76, 40), (170, 112, 62), (134, 86, 46), (90, 58, 30), (196, 140, 84)]
    out = box(-.6, -.35, .68, .6, .35, .74, wood)
    for x in (-.55, .49):
        for y in (-.3, .24):
            out += box(x, y, 0, x + .06, y + .06, .68, wood)
    out += box(-.25, -.02, .74, .2, .28, .76, [(60, 60, 66)]) + box(-.25, .26, .76, .2, .28, 1.05, [(40, 90, 160), (30, 30, 36)])
    out += box(.32, -.22, .74, .48, -.06, .96, [(190, 40, 44), (220, 80, 60), (240, 200, 60), (150, 30, 40)])
    return out


def pot():
    out = []
    n = 24
    ring = lambda z, r: [(r * math.cos(2 * math.pi * i / n), r * math.sin(2 * math.pi * i / n), z) for i in range(n)]
    rows = [(.5, .16), (.6, .28), (.75, .33), (.9, .26), (1., .18), (1.04, .21)]
    for (z0, r0), (z1, r1) in zip(rows, rows[1:]):
        a, b = ring(z0, r0), ring(z1, r1)
        for i in range(n):
            j = (i + 1) % n
            shade = 150 + int(50 * math.cos(2 * math.pi * i / n * 6)) // 6
            colour = (178, 92, 52) if not (i in (3, 4) and .6 <= z0 < .9) else (240, 210, 120)
            out.append(([a[i], a[j], b[j], b[i]], tuple(min(255, v * shade // 150) for v in colour)))
    return out


def frame(things, yaw, spin, shake, dist=2.1, high=1.35):
    im = Image.new("RGB", (W, H), (226, 220, 210))
    d = ImageDraw.Draw(im)
    eye = (dist * math.sin(yaw), -dist * math.cos(yaw), high)
    f = (-eye[0], -eye[1], .72 - eye[2])
    k = math.sqrt(sum(v * v for v in f))
    f = tuple(v / k for v in f)
    r = (math.cos(yaw), math.sin(yaw), 0)
    u = (r[1] * f[2] - 0, 0 - r[0] * f[2], r[0] * f[1] - r[1] * f[0])
    faces = []
    for still, group in things:
        for pts, colour in group:
            if not still:
                pts = [(x * math.cos(spin) - y * math.sin(spin), x * math.sin(spin) + y * math.cos(spin), z) for x, y, z in pts]
            seen = []
            for p in pts:
                v = [p[i] - eye[i] for i in range(3)]
                z = sum(v[i] * f[i] for i in range(3))
                if z < .1:
                    break
                seen.append((W / 2 + shake[0] + sum(v[i] * r[i] for i in range(3)) / z * 1150, H / 2 + shake[1] - sum(v[i] * u[i] for i in range(3)) / z * 1150, z))
            else:
                faces.append((not still, -sum(s[2] for s in seen) / len(seen), [s[:2] for s in seen], colour))
    for _near, _depth, pts, colour in sorted(faces, key=lambda q: (q[0], q[1])):
        d.polygon(pts, fill=colour)
    return im


def film(path, seconds, pose, things, hand=4):
    import imageio_ffmpeg

    out = subprocess.Popen([imageio_ffmpeg.get_ffmpeg_exe(), "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS),
                            "-i", "-", "-c:v", "libx264", "-pix_fmt", "yuv420p", path], stdin=subprocess.PIPE)
    dice, x, y = random.Random(4), 0., 0.
    for i in range(int(seconds * FPS)):
        x, y = x * .9 + dice.uniform(-hand, hand), y * .9 + dice.uniform(-hand, hand)
        out.stdin.write(frame(things, *pose(i / FPS), (x, y)).tobytes())
    out.stdin.close()
    assert out.wait() == 0


def uneven(t, whole):
    """Stands a second, walks unevenly, stands at the end."""
    p = min(1, max(0, (t - 1) / (whole - 2)))
    return p + .06 * math.sin(p * 4 * math.pi)


def make(folder):
    os.makedirs(folder, exist_ok=True)
    whole = 2 * math.pi
    scene, clay = [(True, room()), (False, table())], [(True, room()), (False, pot())]
    film(f"{folder}/round.mp4", 12, lambda t: (whole * uneven(t, 12), 0), scene)
    film(f"{folder}/half.mp4", 9, lambda t: (math.pi * uneven(t, 9), 0), scene)
    film(f"{folder}/more.mp4", 14, lambda t: (whole * 1.2 * uneven(t, 14), 0), scene)
    film(f"{folder}/pot.mp4", 10, lambda t: (0, whole * uneven(t, 10)), clay)
    film(f"{folder}/still.mp4", 8, lambda t: (0, 0), scene, hand=.2)
    film(f"{folder}/short.mp4", 2, lambda t: (whole * t / 2, 0), scene)


if __name__ == "__main__":
    make(sys.argv[1])
