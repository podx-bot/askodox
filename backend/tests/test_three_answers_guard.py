"""Guard: there is NO "ఆపు" word anywhere in ASKODOX (owner 2026-12-20).

Owner's words (2026-12-20): "ఆపు అనే పదం లేదు ... సరిచెయ్యి లేదా దాన్ని ఎడిట్ చేయడం అంతే తప్ప ఆపు అనే పదం లేదు
ఎక్కడ. కాదు అన్నా అదే అర్థం". Every choice is exactly three: అవును / సరిచెయ్యి / కాదు (కాదు already means stop).

This test walks the app (lib/**/*.dart), the Android code (android/app/src/main/**/*.kt) and the server
(backend/app/**/*.py, backend/app/**/*.json) and fails, listing file:line, on:

* the bare word ఆపు (not a longer Telugu word that starts with it), on a line that is NOT marked ``heard-word``.
  Parsers of what a person SAYS may keep hearing ఆపు (people still say it, it is treated as కాదు): mark that line
  with a trailing comment containing ``heard-word`` (Dart ``// heard-word``, Python ``# heard-word``).
  Two notes that only NAME the rule are allowed: "no ఆపు" (e.g. "(owner 2026-12-20: no ఆపు)") and the AI-prompt
  line 'Never write the word "ఆపు"'.
* the old three "అవును / కాదు / ఆపు" anywhere (even on a heard-word line).
"""
from __future__ import annotations

import re
from pathlib import Path
from typing import Iterable, List, Tuple

ROOT = Path(__file__).resolve().parents[2]  # the repo root = parent of backend/
GLOBS: Tuple[Tuple[str, str], ...] = (
    ("lib", "*.dart"),
    ("backend/app", "*.py"),
    ("backend/app", "*.json"),
    ("android/app/src/main", "*.kt"),
)
BARE = re.compile(r"ఆపు(?![\u0C00-\u0C7F])")
OLD_THREE = "అవును / కాదు / ఆపు"
MARK = "heard-word"
# Notes that only name the rule itself (they are not a word a person sees or hears as a choice).
ALLOWED_NOTES = (re.compile(r"\bno ఆపు(?![\u0C00-\u0C7F])"), re.compile(r"the word \"ఆపు\""))

RULE = ('Owner 2026-12-20: "ఆపు అనే పదం లేదు ... సరిచెయ్యి లేదా దాన్ని ఎడిట్ చేయడం అంతే తప్ప ఆపు అనే పదం లేదు '
        'ఎక్కడ. కాదు అన్నా అదే అర్థం". Use అవును / సరిచెయ్యి / కాదు (Hindi हाँ / बदलें / नहीं; English Yes / Change / '
        'No); a control that ends a running thing says ముగించు. A parser that must still HEAR ఆపు marks that line '
        'with a "heard-word" comment.')


def _strip_notes(line: str) -> str:
    for note in ALLOWED_NOTES:
        line = note.sub("", line)
    return line


def _files(globs: Iterable[Tuple[str, str]] = GLOBS) -> List[Path]:
    out: List[Path] = []
    for folder, pattern in globs:
        base = ROOT / folder
        if base.is_dir():
            out.extend(p for p in sorted(base.rglob(pattern)) if p.is_file())
    return out


def find(globs: Iterable[Tuple[str, str]] = GLOBS) -> Tuple[List[str], List[str]]:
    """(bare ఆపు lines without heard-word, lines with the old three) as "path:line: text"."""
    bare: List[str] = []
    old: List[str] = []
    for path in _files(globs):
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        if "ఆపు" not in text:
            continue
        rel = path.relative_to(ROOT).as_posix()
        for number, line in enumerate(text.splitlines(), 1):
            if "ఆపు" not in line:
                continue
            where = f"{rel}:{number}: {line.strip()[:160]}"
            if OLD_THREE in line:
                old.append(where)
            if MARK in line:
                continue
            if BARE.search(_strip_notes(line)):
                bare.append(where)
    return bare, old


def _message(bare: List[str], old: List[str]) -> str:
    parts = [RULE]
    if old:
        parts.append(f"\nThe old three '{OLD_THREE}' is still here ({len(old)}):\n" + "\n".join(old))
    if bare:
        parts.append(f"\nThe word ఆపు is still here ({len(bare)}; not a heard-word line):\n" + "\n".join(bare))
    return "\n".join(parts)


def test_no_apu_word_anywhere() -> None:
    bare, old = find()
    assert not bare and not old, _message(bare, old)


def test_guard_sees_a_bare_apu_and_skips_heard_words() -> None:
    assert BARE.search("అవును / కాదు / ఆపు")
    assert BARE.search('"stop": "ఆపు"')
    assert not BARE.search("ఆపుతాను")  # a longer word is not the bare ఆపు
    line = '_NO = r"వద్దు|ఆపు"  # heard-word'
    assert MARK in line
    assert not BARE.search(_strip_notes("(owner 2026-12-20: no ఆపు)"))
    assert not BARE.search(_strip_notes('Never write the word "ఆపు"; the answers are అవును / సరిచెయ్యి / కాదు.'))
    assert BARE.search(_strip_notes('no ఆపు here, but "stop": "ఆపు" is a label'))
