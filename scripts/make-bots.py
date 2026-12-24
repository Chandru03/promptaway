#!/usr/bin/env python3
"""Draws the little bots of the Android live notification, as pixel animations. Needs Pillow and img2webp (brew install webp).
Writes the pictures and their list (values/bots.xml) for LiveView.kt. With --sheet <file> it only draws an overview, and with --look <folder> one moving picture per scene.

A scene is one picture, so everyone in it moves in step and keeps the same distance. Whoever needs the person comes first, then those at work, then those that are over."""
import glob, math, os, subprocess, sys, tempfile
from PIL import Image, ImageDraw

RES = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "android/app/src/main/res")
# In the Now Bar of a Z Fold 8 there are 100 pixels for the bots, so 25 drawn pixels come out as exactly 4 each. The notification card has more room and shows them at 7.
HEIGHT, SCALE, FLOOR = 25, 7, 24
FRAMES, MS = 48, 80         # every loop is 48 pictures long, so whatever repeats every 8, 12, 16 or 24 pictures ends where it began
GAP = 3
BODY, LIGHT, SHADE, EYE = (217, 119, 87), (232, 144, 112), (176, 86, 60), (38, 26, 24)
LAMP, GLOW, STEEL, SCREEN = (255, 194, 71), (255, 226, 158), (128, 140, 184), (190, 204, 246)
GREEN, BLUE, PINK, VIOLET, WHITE = (86, 184, 132), (111, 134, 214), (236, 130, 156), (164, 128, 222), (250, 246, 240)
HATS = (VIOLET, BLUE, GREEN, PINK, STEEL)      # lamp yellow is kept for what needs you, and for a light that goes on

def box(d, x, y, w, h, color): d.rectangle((round(x), round(y), round(x) + w - 1, round(y) + h - 1), fill=color)
def dots(d, places, color): d.point([(round(x), round(y)) for x, y in places], fill=color)
def swing(t): return math.sin(2 * math.pi * t)

def bot(d, x, lift=0, squash=0, left=0, right=0, look=(0, 0), eyes="open", legs="stand", hat=None):
    """x is the left edge of the body, 12 wide, with arms 2 wide on both sides. Arms go from -4 (up) to 2 (down). Returns the row of its head."""
    x, lift = round(x), round(lift)
    high = 9 - squash
    top = FLOOR - 2 - high - lift + (2 if legs == "sit" else 0)
    for side, arm in ((x - 2, left), (x + 12, right)):
        if arm < -2: box(d, side, top - 1 - (arm < -3), 2, 4, BODY)                  # up in the air, above the head
        else: box(d, side, top + 4 + arm - (squash > 1), 2, 2, BODY)
    box(d, x, top, 12, high, BODY); box(d, x, top, 12, 1, LIGHT); box(d, x, top + high - 1, 12, 1, SHADE)
    if legs != "sit":
        for n, leg in enumerate((1, 3, 8, 10)):
            tucked = legs == "tuck" or legs == ("left" if n % 2 else "right")
            box(d, x + leg, top + high, 1, 1 if tucked else 2, SHADE)
    if hat: box(d, x + 3, top - 1, 6, 1, hat); box(d, x + 5, top - 2, 2, 1, hat)
    a, b, y = x + 3 + look[0], x + 8 + look[0], top + 3 + look[1]
    if eyes == "open": box(d, a, y, 1, 2, EYE); box(d, b, y, 1, 2, EYE)
    elif eyes == "wide": box(d, a - 1, y - 1, 2, 3, EYE); box(d, b, y - 1, 2, 3, EYE); dots(d, [(a - 1, y - 1), (b, y - 1)], WHITE)
    elif eyes == "shut": box(d, a - 1, y + 1, 2, 1, EYE); box(d, b, y + 1, 2, 1, EYE)
    elif eyes == "happy":
        for e in (a, b): dots(d, [(e - 1, y + 1), (e, y), (e + 1, y + 1)], EYE)
    elif eyes == "dizzy":
        for e in (a, b): dots(d, [(e - 1, y - 1), (e + 1, y - 1), (e, y), (e - 1, y + 1), (e + 1, y + 1)], EYE)
    return top

def ball(d, x, y):
    x, y = round(x), round(y)
    box(d, x + 1, y, 2, 4, PINK); box(d, x, y + 1, 4, 2, PINK); box(d, x + 1, y + 1, 1, 1, WHITE)

