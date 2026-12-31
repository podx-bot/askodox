"""An ordinary photo of a thing for sale -> the same photo in good light, in a tidy place (owner 2026-12-31: "whoever puts up an
ordinary photo, it must become clean and well lit by itself").

THE THING ITSELF IS NEVER CHANGED: a buyer must get what the photo shows. The picture AI is told exactly what may change
(``NEAT``), the owner sees before and after side by side, and only his yes puts the new one up.
``light_only`` = the free way by code (light, colour, sharpness): when there is no picture AI, or today's free ones are used up.
"""
from __future__ import annotations

import io
from typing import Any, Optional, Tuple

NEAT = (
    'This is a small shop\'s own photo of {name}, for its ordering page. Give the same photo good light and a tidy place. '
    "KEEP THE THING FOR SALE EXACTLY AS IT IS: the same pieces, the same count and amount, the same shape, colour, pattern, size, garnish, "
    "plate or packet; nothing added to it, nothing taken away, not fresher, fuller or bigger than it is; every word printed on a packet "
    "stays the same. Only this may change: soft daylight from one side instead of flash or tube light, true colours, a sharp picture, a "
    "straight and centred frame with room around it, and what stands behind it: {place}, softly out of focus, with no other goods. "
    "No text, no logo, no price, no people, no hands."
)
_PLACES = {"clothing": "a clean plain pale wooden table", "jewellery": "a clean plain dark cloth", "meat_fish": "a clean plain light stone counter",
           "restaurant": "a clean plain dark wooden table", "bakery": "a clean plain pale wooden table"}


def prompt(name: str, template: str = "", wish: str = "") -> str:
    """``wish`` = the owner's own words after సరిచెయ్యి ("a white table"): about light and place only, the thing stays as it is."""
    clean = " ".join(str(name or "").replace('"', " ").split())[:80]
    out = NEAT.format(name=f'"{clean}"' if clean else "a thing it sells", place=_PLACES.get(template, "a clean plain wooden or stone counter"))
    said = " ".join(str(wish or "").replace('"', " ").split())[:200]
    if said:
        out += f' The shop owner also says, about the light and the place only: "{said}". The thing itself still stays exactly as it is.'
    return out


def light_only(data: bytes) -> Optional[Tuple[bytes, str]]:
    """Light and colour put right by code. None = not a picture."""
    try:
        from PIL import Image, ImageEnhance, ImageFilter, ImageOps, ImageStat

        with Image.open(io.BytesIO(data)) as opened:
            picture = (ImageOps.exif_transpose(opened) or opened).convert("RGB")
        picture.thumbnail((1280, 1280))
        # A yellow tube light: each colour is moved half the way to the grey of them all, never more (a red saree stays red).
        means = ImageStat.Stat(picture).mean
        grey = sum(means) / 3 or 1
        bands = [band.point(lambda v, g=min(1.25, max(0.8, 1 + (grey / max(m, 1) - 1) / 2)): min(255, int(v * g)))
                 for band, m in zip(picture.split(), means)]
        picture = ImageOps.autocontrast(Image.merge("RGB", bands), cutoff=1, preserve_tone=True)
        light = ImageStat.Stat(picture.convert("L")).mean[0]
        if light < 118:
            picture = ImageEnhance.Brightness(picture).enhance(min(1.45, 118 / max(light, 1)))
        picture = ImageEnhance.Color(picture).enhance(1.08).filter(ImageFilter.UnsharpMask(radius=2, percent=60, threshold=3))
        out = io.BytesIO()
        picture.save(out, "JPEG", quality=86, optimize=True)
        return out.getvalue(), "image/jpeg"
    except Exception:  # noqa: BLE001 - what cannot be opened is said so by the caller
        return None


def make(service: Any, data: bytes, mime: str, name: str, template: str = "", wish: str = "") -> Tuple[Optional[Tuple[bytes, str]], str]:
    """((picture, type) or None, why not)."""
    if service is None or not getattr(service, "configured", False):
        return None, "not_configured"
    result, reason = getattr(service, "edit_fast", service.edit)([(data, mime)], prompt(name, template, wish))
    return ((result.data, result.mime_type), "") if result is not None else (None, reason or "failed")
