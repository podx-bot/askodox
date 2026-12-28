"""Universal ASKODOX file/document extraction foundation."""
from __future__ import annotations

import csv
import io
import json
import os
import subprocess
import sys
import threading
import zipfile
from pathlib import Path
from typing import Any, Dict

# The three readers (docx, openpyxl, pypdf) are loaded only where a file is really read: in the small process below.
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


class UniversalDocumentService:
    MAX_TEXT_CHARS = 120_000

    def analyze(self, *, file_bytes: bytes, filename: str, mime_type: str | None = None) -> Dict[str, Any]:
        """Reads one file somebody sent. A PDF, Word or Excel file is read in its own small process with a limit on time and
        memory: a 75 KB file made to unpack for ever then stops only itself, never the server that every shop uses (full
        audit 2026-12-28). Text, CSV and JSON are read here."""
        if not file_bytes:
            raise ValueError("empty file")
        name, mime = Path(filename or "upload").name, str(mime_type or "").casefold().strip()
        if self._kind(name, mime) not in ("pdf", "spreadsheet", "document"):
            return self.read_here(file_bytes=file_bytes, filename=filename, mime_type=mime_type)
        if not _AT_ONCE.acquire(timeout=READ_SECONDS):
            raise ValueError(BUSY)
        try:
            done = subprocess.run([sys.executable, "-I", os.path.abspath(__file__), name[:200], mime[:120]], input=file_bytes,
                                  capture_output=True, timeout=READ_SECONDS, env={"PATH": os.environ.get("PATH", "/usr/bin:/bin")},
                                  preexec_fn=_limits if os.name == "posix" else None)
            out = json.loads(done.stdout.decode("utf-8") or "{}")
        except (subprocess.TimeoutExpired, OSError, ValueError) as error:
            raise ValueError(UNREADABLE) from error
        finally:
            _AT_ONCE.release()
        if not isinstance(out, dict) or "text" not in out:
            raise ValueError(str((out or {}).get("error") or UNREADABLE) if isinstance(out, dict) else UNREADABLE)
        return {**out, "mime_type": mime_type or None}

    @staticmethod
    def _kind(name: str, mime: str) -> str:
        suffix = Path(name).suffix.casefold()
        if suffix == ".pdf" or mime == "application/pdf":
            return "pdf"
        if suffix in {".xlsx", ".xlsm"} or "spreadsheet" in mime or "excel" in mime:
            return "spreadsheet"
        if suffix == ".docx" or "wordprocessingml" in mime:
            return "document"
        return ""

    def read_here(self, *, file_bytes: bytes, filename: str, mime_type: str | None = None) -> Dict[str, Any]:

        name = Path(filename or "upload").name
        suffix = Path(name).suffix.casefold()
        mime = str(mime_type or "").casefold().strip()
        kind = self._kind(name, mime)

        if kind == "pdf":
            text, metadata = self._pdf(file_bytes)
        elif kind == "spreadsheet":
            text, metadata = self._xlsx(file_bytes)
        elif kind == "document":
            text, metadata = self._docx(file_bytes)
        elif suffix == ".csv" or mime in {"text/csv", "application/csv"}:
            text, metadata = self._csv(file_bytes)
            kind = "csv"
        elif suffix == ".json" or mime == "application/json":
            text, metadata = self._json(file_bytes)
            kind = "json"
        elif suffix in {".txt", ".md", ".log"} or mime.startswith("text/"):
            text = self._decode(file_bytes)
            metadata = {"lines": len(text.splitlines())}
            kind = "text"
        else:
            raise ValueError("unsupported file type")

        normalized = "\n".join(line.rstrip() for line in text.splitlines()).strip()
        return {
            "kind": kind,
            "filename": name,
            "mime_type": mime_type or None,
            "text": normalized[: self.MAX_TEXT_CHARS],
            "truncated": len(normalized) > self.MAX_TEXT_CHARS,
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
            if index > 300 or size > 4 * self.MAX_TEXT_CHARS:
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
        decoded = self._decode(data)
        rows = list(csv.reader(io.StringIO(decoded)))
        text = "\n".join("\t".join(cell for cell in row) for row in rows)
        columns = max((len(row) for row in rows), default=0)
        return text, {"rows": len(rows), "columns": columns}

    def _json(self, data: bytes) -> tuple[str, Dict[str, Any]]:
        parsed = json.loads(self._decode(data))
        text = json.dumps(parsed, ensure_ascii=False, indent=2)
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


def _main() -> None:  # the small process: file on stdin, name and kind as words, the answer as JSON
    data = sys.stdin.buffer.read()
    try:
        out = UniversalDocumentService().read_here(file_bytes=data, filename=sys.argv[1], mime_type=sys.argv[2])
    except ValueError as error:
        out = {"error": str(error)[:300]}
    except BaseException:  # noqa: BLE001 - out of memory, a broken file, anything: the server only hears "not readable"
        out = {"error": UNREADABLE}
    sys.stdout.write(json.dumps(out))


if __name__ == "__main__":
    _main()
