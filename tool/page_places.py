#!/usr/bin/env python3
"""Where every page of the app is, read from the app's own code, for the chat (owner 2026-12-30: the chat said "open the three lines"
for a page that had moved under the button in the chat box).

lib/features/agents/agent_pages.dart (groups, headings) + lib/features/money_home/money_home_pages.dart (names) ->
backend/app/assets/page_places.json. Run it after moving, adding or naming a page; ``--check`` = is the file still right."""
from __future__ import annotations

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "backend/app/assets/page_places.json"
_STR = r"""('(?:[^'\\]|\\.)*'|"[^"]*")"""


def _plain(text: str) -> str:
    return text[1:-1].replace("\\'", "'")


def _names(source: str) -> dict[str, list[str]]:
    found = re.findall(rf"AskodoxLaunchPage\({_STR},\s*{_STR},\s*{_STR}", source)
    found += re.findall(rf"_SellerSpec\({_STR},\s*'[\w.-]+',\s*{_STR},\s*{_STR}", source)
    out = {_plain(page): [_plain(te), _plain(en)] for page, en, te in found}
    # A page with one address of its own gets its button in the chat too ($shop pages have a /my-shop/ address instead).
    for page, route in re.findall(r"AskodoxLaunchPage\('([\w.]+)',(?:(?!AskodoxLaunchPage)[^;])*?route:\s*'([^'$]+)'", source):
        out[page].append(route)
    return out


def build() -> dict:
    agents = (ROOT / "lib/features/agents/agent_pages.dart").read_text("utf-8")
    pages = (ROOT / "lib/features/money_home/money_home_pages.dart").read_text("utf-8")
    names = _names(pages + agents)
    earn = re.findall(r"'(s\.\w+)'", re.search(r"askodoxEarnPageIds = \[(.*?)\]", pages, re.S).group(1))
    inside = set(re.findall(r"'(s\.\w+)'", re.search(r"_mergedIntoItems = \{(.*?)\}", pages, re.S).group(1)))
    words = rf"\(te\) => askodoxWords\(te, {_STR}, {_STR}\)"
    out: dict = {}
    for side, listed, sections in (("me", "_buyer", "_buyerSections"), ("shop", "_seller", "_sellerSections")):
        titles = {key: [_plain(te), _plain(en)] for key, te, en in
                  re.findall(rf"AskodoxAgent\('(\w+)', {words}", agents.split(f"final {listed} =", 1)[1].split("\n];", 1)[0])}
        groups = []
        for key, body in re.findall(r"\n  '(\w+)': \[(.*?)\n  \]", agents.split(f"final {sections} =", 1)[1].split("\n};", 1)[0], re.S):
            rows = []
            for te, en, ids in re.findall(rf"AskodoxAgentSection\({words}, (\[.*?\]|askodoxEarnPageIds)\)", body, re.S):
                mine = earn if ids == "askodoxEarnPageIds" else re.findall(r"'([sb]\.\w+)'", ids)
                rows.append({"title": [_plain(te), _plain(en)], "pages": {p: names[p] for p in mine if p not in inside}})
            groups.append({"id": key, "title": titles[key], "sections": rows})
        out[side] = groups
    return out


def main() -> int:
    text = json.dumps(build(), ensure_ascii=False, indent=1) + "\n"
    if "--check" in sys.argv:
        if not OUT.exists() or OUT.read_text("utf-8") != text:
            print("page_places.json is old: run python3 tool/page_places.py")
            return 1
        return 0
    OUT.write_text(text, "utf-8")
    print(f"{OUT.relative_to(ROOT)} written")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
