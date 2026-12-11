"""PDF and Word files from chat (owner 2026-12-03: quotation / letter / resume / report "ఏది కావాలన్నా"). One extra
model call writes the document as JSON blocks (headings, paragraphs, points, tables); the server makes the file:
Word with python-docx, PDF as A4 pages drawn with Pillow (Indian scripts shaped by RAQM, so Telugu reads right).
Kept 24 h under an unguessable token; the card gets a download button. Any document, any business -- no per-kind
templates. The person never sees which AI or tool made it."""
from __future__ import annotations

import io
import json
import os
import re
import secrets
import time
from typing import Any

# The person asked for a FILE (pdf / word / document / print) ...
_FILE = re.compile(
    r"\b(pdf|word|docx|document|print|printout)\b|పీడీఎఫ్|పిడిఎఫ్|వర్డ్|డాక్యుమెంట్|ప్రింట్|"
    r"पीडीएफ|वर्ड|डॉक्यूमेंट|प्रिंट",
    re.IGNORECASE)
# ... or a paper that is always handed over as a file (quotation / estimate / invoice-like).
_PAPER = re.compile(
    r"\b(quotation|quote|estimate|proforma|resume|cv|bio\s?data|biodata)\b|కొటేషన్|ఎస్టిమేట్|రెజ్యూమ్|బయోడేటా|"
    r"कोटेशन|एस्टीमेट|बायोडाटा",
    re.IGNORECASE)
_WORD = re.compile(r"\b(word|docx|doc)\b|వర్డ్|वर्ड", re.IGNORECASE)
_PDF = re.compile(r"\bpdf\b|పీడీఎఫ్|పిడిఎఫ్|पीडीएफ", re.IGNORECASE)
# Slides / Excel have their own makers.
_OTHER_MAKER = re.compile(r"\b(ppt|pptx|slides?|presentation|excel|xlsx|spreadsheet|sheet)\b|స్లైడ్|ఎక్సెల్|"
                          r"प्रेजेंटेशन|एक्सेल", re.IGNORECASE)
_TOKEN = re.compile(r"^[0-9a-f]{32}$")
KEEP_SECONDS = 24 * 3600
MAX_BLOCKS = 80

_PROMPT = """Write the document the person asked for. Return ONLY one JSON object, no markdown fence:
{"title": "short title", "file_name": "short-english-name",
 "blocks": [{"h": "heading"}, {"p": "paragraph"}, {"list": ["point", "point"]},
            {"table": {"head": ["Item", "Qty", "Rate", "Amount"], "rows": [["...", "...", "...", "..."]]}},
            {"sign": "name / place / date line"}]}
Rules:
- Write the COMPLETE document ready to print or send (a letter has date, to, subject, body, closing; a quotation
  has a table of items with qty, rate, amount and the total row; a resume has sections).
- Same language and script as the USER MESSAGE unless they named another language.
- Use only facts from the USER MESSAGE, the ANSWER and the CONVERSATION; where a fact is missing (name, address,
  rate) leave a clear blank like "________" -- never invent a phone number, GST number, bank detail or price.
- Sums in a table must be correct.
- At most 80 blocks.

USER MESSAGE:
%(user)s

ANSWER ALREADY GIVEN:
%(reply)s

CONVERSATION (latest last):
%(context)s
"""


def wanted(user_text: str) -> bool:
    words = str(user_text or "")
    if _OTHER_MAKER.search(words) and not (_PDF.search(words) or _WORD.search(words)):
        return False
    return bool(_FILE.search(words) or _PAPER.search(words))


def kind_of(user_text: str) -> str:
    """'docx' when they named Word, else 'pdf'."""
    words = str(user_text or "")
    return "docx" if _WORD.search(words) and not _PDF.search(words) else "pdf"


def _parse(raw: str) -> dict[str, Any] | None:
    text = str(raw or "")
    start, end = text.find("{"), text.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        data = json.loads(text[start:end + 1], strict=False)
    except ValueError:
        return None
    return data if isinstance(data, dict) else None


def clean(data: dict[str, Any] | None) -> dict[str, Any] | None:
    if not data:
        return None
    blocks: list[dict[str, Any]] = []
    for raw in (data.get("blocks") or [])[:MAX_BLOCKS]:
        if not isinstance(raw, dict):
            continue
        for key in ("h", "p", "sign"):
            if isinstance(raw.get(key), str) and raw[key].strip():
                blocks.append({key: raw[key].strip()[:3000]})
        if isinstance(raw.get("list"), list):
            items = [str(i).strip()[:600] for i in raw["list"] if str(i).strip()][:40]
            if items:
                blocks.append({"list": items})
        table = raw.get("table")
        if isinstance(table, dict):
            head = [str(c).strip()[:60] for c in (table.get("head") or [])][:8]
            rows = [[str(c).strip()[:120] for c in row][:8] for row in (table.get("rows") or [])
                    if isinstance(row, list)][:60]
            if head or rows:
                blocks.append({"table": {"head": head, "rows": rows}})
    if not blocks:
        return None
    name = re.sub(r"[^a-z0-9-]+", "-", str(data.get("file_name") or "askodox-document").lower()).strip("-")[:40]
    return {"title": str(data.get("title") or "").strip()[:120], "file_name": name or "askodox-document",
            "blocks": blocks}


