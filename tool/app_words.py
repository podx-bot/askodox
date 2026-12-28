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
_FILL = re.compile(r"(?:askodoxFill|askodoxSaid|askodoxWordsFor)\(\s*")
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


def _template(src: str, i: int):
    """Reads one English Dart literal with `$` holes (adjacent literals allowed) from i.

    Returns (end, 'Bill {0} is ready', ['no']) or None; the value keeps the holes numbered in reading order."""
    out, holes, j, n = [], [], i, len(src)
    while True:
        if j >= n or src[j] not in "'\"":
            break
        q = src[j]
        if src.startswith(q * 3, j):
            return None
        k = j + 1
        while k < n and src[k] != q:
            c = src[k]
            if c == "\n" or c in "{}":
                return None
            if c == "\\":
                nxt = src[k + 1] if k + 1 < n else ""
                if nxt not in "nt'\"\\$" or not nxt:
                    return None
                out.append({"n": "\n", "t": "\t"}.get(nxt, nxt))
                k += 2
            elif c == "$" and src.startswith("${", k):
                e = _close(src, k + 1)
                if e is None:
                    return None
                out.append("{%d}" % len(holes))
                holes.append(src[k + 2:e].strip())
                k = e + 1
            elif c == "$":
                m = re.match(r"[A-Za-z_]\w*", src[k + 1:])
                if not m:
                    return None
                out.append("{%d}" % len(holes))
                holes.append(m.group(0))
                k += 1 + m.end()
            else:
                out.append(c)
                k += 1
        if k >= n:
            return None
        j = k + 1
        nxt = j + re.match(r"\s*", src[j:]).end()
        if nxt < n and src[nxt] in "'\"":
            j = nxt
            continue
        break
    return (j, "".join(out), holes) if holes else None


def _close(src: str, i: int):
    """The index of the `}` that closes the `{` at i, past strings inside the hole."""
    depth, k, n = 0, i, len(src)
    while k < n:
        c = src[k]
        if c in "'\"":
            k = _skip(src, k)
            if k is None:
                return None
            continue
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return k
        k += 1
    return None


def _skip(src: str, i: int):
    """The index after the string literal that starts at i (holes inside it are walked too)."""
    q, k, n = src[i], i + 1, len(src)
    while k < n and src[k] != q:
        if src[k] == "\n":
            return None
        if src[k] == "\\":
            k += 2
        elif src.startswith("${", k):
            e = _close(src, k + 1)
            if e is None:
                return None
            k = e + 1
        else:
            k += 1
    return k + 1 if k < n else None


def _any_end(src: str, i: int):
    """The end of a Telugu side (adjacent literals, holes allowed)."""
    j = None
    k = i
    while k < len(src) and src[k] in "'\"":
        if src.startswith(src[k] * 3, k):
            return None
        j = _skip(src, k)
        if j is None:
            return None
        k = j + re.match(r"\s*", src[j:]).end()
    return j


def scan_holes(src: str):
    """Yields (start, end, template, holes) of the English side of each `te ? '..' : '.. $x ..'`."""
    for m in _COND.finditer(src):
        a_end = _any_end(src, m.end())
        if a_end is None or not _TE.search(src[m.end():a_end]):
            continue
        colon = re.match(r"\s*:\s*", src[a_end:])
        if not colon:
            continue
        start = a_end + colon.end()
        b = _template(src, start)
        if not b:
            continue
        after = re.match(r"\s*", src[b[0]:]).end() + b[0]
        if after < len(src) and src[after] in ".[+?":
            continue
        if len(re.findall(r"[A-Za-z]", re.sub(r"\{\d+\}", "", b[1]))) < 2:  # only holes and marks: nothing to put into words
            continue
        yield start, b[0], b[1], b[2]


def _dart(text: str) -> str:
    q = '"' if "'" in text and '"' not in text else "'"
    text = text.replace("\\", "\\\\").replace(q, "\\" + q).replace("$", "\\$").replace("\n", "\\n").replace("\t", "\\t")
    return q + text + q


# Files whose `te` is the chat's or the page's own language, not the screen's: their English side is put into words by
# askodoxSaid (the chat's language) or askodoxWordsFor / askodoxFill (the screen's).
_CHAT = ("lib/features/home/", "lib/features/opportunities/")
_SENT = re.compile(r"(?:_submit\w*|_send\w*|_ask\w*|_runQuick\w*|handleSubmitted|contains|startsWith|==|RegExp)\(?\s*(?:text:\s*)?\(?$")


