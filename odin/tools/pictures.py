"""Draws the background pictures of the ready-made templates into parts/templates/pictures/. Needs Pillow and numpy.
They are our own drawings, so they can be given away with the program."""
import pathlib, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

out = pathlib.Path(__file__).resolve().parent.parent / "parts/templates/pictures"
W, H = 1280, 720
Y, X = np.mgrid[0:H, 0:W].astype(float)
rng = np.random.default_rng(5)


def rgb(h):
    return np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)], float)


def sky(*stops):                              # (height 0..1, colour)
    at = [s[0] for s in stops]
    return np.stack([np.interp(Y / H, at, [rgb(s[1])[c] for s in stops]) for c in range(3)], -1)


def spot(a, x, y, r, colour, k=1.0):          # soft light
    d = np.exp(-((X - x) ** 2 + (Y - y) ** 2) / (r * r))[..., None] * k
    return a + (rgb(colour) - a) * np.clip(d, 0, 1)


def waves(seed, base, height, *rough):        # a line of hills
    r = np.random.default_rng(seed)
    y = np.zeros(W)
    for n in rough:
        y += np.sin(np.arange(W) / W * n * 2 * np.pi + r.random() * 7) / n ** 0.75
    return base - height * y


def hills(a, line, colour, top=None, soft=1.5):
    k = np.clip((Y - line[None]) / soft + 0.5, 0, 1)[..., None]
    c = rgb(colour)
    if top:
        t = np.clip((Y - line[None]) / 180, 0, 1)[..., None]
        c = rgb(top) * (1 - t) + c * t
    return a * (1 - k) + c * k


def paint(a, draw, blur=0):                   # draw on a bigger sheet for smooth edges
    s = Image.new("RGBA", (W * 2, H * 2))
    draw(ImageDraw.Draw(s))
    s = s.resize((W, H), Image.LANCZOS)
    if blur:
        s = s.filter(ImageFilter.GaussianBlur(blur))
    s = np.asarray(s, float)
    return a * (1 - s[..., 3:] / 255) + s[..., :3] * (s[..., 3:] / 255)


def stars(a, n, low, big=1.6):
    def d(p):
        for _ in range(n):
            x, y, r, v = rng.random() * W * 2, rng.random() ** 1.2 * low * 2, 0.7 + rng.random() ** 4 * big * 2, int(90 + 165 * rng.random())
            p.ellipse((x - r, y - r, x + r, y + r), fill=(255, 250, 240, v))
    return paint(a, d)


def edge(a, k=0.55):                          # darker towards the corners
    d = ((X / W - 0.5) ** 2 + (Y / H - 0.5) ** 2) * 2
    return a * (1 - k * d)[..., None]


def tree(p, x, y, h, c):                      # a fir
    for i in range(5):
        w, t = h * (0.13 + 0.055 * i), y - h + h * 0.17 * i
        p.polygon([(x, t), (x - w, t + h * 0.27), (x + w, t + h * 0.27)], fill=c)
    p.rectangle((x - h * 0.025, y - h * 0.08, x + h * 0.025, y + 4), fill=c)


def cinema():
    fold = 0.5 + 0.5 * np.sin(X / W * 2 * np.pi * 15 + 0.5 * np.sin(X / 90) + Y / H * 0.25)
    a = rgb("3a0508") + (rgb("a3141c") - rgb("3a0508")) * (fold ** 1.5)[..., None]
    a *= (1.05 - 0.55 * Y / H)[..., None]
    a = a * (0.35 + 0.85 * np.exp(-(((X - W / 2) / 470) ** 2 + ((Y - 250) / 330) ** 2)))[..., None]
    k = np.clip((Y - 652) / 3, 0, 1)[..., None]
    a = a * (1 - k) + (rgb("2a1508") * (1.3 - 0.9 * abs(X / W - 0.5))[..., None]) * k
    return paint(a, lambda p: p.rectangle((0, 1300, W * 2, 1308), fill=(214, 164, 72, 255)))