def spark(d, x, y, size, color):
    if size == 1: dots(d, [(x, y)], color)
    elif size: x, y = round(x), round(y); dots(d, [(x, y - 1), (x - 1, y), (x, y), (x + 1, y), (x, y + 1)], color)

# Each actor draws one picture of its part of the scene: d, its left edge, and the number of the picture from 0 to 47.

def asking(d, x, i):
    """Hops twice and waves at you with a big sign, then looks at you and blinks."""
    k = i % 24
    hop = (0, 2, 3, 2, 0, 0, 2, 3, 2, 0)[k] if k < 10 else 0
    wave = (-4, -4, -2, -2)[i % 4] if k < 18 else -3
    bot(d, x + 2, hop, int(k in (0, 4, 5, 9)), 1, wave, (1, 0), "shut" if k in (20, 21) else "wide", "tuck" if hop > 1 else "stand")
    s, y = x + 17, (1, 1, 2, 2)[i // 3 % 4]
    box(d, s + 1, y, 7, 11, LAMP); box(d, s, y + 1, 9, 9, LAMP); dots(d, [(s + 1, y + 11), (s, y + 11), (s + 1, y + 10)], LAMP)
    box(d, s + 4, y + 2, 2, 4, EYE); box(d, s + 4, y + 7, 2, 2, EYE)

def typing(d, x, i):
    """Types, stops to think, has an idea, and goes on."""
    b, tap = x + 2, i % 2
    if i < 26:
        bot(d, b, squash=int(i % 12 in (4, 5)), left=1 + tap, right=2 - tap, look=(1, 1), eyes="shut" if i in (15, 16) else "open")
        for n in range(2):
            age = (i / 13 + n / 2) % 1
            if .1 < age < .8: spark(d, b + 21 + swing(age + n / 2), 11 - age * 10, 2 if age < .45 else 1, (BLUE, PINK)[n])
    elif i < 37:
        bot(d, b, left=1, right=-2, look=(1, -1), eyes="shut" if i == 32 else "open")
        for n in range(min(3, (i - 26) // 3 + 1)): box(d, b + 14 + n * 3, 5, 2, 2, STEEL)
    else:
        k = i - 37
        bot(d, b, (0, 2, 3, 2, 0, 0, 0, 0, 0, 0, 0)[k], int(k in (0, 4)), -3 if k < 6 else 1, -3 if k < 6 else 1, (1, 0), "happy", "tuck" if k in (1, 2, 3) else "stand")
        box(d, b + 16, 2, 4, 4, LAMP); box(d, b + 17, 1, 2, 6, LAMP); box(d, b + 17, 3, 1, 1, GLOW); box(d, b + 17, 7, 2, 1, STEEL)
        if k % 4 < 2: dots(d, [(b + 14, 1), (b + 21, 1), (b + 13, 4), (b + 22, 4)], GLOW)
    box(d, b + 14, FLOOR - 2, 9, 2, STEEL); box(d, b + 23, FLOOR - 10, 2, 10, STEEL); box(d, b + 22, FLOOR - 9, 1, 6, SCREEN)
    dots(d, [(b + 15 + n * 2, FLOOR - 2) for n in range(4)], SCREEN)

def seesaw(d, x, i):
    """Two on a seesaw. Whoever is up throws the arms in the air."""
    tilt = max(-1, min(1, 1.35 * swing((i + 4) / 24)))             # rests a moment at both ends
    mid = x + 20
    row = lambda at: FLOOR - 5 + round((at - mid) / 17 * 4 * tilt)
    for at in range(x + 1, x + 40): box(d, at, row(at), 1, 1, STEEL)
    for n in range(4): box(d, mid - n, FLOOR - 4 + n, 2 * n + 1, 1, BLUE)
    for n, at in enumerate((x + 2, x + 27)):
        up = -tilt if n else tilt
        bot(d, at, FLOOR - row(at + 6), int(up < -.9 and i % 24 not in (2, 14)), -3 if up > .5 else 1, -3 if up > .5 else 1,
            (-1 if n else 1, 0), "happy" if up > .3 else "open", "tuck", HATS[n])

def catch(d, x, i):
    """Three play ball. Two short throws, then a high one over the middle, who jumps for it and misses."""
    a, b, k, long, high = (0, 1, i, 14, 7) if i < 14 else (1, 2, i - 14, 14, 7) if i < 28 else (2, 0, i - 28, 20, 11)
    p, places = k / long, [x + 2 + n * 20 for n in range(3)]
    bx, by = places[a] + 4 + (places[b] - places[a]) * p, 10 - high * math.sin(math.pi * p)
    by = max(by, 0)
    for n, at in enumerate(places):
        lift = squash = 0; arms = 1; eyes = "open"
        if n == a and k < 5: squash, arms, lift = (2, 0, 0, 0, 0)[k], (-2, -4, -4, -3, -1)[k], (0, 1, 2, 1, 0)[k]
        elif n == b and p > .5: arms = -4 if p < .93 else -2
        elif n == 1 and long == 20: lift = (0, 0, 0, 0, 0, 1, 3, 4, 4, 3, 1)[k] if k < 11 else 0; arms = -4 if 4 < k < 11 else 1; squash = int(k in (4, 11)); eyes = "shut" if k > 15 else "open"
        elif n not in (a, b): lift = (0, 1, 1, 0)[i % 4]; eyes = "happy"
        away = bx + 2 - (at + 6)
        bot(d, at, lift, squash, arms, arms, (0 if abs(away) < 5 else 1 if away > 0 else -1, -1 if by < 8 else 0), eyes, "tuck" if lift > 1 else "stand", HATS[n])
    ball(d, bx, by)

def rope(d, x, i):
    """Four with a skipping rope: the outer two turn it, the inner two jump."""
    turn = i / 12
    places = [x + 2, x + 20, x + 37, x + 55]
    here, there, hand = places[0] + 14, places[3] - 3, FLOOR - 7
    reach = math.cos(2 * math.pi * turn)                     # 1 under their feet, -1 above their heads
    def line():
        last = None
        for at in range(here, there + 1):
            p = (at - here) / (there - here)
            belly = (4 * p * (1 - p)) ** .6
            y = round(hand + belly * (reach * 6 if reach > 0 else reach * 16))
            for r in range(min(y, last if last is not None else y), max(y, last if last is not None else y) + 1): dots(d, [(at, r)], STEEL)
            last = y
    front = math.sin(2 * math.pi * turn) < 0                 # it comes down before them and goes up behind
    if not front: line()
    for n, at in enumerate(places):
        if n in (0, 3):
            arm = round(-1 + 2 * reach)
            bot(d, at, 0, int(reach > .8), 1 if n == 0 else arm, arm if n == 0 else 1, (1 if n == 0 else -1, 0), "shut" if i in (30, 31) else "open", hat=HATS[n])
        else:
            lift = max(0, 4.4 * (reach - .1))
            bot(d, at, lift, int(-.35 < reach < .1), -3 if lift > 1 else 1, -3 if lift > 1 else 1, eyes="happy" if lift > 1 else "open", legs="tuck" if lift > 1 else "stand", hat=HATS[n])
    if front: line()

def wave(d, x, i):
    """Five or more: a wave runs along the row, like in a stadium."""
    for n in range(5):
        k = (i + 7 - n * 3) % 24
        lift, arm = ((0, 0), (1, -2), (3, -4), (4, -4), (4, -4), (3, -4), (1, -3), (0, -1), (0, 1))[k] if k < 9 else (0, 1)
        side = 0 if k < 9 else -1 if (i + 7) % 24 < n * 3 else 1
        bot(d, x + 2 + n * 17, lift, int(k in (0, 7)), arm, arm, (side, 0), "happy" if k < 9 else "shut" if k == 15 else "open", "tuck" if lift > 1 else "stand", HATS[n])

def asleep(d, x, i):
    """Done while others work: a nap."""
    breath = int(i % 24 > 11)
    bot(d, x + 2, 0, 2 + breath, 1, 1, (0, 0), "shut", "sit")
    for n in range(2):
        age = (i / 24 + n / 2) % 1
        if age < .85:
            a, b, w = round(x + 13 + age * 3), round(13 - age * 11), 3 if age > .3 else 2
            for line in (((a, b), (a + w, b)), ((a + w, b), (a, b + w)), ((a, b + w), (a + w, b + w))): d.line(line, fill=BLUE)

def dizzy(d, x, i):
    """Stopped with an error: stars go round its head."""
    sway = round(swing(i / 24))
    top = bot(d, x + 4 + sway, 0, 1, 1, 1, eyes="dizzy", legs="sit")
    for n in range(3):
        a = i / 24 + n / 3
        spark(d, x + 10 + sway + 8 * math.cos(2 * math.pi * a), top - 4 + 2 * swing(a), 2 if swing(a) > -.2 else 1, LAMP)

def comforted(d, x, i):
    """One had an error, others are done: a friend fans it some air."""
    dizzy(d, x, i)
    flap = i // 2 % 2
    bot(d, x + 27, 0, 0, -1 - flap, 1, (-1, 0), "shut" if i in (20, 21) else "open", hat=HATS[1])
    box(d, x + 21, FLOOR - 13 + flap * 3, 4, 5, BLUE); box(d, x + 24, FLOOR - 9 + flap, 2, 1, STEEL)

def resting(d, x, i):
    """Stopped by you: a cup of coffee until you go on."""
    sip = 26 <= i < 38
    bot(d, x + 2, 0, int(i % 24 > 11 and not sip), 1, -1 if sip else 1, (1, 0 if sip else 1 if i < 12 else 0), "shut" if sip or i in (8, 9) else "open", "sit")
    cx, cy = x + 16 - 2 * sip, FLOOR - 5 - 4 * sip
    box(d, cx, cy, 5, 5, BLUE); box(d, cx + 5, cy + 1, 1, 3, BLUE); box(d, cx, cy + 2, 5, 1, SCREEN)
    if not sip:
        for n in range(2):
            age = (i / 24 + n / 2) % 1
            if age < .8: dots(d, [(cx + 1 + n * 2 + round(swing(age)), cy - 2 - age * 8)], STEEL); dots(d, [(cx + 1 + n * 2 + round(swing(age)), cy - 3 - age * 8)], STEEL)

def cheering(count):
    def draw(d, x, i):
        wide = 16 + 17 * (count - 1) + 8
        for n in range(5 * count + 5):
            age = (i / 48 * (1 + n % 2) + n * .37) % 1
            spark(d, x + (n * 11 + 3) % wide + swing(age + n / 7), age * 22, 2 if n % 3 == 0 and age < .5 else 1, (LAMP, GREEN, BLUE, PINK)[n % 4])
        for n in range(count):
            k = (i + 2 + 6 * n) % 12
            hop = (0, 3, 5, 6, 5, 3, 0, 0, 0, 0, 0, 0)[k]
            bot(d, x + 6 + n * 17, hop, 2 if k == 6 else int(k in (0, 7)), -4 if 0 < k < 6 else -1, -4 if 0 < k < 6 else -1, eyes="happy", legs="tuck" if hop > 2 else "stand", hat=HATS[n] if count > 1 else None)
    return draw

NEED, NAP, DIZZY = (asking, 26), (asleep, 20), (dizzy, 20)
WORK = [None, (typing, 27), (seesaw, 41), (catch, 56), (rope, 71), (wave, 84)]
ALONE = [("done_1", (cheering(1), 24)), ("done_2", (cheering(2), 41)), ("done_3", (cheering(3), 58)), ("error", DIZZY), ("errors", (comforted, 42)), ("stopped", (resting, 22))]

def play(actors):
    pictures = []
    for i in range(FRAMES):
        p = Image.new("RGBA", (sum(w for _, w in actors) + GAP * (len(actors) - 1), HEIGHT)); d = ImageDraw.Draw(p); x = 0
        for draw, w in actors: draw(d, x, i); x += w + GAP
        pictures.append(p)
    return pictures

def chip(kind):
    """For the status bar, where it's as high as a letter: one bot, no small details. 18 drawn pixels at 3 each."""
    pictures = []
    for i in range(24):
        p = Image.new("RGBA", (18, HEIGHT)); d = ImageDraw.Draw(p)
        if kind == "work":
            step = i // 3 % 2
            bot(d, 3, int(i % 6 in (1, 2)), 0, step, 1 - step, (1 if i < 14 else -1 if i < 19 else 0, 0), "shut" if i in (20, 21) else "open", "left" if step else "right")
        elif kind == "need": bot(d, 3, (0, 2, 3, 2, 0, 0)[i % 6] if i < 12 else 0, 0, 1, (-4, -2)[i // 2 % 2], (0, 0), "shut" if i in (18, 19) else "wide")
        elif kind == "error": bot(d, 3 + round(swing(i / 24)), 0, 0, 2, 2, eyes="dizzy")
        elif kind == "stopped": bot(d, 3, 0, 1 + int(i > 11), 1, 1, eyes="shut" if i > 5 else "open", legs="sit")
        else: bot(d, 3, (0, 2, 4, 4, 2, 0)[i] if i < 6 else 0, int(i in (6, 7)), -3 if i < 6 else 1, -3 if i < 6 else 1, eyes="happy" if i < 16 else "shut")
        pictures.append(p.crop((0, FLOOR - 17, 18, FLOOR + 1)))
    return pictures

def scenes():
    """In the order LiveView.kt counts: needs you or not, times 0 to 5 at work, times nobody, sleeping or dizzy at the end. Then the ones where all is over.
    Next to a full row, whoever sleeps is left out, so the others stay large enough."""
    stage = []
    for need in range(2):
        for work in range(6):
            for over, end in (("", None), ("_nap", NAP), ("_error", DIZZY)):
                actors = [a for a in (NEED if need else None, WORK[work], end) if a]
                stage.append((f"bots{'_need' if need else ''}{f'_{work}' if work else ''}{over}", play(actors) if (need or work) and not (need and work > 3 and end == NAP) else None))
    return stage, [("bots_" + name, play([actor])) for name, actor in ALONE], [("bots_chip_" + kind, chip(kind)) for kind in ("work", "need", "error", "done", "stopped")]

def film(pictures, scale, to):
    with tempfile.TemporaryDirectory() as folder:
        command, steps = ["img2webp", "-min_size", "-loop", "0", "-lossless", "-m", "6"], []
        for p in pictures:                       # equal pictures in a row become one that stays longer
            if steps and steps[-1][0].tobytes() == p.tobytes(): steps[-1][1] += MS
            else: steps.append([p, MS])
        for i, (p, ms) in enumerate(steps):
            file = f"{folder}/{i}.png"; p.resize((p.width * scale, p.height * scale), Image.NEAREST).save(file)
            command += ["-d", str(ms), file]
        subprocess.run(command + ["-o", to], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return os.path.getsize(to)

if __name__ == "__main__":
    stage, alone, chips = scenes()
    every = [(n, p) for n, p in stage + alone + chips if p]
    if "--sheet" in sys.argv:
        z, step = 4, 6
        sheet = Image.new("RGB", (max(p[0].width + 4 for _, p in every) * FRAMES // step * z, sum(p[0].height + 4 for _, p in every) * z), (30, 30, 32))
        y = 0
        for _, p in every:
            for n, q in enumerate(p[::step]): b = q.resize((q.width * z, q.height * z), Image.NEAREST); sheet.paste(b, (n * (q.width + 4) * z, y), b)
            y += (p[0].height + 4) * z
        sheet.save(sys.argv[sys.argv.index("--sheet") + 1])
    elif "--look" in sys.argv:
        folder = sys.argv[sys.argv.index("--look") + 1]; os.makedirs(folder, exist_ok=True)
        for name, p in every: film(p, 5, f"{folder}/{name}.webp")
    else:
        for old in glob.glob(f"{RES}/drawable*/bots_*"): os.remove(old)
        total = 0
        for name, p in every:
            total += film(p, SCALE if "chip" not in name else 6, f"{RES}/drawable-nodpi/{name}_film.webp")
            # Android starts this one by itself, also in views that belong to the system. The .webp alone stays still.
            with open(f"{RES}/drawable/{name}.xml", "w") as file:
                file.write('<?xml version="1.0" encoding="utf-8"?>\n<!-- Written by scripts/make-bots.py. -->\n<animated-image xmlns:android="http://schemas.android.com/apk/res/android"\n'
                           f'    android:autoStart="true" android:repeatCount="infinite" android:src="@drawable/{name}_film" />\n')
        with open(f"{RES}/values/bots.xml", "w") as file:
            file.write('<?xml version="1.0" encoding="utf-8"?>\n<!-- Written by scripts/make-bots.py. The order is the one Bots in LiveView.kt counts in. -->\n<resources>\n')
            for kind, end in (("moving", ""), ("still", "_film")):
                file.write(f'    <array name="bots_{kind}">\n' + "".join(f"        <item>{f'@drawable/{n}{end}' if p else '@null'}</item>\n" for n, p in stage + alone + chips) + "    </array>\n")
            file.write("</resources>\n")
        print(f"{len(every)} scenes, {total / 1000:.0f} KB")