def rewrite_other() -> int:
    """Lines whose language is the chat's, and one short word inside a line ("${n} ${te ? 'మంది' : 'people'}")."""
    changed = 0
    for path in sorted((ROOT / "lib").rglob("*.dart")):
        rel = str(path.relative_to(ROOT))
        text = path.read_text(encoding="utf-8")
        if rel in SKIP or rel.endswith(".g.dart") or re.search(r"^part of ", text, re.M):
            continue
        other = bool(_OTHER_LANG.search(text))  # an ordinary page: only its short words inside a line are left here
        chat, before, at = other and rel.startswith(_CHAT), text, 0
        while True:
            m = _COND.search(text, at)
            if not m:
                break
            at = m.end()
            a_end = _any_end(text, m.end())
            if a_end is None or not _TE.search(text[m.end():a_end]) or _SENT.search(text[max(0, m.start() - 60):m.start()]):
                continue
            colon = re.match(r"\s*:\s*", text[a_end:])
            if not colon:
                continue
            start = a_end + colon.end()
            lit = _literal(text, start)
            hit = (lit[0], lit[1], []) if lit else _template(text, start)
            if not hit or _TE.search(hit[1]) or len(re.findall(r"[A-Za-z]", re.sub(r"\{\d+\}", "", hit[1]))) < 2:
                continue
            after = re.match(r"\s*", text[hit[0]:]).end() + hit[0]
            if after < len(text) and text[after] in ".[+?":
                continue
            in_hole = text[max(0, m.start() - 2):m.start()] in ("${", "{(") or text[max(0, m.start() - 3):m.start()] == "${("
            short = bool(_ID_LIKE.match(hit[1].strip()))
            if (short and not in_hole) or (not other and not (short and in_hole)):
                continue
            holes = f", [{', '.join(hit[2])}]" if hit[2] else ""
            name = "askodoxSaid" if chat else ("askodoxFill" if hit[2] else "askodoxWordsFor")
            text = text[:start] + f"{name}({_dart(hit[1])}{holes})" + text[hit[0]:]
            changed += 1
        if text != before:
            if "app_words.dart" not in text:
                text = _add_import(text, f"import '{'../' * (rel.count('/') - 1)}core/i18n/app_words.dart';\n")
            path.write_text(text, encoding="utf-8")
    return changed


def rewrite_holes() -> int:
    """`te ? 'తె $n' : 'Bill $n'` -> `te ? 'తె $n' : askodoxFill('Bill {0}', [n])` (inside out until none is left)."""
    changed = 0
    for path, rel in files():
        text = path.read_text(encoding="utf-8")
        before = text
        while True:
            hit = next(iter(scan_holes(text)), None)
            if hit is None:
                break
            start, end, template, holes = hit
            text = text[:start] + f"askodoxFill({_dart(template)}, [{', '.join(holes)}])" + text[end:]
            changed += 1
        if text != before:
            if "app_words.dart" not in text:
                depth = rel.count("/") - 1
                text = _add_import(text, f"import '{'../' * depth}core/i18n/app_words.dart';\n")
            path.write_text(text, encoding="utf-8")
    return changed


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
        if (_OTHER_LANG.search(src) and not parts) or (not parts and re.search(r"^part of ", src, re.M)):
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


# The server's own English lines that pages show as they come (kits, privacy notes, money library ...): add a line here by
# hand when a page shows it; the app puts it in the person's language on arrival (askodoxServerWords).
_SERVER = ROOT / "tool/server_words.json"


def words():
    out = set()
    for path, _ in files(parts=True):
        src = path.read_text(encoding="utf-8")
        if not re.search(r"^part of ", src, re.M) and not _OTHER_LANG.search(src):
            out |= {hit[5] for hit in scan(src)}
        out |= set(done_words(src))
        for m in _FILL.finditer(src):
            b = _literal(src, m.end())
            two = b or re.match(r"[^,'\"]+\?\s*", src[m.end():])  # askodoxFill(n > 1 ? '{0} hours' : '{0} hour', [n])
            if b:
                out.add(b[1])
            elif two:
                one = _literal(src, m.end() + two.end())
                colon = one and re.match(r"\s*:\s*", src[one[0]:])
                other = colon and _literal(src, one[0] + colon.end())
                out |= {x[1] for x in (one, other) if x}
    out |= {text for _, text, _ in arb_words()} | chat_labels() | pairs()
    out |= set(json.loads(_SERVER.read_text(encoding="utf-8")))
    return sorted(out)


_ARB = ROOT / "lib/config/localization/app_en.arb"
_L10N = ROOT / "lib/core/i18n/l10n_words.dart"


def arb_words():
    """[(getter, English with numbered holes, [placeholder names])] of the app's old word file (app_en.arb)."""
    data = json.loads(_ARB.read_text(encoding="utf-8"))
    out = []
    for key, text in data.items():
        if key.startswith("@") or not re.search(r"[A-Za-z]{2}", text) or text == "ASKODOX":
            continue
        names = re.findall(r"\{(\w+)\}", text)
        for i, name in enumerate(names):
            text = text.replace("{%s}" % name, "{%d}" % i, 1)
        out.append((key, text, names))
    return out


