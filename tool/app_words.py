#!/usr/bin/env python3
"""App words in every language (design docs/designs/app-words-every-language/).

Finds every `te ? '<telugu>' : '<english>'` in lib/ where both sides are plain string literals (no `$`, adjacent
literals allowed), writes the English sides to backend/app/assets/app_words_en.json (the server's allow-list), and
with --rewrite turns those exact expressions into `askodoxWords(te, '<telugu>', '<english>')`.
"""
from __future__ import annotations

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "backend/app/assets/app_words_en.json"
SKIP = {"lib/core/i18n/app_words.dart"}
_COND = re.compile(r"(?<![\w.$!])(te|_te|isTe)\s*\?\s*")
_DONE = re.compile(r"(?:askodoxWords|askodoxBoth)\(\s*(?:te|_te|isTe)\s*,\s*")
# A file whose `te` comes from a reply / voice / guide language, not the screen: left as it is (design review A.3).
_OTHER_LANG = re.compile(r"\bte\s*=\s*(?:\(?\s*)?(?:widget\.)?(?:lang|language|_lang|_language|reply\w*|voice\w*|locale)\b\s*==")
_ID_LIKE = re.compile(r"^(?:[a-z_]{1,12}|[a-z]{2,3}-[A-Z]{2})$")
_TE = re.compile(r"[\u0C00-\u0C7F]")


def _literal(src: str, i: int):
    """Reads one Dart string literal (with adjacent literals) from i; returns (end, value) or None."""
    parts, j, n = [], i, len(src)
    while True:
        k = j
        raw = src.startswith("r", k)
        if raw:
            k += 1
        if k >= n or src[k] not in "'\"":
            break
        q = src[k]
        if src.startswith(q * 3, k):
            return None  # triple-quoted: leave alone
        k += 1
        buf = []
        while k < n and src[k] != q:
            c = src[k]
            if c == "\n":
                return None
            if c == "\\" and not raw:
                nxt = src[k + 1] if k + 1 < n else ""
                if nxt in "nt":
                    buf.append("\n" if nxt == "n" else "\t")
                elif nxt in "'\"\\$":
                    buf.append(nxt)
                else:
                    return None  # \u.. and friends: leave alone
                k += 2
                continue
            if c == "$" and not raw:
                return None  # interpolation: not in v1
            buf.append(c)
            k += 1
        if k >= n:
            return None
        parts.append("".join(buf))
        j = k + 1
        m = re.match(r"\s*", src[j:])  # adjacent literal on the same or next line
        nxt = j + m.end()
        if nxt < n and (src[nxt] in "'\"" or (src[nxt] == "r" and nxt + 1 < n and src[nxt + 1] in "'\"")):
            j = nxt
            continue
        break
    if not parts:
        return None
    return j, "".join(parts)


def scan(src: str):
    """Yields (start, end, cond, te_src, en_src, en_value) for each simple te ? '..' : '..'."""
    for m in _COND.finditer(src):
        a = _literal(src, m.end())
        if not a:
            continue
        a_end, te_val = a
        colon = re.match(r"\s*:\s*", src[a_end:])
        if not colon:
            continue
        b_start = a_end + colon.end()
        b = _literal(src, b_start)
        if not b:
            continue
        b_end, en_val = b
        after = re.match(r"\s*", src[b_end:]).end() + b_end
        if after < len(src) and src[after] in ".[+?":  # part of a bigger expression: leave alone
            continue
        if not en_val.strip() or not re.search(r"[A-Za-z]", en_val) or _TE.search(en_val):
            continue
        if not _TE.search(te_val) or _ID_LIKE.match(en_val.strip()):  # data values ('te' : 'en', keys) are not words
            continue
        yield m.start(), b_end, m.group(1), src[m.end():a_end], src[b_start:b_end], en_val


def files(parts: bool = False):
    """``parts`` = also `part of` files: they cannot take an import (never rewritten), but the words they already ask
    for with askodoxWords belong in the allow-list (2026-12-23: the chat cards' words stayed English for Hindi ...)."""
    for path in sorted((ROOT / "lib").rglob("*.dart")):
        rel = str(path.relative_to(ROOT))
        if rel in SKIP or rel.endswith(".g.dart"):
            continue
        src = path.read_text(encoding="utf-8")
        if _OTHER_LANG.search(src) or (not parts and re.search(r"^part of ", src, re.M)):
            continue
        yield path, rel


def done_words(src: str):
    """English sides of calls already rewritten (the allow-list must keep them after the codemod)."""
    for m in _DONE.finditer(src):
        a = _literal(src, m.end())
        if not a:
            continue
        comma = re.match(r"\s*,\s*", src[a[0]:])
        if not comma:
            continue
        b = _literal(src, a[0] + comma.end())
        if b:
            yield b[1]


def words():
    out = set()
    for path, _ in files(parts=True):
        src = path.read_text(encoding="utf-8")
        if not re.search(r"^part of ", src, re.M):
            out |= {hit[5] for hit in scan(src)}
        out |= set(done_words(src))
    return sorted(out)


def rewrite() -> int:
    changed = 0
    for path, rel in files():
        src = path.read_text(encoding="utf-8")
        hits = list(scan(src))
        if not hits:
            continue
        out, last = [], 0
        for start, end, cond, te_src, en_src, _ in hits:
            out.append(src[last:start])
            out.append(f"askodoxWords({cond}, {te_src.strip()}, {en_src.strip()})")
            last = end
            changed += 1
        out.append(src[last:])
        text = "".join(out)
        if "app_words.dart" not in text:
            depth = rel.count("/") - 1  # lib/a/b.dart -> ../
            imp = "../" * depth + "core/i18n/app_words.dart" if depth else "core/i18n/app_words.dart"
            text = _add_import(text, f"import '{imp}';\n")
        path.write_text(text, encoding="utf-8")
    return changed


def _add_import(text: str, line: str) -> str:
    lines = text.splitlines(keepends=True)
    last = -1
    for i, l in enumerate(lines):
        if l.startswith("import ") or l.startswith("export "):
            last = i
            while not lines[last].rstrip().endswith(";"):
                last += 1
        elif l.startswith("part ") or l.startswith("library ") or l.startswith("part of"):
            if l.startswith("part of"):
                return text  # a part file takes its imports from the library
    if last < 0:
        for i, l in enumerate(lines):
            if l.startswith("library"):
                lines.insert(i + 1, "\n" + line)
                return "".join(lines)
        return line + text
    lines.insert(last + 1, line)
    return "".join(lines)


def main(argv):
    if "--rewrite" in argv:
        print("rewritten", rewrite())
    data = words()
    if "--leftover" in argv:  # CI: a rewritable te ? '..' : '..' left in the code stays English for other languages
        left = [(rel, h[5][:40]) for p, rel in files() for h in scan(p.read_text(encoding="utf-8"))]
        for rel, en in left[:20]:
            print("left:", rel, en)
        return 1 if left else 0
    if "--check" in argv:
        old = json.loads(OUT.read_text(encoding="utf-8")) if OUT.exists() else []
        if old != data:
            print(f"app_words_en.json is out of date ({len(old)} vs {len(data)}): run python3 tool/app_words.py")
            return 1
        return 0
    OUT.write_text(json.dumps(data, ensure_ascii=False, indent=0) + "\n", encoding="utf-8")
    print("words", len(data))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
