"""Product check (owner 2026-12-05, problem 2 of the e-commerce list: "are these beauty / cosmetic items original or
duplicate?").

A phone cannot PROVE a product is genuine. What it can do honestly, from 2-3 photos (front, the back label, the
barcode): read what the label must carry (maker's name + address, batch / lot, manufacturing + expiry dates, MRP, licence
number), look for tell-tale signs (spelling mistakes, smudged print, broken seal), compare the claimed brand with the
barcode's country prefix, and work out from the printed date whether it has EXPIRED (in code, not by the model). The
answer is only ``looks_ok`` / ``doubt`` / ``unclear`` with the reasons -- never "genuine" or "fake" -- plus how to verify
with the brand itself. Universal: cosmetics, medicines, food packs, electronics accessories. Nothing is stored.
"""
from __future__ import annotations

import base64
import re
from datetime import date
from typing import Any, Dict, List, Optional, Sequence, Tuple

KINDS = ("front", "back", "barcode")
STATES = ("pass", "fail", "unclear")
CHECKS = ("label_complete", "print_quality", "seal", "licence", "barcode_match")

PROMPT = (
    "You look at photos of ONE packed product a buyer received. Each photo is labelled before it: FRONT, BACK (the label "
    "with small print), BARCODE. Return ONLY JSON: {\"brand\": str, \"product\": str, \"maker\": str, \"batch\": str, "
    "\"mfg\": \"YYYY-MM or empty\", \"expiry\": \"YYYY-MM or empty\", \"best_before_months\": number or null, "
    "\"mrp\": str, \"barcode\": \"digits or empty\", \"checks\": {\"label_complete\": s, \"print_quality\": s, "
    "\"seal\": s, \"licence\": s, \"barcode_match\": s}, \"notes\": [short lines]} where s is \"pass\", \"fail\" or "
    "\"unclear\". label_complete: maker name + full address, batch, dates and MRP are all printed. print_quality: no "
    "spelling mistakes, blurred / smudged print or crooked logo. seal: seal / shrink wrap / cap seal is intact. licence: a "
    "manufacturing / import licence or FSSAI number is printed where such products need one. barcode_match: the barcode "
    "is printed cleanly and its country prefix fits the maker named (India = 890). Use \"fail\" ONLY when the photo clearly "
    "shows the problem; a blurred, dark or missing photo is \"unclear\". Never say genuine, original, fake or duplicate."
)

VERIFY_TE = ["బ్రాండ్ అధికారిక వెబ్‌సైట్ / యాప్‌లో బ్యాచ్ నంబర్ లేదా స్క్రాచ్ కోడ్ / QR చెక్ చేయండి.",
             "అధికారిక షాపు / బ్రాండ్ స్టోర్ నుంచే కొనండి; GST బిల్లు తీసుకోండి.",
             "అనుమానం ఉంటే వాడకండి — షాపుకి రిటర్న్ అడగండి లేదా బ్రాండ్ కస్టమర్ కేర్‌కి ఫోటోలు పంపండి."]
VERIFY_EN = ["Check the batch number, scratch code or QR on the brand's own website / app.",
             "Buy from the brand's own or authorised shops; take a GST bill.",
             "In doubt, do not use it -- ask the shop for a return, or send the photos to the brand's customer care."]


def _state(value: Any) -> str:
    text = str(value or "").strip().lower()
    return text if text in STATES else "unclear"


def _month(value: Any) -> Optional[Tuple[int, int]]:
    match = re.fullmatch(r"\s*(20\d\d)-(0[1-9]|1[0-2])\s*", str(value or ""))
    return (int(match.group(1)), int(match.group(2))) if match else None