def chat_labels():
    """The English chat labels (conversation_language.dart, `_labels['en']`)."""
    src = (ROOT / "lib/features/home/domain/conversation_language.dart").read_text(encoding="utf-8")
    block = src[src.index("  'en': {", src.index("const _labels")):]
    block = block[:block.index("\n  },")]
    return {hit[1] for m in re.finditer(r"'\w+':\s*", block) for hit in [_literal(block, m.end())] if hit}


def l10n_file() -> str:
    lines = ["// Made by tool/app_words.py from app_en.arb: do not edit by hand.", "",
             "import 'package:flutter/foundation.dart';", "import 'package:flutter/widgets.dart';", "",
             "import '../../l10n_generated/app_localizations.dart';",
             "import '../../l10n_generated/app_localizations_en.dart';", "import 'app_words.dart';", "",
             "/// The words of app_en.arb in the screen language (app_words.dart), for every language but Telugu.",
             "class AskodoxL10nWords extends AppLocalizationsEn {"]
    for key, text, names in arb_words():
        lines.append("  @override")
        if names:
            args = ", ".join(f"Object {n}" for n in names)
            lines.append(f"  String {key}({args}) => askodoxFill({_dart(text)}, [{', '.join(names)}]);")
        else:
            lines.append(f"  String get {key} => askodoxWordsFor({_dart(text)});")
    lines += ["}", "", "class AskodoxL10nDelegate extends LocalizationsDelegate<AppLocalizations> {",
              "  const AskodoxL10nDelegate();", "", "  @override",
              "  bool isSupported(Locale locale) => AppLocalizations.delegate.isSupported(locale);", "", "  @override",
              "  Future<AppLocalizations> load(Locale locale) => locale.languageCode == 'te'",
              "      ? AppLocalizations.delegate.load(locale)",
              "      : SynchronousFuture<AppLocalizations>(AskodoxL10nWords());", "",
              "  @override", "  bool shouldReload(AskodoxL10nDelegate old) => false;", "}", ""]
    return "\n".join(lines)


# Word tables the app reads (what a person may type, item keys), and pages only ASKODOX's own staff see: not screen lines.
_NOT_WORDS = ("deal_brain/", "tool_intent_router", "pos_item_icons", "home_request_routing", "semantic_deal_input",
              "conversation_closing", "need_state", "camera_work_logic", "step_logic", "mobility_repository", "/admin/",
              "/staff/", "deal_prompt_policy", "eyes_logic", "chat_result_policy", "pdf", "l10n", "talk_lines",
              "mock_", "phone_os.dart", "steps/data", "conversation_language", "app_words")
_ALL_LINES = ("guide/screen_help.dart", "guide/page_questions.dart", "guide/picture_guide_steps.dart",
              "test_guide/test_guide_steps.dart")


def pairs():
    """English lines kept beside their Telugu in a table or a helper call: ('Rice', 'బియ్యం'), t('Save', 'సేవ్')."""
    out = set()
    for path in sorted((ROOT / "lib").rglob("*.dart")):
        rel = str(path.relative_to(ROOT))
        if any(x in rel for x in _NOT_WORDS):
            continue
        src = path.read_text(encoding="utf-8")
        lits, k = [], 0
        while k < len(src):
            if src.startswith("//", k):
                k = src.find("\n", k)
                if k < 0:
                    break
            elif src[k] in "'\"" and not src.startswith(src[k] * 3, k):
                end = _any_end(src, k)
                if end:
                    lits.append((k, end))
                    k = end
                    continue
            k += 1
        near = set()
        if rel.endswith(_ALL_LINES):
            near = {a[0] for a in lits}
        for a, b in zip(lits, lits[1:]):
            if not re.fullmatch(r"\s*,\s*(?:\w+:\s*)?", src[a[1]:b[0]]):
                continue
            x, y = src[a[0]:a[1]], src[b[0]:b[1]]
            if re.search(r"[\u0900-\u097F]", x + y) or bool(_TE.search(x)) == bool(_TE.search(y)):
                continue
            near.add(b[0] if _TE.search(x) else a[0])
        for i in near:
            lit = _literal(src, i)
            text = lit[1] if lit else ""
            if _TE.search(text) or not re.search(r"[A-Za-z]{2}", text) or len(text) > 700:
                continue
            if " " in text.strip() or re.match(r"[A-Z][a-z]", text):
                out.add(text)
    return out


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
        print("rewritten", rewrite(), "with holes", rewrite_holes(), "chat and guide", rewrite_other())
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
        if _L10N.read_text(encoding="utf-8") != l10n_file():
            print("lib/core/i18n/l10n_words.dart is out of date: run python3 tool/app_words.py")
            return 1
        return 0
    _L10N.write_text(l10n_file(), encoding="utf-8")
    OUT.write_text(json.dumps(data, ensure_ascii=False, indent=0) + "\n", encoding="utf-8")
    print("words", len(data))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