def night():
    a = sky((0, "050a1e"), (0.55, "14264f"), (0.85, "35507f"), (1, "4d6a94"))
    a = stars(spot(a, 1010, 150, 210, "6f86b8", 0.45), 520, 560)
    a = paint(a, lambda p: p.ellipse((1950, 230, 2090, 370), fill=(246, 240, 220, 255)))
    a = hills(a, waves(3, 610, 26, 1.3, 3, 6), "0d1a36")
    return hills(a, waves(8, 665, 20, 1, 2.5, 7), "060c1c")


def winter():
    a = sky((0, "16305c"), (0.5, "3f6da3"), (0.8, "a9c8e2"), (1, "dbe8f3"))
    a = hills(a, waves(11, 500, 60, 1.6, 4, 9, 17), "6f97c0", "a8c4de")
    a = hills(a, waves(4, 575, 26, 1, 3), "86a9cb", "d3e2f0")
    a = paint(a, lambda p: [tree(p, x * 2, y * 2, h * 2, (24, 52, 84, 255)) for x, y, h in
                            [(60, 650, 170), (135, 668, 120), (205, 660, 90), (1230, 655, 180), (1150, 670, 130), (1085, 662, 88)]])
    a = hills(a, waves(6, 655, 10, 1, 2), "c4d8ea", "f2f7fc")
    return paint(a, lambda p: [p.ellipse((x, y, x + r, y + r), fill=(255, 255, 255, 150)) for x, y, r in
                               zip(rng.random(150) * W * 2, rng.random(150) * H * 2, 3 + rng.random(150) * 7)])


def sunset():
    a = sky((0, "2b1b4d"), (0.35, "8a3a6b"), (0.6, "ea6a4a"), (0.78, "fdb35c"), (1, "ffd98a"))
    a = spot(a, 880, 480, 230, "ffe9b0", 0.9)
    a = paint(a, lambda p: p.ellipse((1660, 860, 1860, 1060), fill=(255, 244, 208, 255)))
    for seed, base, high, c in ((2, 540, 34, "a8486a"), (9, 600, 30, "6d2f5c"), (5, 660, 24, "351a40")):
        a = hills(a, waves(seed, base, high, 1.2, 2.7, 5), c)
    return a


def neon():
    a = sky((0, "0a0420"), (0.58, "3b0f5e"), (0.62, "120626"), (1, "1a0833"))
    a = stars(a, 160, 380)
    a = spot(a, W / 2, 420, 330, "c02a92", 0.5)

    def sun(p):
        for y in range(2 * 200, 2 * 420):
            t = (y - 400) / 440
            if t > 0.45 and int((t - 0.45) * 26) % 2 and True:
                continue
            half = (440 ** 2 * 0.25 - (y / 2 - 420) ** 2 * 1.0)
            if half > 0:
                w = half ** 0.5 * 2
                p.line((W - w, y, W + w, y), fill=(255, int(214 - 150 * t), int(90 + 90 * t), 255))
    a = paint(a, sun)
    a[420:] = sky((0, "1b0736"), (0.58, "1b0736"), (1, "0a0318"))[420:]

    def grid(p):
        for i in range(-26, 27):
            p.line((W + i * 60, 840, W + i * 420, H * 2), fill=(255, 64, 190, 210), width=3)
        for i in range(14):
            y = 840 + 600 * (i / 13) ** 2.2
            p.line((0, y, W * 2, y), fill=(255, 64, 190, 210), width=3)
    a = paint(paint(a, grid, 7), grid)
    return a


def film():
    a = np.full((H, W, 3), rgb("6e5b3f"))
    a = edge(spot(a, W / 2, H / 2, 520, "9c8358", 0.8), 1.25)
    a += rng.normal(0, 4, (H, W, 1))

    def d(p):
        for y in (0, H * 2 - 124):
            p.rectangle((0, y, W * 2, y + 124), fill=(20, 15, 10, 255))
            for x in range(22, W * 2, 92):
                p.rounded_rectangle((x, y + 34, x + 50, y + 92), 10, fill=(196, 176, 138, 255))
        for x in (310, 1720, 2290):
            p.line((x, 124, x + 6, H * 2 - 124), fill=(240, 226, 190, 70), width=2)
    return paint(a, d)


