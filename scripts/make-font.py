#!/usr/bin/env python3
"""Trims Google Sans for the apps. Needs fonttools. Usage: scripts/make-font.py GoogleSans[GRAD,opsz,wght].ttf
Source: https://github.com/google/fonts/tree/main/ofl/googlesans (SIL Open Font License 1.1).
The result has its own internal name, because Google Sans is a trademark and this is a modified version."""
import os, shutil, sys
from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
options = subset.Options()
options.layout_features = ["kern", "mark", "mkmk", "ccmp", "locl", "liga", "calt", "rlig", "case", "lnum", "tnum", "frac"]
options.name_IDs = [0, 1, 2, 3, 4, 5, 6, 13, 14, 256]
options.notdef_outline = True
font = TTFont(sys.argv[1])
tool = subset.Subsetter(options)
ranges = [(0x20, 0x530), (0x1E00, 0x2000), (0x2000, 0x2070), (0x20A0, 0x20D0), (0x2100, 0x2150), (0x2190, 0x2300), (0x25A0, 0x2600), (0xFB00, 0xFB05)]
tool.populate(unicodes=[c for a, b in ranges for c in range(a, b)])
tool.subset(font)
font = instancer.instantiateVariableFont(font, {"GRAD": 0, "opsz": 17})
for record in font["name"].names:
    new = {1: "Promptaway Sans", 3: "PromptawaySans", 4: "Promptaway Sans", 6: "PromptawaySans"}.get(record.nameID)
    if new: record.string = new
for path in ("web/google-sans.ttf", "android/app/src/main/res/font/google_sans.ttf"):
    font.save(os.path.join(root, path))
    print(path, os.path.getsize(os.path.join(root, path)) // 1024, "KB")
