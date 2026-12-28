"""Makes the fonts that statements embed. Needed again only when a font changes.

Usage: python scripts/pdf-fonts.py <Noto Sans SC variable font>   (needs fonttools)

A PDF cannot ask for tabular figures, so here the digits already are. Noto Sans
SC keeps the 6,763 characters of GB 2312 and Chinese punctuation, which makes it
small enough to ship. Public Sans covers everything else.
"""

import sys
from pathlib import Path

from fontTools.subset import Options, Subsetter
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

FONTS = Path("apps/mobile/assets/fonts")


def reduce(font, characters, target):
    options = Options(layout_features=[], hinting=False, notdef_outline=True, name_IDs=[0, 1, 2, 5, 6, 13, 14])
    subsetter = Subsetter(options)
    subsetter.populate(unicodes=characters)
    subsetter.subset(font)
    font.save(target)
    print(target, target.stat().st_size // 1024, "KB")


for weight in ("400Regular", "600SemiBold"):
    font = TTFont(FONTS / f"PublicSans_{weight}.ttf")
    features = font["GSUB"].table.FeatureList.FeatureRecord
    lookups = {i for f in features if f.FeatureTag == "tnum" for i in f.Feature.LookupListIndex}
    tabular = {}
    for i in lookups:
        for table in font["GSUB"].table.LookupList.Lookup[i].SubTable:
            tabular.update(getattr(table, "ExtSubTable", table).mapping)
    for table in font["cmap"].tables:
        for code, glyph in table.cmap.items():
            table.cmap[code] = tabular.get(glyph, glyph)
    widths = {font["hmtx"][font.getBestCmap()[ord(d)]][0] for d in "0123456789"}
    assert len(widths) == 1, widths
    reduce(font, [*range(0x20, 0x17F), 0x2013, 0x2019], FONTS / f"PublicSansTabular_{weight}.ttf")

chinese = instantiateVariableFont(TTFont(sys.argv[1]), {"wght": 400})
chinese["name"].setName("NotoSansSC-Regular", 6, 3, 1, 0x409)
characters = {ord(bytes([a, b]).decode("gb2312", "ignore") or " ") for a in range(0xA1, 0xF8) for b in range(0xA1, 0xFF)}
wanted = {c for c in characters if c >= 0x2E80} | {*range(0x3000, 0x3020), *range(0xFF01, 0xFF5F), 0x2014, 0x2018, 0x2019, 0x201C, 0x201D, 0x2026}
reduce(chinese, wanted, FONTS / "NotoSansSC_400Regular.ttf")