# ---------- Word ----------

def build_docx(doc: dict[str, Any]) -> bytes:
    from docx import Document
    from docx.shared import Pt

    out = Document()
    style = out.styles["Normal"]
    style.font.name = "Nirmala UI"
    style.font.size = Pt(11)
    if doc["title"]:
        out.add_heading(doc["title"], level=1)
    for block in doc["blocks"]:
        if "h" in block:
            out.add_heading(block["h"], level=2)
        elif "p" in block:
            for line in block["p"].split("\n"):
                out.add_paragraph(line)
        elif "sign" in block:
            out.add_paragraph("")
            for line in block["sign"].split("\n"):
                out.add_paragraph(line)
        elif "list" in block:
            for item in block["list"]:
                out.add_paragraph(item, style="List Bullet")
        elif "table" in block:
            head, rows = block["table"]["head"], block["table"]["rows"]
            cols = max([len(head)] + [len(r) for r in rows] + [1])
            table = out.add_table(rows=0, cols=cols)
            table.style = "Table Grid"
            for index, row in enumerate(([head] if head else []) + rows):
                cells = table.add_row().cells
                for c in range(cols):
                    cells[c].text = row[c] if c < len(row) else ""
                    if index == 0 and head:
                        for run in cells[c].paragraphs[0].runs:
                            run.bold = True
    buffer = io.BytesIO()
    out.save(buffer)
    return buffer.getvalue()


# ---------- PDF (A4 pages drawn with Pillow, Indian scripts shaped) ----------

_PAGE_W, _PAGE_H, _MARGIN = 1240, 1754, 100  # A4 at 150 dpi


def _font(size: int, text: str, bold: bool = False):
    from PIL import ImageFont

    here = os.path.join(os.path.dirname(os.path.dirname(__file__)), "assets", "fonts")
    telugu = re.search(r"[ఀ-౿]", text or "")
    name = "NotoSansTelugu-Bold.ttf" if telugu else ("NotoSans-Bold.ttf" if bold else "NotoSans-Regular.ttf")
    for candidate in (name, "NotoSans-Bold.ttf"):
        path = os.path.join(here, candidate)
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size, layout_engine=ImageFont.Layout.RAQM)
            except Exception:
                try:
                    return ImageFont.truetype(path, size)
                except Exception:
                    continue
    return ImageFont.load_default()


class _Pages:
    def __init__(self) -> None:
        self.pages: list[Any] = []
        self._new()

    def _new(self) -> None:
        from PIL import Image, ImageDraw

        page = Image.new("RGB", (_PAGE_W, _PAGE_H), "white")
        self.pages.append(page)
        self.draw = ImageDraw.Draw(page)
        self.y = _MARGIN

    def room(self, height: float) -> None:
        if self.y + height > _PAGE_H - _MARGIN:
            self._new()

    def wrap(self, text: str, font, width: float) -> list[str]:
        lines: list[str] = []
        for para in str(text).split("\n"):
            words, line = para.split(" "), ""
            for word in words:
                trial = (line + " " + word).strip()
                if self.draw.textlength(trial, font=font) <= width or not line:
                    line = trial
                else:
                    lines.append(line)
                    line = word
            lines.append(line)
        return lines

    def text(self, text: str, size: int, *, bold: bool = False, indent: int = 0, gap: int = 10,
             color=(30, 30, 30), bullet: str = "") -> None:
        font = _font(size, text, bold)
        width = _PAGE_W - 2 * _MARGIN - indent
        line_h = int(size * 1.55)
        for index, line in enumerate(self.wrap(text, font, width)):
            self.room(line_h)
            if bullet and index == 0:
                self.draw.text((_MARGIN + indent - 28, self.y), bullet, font=_font(size, "•"), fill=color)
            self.draw.text((_MARGIN + indent, self.y), line, font=font, fill=color)
            self.y += line_h
        self.y += gap

    def table(self, head: list[str], rows: list[list[str]]) -> None:
        cols = max([len(head)] + [len(r) for r in rows] + [1])
        width = (_PAGE_W - 2 * _MARGIN) / cols
        size = 22
        for index, row in enumerate(([head] if head else []) + rows):
            cells = [row[c] if c < len(row) else "" for c in range(cols)]
            fonts = [_font(size, c, bold=(index == 0 and bool(head))) for c in cells]
            wrapped = [self.wrap(c, f, width - 16) for c, f in zip(cells, fonts)]
            height = max(len(w) for w in wrapped) * int(size * 1.5) + 16
            self.room(height)
            for c in range(cols):
                x0 = _MARGIN + c * width
                fill = (243, 240, 232) if index == 0 and head else None
                self.draw.rectangle([x0, self.y, x0 + width, self.y + height], outline=(120, 120, 120), width=2,
                                    fill=fill)
                ty = self.y + 8
                for line in wrapped[c]:
                    self.draw.text((x0 + 8, ty), line, font=fonts[c], fill=(30, 30, 30))
                    ty += int(size * 1.5)
            self.y += height
        self.y += 16