def party():
    a = sky((0, "25a3c7"), (1, "1768a8"))
    for x, y, r, c in ((170, 120, 210, "ffd34d"), (1130, 620, 260, "ff6f61"), (1100, 90, 150, "7ed957"), (120, 640, 190, "b06be0")):
        a = paint(a, lambda p: p.ellipse((2 * (x - r), 2 * (y - r), 2 * (x + r), 2 * (y + r)), fill=tuple(int(v) for v in rgb(c)) + (255,)))

    def bits(p):
        for _ in range(110):
            x, y, r = rng.random() * W * 2, rng.random() * H * 2, 8 + rng.random() * 14
            c = [(255, 255, 255), (255, 211, 77), (255, 111, 97), (126, 217, 87)][rng.integers(4)] + (230,)
            t = rng.random() * 3
            p.polygon([(x + r * np.cos(t + k * 1.571) * (1.6 if k % 2 else 0.8), y + r * np.sin(t + k * 1.571) * (1.6 if k % 2 else 0.8)) for k in range(4)], fill=c)
    return paint(a, bits)


def elegant():
    a = edge(spot(np.full((H, W, 3), rgb("0b2620")), W / 2, 260, 560, "1d5044", 0.9), 0.7)
    gold = (212, 175, 98, 255)

    def d(p):
        p.rectangle((56, 56, W * 2 - 56, H * 2 - 56), outline=gold, width=4)
        p.rectangle((76, 76, W * 2 - 76, H * 2 - 76), outline=gold[:3] + (130,), width=2)
        for sx, sy in ((1, 1), (-1, 1), (1, -1), (-1, -1)):
            cx, cy = (56 if sx > 0 else W * 2 - 56), (56 if sy > 0 else H * 2 - 56)
            for r in (70, 110, 150):
                p.arc((cx - r, cy - r, cx + r, cy + r), {(1, 1): 0, (-1, 1): 90, (-1, -1): 180, (1, -1): 270}[sx, sy],
                      {(1, 1): 90, (-1, 1): 180, (-1, -1): 270, (1, -1): 360}[sx, sy], fill=gold, width=4)
    return paint(a, d)


def forest():
    a = sky((0, "3f6a62"), (0.6, "86a894"), (1, "5b7d6b"))
    a = spot(a, 900, 160, 300, "d9dcb4", 0.6)
    for row, (c, n, y, h) in enumerate((((88, 124, 108), 34, 560, 250), ((50, 84, 72), 24, 640, 330), ((18, 40, 34), 15, 745, 430))):
        def d(p):
            for i in range(n):
                x = (i + rng.random() * 0.7) * W * 2 / n
                tree(p, x, y * 2, h * 2 * (0.65 + 0.35 * rng.random()) * (0.55 + 0.9 * abs(x / W / 2 - 0.5)), c + (255,))
        a = paint(a, d)
        if row < 2:
            a = hills(a, waves(20 + row, y - 30, 8, 1, 3), "%02x%02x%02x" % tuple(min(255, v + 38) for v in c), soft=130)
    return a


def ocean():
    a = sky((0, "0d6f8f"), (0.4, "0a4f73"), (1, "031a33"))
    for x, w in ((180, 70), (420, 120), (700, 80), (960, 130), (1190, 60)):
        c = x - (Y * 0.28)
        ray = np.exp(-((X - c) / (w * (0.5 + Y / H))) ** 2) * np.clip(1 - Y / 620, 0, 1) * 0.30
        a += (rgb("9fe8f0") - a) * ray[..., None]
    a = paint(a, lambda p: [p.ellipse((x, y, x + r, y + r), outline=(200, 240, 250, 120), width=3) for x, y, r in
                            zip(rng.random(46) * W * 2, rng.random(46) * H * 2, 8 + rng.random(46) ** 2 * 40)])
    a = hills(a, waves(31, 655, 18, 1, 3, 8), "02101f", "0a3350")
    return a


for f in (cinema, night, winter, sunset, neon, film, party, elegant, forest, ocean):
    if len(sys.argv) > 1 and f.__name__ not in sys.argv[1:]:
        continue
    a = f() + rng.normal(0, 1.2, (H, W, 1))   # a little noise, or smooth skies show bands
    Image.fromarray(np.clip(a, 0, 255).astype("uint8")).save(out / (f.__name__ + ".jpg"), quality=86, optimize=True)
