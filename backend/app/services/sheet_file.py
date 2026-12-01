"""A real Excel file from the chat (owner 2026-12-01: "Excel sheets prepared when a user asks"). Same way as the PPT:
the person asked for an Excel / spreadsheet -> ONE extra model call writes the table as JSON -> openpyxl draws it
(bold header, frozen first row, column widths, safe formulas only) -> kept 24 h under an unguessable token -> the
answer card gets a download button. Nothing is stored about the person."""
from __future__ import annotations

import io
import json
import os
import re
import secrets
import time
from typing import Any

_ASK = re.compile(
    r"\b(excel|xlsx|xls|spread\s?sheet|google\s?sheet)\b|ఎక్సెల్|ఎక్సల్|స్ప్రెడ్‌?షీట్|एक्सेल|स्प्रेडशीट"
    r"|\b(make|create|prepare|build|give)\b[^.?!]{0,40}\bsheet\b|షీట్\s*(చేయ|తయార|ఇవ్వ|కావాలి)|शीट\s*(बना|चाहिए)",
    re.IGNORECASE)
_TOKEN = re.compile(r"^[0-9a-f]{32}$")
KEEP_SECONDS = 24 * 3600
MAX_SHEETS = 3
MAX_COLUMNS = 12
MAX_ROWS = 200
# Formulas the sheet may keep (anything else is written as plain text: never a link, macro or outside call).
_SAFE_FORMULA = re.compile(
    r"^=((SUM|AVERAGE|MIN|MAX|COUNT|ROUND)\([A-Z]{1,2}\d{1,4}(:[A-Z]{1,2}\d{1,4})?(,\s*\d)?\)"
    r"|[A-Z]{1,2}\d{1,4}([+\-*/]([A-Z]{1,2}\d{1,4}|\d+(\.\d+)?))+)$")

_PROMPT = """Make the spreadsheet the person asked for. Return ONLY one JSON object, no markdown fence:
{"title": "file title", "sheets": [{"name": "sheet name (max 28 chars)", "columns": ["Column", ...],
 "rows": [["cell", 12, ...], ...]}]}
Rules: same language as the USER MESSAGE for names and text; numbers as JSON numbers (no currency signs or commas);
1 to 3 sheets, up to 12 columns, up to 200 rows; when totals make sense add a last row whose cells are formulas like
"=SUM(C2:C11)" (only SUM / AVERAGE / MIN / MAX / COUNT / ROUND or simple cell maths such as "=C2*D2").
Use the person's own figures when given; otherwise give a ready-to-fill template with example rows clearly named
"Example". Never invent prices, rates, statistics or facts presented as real.

USER MESSAGE:
%(user)s

ANSWER ALREADY GIVEN (may already hold the table):
%(reply)s
"""


def wanted(user_text: str) -> bool:
    return bool(_ASK.search(str(user_text or "")))


def _parse(raw: str) -> dict[str, Any] | None:
    text = str(raw or "").strip()
    text = re.sub(r"^```(?:json)?\s*|\s*```$", "", text)
    start, end = text.find("{"), text.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        data = json.loads(text[start:end + 1])
    except ValueError:
        return None
    return data if isinstance(data, dict) else None


def _cell(value: Any) -> Any:
    if isinstance(value, bool):
        return str(value)
    if isinstance(value, (int, float)):
        return value
    text = str(value if value is not None else "").strip()[:300]
    if text.startswith("="):
        return text.upper() if _SAFE_FORMULA.match(text.upper().replace(" ", "")) else "'" + text
    return text


def clean(data: dict[str, Any] | None) -> tuple[str, list[dict[str, Any]]]:
    if not data:
        return "", []
    title = str(data.get("title") or "").strip()[:80]
    sheets: list[dict[str, Any]] = []
    for raw in (data.get("sheets") or [])[:MAX_SHEETS]:
        if not isinstance(raw, dict):
            continue
        columns = [str(c).strip()[:60] for c in (raw.get("columns") or [])][:MAX_COLUMNS]
        if not columns:
            continue
        rows = []
        for row in (raw.get("rows") or [])[:MAX_ROWS]:
            if isinstance(row, list):
                rows.append([_cell(v) for v in row[:len(columns)]])
        name = re.sub(r"[\[\]:*?/\\]", " ", str(raw.get("name") or f"Sheet{len(sheets) + 1}")).strip()[:28]
        sheets.append({"name": name or f"Sheet{len(sheets) + 1}", "columns": columns, "rows": rows})
    return title, sheets


def build_xlsx(title: str, sheets: list[dict[str, Any]]) -> bytes:
    from openpyxl import Workbook
    from openpyxl.styles import Alignment, Font, PatternFill

    book = Workbook()
    book.remove(book.active)
    used: set[str] = set()
    for sheet in sheets:
        name = sheet["name"]
        while name.lower() in used:
            name = (name[:25] + "_2")
        used.add(name.lower())
        ws = book.create_sheet(name)
        ws.append(sheet["columns"])
        for cell in ws[1]:
            cell.font = Font(bold=True, color="FFFFFF")
            cell.fill = PatternFill("solid", fgColor="0F5E63")
            cell.alignment = Alignment(vertical="center", wrap_text=True)
        for row in sheet["rows"]:
            ws.append(row)
        ws.freeze_panes = "A2"
        for index, column in enumerate(sheet["columns"], start=1):
            longest = max([len(str(column))] + [len(str(r[index - 1])) for r in sheet["rows"] if len(r) >= index])
            ws.column_dimensions[ws.cell(row=1, column=index).column_letter].width = min(max(10, longest + 2), 45)
    book.properties.title = title or "ASKODOX"
    book.properties.creator = "ASKODOX"
    buffer = io.BytesIO()
    book.save(buffer)
    return buffer.getvalue()


def folder(database_path: str) -> str:
    path = os.path.join(os.path.dirname(os.path.abspath(database_path)), "sheet_files")
    os.makedirs(path, exist_ok=True)
    return path


def store(database_path: str, data: bytes) -> str:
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
    with open(os.path.join(base, token + ".xlsx"), "wb") as handle:
        handle.write(data)
    return token


def read(database_path: str, token: str) -> bytes | None:
    if not _TOKEN.match(str(token or "")):
        return None
    full = os.path.join(folder(database_path), token + ".xlsx")
    try:
        if time.time() - os.path.getmtime(full) > KEEP_SECONDS:
            return None
        with open(full, "rb") as handle:
            return handle.read()
    except OSError:
        return None


def make_download(writer: Any, database_path: str, base_url: str, user_text: str, reply: str,
                  *, telugu: bool = False) -> dict[str, str] | None:
    """A card action {kind, label, value} that downloads the .xlsx, or None when no table could be made."""
    if writer is None:
        return None
    try:
        raw = writer(_PROMPT % {"user": str(user_text)[:2000], "reply": str(reply)[:6000]})
    except Exception:
        return None
    title, sheets = clean(_parse(raw))
    if not sheets:
        return None
    try:
        data = build_xlsx(title, sheets)
    except Exception:
        return None
    token = store(database_path, data)
    base = str(base_url or "").rstrip("/")
    if base.startswith("http://") and "localhost" not in base and "127.0.0.1" not in base:
        base = "https://" + base[len("http://"):]
    return {"kind": "open_url", "label": "Excel డౌన్‌లోడ్" if telugu else "Download Excel",
            "value": f"{base}/api/in-app/files/xlsx/{token}"}