def build_pdf(doc: dict[str, Any]) -> bytes:
    pages = _Pages()
    if doc["title"]:
        pages.text(doc["title"], 40, bold=True, gap=24, color=(15, 94, 99))
    for block in doc["blocks"]:
        if "h" in block:
            pages.text(block["h"], 30, bold=True, gap=8, color=(43, 26, 11))
        elif "p" in block:
            pages.text(block["p"], 24)
        elif "sign" in block:
            pages.y += 30
            pages.text(block["sign"], 24)
        elif "list" in block:
            for item in block["list"]:
                pages.text(item, 24, indent=36, gap=4, bullet="•")
            pages.y += 8
        elif "table" in block:
            pages.table(block["table"]["head"], block["table"]["rows"])
    for number, page in enumerate(pages.pages, 1):
        from PIL import ImageDraw

        foot = f"ASKODOX · {number}/{len(pages.pages)}"
        draw = ImageDraw.Draw(page)
        font = _font(18, foot)
        draw.text((_PAGE_W - _MARGIN - draw.textlength(foot, font=font), _PAGE_H - 60), foot, font=font,
                  fill=(150, 150, 150))
    buffer = io.BytesIO()
    pages.pages[0].save(buffer, format="PDF", save_all=True, append_images=pages.pages[1:], resolution=150)
    return buffer.getvalue()


# ---------- keeping the file ----------

def folder(database_path: str) -> str:
    base = os.path.join(os.path.dirname(os.path.abspath(str(database_path or "."))), "answer_files")
    os.makedirs(base, exist_ok=True)
    return base


def store(database_path: str, data: bytes, ext: str) -> str:
    base = folder(database_path)
    now = time.time()
    for name in os.listdir(base):
        full = os.path.join(base, name)
        try:
            if now - os.path.getmtime(full) > KEEP_SECONDS:
                os.remove(full)
        except OSError:
            pass
    token = secrets.token_hex(16)
    with open(os.path.join(base, f"{token}.{ext}"), "wb") as handle:
        handle.write(data)
    return token


def read(database_path: str, token: str, ext: str) -> bytes | None:
    if not _TOKEN.match(str(token or "")) or ext not in {"pdf", "docx"}:
        return None
    full = os.path.join(folder(database_path), f"{token}.{ext}")
    try:
        if time.time() - os.path.getmtime(full) > KEEP_SECONDS:
            return None
        with open(full, "rb") as handle:
            return handle.read()
    except OSError:
        return None


def make_file(writer: Any, database_path: str, base_url: str, user_text: str, reply: str, context: str = "",
              *, telugu: bool = False, kind: str = "") -> dict[str, str] | None:
    """A card action {kind, label, value} that downloads the file, or None when nothing could be written."""
    if writer is None:
        return None
    try:
        raw = writer(_PROMPT % {"user": str(user_text or "")[:1500], "reply": str(reply or "")[:5000],
                                "context": str(context or "")[-3000:]})
    except Exception:
        return None
    doc = clean(_parse(raw))
    if doc is None:
        return None
    ext = kind if kind in ("pdf", "docx") else kind_of(user_text)  # the AI's own choice first (owner 2026-12-11)
    try:
        data = build_docx(doc) if ext == "docx" else build_pdf(doc)
    except Exception:
        return None
    token = store(database_path, data, ext)
    base = str(base_url or "").rstrip("/")
    if base.startswith("http://") and "localhost" not in base and "127.0.0.1" not in base:
        base = "https://" + base[len("http://"):]
    label = ("Word ఫైల్ డౌన్‌లోడ్" if ext == "docx" else "PDF డౌన్‌లోడ్") if telugu else \
        ("Download Word file" if ext == "docx" else "Download PDF")
    return {"kind": "open_url", "label": label, "value": f"{base}/api/in-app/files/{ext}/{token}"}
