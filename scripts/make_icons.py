"""Draws the app icons for Windows and Android from design/flowtv-mark.svg.

Needs `pip install pymupdf pillow`. Run it from the project folder after a
change of the logo. The logo inside the app is drawn by
lib/presentation/widgets/common/flow_logo.dart.
"""
import io
import re
from pathlib import Path

import pymupdf
from PIL import Image, ImageDraw

INDIGO = "#4f46e5"
SVG = Path("design/flowtv-mark.svg").read_text(encoding="utf-8")
PATHS = re.findall(r'<path d="([^"]+)"', SVG)
RES = Path("android/app/src/main/res")


def mark(size):
    svg = SVG.replace("#818cf8", "#ffffff").encode()
    page = pymupdf.open(stream=svg, filetype="svg")[0]
    zoom = size / page.rect.width
    pixels = page.get_pixmap(matrix=pymupdf.Matrix(zoom, zoom), alpha=True)
    return Image.open(io.BytesIO(pixels.tobytes("png"))).convert("RGBA").resize((size, size))


def icon(size):
    # The smallest ones have less room to spare, or nothing is left of the arrow.
    share, big = (0.76 if size <= 24 else 0.62), size * 8
    tile = Image.new("RGBA", (big, big))
    ImageDraw.Draw(tile).rounded_rectangle((0, 0, big - 1, big - 1), big * 0.22, fill=INDIGO)
    drawn = mark(round(big * share))
    tile.alpha_composite(drawn, ((big - drawn.width) // 2, (big - drawn.height) // 2))
    return tile.resize((size, size), Image.LANCZOS)


def vector(size, mark_size, color):
    """An Android vector drawable with the mark in the middle."""
    scale = mark_size / 108
    left, top = (size - 100 * scale) / 2, (size - mark_size) / 2
    paths = "\n".join(
        f'        <path android:fillColor="{color}" android:pathData="{path}" />' for path in PATHS
    )
    return f"""<?xml version="1.0" encoding="utf-8"?>
<!-- Made by scripts/make_icons.py -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="{size}dp"
    android:height="{size}dp"
    android:viewportWidth="{size}"
    android:viewportHeight="{size}">
    <group
        android:scaleX="{scale:.4f}"
        android:scaleY="{scale:.4f}"
        android:translateX="{left:.2f}"
        android:translateY="{top:.2f}">
{paths}
    </group>
</vector>
"""


sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
images = [icon(size) for size in sizes]
images[-1].save(
    "windows/runner/resources/app_icon.ico",
    sizes=[(size, size) for size in sizes],
    append_images=images[:-1],
)
for name, size in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
    icon(size).save(RES / f"mipmap-{name}/ic_launcher.png", optimize=True)
# Launchers cut a shape out of 108, and only a circle of 66 in the middle is safe.
write = lambda name, text: (RES / name).write_text(text, encoding="utf-8", newline="\n")
write("drawable/ic_launcher_foreground.xml", vector(108, 46, "#FFFFFF"))
write("drawable/launch_mark.xml", vector(96, 72, "#818CF8"))
