"""Excel from the chat: real .xlsx, safe formulas only, kept 24 h by token."""
import io
import json

from openpyxl import load_workbook

from app.services import sheet_file


def test_wanted_only_for_sheet_asks():
    assert sheet_file.wanted("make an excel of my monthly expenses")
    assert sheet_file.wanted("నా ఖర్చుల ఎక్సెల్ షీట్ చేయి")
    assert sheet_file.wanted("prepare a sheet for student marks")
    assert sheet_file.wanted("खर्चों की एक्सेल शीट बनाओ")
    assert not sheet_file.wanted("what is a balance sheet")
    assert not sheet_file.wanted("bed sheet price")


def _writer(_prompt):
    return json.dumps({"title": "Expenses", "sheets": [{
        "name": "Nov", "columns": ["Item", "Qty", "Rate", "Amount"],
        "rows": [["Rice", 2, 60, "=B2*C2"], ["Dal", 1, 120, "=B3*C3"], ["Total", "", "", "=SUM(D2:D3)"],
                 ["bad", "", "", "=HYPERLINK(\"http://x\")"], ["cmd", "", "", "=cmd|' /C calc'!A0"]]}]})


def test_build_and_download(tmp_path):
    db = str(tmp_path / "x.db")
    action = sheet_file.make_download(_writer, db, "http://example.com/", "make excel of expenses", "", telugu=True)
    assert action["label"] == "Excel డౌన్‌లోడ్" and action["value"].startswith("https://example.com/api/in-app/files/xlsx/")
    token = action["value"].rsplit("/", 1)[1]
    data = sheet_file.read(db, token)
    ws = load_workbook(io.BytesIO(data))["Nov"]
    assert [c.value for c in ws[1]] == ["Item", "Qty", "Rate", "Amount"]
    assert ws["D2"].value == "=B2*C2" and ws["D4"].value == "=SUM(D2:D3)"
    assert not str(ws["D5"].value).startswith("=") and not str(ws["D6"].value).startswith("=")
    assert ws.freeze_panes == "A2"
    assert sheet_file.read(db, "../etc/passwd") is None


def test_no_file_without_a_table(tmp_path):
    db = str(tmp_path / "x.db")
    assert sheet_file.make_download(lambda p: "sorry", db, "http://h/", "excel", "") is None
    assert sheet_file.make_download(None, db, "http://h/", "excel", "") is None
