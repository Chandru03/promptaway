#!/usr/bin/env python3
"""Draws the little bots of the Android live notification, as pixel animations. Needs Pillow and img2webp (brew install webp).
Writes to android/app/src/main/res/drawable-nodpi, or with --sheet <file> a picture of every scene for looking at."""
import math, os, subprocess, sys, tempfile
from PIL import Image, ImageDraw

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "android/app/src/main/res/drawable-nodpi")
SCALE = 6           # screen pixels for one drawn pixel, before Android fits the picture
BODY, SHADE, EYE = (217, 119, 87), (184, 92, 64), (38, 26, 24)
LAMP, GLOW, STEEL, SCREEN = (255, 194, 71), (255, 226, 158), (150, 160, 196), (206, 216, 246)
GREEN, BLUE, PINK, WHITE = (98, 190, 140), (126, 150, 230), (240, 150, 170), (255, 255, 255)
FLOOR = 25          # the row the feet stand on. Scenes are 26 pixels high.

class Scene:
    def __init__(self, width, frames, ms, height=26):
        self.pictures = [Image.new("RGBA", (width, height)) for _ in range(frames)]
        self.ms, self.width = ms, width
    def each(self):
        for i, p in enumerate(self.pictures): yield i, i / len(self.pictures), ImageDraw.Draw(p)

def box(d, x, y, w, h, color): d.rectangle((x, y, x + w - 1, y + h - 1), fill=color)

def bot(d, x, lift=0, squash=0, left=0, right=0, look=(0, 0), eyes="open", step=0, legs=True):
    """x is the left edge of the body, 12 wide. Arms go from -3 (up) to 2 (down)."""
    x, lift = round(x), round(lift)
    high = 9 - squash
    top = FLOOR - 2 - high - lift + (0 if legs else 2)
    box(d, x, top, 12, high, BODY); box(d, x, top + high - 1, 12, 1, SHADE)
    for side, arm in ((x - 2, left), (x + 12, right)): box(d, side, top + 4 + arm - (squash > 1), 2, 2, BODY)
    if legs:
        for n, leg in enumerate((1, 3, 8, 10)):
            up = 1 if step and (n % 2 == (step > 0)) else 0
            box(d, x + leg, top + high, 1, 2 - up, SHADE)
    a, b, y = x + 3 + look[0], x + 8 + look[0], top + 3 + look[1]
    if eyes == "open": box(d, a, y, 1, 2, EYE); box(d, b, y, 1, 2, EYE)
    elif eyes == "shut": box(d, a - 1, y + 1, 2, 1, EYE); box(d, b, y + 1, 2, 1, EYE)
    elif eyes == "happy":
        for e in (a, b): d.point([(e - 1, y + 1), (e, y), (e + 1, y + 1)], fill=EYE)
    elif eyes == "dizzy":
        for e in (a, b): d.point([(e - 1, y - 1), (e + 1, y - 1), (e, y), (e - 1, y + 1), (e + 1, y + 1)], fill=EYE)
    return top

def ball(d, x, y):
    x, y = round(x), round(y)
    box(d, x + 1, y, 2, 4, LAMP); box(d, x, y + 1, 4, 2, LAMP); box(d, x + 1, y + 1, 1, 1, GLOW)

def spark(d, x, y, size, color):
    x, y = round(x), round(y)
    if size == 1: d.point((x, y), fill=color)
    elif size: d.point([(x, y - 1), (x - 1, y), (x, y), (x + 1, y), (x, y + 1)], fill=color)

def blink(i, at): return "shut" if i in at else "open"

def typing():
    s = Scene(31, 24, 110)
    for i, t, d in s.each():
        tap = i % 2 if i % 12 < 9 else 0
        bot(d, 4, eyes=blink(i, (17,)), look=(1, 1) if i % 12 < 9 else (1, 0), right=1 - tap, left=1 + tap - (i % 12 >= 9), squash=int(i % 12 in (4, 5)))
        box(d, 17, 22, 9, 2, STEEL); box(d, 26, 14, 2, 10, STEEL); box(d, 25, 15, 1, 6, SCREEN)       # a laptop from the side, with keys
        d.point([(18 + n * 2, 22) for n in range(3)], fill=SCREEN)
        for n in range(3):                                                                         # thoughts that float off
            age = (t + n / 3) % 1
            if age < .75: spark(d, 23 + 2 * math.sin(age * 6 + n), 12 - age * 11, 1 if age > .45 else 2, (LAMP, BLUE, PINK)[n])
    return s

