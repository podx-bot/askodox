"""Universal ASKODOX file/document extraction foundation."""
from __future__ import annotations

import csv
import io
import itertools
import json
import os
import subprocess
import sys
import threading
import zipfile
from pathlib import Path
from typing import Any, Dict, List

# Every file is read in the small process below: also a CSV or a text, 19 MB of "a," lines held the server for half a minute
# and took 5 GB when four came together (full audit 2026-12-28). The readers (docx, openpyxl, pypdf) are loaded only there.
_AT_ONCE = threading.BoundedSemaphore(2)
READ_SECONDS = 25
BUSY = "many files are being read now -- please send it again in a minute"
UNREADABLE = "this file could not be read -- please send a simpler one or a photo"


def _limits() -> None:  # pragma: no cover - runs in the small process
    try:
        import resource

        resource.setrlimit(resource.RLIMIT_CPU, (15, 15))
        resource.setrlimit(resource.RLIMIT_AS, (768 * 1024 * 1024,) * 2)
        resource.setrlimit(resource.RLIMIT_FSIZE, (0, 0))
    except Exception:
        pass


def _in_small_process(file_bytes: bytes, *words: str) -> Dict[str, Any]:
    """The file goes to a process of its own with a limit on time and memory; at most two at the same moment."""
    if not _AT_ONCE.acquire(timeout=READ_SECONDS):
        raise ValueError(BUSY)
    try:
        done = subprocess.run([sys.executable, "-I", os.path.abspath(__file__), *words], input=file_bytes,
                              capture_output=True, timeout=READ_SECONDS, env={"PATH": os.environ.get("PATH", "/usr/bin:/bin")},
                              preexec_fn=_limits if os.name == "posix" else None)
        out = json.loads(done.stdout.decode("utf-8") or "{}")
    except (subprocess.TimeoutExpired, OSError, ValueError) as error:
        raise ValueError(UNREADABLE) from error
    finally:
        _AT_ONCE.release()
    if not isinstance(out, dict) or not ("text" in out or "pages" in out):
        raise ValueError(str((out or {}).get("error") or UNREADABLE) if isinstance(out, dict) else UNREADABLE)
    return out


def pdf_pages(data: bytes, limit: int) -> List[str]:
    """The text of each page of a PDF, the first ``limit`` pages; a scanned page is empty."""
    return [str(page) for page in _in_small_process(data, "pages.pdf", "application/pdf", str(int(limit)))["pages"]]


