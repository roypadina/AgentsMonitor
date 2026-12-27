#!/usr/bin/env python3
"""Makes src/App/Assets/AppIcon.ico from the Mac app's icon. Run it on a Mac (sips scales) after the icon changed. No packages."""
import pathlib
import struct
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
mac = root / "AgentsMonitor/Assets.xcassets/AppIcon.appiconset"
# The Mac has a drawing of its own for these; the others are scaled down from the next larger one.
sources = {16: "icon_16x16.png", 20: "icon_128x128.png", 24: "icon_128x128.png", 32: "icon_32x32.png", 48: "icon_128x128.png", 256: "icon_256x256.png"}

pictures = []
with tempfile.TemporaryDirectory() as folder:
    for size, name in sources.items():
        out = pathlib.Path(folder) / f"{size}.png"
        subprocess.run(["sips", "-z", str(size), str(size), mac / name, "--out", out], check=True, stdout=subprocess.DEVNULL)
        pictures.append((size, out.read_bytes()))

offset = 6 + 16 * len(pictures)
head = struct.pack("<HHH", 0, 1, len(pictures))
for size, png in pictures:
    head += struct.pack("<BBBBHHII", size % 256, size % 256, 0, 0, 1, 32, len(png), offset)
    offset += len(png)
target = root / "windows/src/App/Assets/AppIcon.ico"
target.write_bytes(head + b"".join(png for _, png in pictures))
print(target.relative_to(root), target.stat().st_size, "bytes")