def playing(count):
    """They throw a ball around. Whoever gets it bends, and everyone's eyes follow it."""
    gap = 21
    width, turn = 4 + count * gap - 5, 8
    order = list(range(count)) + list(range(count - 2, 0, -1)) if count > 2 else [0, 1]
    s = Scene(width, turn * len(order), 90)
    for i, t, d in s.each():
        leg, k = divmod(i, turn)
        a, b = order[leg], order[(leg + 1) % len(order)]
        p = k / turn
        xs = [4 + n * gap for n in range(count)]
        x = xs[a] + 4 + (xs[b] - xs[a]) * p
        y = 9 - 9 * math.sin(math.pi * p)
        for n in range(count):
            lift, squash, arms, eyes = 0, 0, 1, "open"
            if n == a: lift, squash, arms = (1, 0, -3) if k in (1, 2) else (0, 1 if k == 0 else 0, -3 if k < 4 else 0), 0, 0
            if n == a: (lift, squash, arms) = ((0, 2, -2), (2, 0, -3), (2, 0, -3), (1, 0, -2))[k] if k < 4 else (0, 0, 1)
            elif n == b: arms = -3 if k > 3 else 0; squash = 1 if k == 7 else 0
            else: lift = (0, 1, 1, 0, 0, 1, 1, 0)[k]; eyes = "happy"
            ahead = x + 2 - (xs[n] + 6)
            bot(d, xs[n], lift, squash, arms, arms, (0 if abs(ahead) < 5 else 1 if ahead > 0 else -1, -1 if n in (a, b) else 0), eyes)
        ball(d, x, y)
    return s

def waving():
    s = Scene(26, 16, 120)
    for i, t, d in s.each():
        hop = (0, 1, 2, 1, 0, 0, 0, 0)[i % 8]
        top = bot(d, 3, hop, 1 if i % 8 == 4 else 0, 1, (-3, -2)[i % 2], (1, 0), blink(i, (13,)))
        up = (0, 0, 1, 1)[i % 4]
        box(d, 18, 2 - up + 1, 7, 9, LAMP); d.point([(18, 3 - up), (24, 3 - up), (18, 11 - up), (24, 11 - up)], fill=(0, 0, 0, 0))
        box(d, 18, 12 - up, 2, 1, LAMP); box(d, 21, 5 - up, 1, 3, EYE); box(d, 21, 9 - up, 1, 1, EYE)
    return s

def napping():
    s = Scene(24, 16, 220)
    for i, t, d in s.each():
        bot(d, 3, 0, 2 + (1 if i % 8 in (2, 3, 4, 5) else 0), 1, 1, (0, -1), "shut", legs=False)
        for n in range(2):
            age = (t + n / 2) % 1
            if age < .85:
                x, y, w = round(15 + age * 4), round(13 - age * 10), 3 if age > .3 else 2
                d.line([(x, y), (x + w, y)], fill=SCREEN); d.line([(x + w, y), (x, y + w)], fill=SCREEN); d.line([(x, y + w), (x + w, y + w)], fill=SCREEN)
    return s

def cheering():
    s = Scene(30, 20, 100)
    for i, t, d in s.each():
        hop = (0, 2, 4, 4, 2, 0, 0, 0, 0, 0)[i % 10]
        for n in range(9):
            age = (t + n * .37) % 1
            spark(d, 2 + (n * 11) % 27 + math.sin(age * 7 + n), 1 + age * 22, 2 if n % 3 == 0 and age < .6 else 1, (LAMP, GREEN, BLUE, PINK)[n % 4])
        bot(d, 9, hop, 2 if i % 10 in (0, 5) else 0, -3 if hop else 0, -3 if hop else 0, eyes="happy")
    return s