class UniversalDocumentService:
    MAX_TEXT_CHARS = 120_000
    ENOUGH = 4 * MAX_TEXT_CHARS

    def analyze(self, *, file_bytes: bytes, filename: str, mime_type: str | None = None) -> Dict[str, Any]:
        """Reads one file somebody sent, in its own small process: a 75 KB file made to unpack for ever then stops only
        itself, never the server that every shop uses (full audit 2026-12-28)."""
        if not file_bytes:
            raise ValueError("empty file")
        name, mime = Path(filename or "upload").name, str(mime_type or "").casefold().strip()
        if not self._kind(name, mime):
            raise ValueError("unsupported file type")
        short = name if len(name) <= 200 else name[:180] + Path(name).suffix[-20:]
        return {**_in_small_process(file_bytes, short, mime[:120]), "filename": name, "mime_type": mime_type or None}

    @staticmethod
    def _kind(name: str, mime: str) -> str:
        suffix = Path(name).suffix.casefold()
        if suffix == ".pdf" or mime == "application/pdf":
            return "pdf"
        if suffix in {".xlsx", ".xlsm"} or "spreadsheet" in mime or "excel" in mime:
            return "spreadsheet"
        if suffix == ".docx" or "wordprocessingml" in mime:
            return "document"
        if suffix == ".csv" or mime in {"text/csv", "application/csv"}:
            return "csv"
        if suffix == ".json" or mime == "application/json":
            return "json"
        if suffix in {".txt", ".md", ".log"} or mime.startswith("text/"):
            return "text"
        return ""

    def read_here(self, *, file_bytes: bytes, filename: str, mime_type: str | None = None) -> Dict[str, Any]:
        """The reading itself; only the small process calls it."""
        name = Path(filename or "upload").name
        kind = self._kind(name, str(mime_type or "").casefold().strip())

        if kind == "pdf":
            text, metadata = self._pdf(file_bytes)
        elif kind == "spreadsheet":
            text, metadata = self._xlsx(file_bytes)
        elif kind == "document":
            text, metadata = self._docx(file_bytes)
        elif kind == "csv":
            text, metadata = self._csv(file_bytes)
        elif kind == "json":
            text, metadata = self._json(file_bytes)
        elif kind == "text":
            text = self._decode(file_bytes)
            metadata = {"lines": len(text.splitlines())}
        else:
            raise ValueError("unsupported file type")

        whole = len(text) <= self.ENOUGH  # what is kept is far shorter than this
        text = text[: self.ENOUGH]
        normalized = "\n".join(line.rstrip() for line in text.splitlines()).strip()
        return {
            "kind": kind,
            "filename": name,
            "mime_type": mime_type or None,
            "text": normalized[: self.MAX_TEXT_CHARS],
            "truncated": not whole or len(normalized) > self.MAX_TEXT_CHARS,
            "metadata": metadata,
        }

    # A Word / Excel file is a zip: 75 KB can unpack to a gigabyte and hold the only server for a minute (full audit
    # 2026-12-28). Real price lists unpack to 5-20 MB.
    MAX_UNPACKED = 60 * 1024 * 1024
    MAX_LINES = 60_000

    @classmethod
    def _not_a_bomb(cls, data: bytes) -> None:
        try:
            with zipfile.ZipFile(io.BytesIO(data)) as box:
                files = box.infolist()
        except zipfile.BadZipFile as error:
            raise ValueError("this file could not be opened") from error
        if len(files) > 5000 or sum(f.file_size for f in files) > cls.MAX_UNPACKED:
            raise ValueError("this file is too big inside -- please send a smaller one")

    @staticmethod
    def _decode(data: bytes) -> str:
        for encoding in ("utf-8-sig", "utf-8", "utf-16", "latin-1"):
            try:
                return data.decode(encoding)
            except UnicodeDecodeError:
                continue
        return data.decode("utf-8", errors="replace")

    def _pdf(self, data: bytes) -> tuple[str, Dict[str, Any]]:
        from pypdf import PdfReader

        reader = PdfReader(io.BytesIO(data))
        pages: list[str] = []
        size = 0
        for index, page in enumerate(reader.pages, start=1):
            if index > 300 or size > self.ENOUGH:
                break  # what is kept is far shorter: reading on would only hold the server
            pages.append(f"[Page {index}]\n{page.extract_text() or ''}")
            size += len(pages[-1])
        return "\n\n".join(pages), {"pages": len(reader.pages)}

    def _xlsx(self, data: bytes) -> tuple[str, Dict[str, Any]]:
        from openpyxl import load_workbook

        self._not_a_bomb(data)
        workbook = load_workbook(io.BytesIO(data), read_only=True, data_only=True)
        blocks = []
        sheet_rows: Dict[str, int] = {}
        try:
            for sheet in workbook.worksheets:
                rows = []
                count = 0
                for row in sheet.iter_rows(values_only=True, max_row=self.MAX_LINES):
                    values = ["" if value is None else str(value) for value in row]
                    if any(value.strip() for value in values):
                        rows.append("\t".join(values).rstrip())
                        count += 1
                sheet_rows[sheet.title] = count
                blocks.append(f"[Sheet: {sheet.title}]\n" + "\n".join(rows))
        finally:
            workbook.close()
        return "\n\n".join(blocks), {"sheets": list(sheet_rows), "rows_by_sheet": sheet_rows}

    def _docx(self, data: bytes) -> tuple[str, Dict[str, Any]]:
        from docx import Document

        self._not_a_bomb(data)
        document = Document(io.BytesIO(data))
        paragraphs = [p.text for p in document.paragraphs if p.text.strip()]
        tables = []
        for table_index, table in enumerate(document.tables, start=1):
            lines = []
            for row in table.rows:
                lines.append("\t".join(cell.text.strip() for cell in row.cells))
            tables.append(f"[Table {table_index}]\n" + "\n".join(lines))
        text = "\n".join(paragraphs + tables)
        return text, {"paragraphs": len(paragraphs), "tables": len(document.tables)}

    def _csv(self, data: bytes) -> tuple[str, Dict[str, Any]]:
        lines: list[str] = []
        rows = columns = size = 0
        for row in csv.reader(io.StringIO(self._decode(data))):
            rows, columns = rows + 1, max(columns, len(row))
            if size <= self.ENOUGH:  # the rest is only counted
                lines.append("\t".join(row))
                size += len(lines[-1]) + 1
        return "\n".join(lines), {"rows": rows, "columns": columns}

    PRETTY_JSON = 2_000_000  # a longer one is kept as it came: writing it out nicely takes five times its size

    def _json(self, data: bytes) -> tuple[str, Dict[str, Any]]:
        decoded = self._decode(data)
        try:
            parsed = json.loads(decoded)
            text = json.dumps(parsed, ensure_ascii=False, indent=2) if len(decoded) <= self.PRETTY_JSON else decoded
        except RecursionError as error:
            raise ValueError(UNREADABLE) from error
        if isinstance(parsed, dict):
            shape = "object"
            items = len(parsed)
        elif isinstance(parsed, list):
            shape = "array"
            items = len(parsed)
        else:
            shape = type(parsed).__name__
            items = 1
        return text, {"shape": shape, "items": items}


def _pages(data: bytes, limit: int) -> List[str]:
    from pypdf import PdfReader

    return [(page.extract_text() or "")[:UniversalDocumentService.MAX_TEXT_CHARS]
            for page in itertools.islice(PdfReader(io.BytesIO(data)).pages, limit)]


def _main() -> None:  # the small process: file on stdin, name and kind (and how many single pages) as words, answer as JSON
    data = sys.stdin.buffer.read()
    try:
        if len(sys.argv) > 3:
            out: Dict[str, Any] = {"pages": _pages(data, int(sys.argv[3]))}
        else:
            out = UniversalDocumentService().read_here(file_bytes=data, filename=sys.argv[1], mime_type=sys.argv[2])
    except ValueError as error:
        out = {"error": str(error)[:300]}
    except BaseException:  # noqa: BLE001 - out of memory, a broken file, anything: the server only hears "not readable"
        out = {"error": UNREADABLE}
    sys.stdout.write(json.dumps(out))


if __name__ == "__main__":
    _main()
