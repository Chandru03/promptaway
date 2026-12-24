#!/usr/bin/env python3
"""Draws Pinch, our own crab, for the iPhone: in the Dynamic Island, on the Lock Screen, in the widgets and around the island inside the app.
Needs Pillow and fonttools. Writes ios-app/Shared/Crabs. With --look <folder> it only makes one moving picture (GIF) and one overview per scene.

iOS lets nothing move by itself in a widget or Live Activity, except a running time. So every picture is a letter of a font, and a time shown in that font
is a film. One time changes once a second. For more pictures a second, several run a little apart and each is seen only for its moment: see Film.swift.

A scene is a strip of 170 by 22 dots. The small island shows only its two ends, with the camera over the middle, so whatever matters happens at an end."""
import io, math, os, shutil, sys
from PIL import Image, ImageChops, ImageDraw, ImageFilter
from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTCollection, TTFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "ios-app/Shared/Crabs")
WIDE, HIGH, FLOOR = 170, 22, 21
RATE, LOOP = 8, 12                 # pictures a second, and seconds until it starts again. LOOP is even and divides 60.
FRAMES, UNIT, SPACE = RATE * LOOP, 40, 2     # UNIT: a dot in the font's own measure. SPACE: dots left free before each picture, so that the minutes beside it never show.

# ---- Pinch, facing right. '#' is lit, '.' is cut out, a space is nothing.
SHELL = ["   ########   ",
         " ############ ",
         "##############",
         "####..#..#####",
         "####..#..#####",
         "##############",
         "####..#..#####",
         " ###..#..#### ",
         "   ########   "]
LEGS = {"a": [" #  #    #  # ", "#   #    #   #"], "b": ["  # #    # #  ", "  #  #  #  #  "], "stand": [" # #      # # ", "#  #      #  #"],
        "tuck": ["  ##      ##  "], "kick": ["#  # #  # #  #", " #  #    #  # "], "sit": ["###        ###"]}
CLAW = [" ###", "##  ", "#  #", "####", " ## "]
CLAW_UP = ["#  #", "#  #", "## #", "####", " ## "]
LAPTOP = {"open": ["########", "#......#", "#.##.#.#", "#......#", "#.#.##.#", "########", "##########"], "shut": ["#########", "#########"],
          "flat": ["########", "#......#", "#.##.#.#", "#......#", "#.#.##.#", "########", "##########"]}
GLYPHS = {"z": ["####", "  # ", " #  ", "####"], "?": [" ### ", "## ##", "   ##", "  ## ", "  ## ", "     ", "  ## "]}

def art(rows, flip=False):
    p = Image.new("LA", (max(map(len, rows)), len(rows)))
    for y, row in enumerate(rows):
        for x, c in enumerate(row):
            if c != " ": p.putpixel((x, y), (255 if c == "#" else 0, 255))
    return p.transpose(Image.FLIP_LEFT_RIGHT) if flip else p

def stamp(page, p, x, y, halo=True):
    """Puts a drawing on the strip, with a dark line around it so that what overlaps stays readable."""
    x, y = round(x), round(y)
    if halo:
        big = Image.new("L", (p.width + 2, p.height + 2)); big.paste(p.getchannel("A"), (1, 1))
        page.paste(0, (x - 1, y - 1), big.filter(ImageFilter.MaxFilter(3)))
    page.paste(p.getchannel("L"), (x, y), p.getchannel("A"))