def dizzy():
    s = Scene(24, 12, 150)
    for i, t, d in s.each():
        sway = round(math.sin(2 * math.pi * t))
        bot(d, 6 + sway, 0, 1, 2, 2, eyes="dizzy", legs=False)
        for n in range(3):
            angle = 2 * math.pi * (t + n / 3)
            spark(d, 12 + sway + 8 * math.cos(angle), 10 + 2 * math.sin(angle), 2 if math.sin(angle) > 0 else 1, LAMP)
    return s

def chip(kind):
    """For the status bar, where it's about as high as a letter: one bot, few frames, no small details."""
    s = Scene(18, 8, 260, 18)
    big = Scene(18, 8, 260)
    for i, t, d in big.each():
        if kind == "work": bot(d, 3, (0, 1, 2, 1, 0, 0, 0, 0)[i], 1 if i in (4,) else 0, (1, 0, -2, 0, 1, 1, 1, 1)[i], (1, 0, -2, 0, 1, 1, 1, 1)[i], (0 if i < 5 else (-1, 1, 0)[i - 5], 0))
        elif kind == "need": bot(d, 3, i % 2, 0, 1, (-3, -2)[i % 2])
        else: bot(d, 3, (0, 2, 3, 1, 0, 0, 0, 0)[i], 1 if i == 4 else 0, -2 if i < 4 else 1, -2 if i < 4 else 1, eyes="happy")
    s.pictures = [p.crop((0, 8, 18, 26)) for p in big.pictures]
    return s

SCENES = {"bots_1": typing, "bots_2": lambda: playing(2), "bots_3": lambda: playing(3), "bots_4": lambda: playing(4), "bots_need": waving, "bots_nap": napping,
          "bots_done": cheering, "bots_error": dizzy, "bots_chip_work": lambda: chip("work"), "bots_chip_need": lambda: chip("need"), "bots_chip_done": lambda: chip("done")}

def save(name, scene):
    with tempfile.TemporaryDirectory() as folder:
        command, last = ["img2webp", "-loop", "0", "-lossless"], None
        steps = []
        for p in scene.pictures:                 # equal pictures in a row become one that stays longer
            if steps and steps[-1][0].tobytes() == p.tobytes(): steps[-1][1] += scene.ms
            else: steps.append([p, scene.ms])
        for i, (p, ms) in enumerate(steps):
            file = f"{folder}/{i}.png"; p.resize((p.width * SCALE, p.height * SCALE), Image.NEAREST).save(file)
            command += ["-d", str(ms), file]
        subprocess.run(command + ["-o", f"{OUT}/{name}_film.webp"], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    # Android starts it by itself, also in views that belong to the system. The .webp alone stays still.
    with open(f"{OUT}/../drawable/{name}.xml", "w") as file:
        file.write('<?xml version="1.0" encoding="utf-8"?>\n<!-- Written by scripts/make-bots.py. -->\n<animated-image xmlns:android="http://schemas.android.com/apk/res/android"\n'
                   f'    android:autoStart="true" android:repeatCount="infinite" android:src="@drawable/{name}_film" />\n')
    return os.path.getsize(f"{OUT}/{name}_film.webp")

if __name__ == "__main__":
    scenes = {name: make() for name, make in SCENES.items()}
    if "--sheet" in sys.argv:
        rows = [(n, s, s.pictures[::max(1, len(s.pictures) // 8)][:8]) for n, s in scenes.items()]
        sheet = Image.new("RGB", (max(len(p) * (s.width + 3) for _, s, p in rows) * 4, sum(s.pictures[0].height + 3 for _, s, _ in rows) * 4), (30, 37, 72))
        y = 0
        for _, s, p in rows:
            for n, q in enumerate(p): b = q.resize((q.width * 4, q.height * 4), Image.NEAREST); sheet.paste(b, (n * (s.width + 3) * 4, y), b)
            y += (s.pictures[0].height + 3) * 4
        sheet.save(sys.argv[sys.argv.index("--sheet") + 1])
    else:
        os.makedirs(OUT, exist_ok=True)
        for name, scene in scenes.items(): print(f"{name}: {scene.width}x{scene.pictures[0].height}, {len(scene.pictures)} frames, {save(name, scene) / 1000:.1f} KB")
