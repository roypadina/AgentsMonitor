#!/usr/bin/env python3
"""Lays the Mac's pictures beside the Windows ones: sheet.py <mac folder> <windows folder> <out folder>.

Pictures are <name>-light.png and <name>-dark.png. One sheet <out>/<name>.png per name that both sides have: Mac left, Windows right,
light row over dark row. Names on one side only are printed and written to <out>/one-side.txt.
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

THEMES = {"light": ((236, 236, 236), (0, 0, 0)), "dark": ((24, 24, 24), (255, 255, 255))}
GAP, LABEL = 24, 36


def pictures(folder):
    found = {}
    for path in Path(folder).glob("*.png"):
        name, _, theme = path.stem.rpartition("-")
        if name and theme in THEMES:
            found.setdefault(name, {})[theme] = path
    return found


def row(name, theme, sides, font):
    back, ink = THEMES[theme]
    images = [(side, Image.open(path).convert("RGBA") if path else None) for side, path in sides]
    height = min(image.height for _, image in images if image)
    cells = []
    for side, image in images:
        if image:
            label = f"{side}  {name} {theme}  {image.width}x{image.height}"
            image = image.resize((max(1, round(image.width * height / image.height)), height), Image.LANCZOS)
        else:
            label = f"{side}  {name} {theme}  missing"
        width = max(image.width if image else 0, round(font.getlength(label)))
        cell = Image.new("RGB", (width, LABEL + height), back)
        ImageDraw.Draw(cell).text((0, 4), label, fill=ink, font=font)
        if image:
            cell.paste(image, (0, LABEL), image)
        cells.append(cell)
    line = Image.new("RGB", (sum(c.width for c in cells) + 3 * GAP, LABEL + height + 2 * GAP), back)
    x = GAP
    for cell in cells:
        line.paste(cell, (x, GAP))
        x += cell.width + GAP
    return line


def main(mac, windows, out):
    left, right = pictures(mac), pictures(windows)
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    font = ImageFont.load_default(20)
    both = sorted(left.keys() & right.keys())
    for name in both:
        rows = [row(name, theme, [("Mac", left[name].get(theme)), ("Windows", right[name].get(theme))], font)
                for theme in THEMES if theme in left[name] or theme in right[name]]
        sheet = Image.new("RGB", (max(r.width for r in rows), sum(r.height for r in rows)), (128, 128, 128))
        y = 0
        for r in rows:
            sheet.paste(r, (0, y))
            y += r.height
        sheet.save(out / f"{name}.png")
    alone = [f"Mac only: {n}" for n in sorted(left.keys() - right.keys())] + [f"Windows only: {n}" for n in sorted(right.keys() - left.keys())]
    (out / "one-side.txt").write_text("".join(f"{line}\n" for line in alone))
    print(*alone, f"{len(both)} sheets in {out}", sep="\n")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