def crab(page, x, lift=0, face=1, eyes="open", legs="stand", left="down", right="down", holds=None, squash=0, over=False, look=1):
    """x is the left edge of the shell, 14 wide. Claws reach 3 further on each side, and a laptop 10 further in front."""
    w, h = 36, 20
    p = Image.new("LA", (w, h)); base = h - 1; ox = 9
    foot = LEGS[legs]; shell = [r for i, r in enumerate(SHELL) if not (squash and i == 1) and not (squash > 1 and i == 5)]
    top = base - len(foot) - len(shell) + 1
    put = lambda rows, a, b, f=False: p.paste(art(rows, f), (a, b), art(rows, f).getchannel("A"))
    put(foot, ox, base - len(foot) + 1)
    # Eyes on stalks, a little apart. The pupils look where it goes.
    d = ImageDraw.Draw(p); lit, cut = (255, 255), (0, 255)
    for e in (1, 9):
        a, b = ox + e, top - 4 + (squash > 1)
        d.line((a + 1 + (e < 5), b + 3, a + 1 + (e < 5), b + 5), fill=lit)
        if eyes == "shut": d.line((a, b + 2, a + 3, b + 2), fill=lit)
        elif eyes == "happy": d.point([(a, b + 2), (a + 1, b + 1), (a + 2, b + 1), (a + 3, b + 2)], fill=lit)
        elif eyes == "dizzy": d.point([(a, b), (a + 2, b), (a + 1, b + 1), (a, b + 2), (a + 2, b + 2)], fill=lit)
        else:
            d.rectangle((a, b + (eyes == "sad"), a + 3, b + 2), fill=lit)
            if eyes == "sad": d.line((a + 1, b + 2, a + 2, b + 2), fill=cut)
            else: d.line((a + 1 + (look > 0), b + 1, a + 2, b + 1), fill=cut)
    put(shell, ox, top)
    for side, arm in ((0, left), (1, right)):
        a = ox + 13 if side else ox - 3
        if arm == "up": put(CLAW_UP, a, top - 3, bool(side))
        elif arm == "mid": put(CLAW, a, top + 1, not side)
        elif arm == "down": put(CLAW, a, top + 4, not side)
    if holds: put(LAPTOP[holds], ox + 14, top + 1)
    if face < 0: p = p.transpose(Image.FLIP_LEFT_RIGHT); shift = w - ox - 14
    else: shift = ox
    if over: p = p.transpose(Image.FLIP_TOP_BOTTOM); return stamp(page, p.crop((0, 0, w, h)), x - shift, FLOOR - 13 - lift)
    stamp(page, p, x - shift, FLOOR - h + 1 - lift)

def drops(page, x, y, i, both=True):
    """Tears that jump out to both sides."""
    d = ImageDraw.Draw(page)
    for n in range(4):
        k = (i + n * 2) % 8; side = -1 if n % 2 else 1
        if k < 6: a, b = x + side * (3 + k), y - (0, 2, 3, 2, 0, -3)[k]; d.rectangle((a, b, a + (k < 3), b + 1), fill=255)

def star(page, x, y, big):
    d = ImageDraw.Draw(page); x, y = round(x), round(y)
    d.point([(x, y)] if not big else [(x, y - 1), (x - 1, y), (x, y), (x + 1, y), (x, y + 1)], fill=255)