def expiry_state(expiry: Any, mfg: Any, best_months: Any, today: date) -> Dict[str, Any]:
    """From the PRINTED dates: expired / ok / unknown (worked out here, never guessed by the model)."""
    end = _month(expiry)
    if end is None:
        start = _month(mfg)
        try:
            months = int(best_months or 0)
        except (TypeError, ValueError):
            months = 0
        if start and 0 < months <= 120:
            total = start[0] * 12 + (start[1] - 1) + months
            end = (total // 12, total % 12 + 1)
    if end is None:
        return {"state": "unknown", "until": ""}
    last_ok = (end[0], end[1])
    now = (today.year, today.month)
    return {"state": "expired" if now > last_ok else "ok", "until": f"{end[0]}-{end[1]:02d}"}


def _line(value: Any, limit: int = 80) -> str:
    text = re.sub(r"\s+", " ", str(value or "")).strip()[:limit]
    return "" if re.search(r"https?://|www\.|fake|duplicate|genuine|original|నకిలీ|అసలు", text, re.I) else text


def clean(payload: Any, taken: Sequence[str], today: date) -> Dict[str, Any]:
    data = payload if isinstance(payload, dict) else {}
    raw = data.get("checks") if isinstance(data.get("checks"), dict) else {}
    checks: List[Dict[str, str]] = []
    for check in CHECKS:
        if check == "barcode_match" and "barcode" not in taken and not data.get("barcode"):
            continue
        if check in ("label_complete", "licence") and "back" not in taken:
            continue
        checks.append({"id": check, "state": _state(raw.get(check))})
    exp = expiry_state(data.get("expiry"), data.get("mfg"), data.get("best_before_months"), today)
    states = [c["state"] for c in checks]
    if exp["state"] == "expired" or "fail" in states:
        verdict = "doubt"
    elif len([s for s in states if s == "pass"]) >= 3 and "fail" not in states:
        verdict = "looks_ok"
    else:
        verdict = "unclear"
    barcode = re.sub(r"\D", "", str(data.get("barcode") or ""))[:14]
    notes = [n for n in (_line(x, 120) for x in (data.get("notes") or [])[:4] if isinstance(x, str)) if n]
    return {"read": bool(data.get("brand") or data.get("product") or any(s != "unclear" for s in states)),
            "brand": _line(data.get("brand")), "product": _line(data.get("product")), "maker": _line(data.get("maker"), 120),
            "batch": _line(data.get("batch"), 40), "mrp": _line(data.get("mrp"), 30), "barcode": barcode,
            "barcode_india": barcode.startswith("890"), "expiry": exp, "checks": checks, "notes": notes,
            "verdict": verdict, "verify_te": VERIFY_TE, "verify_en": VERIFY_EN}


def check(image_service: Any, photos: Sequence[Tuple[str, bytes, str]], today: Optional[date] = None) -> Dict[str, Any]:
    """Haiku first (all photos, labelled, in one call); the other readers only when Haiku gave nothing."""
    today = today or date.today()
    taken = [kind for kind, _, _ in photos]
    if not photos or image_service is None:
        return clean({}, taken, today)
    if getattr(image_service, "anthropic_api_key", "") and hasattr(image_service, "http"):
        try:
            content: List[Dict[str, Any]] = []
            for kind, data, mime in photos:
                content.append({"type": "text", "text": kind.upper()})
                content.append({"type": "image", "source": {"type": "base64", "media_type": mime,
                                                            "data": base64.b64encode(data).decode("ascii")}})
            content.append({"type": "text", "text": PROMPT})
            response = image_service.http.post(
                "https://api.anthropic.com/v1/messages",
                headers={"x-api-key": image_service.anthropic_api_key, "anthropic-version": "2023-06-01",
                         "content-type": "application/json"},
                json={"model": image_service.anthropic_model, "max_tokens": 700,
                      "messages": [{"role": "user", "content": content}]},
                timeout=40.0)
            response.raise_for_status()
            text = "\n".join(str(b.get("text") or "") for b in (response.json().get("content") or [])
                             if isinstance(b, dict) and b.get("type") == "text")
            out = clean(image_service._parse_json(text), taken, today)
            if out["read"]:
                return out
        except Exception:
            pass
    if hasattr(image_service, "analyze_with_prompt"):
        try:
            payload, _ = image_service.analyze_with_prompt([(d, m) for _, d, m in photos], PROMPT, fast=True)
            return clean(payload, taken, today)
        except Exception:
            pass
    return clean({}, taken, today)
