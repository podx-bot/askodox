"""Pictures that people send are opened carefully (full audit, owner 2026-12-28).

A tiny file can unpack to gigabytes, and rare picture formats have known holes in the reader. Phones send JPEG, PNG,
WebP (and GIF); nothing else is opened, and nothing above 120 million points. Set once for the whole server, so every
place that opens a picture is covered, also one written tomorrow.
"""
from __future__ import annotations

OPENED = ("JPEG", "PNG", "WEBP", "GIF", "MPO")
POINTS = 60_000_000  # Pillow refuses above twice this: a 108-megapixel phone photo still goes through


def install() -> None:
    from PIL import Image

    Image.init()
    Image.ID[:] = [name for name in Image.ID if name in OPENED]
    Image.MAX_IMAGE_PIXELS = POINTS
