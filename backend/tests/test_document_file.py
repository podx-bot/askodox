"""PDF / Word files from chat (owner 2026-12-03: quotation, letter, resume ... whatever the person asks)."""
from __future__ import annotations

import io
import json

from app.services import diagram_file, document_file, real_photo

DOC = {"title": "కొటేషన్", "file_name": "Quotation Ravi",
       "blocks": [{"h": "Sri Lakshmi Traders"}, {"p": "తేదీ: ________\nవిషయం: ధరల వివరాలు"},
                  {"list": ["GST అదనం", "డెలివరీ ఉచితం"]},
                  {"table": {"head": ["Item", "Qty", "Rate", "Amount"],
                             "rows": [["Rice 25 kg", "2", "1200", "2400"], ["Total", "", "", "2400"]]}},
                  {"sign": "Ravi\nVuyyuru"}, {"bad": 1}]}


def test_wanted_only_when_a_file_or_a_paper_is_asked():
    assert document_file.wanted("leave letter pdf lo ivvu")
    assert document_file.wanted("ఈ కొటేషన్ తయారు చేయి")
    assert document_file.wanted("resume word file kavali")
    assert not document_file.wanted("leave letter rayi")  # text in chat is enough
    assert not document_file.wanted("ppt ivvu")  # slides have their own maker
    assert not document_file.wanted("ITR file ela cheyali")
    assert document_file.kind_of("word lo ivvu") == "docx"
    assert document_file.kind_of("quotation ivvu") == "pdf"


def test_pdf_and_word_are_made_and_kept_behind_a_token(tmp_path):
    db = str(tmp_path / "x.db")
    writer = lambda prompt: json.dumps(DOC)  # noqa: E731
    pdf = document_file.make_file(writer, db, "http://api.example.com", "quotation pdf", "", telugu=True)
    assert pdf["label"] == "PDF డౌన్‌లోడ్" and "/api/in-app/files/pdf/" in pdf["value"]
    data = document_file.read(db, pdf["value"].rsplit("/", 1)[1], "pdf")
    assert data.startswith(b"%PDF")
    word = document_file.make_file(writer, db, "http://x", "word lo ivvu", "")
    raw = document_file.read(db, word["value"].rsplit("/", 1)[1], "docx")
    from docx import Document

    text = "\n".join(p.text for p in Document(io.BytesIO(raw)).paragraphs)
    assert "Sri Lakshmi Traders" in text and "GST అదనం" in text
    assert document_file.read(db, "../x", "pdf") is None
    assert document_file.read(db, word["value"].rsplit("/", 1)[1], "exe") is None


def test_nothing_written_means_no_file(tmp_path):
    db = str(tmp_path / "x.db")
    assert document_file.make_file(lambda p: "sorry", db, "http://x", "pdf", "") is None
    assert document_file.make_file(None, db, "http://x", "pdf", "") is None


def test_long_document_runs_over_pages():
    doc = document_file.clean({"blocks": [{"p": "పదం " * 400} for _ in range(6)]})
    assert document_file.build_pdf(doc).count(b"/Type /Page") >= 3


def test_charts_use_only_the_persons_numbers():
    chart = diagram_file.clean({"kind": "chart", "chart": "bar", "value_unit": "₹",
                                "items": [{"label": "Jan", "value": 1200}, {"label": "Feb", "value": 900}]})
    assert chart["kind"] == "chart" and diagram_file.build_chart_png(chart)[:4] == b"\x89PNG"
    assert diagram_file.clean({"kind": "chart", "items": [{"label": "Jan", "value": 5}]}) is None
    assert diagram_file._money(1234567, "₹") == "₹12,34,567"
    assert diagram_file.wanted("na sales graph chupinchu")


def test_picture_offer_and_real_photo_words():
    long_reply = "హాల్ 16x14, వంటగది 10x12, బెడ్ రూమ్ 12x12 ... " * 4
    assert diagram_file.offer_picture("30x40 house plan cheppu", long_reply)
    assert not diagram_file.offer_picture("iphone price entha", long_reply)
    assert real_photo.wanted("Real photo laga chupinchu")
    assert real_photo.wanted("నిజమైన ఫోటోలా చూపించు")
    assert real_photo.wanted("3d lo chupinchu")
    assert not real_photo.wanted("is this a realistic budget")