def puff(page, x, k):
    """Dust from quick feet, 0 to 3."""
    d = ImageDraw.Draw(page)
    for n in range(3 - k // 2): d.point([(round(x) - n * 3 - k, FLOOR - n - k // 2), (round(x) - n * 3 - k - 1, FLOOR - n)], fill=255)

def speed(page, x, face):
    d = ImageDraw.Draw(page)
    for y, a, b in ((9, 6, 15), (13, 4, 18), (17, 7, 13)): d.line((round(x) + (7 - face * (7 + a)), y, round(x) + (7 - face * (7 + b)), y), fill=255)

def ease(p): p = max(0, min(1, p)); return p * p * (3 - 2 * p)
def path(t, keys):
    """Where something is at a time, from (time, place) pairs."""
    for (a, x), (b, y) in zip(keys, keys[1:]):
        if t < b: return x + (y - x) * ((t - a) / (b - a))
    return keys[-1][1]

def runner(page, t, keys, i, holds="open", eyes="open", **more):
    """Runs along a path, turns by itself and leaves speed lines when it dashes."""
    x, then = path(t, keys), path(t + .06, keys)
    pace = (then - x) / .06; face = more.pop("face", 1 if pace >= 0 else -1)
    if abs(pace) > 60: speed(page, x, face)
    elif abs(pace) > 3 and i % 4 < 3: puff(page, x if face > 0 else x + 14, i % 4) if face > 0 else None
    crab(page, x, lift=(0, 1, 0, 1)[i % 4] if abs(pace) > 3 else 0, face=face, eyes=eyes, legs=("a", "b")[i % 2] if abs(pace) > 3 else "stand",
         left=("mid", "down")[i // 2 % 2], right="mid" if holds else "down", holds=holds, **more)

# ---- The scenes. Each draws picture i, at time t in seconds.

def run(page, i, t):
    """One at work: trots with its laptop, dashes past the camera, and back."""
    runner(page, t, [(0, 3), (2.4, 10), (3.1, 133), (5.6, 143), (6, 150), (6.4, 153), (8.8, 145), (9.5, 24), (11.6, 14), (12, 3)], i, face=1 if t < 6 else -1, look=1)

def chase(page, i, t):
    """Two at work: one runs behind the other, they crash, one cries, the other dashes off, and then both run again."""
    if t < 3.75:
        runner(page, t, [(0, 22), (1.4, 26), (2.1, 142), (3.3, 150), (4, 150)], i, face=1 if t < 2.9 else -1, eyes="open")
        if t >= 1: runner(page, t, [(1, -30), (2.2, 8), (2.8, 30), (3.75, 134)], i, holds=None, face=1, eyes="happy")
    elif t < 4.5:                                     # crash: both fly up, the laptop too
        k = i - 30; up = (2, 5, 6, 5, 3, 0)[min(k, 5)]
        crab(page, 154, up, -1, "dizzy", "kick", "up", "up"); crab(page, 134 - k, up, 1, "dizzy", "kick", "up", "up")
        if k < 3:
            for a in range(8): star(page, 151 + 9 * math.cos(a * math.pi / 4) * (1 + k / 2), 10 + 6 * math.sin(a * math.pi / 4) * (1 + k / 2), k == 0)
    elif t < 8:
        crab(page, 154, 0, -1, "sad", "sit", "mid", "mid", squash=1 + i // 4 % 2); drops(page, 160, 7, i)
        if t < 5.6:                                   # the other one sees stars, then looks at the time and dashes
            crab(page, 128, 0, 1, "dizzy", "stand", squash=1)
            for n in range(3): a = i / 5 + n * 2.1; star(page, 135 + 9 * math.cos(a), 4 + 2 * math.sin(a), math.sin(a) > 0)
        else: runner(page, t, [(5.6, 128), (6, 126), (6.9, 12), (8, 6)], i, face=-1 if t < 7.4 else 1)
    else:                                             # it waves, the other one wipes its tears and comes after it
        a = path(t, [(8, 6), (9.8, 6), (12, 22)])
        if t < 9.8: crab(page, 6, (0, 2, 2, 0)[i % 4], 1, "happy", "stand", "down", ("up", "mid")[i // 2 % 2])
        else: runner(page, t, [(9.8, 6), (12, 22)], i, face=1)
        if t < 9: crab(page, 154, 0, -1, "open" if i % 6 else "shut", "stand", look=1)
        elif t < 10.9: runner(page, t, [(9, 154), (9.5, 146), (10.4, 24), (10.9, -30)], i, holds=None, face=-1, eyes="happy")

def relay(page, i, t):
    """Three at work: the laptop goes from one to the next like a baton."""
    legs = [(0, 4), (4, 8), (8, 12)]; stops = [2, 150]
    # The carrier takes 4 seconds: trots, dashes, hands over. The three swap places, so after three legs everyone is back.
    n = int(t // 4); k = t - n * 4; there = n % 2 == 0
    if n < 2:
        a, b, f = (4, 128, 1) if there else (152, 22, -1)
        if k < 3: runner(page, k, [(0, a), (1.3, a + 6 * f), (2.1, b - 4 * f), (3, b)], i, face=f)
        else: crab(page, b, 0, f, "happy", "stand", "mid", "mid", holds="open" if k < 3.3 else None)
        w = 152 if there else -2                       # waits, hops, then takes it
        crab(page, w, 0 if k > 3 else (0, 2, 3, 1)[i % 4] if k > 1.6 else 0, -f, "happy" if k > 1.6 else "open", "tuck" if k > 1.6 and i % 4 in (1, 2) else "stand", "down", "mid" if k > 2.6 else "up" if k > 1.6 and i // 2 % 2 else "down", holds="open" if k >= 3.3 else None)
        if there: crab(page, 2 if k > 2 else path(k, [(1.4, -24), (2, 2)]), 0, 1, "open", ("a", "b")[i % 2] if 1.4 < k < 2 else "stand")
    else:                                             # all three do a lap of honour
        for m, at in enumerate((0, .45, .9)):
            if k > at: runner(page, k - at, [(0, -2 if m == 0 else -24), (.9, 14), (1.7, 140), (2.3, 200)], i + m, holds="open" if m == 0 else None, face=1, eyes="happy")
        if k > 3.2: crab(page, path(k, [(3.2, -26), (4, 4)]), i % 2, 1, "open", ("a", "b")[i % 2], "mid", "mid", holds="open")

def pile(page, i, t):
    """Four or more: the first one stops, everyone runs into it and lands on one heap, which falls apart again."""
    if t < 4.6:
        runner(page, t, [(0, 4), (1.4, 14), (2.2, 146), (2.6, 150)], i, face=1) if t < 2.6 else crab(page, 150, 0, 1, "shut" if 2.9 < t < 3.2 else "open", "stand", "mid", "mid", squash=int(t > 3))
        for n, start in enumerate((1.2, 1.9, 2.5)):
            hit = start + 1.9 + n * .1
            if start < t < hit: runner(page, t, [(start, -24), (start + .9, 12), (hit, 128)], i + n, holds=None, face=1, eyes="happy")
            elif t >= hit:
                k = t - hit; x, up = ((134, 0), (141, 7), (128, 6))[n]
                crab(page, x, up + (4 if k < .15 else 1 if k < .3 else 0), 1, "dizzy", "kick" if up else "sit", "up" if n else "down", "up" if n else "down", squash=1)
    elif t < 6.4:
        shake = (0, 1, 0, -1)[i % 4] if t > 5.5 else 0
        crab(page, 150 + shake, 0, 1, "sad", "sit", "mid", "mid", squash=1)
        for n, (x, up) in enumerate(((134, 0), (141, 7), (128, 6))): crab(page, x - shake, up, 1 if n != 1 else -1, "dizzy" if t < 5.5 else "open", "kick" if up else "sit", "up" if up and i // 2 % 2 else "down", squash=1)
        if t < 5.5:
            for n in range(3): a = i / 5 + n * 2.1; star(page, 146 + 14 * math.cos(a), 2 + 1.5 * math.sin(a), math.sin(a) > 0)
    else:                                             # and off they go, one after the other
        for n, (x, start) in enumerate(((128, 6.4), (134, 7), (141, 7.6), (150, 8.4))):
            if t < start: crab(page, x, 0, -1, "open", "stand", "down", "down")
            elif t < start + 2.6: runner(page, t, [(start, x), (start + .3, x - 4), (start + 1.3, 18), (start + 2.6, -30)], i + n, holds="open" if n == 3 else None, face=-1, eyes="happy")
        if t > 11.2: crab(page, path(t, [(11.2, -20), (12, 4)]), i % 2, 1, "open", ("a", "b")[i % 2], "mid", "mid", holds="open")

def asks(page, x, i):
    """Pinch with a question mark on its head, waving. It keeps its feet down, because the mark needs all the room above it."""
    k = i % 24
    crab(page, x, 0, 1, "shut" if k in (18, 19) else "open", "stand", "up" if k < 12 and k // 2 % 2 else "mid", "up" if k < 12 and k // 2 % 2 == 0 else "mid", squash=int(k % 8 == 7), look=0)
    stamp(page, art(GLYPHS["?"]), x + 5, int(k % 8 == 7))

def need(page, i, t):
    """Someone has to answer: it has left the laptop and asks."""
    asks(page, 4, i)
    stamp(page, art(LAPTOP["flat"]), 152, 14)
    if i % 8 < 4: ImageDraw.Draw(page).line((157, 16, 157, 17), fill=255)
    for n in range(3):                                # the way it came
        if i // 8 % 4 > n: ImageDraw.Draw(page).rectangle((60 + n * 28, 19, 66 + n * 28, 19), fill=255)

def done(page, i, t):
    """All done: shuts the laptop, jumps for joy, with confetti."""
    for n in range(26):
        age = (i / FRAMES * (2 + n % 2) + n * .37) % 1
        star(page, (n * 29 + 7) % WIDE + 2 * math.sin(age * 9 + n), age * 23, n % 3 == 0 and age < .6)
    for n, (x, f) in enumerate(((3, 1), (76, 1), (150, -1))):
        k = (i + 4 * n) % 12; hop = (0, 3, 5, 6, 5, 3, 0, 0, 0, 0, 0, 0)[k]
        crab(page, x, min(hop, 5), f, "happy", "tuck" if hop > 2 else "stand", "up" if hop else "mid", "up" if hop else "mid", squash=int(k in (0, 6)))
        if hop == 0: stamp(page, art(LAPTOP["shut"]), x + (17 if f > 0 else -11), 19)

def error(page, i, t):
    """An error: on its back, legs in the air, beside a smoking laptop."""
    sway = (0, 1, 1, 0, -1, -1)[i // 2 % 6]
    crab(page, 4 + sway, 0, 1, "dizzy", ("kick", "stand")[i // 2 % 2], "mid", "mid", over=True)
    stamp(page, art(LAPTOP["flat"]), 23, 14)
    d = ImageDraw.Draw(page)
    for n in range(4):
        age = (i / 24 + n / 4) % 1; r = 1 + round(age * 2); a, b = 27 + 3 * math.sin(age * 6 + n), 12 - age * 12
        d.rectangle((round(a), round(b), round(a) + r, round(b) + r), fill=255)
    for n in range(5):                                # keys that flew off
        d.rectangle((58 + n * 23, 18 + n % 2, 60 + n * 23, 20 + n % 2), fill=255)

def rest(page, i, t):
    """Stopped, or nothing to do: asleep on its laptop."""
    crab(page, 4, 0, 1, "shut", "sit", "down", "down", squash=1 + (i // 12 % 2))
    stamp(page, art(LAPTOP["shut"]), 21, 19)
    for n in range(3):
        age = (i / 32 + n / 3) % 1
        if age < .85: stamp(page, art(GLYPHS["z"]), 19 + age * 10 + (n % 2) * 2, 13 - age * 13, halo=False)

def trot(page, i, t):
    """For the smallest island: runs on the spot, looks round and types."""
    crab(page, 3, (0, 1, 0, 1)[i % 4], 1, "shut" if i % 48 in (40, 41) else "open", ("a", "b")[i % 2], ("mid", "down")[i // 2 % 2], "mid", holds="open", look=0 if 20 < i % 48 < 30 else 1)

SCENES = [run, chase, relay, pile, need, done, error, rest, trot]
def film(scene):
    pictures = []
    for i in range(FRAMES): p = Image.new("L", (WIDE, HIGH)); scene(p, i, i / RATE); pictures.append(p)
    return pictures

# ---- Pictures into letters

def outline(p, pen):
    """Walks around every lit area, so that neighbouring dots leave no seams. Lit stays on the right hand, which also makes holes holes."""
    w, h = p.size; px = p.load(); lit = lambda x, y: 0 <= x < w and 0 <= y < h and px[x, y] > 127
    edges = {}
    for y in range(h):
        for x in range(w):
            if not lit(x, y): continue
            for there, a, b in ((lit(x, y - 1), (x, y), (x + 1, y)), (lit(x + 1, y), (x + 1, y), (x + 1, y + 1)), (lit(x, y + 1), (x + 1, y + 1), (x, y + 1)), (lit(x - 1, y), (x, y + 1), (x, y))):
                if not there: edges.setdefault(a, []).append(b)
    while edges:
        start = at = next(iter(edges)); way = None; points = []
        while True:
            ends = edges[at]
            # Where two areas touch at a corner, turn right and stay on this one.
            to = ends[0] if len(ends) == 1 or way is None else min(ends, key=lambda e: 0 if (e[0] - at[0], e[1] - at[1]) == (-way[1], way[0]) else 1)
            ends.remove(to)
            if not ends: del edges[at]
            step = (to[0] - at[0], to[1] - at[1])
            if step != way: points.append(at)
            way, at = step, to
            if at == start: break
        # The first point is only a corner if the walk turned there.
        if len(points) > 1 and (points[0][0] == points[-1][0] == points[1][0] or points[0][1] == points[-1][1] == points[1][1]): points.pop(0)
        pen.moveTo(((points[0][0] + SPACE) * UNIT, (h - points[0][1]) * UNIT))
        for a, b in points[1:]: pen.lineTo(((a + SPACE) * UNIT, (h - b) * UNIT))
        pen.closePath()

def corners(pen):
    """A lone point in two corners. They show nothing, but give each letter the full size. SwiftUI measures one of them, and draws nothing at all if that one is empty."""
    for x, y in ((0, 0), ((WIDE + SPACE) * UNIT, HIGH * UNIT)): pen.moveTo((x, y)); pen.closePath()

DIGITS = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
def font(name, letters):
    """letters: what to draw for each second from 00 to 59, or nothing. A single digit and the colon have no width."""
    glyphs, names = {}, {}
    empty = TTGlyphPen(None).glyph()
    for g in [".notdef", "space", "ellipsis", "colon", "blank"] + DIGITS: glyphs[g] = (empty, 0)
    pen = TTGlyphPen(None); corners(pen); glyphs["blank"] = (pen.glyph(), (WIDE + SPACE) * UNIT)
    drawn, use = {}, []
    for p in letters:
        if p is None: use.append("blank"); continue
        key = p.tobytes()
        if key not in drawn: pen = TTGlyphPen(None); corners(pen); outline(p, pen); drawn[key] = f"f{len(drawn)}"; glyphs[drawn[key]] = (pen.glyph(), (WIDE + SPACE) * UNIT)
        use.append(drawn[key])
    b = FontBuilder(1000, isTTF=True); b.setupGlyphOrder(list(glyphs))
    b.setupCharacterMap({32: "space", 0xA0: "space", 0x2026: "ellipsis", 58: "colon", **{48 + n: d for n, d in enumerate(DIGITS)}})
    b.setupGlyf({g: v[0] for g, v in glyphs.items()}); b.setupHorizontalMetrics({g: (v[1], getattr(v[0], "xMin", 0) or 0) for g, v in glyphs.items()})
    up = HIGH * UNIT
    b.setupHorizontalHeader(ascent=up, descent=0); b.setupOS2(sTypoAscender=up, sTypoDescender=0, sTypoLineGap=0, usWinAscent=up, usWinDescent=0)
    b.setupNameTable({"familyName": name, "styleName": "Regular", "uniqueFontIdentifier": name, "fullName": name, "psName": name}); b.setupPost()
    rules = "\n".join(f"  sub {DIGITS[n // 10]} {DIGITS[n % 10]} by {g};" for n, g in enumerate(use))
    # Two digits become a picture. From ten minutes on, the minutes do too, so Film.swift aligns the text to its end and cuts them off. SwiftUI draws nothing if the rule names the colon.
    addOpenTypeFeaturesFromString(b.font, f"feature liga {{\n{rules}\n}} liga;")
    b.font["head"].created = b.font["head"].modified = 3786825600        # so that the same drawing gives the same file
    b.font.recalcTimestamp = False
    return b.font

def write():
    shutil.rmtree(OUT, ignore_errors=True); os.makedirs(OUT); total = 0
    for scene in SCENES:
        pictures, name = film(scene), scene.__name__
        pack = TTCollection()
        # Two seconds' worth of times run side by side. Each has a picture for every other second of its own and is empty between.
        for part in range(2 * RATE): pack.fonts.append(font(f"Pinch-{name}-{part}", [None if s % 2 else pictures[(s * RATE + part) % FRAMES] for s in range(60)]))
        pack.save(f"{OUT}/pinch-{name}.ttc"); total += os.path.getsize(f"{OUT}/pinch-{name}.ttc")
    shutter = Image.new("L", (WIDE, HIGH), 255)
    font("Pinch-shutter", [None if s % 2 else shutter for s in range(60)]).save(f"{OUT}/pinch-shutter.ttf")
    # Single poses for the crab that runs around the island inside the app: 34 by 22 dots each, side by side, lit dots only.
    poses = [lambda p, i: crab(p, 9, i % 2, 1, "open", ("a", "b")[i % 2], ("mid", "down")[i // 2 % 2], "mid", holds="open")] * 4 \
          + [lambda p, i: crab(p, 9, i % 2, 1, "happy", ("a", "b")[i % 2], ("mid", "down")[i // 2 % 2], "mid")] * 4 \
          + [lambda p, i: crab(p, 9, 2, 1, "dizzy", "kick", "up", "up")] + [lambda p, i: crab(p, 9, 0, 1, "dizzy", "stand", squash=1)] * 1 \
          + [lambda p, i: (crab(p, 9, 0, 1, "sad", "sit", "mid", "mid", squash=1 + i // 2 % 2), drops(p, 16, 7, i * 2))] * 4 \
          + [lambda p, i: asks(p, 9, i % 2 * 2)] * 2
    strip = Image.new("LA", (34 * len(poses), HIGH))
    for n, pose in enumerate(poses): p = Image.new("L", (34, HIGH)); pose(p, n % 4 if n not in (14, 15) else n); strip.paste(Image.merge("LA", (Image.new("L", p.size, 255), p)), (34 * n, 0))
    strip.save(f"{OUT}/pinch-poses.png", optimize=True)
    print(f"{len(SCENES)} scenes, {total / 1000:.0f} KB")

def look(folder):
    os.makedirs(folder, exist_ok=True)
    for scene in SCENES:
        pictures, z = film(scene), 5
        big = [p.resize((WIDE * z, HIGH * z), Image.NEAREST) for p in pictures]
        big[0].save(f"{folder}/{scene.__name__}.gif", save_all=True, append_images=big[1:], duration=1000 // RATE, loop=0)
        shown = pictures[::4]; sheet = Image.new("L", (2 * WIDE * 3 + 12, 12 * (HIGH * 3 + 4)), 90)
        for n, p in enumerate(shown): sheet.paste(p.resize((WIDE * 3, HIGH * 3), Image.NEAREST), (n // 12 * (WIDE * 3 + 12), n % 12 * (HIGH * 3 + 4)))
        sheet.save(f"{folder}/{scene.__name__}.png")

if __name__ == "__main__":
    look(sys.argv[sys.argv.index("--look") + 1]) if "--look" in sys.argv else write()
