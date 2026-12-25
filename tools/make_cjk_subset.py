#!/usr/bin/env python3
"""Regenerate the embedded Noto Sans CJK SC subset (base64 WOFF2)
in shell/main.gd and shell/builtin_test/test_main.gd.

Collects every non-ASCII character used in the shell UI strings plus
printable ASCII, subsets the system Noto Sans CJK SC face, and
rewrites the _CJK_FONT_B64_PARTS arrays in place. Run after adding
new Chinese UI text, otherwise new glyphs render as tofu/invisible.
"""
import base64, io, pathlib, re, string, sys
from fontTools import subset
from fontTools.ttLib import TTFont, TTCollection

ROOT = pathlib.Path(__file__).resolve().parent.parent
TARGETS = [ROOT/"shell/main.gd", ROOT/"shell/builtin_test/test_main.gd"]
TTC = "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"

chars = set(string.printable.strip())
for p in TARGETS:
    for line in p.read_text().splitlines():
        if line.strip().startswith('"') and len(line.strip()) > 90:
            continue  # existing base64 payload
        chars.update(c for c in line if ord(c) > 127)
# readme filename/body + diagnostics wording safety margin
chars.update("放game.pck到这里说明诊断路径文件列表字节个空打不开")
text = "".join(sorted(chars))
print(f"glyphs: {len(text)}")

ttc = TTCollection(TTC)
font = None
for f in ttc.fonts:
    name = f["name"].getDebugName(4) or ""
    if "SC" in name:
        font = f
        break
assert font is not None, "Noto Sans CJK SC face not found"

opts = subset.Options(flavor="woff2", layout_features="*",
                      name_IDs="*", notdef_outline=True)
ss = subset.Subsetter(opts)
ss.populate(text=text)
ss.subset(font)
buf = io.BytesIO()
font.flavor = "woff2"
font.save(buf)
b64 = base64.b64encode(buf.getvalue()).decode()
parts = [b64[i:i+96] for i in range(0, len(b64), 96)]
block = "const _CJK_FONT_B64_PARTS := [\n" + "".join(
    f'\t"{p}",\n' for p in parts) + "]"
for p in TARGETS:
    s = p.read_text()
    s2, n = re.subn(r"const _CJK_FONT_B64_PARTS := \[.*?\n\]",
                    block.replace("\\", "\\\\"), s, count=1, flags=re.S)
    assert n == 1, p
    p.write_text(s2)
    print(f"patched {p.relative_to(ROOT)} woff2={len(buf.getvalue())}B")
