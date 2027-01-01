#!/usr/bin/env python3
"""THE LAW AND PLAY STORE CHECK (owner 2027-01-01, after a reel "20 things so your site does not get sued": "keep all of this ready whenever a
build goes to Play; even when I forget, the agent must not; and when we change something, this changes at once").

What the app REALLY does (permissions, packages, outside services, cookies, switches) is held against what the policy pages SAY, and the
website is read for the rest of the twenty. A thing nobody wrote down = red, with the words of what to do. Needs no key and no net.

    python3 tool/legal_ready.py                    every check; 1 = something to put right
    python3 tool/legal_ready.py --bundle x.aab     also the permissions that are really inside the file for Play
    python3 tool/legal_ready.py --nightly          also: when were the laws and Play's rules last read
    python3 tool/legal_ready.py --policies-read    after a policy text was changed AND its date was raised: remember it
    --json FILE / --md FILE                        the same result for a machine / for a page

It is a check, not a lawyer: it proves that the pages are there and true to the code, never that a court would agree.
Facts: docs/legal/register.json. Rule: .claude/rules/legal-ready.md.
"""
from __future__ import annotations

import argparse
import fnmatch
import hashlib
import html
import json
import re
import subprocess
import sys
import tempfile
import zipfile
from datetime import date, datetime, timedelta
from html.parser import HTMLParser
from pathlib import Path
from typing import Any, Dict, List, Optional

ROOT = Path(__file__).resolve().parents[1]
REGISTER = ROOT / "docs/legal/register.json"
LEGAL = ("privacy", "terms", "cookies", "refunds", "pricing", "affiliate-disclosure", "accessibility")
# the twenty of the reel, in its order
TWENTY = ("Privacy policy", "Terms and conditions", "Cookie policy", "Cookie consent", "Refund policy", "Form consent", "Only necessary data",
          "Analytics tracking", "Third-party embeds", "Accessibility", "Alt text", "Colour contrast", "Keyboard-friendly forms", "Clear button labels",
          "No fake reviews", "No unsupported claims", "Business details", "Image copyright", "Local laws", "Other risks (Play Store)")
TRACKERS = re.compile(r"googletagmanager|google-analytics|gtag\(|connect\.facebook\.net|fbq\(|hotjar|clarity\.ms|mixpanel|segment\.com|doubleclick", re.I)
CLAIMS = re.compile(r"(?<![\w&])#\s?1\b(?!\d)|\bnumber one (?:app|in)|world.?s (?:first|best|no)|\b100\s?% (?:safe|secure|guaranteed|accurate)|\bbest (?:app )?in (?:india|the world)"
                    r"|\bguaranteed (?:income|profit|returns|results|sales)|నంబర్ వన్ యాప్|ప్రపంచంలోనే మొదటి", re.I)
REVIEWS = re.compile(r"\btestimonials?\b|trusted by [\d,]+|[\d,]+\+? (?:happy|satisfied) (?:customers|users)|\b4\.\d ?(?:★|stars? on)", re.I)
EMPTY_LABELS = {"click here", "here", "submit", "ok", "go", "button", "link"}
CONTRAST = (("--ax-day-ink", "--ax-paper"), ("--ax-day-muted", "--ax-paper"), ("--ax-day-muted", "--ax-mist"), ("--ax-on-night", "--ax-night"),
            ("--ax-on-night-muted", "--ax-night"), ("--ax-on-night-faint", "--ax-night"))
PICTURES = (".png", ".jpg", ".jpeg", ".webp", ".svg", ".gif", ".mp3", ".mp4", ".m4a", ".wav", ".ttf", ".otf", ".woff2")
NOT_SHIPPED = ("test/", "docs/", "tool/", "backend/tests/", "backend/tools/", "android/", "integration_test/")


class Page(HTMLParser):
    """One built page: its words, pictures, outside files, forms and buttons."""

    def __init__(self, text: str) -> None:
        super().__init__()
        self.lang, self.no_alt, self.outside, self.boxes, self.for_ids, self.buttons, self.forms, self.ticks = "", [], [], [], set(), [], 0, 0
        self._label, self._button, self._said, self._off, self.words = 0, False, "", 0, []
        self.feed(text)

    def handle_starttag(self, tag: str, attrs: Any) -> None:
        a = {k: v or "" for k, v in attrs}
        if tag in ("script", "style"):
            self._off += 1
        if tag == "html":
            self.lang = a.get("lang", "")
        if tag == "img" and "alt" not in a:
            self.no_alt.append(a.get("src", "?"))
        where = a.get("src", "") if tag in ("script", "iframe", "img", "video", "audio", "source", "embed") else a.get("href", "") if tag == "link" and a.get("rel") == "stylesheet" else ""
        if re.match(r"(?:https?:)?//", where):
            self.outside.append(where)
        if tag == "form" and "search" not in a.get("role", ""):
            self.forms += 1
        if tag == "label":
            self._label += 1
            self.for_ids.add(a.get("for", ""))
        if tag in ("input", "select", "textarea") and a.get("type") not in ("hidden", "submit", "button"):
            self.boxes.append((a.get("id", ""), bool(self._label or a.get("aria-label") or a.get("aria-labelledby")), a.get("name") or a.get("id") or tag))
            if a.get("type") == "checkbox" and "required" in a and "privacy" in a.get("name", ""):
                self.ticks += 1
        if tag == "button":
            self._button, self._said = True, a.get("aria-label", "")

    def handle_endtag(self, tag: str) -> None:
        if tag in ("script", "style"):
            self._off -= 1
        if tag == "label":
            self._label -= 1
        if tag == "button" and self._button:
            self.buttons.append(self._said.strip())
            self._button = False

    def handle_data(self, data: str) -> None:
        if self._off:
            return
        self.words.append(data)
        if self._button:
            self._said += data

    @property
    def text(self) -> str:
        return " ".join(" ".join(self.words).split())


class Findings:
    """`fix` = red. `look` = a person must decide or find out; it is said every time and never stops a build."""

    def __init__(self) -> None:
        self.rows: List[Dict[str, Any]] = []

    def fix(self, number: int, text: str) -> None:
        self.rows.append({"check": number, "level": "fix", "text": text})

    def look(self, number: int, text: str) -> None:
        self.rows.append({"check": number, "level": "look", "text": text})

    @property
    def red(self) -> List[Dict[str, Any]]:
        return [r for r in self.rows if r["level"] == "fix"]


def plain(text: str) -> str:
    return " ".join(html.unescape(text).replace("’", "'").split()).lower()


def files(root: Path, *starts: str) -> List[str]:
    return [f for f in subprocess.check_output(["git", "ls-files", *starts], cwd=root, text=True).splitlines() if f]


def site(root: Path) -> Dict[str, str]:
    """The website as it would go live, built with its own builder in a process of its own."""
    with tempfile.TemporaryDirectory() as box:
        code = "import sys, pathlib; sys.path.insert(0, '.'); import build; build.build(pathlib.Path(sys.argv[1]) / 'site', {}, pathlib.Path(sys.argv[1]) / 'r.caddy')"
        subprocess.run([sys.executable, "-c", code, box], cwd=root / "website", check=True, stdout=subprocess.DEVNULL)
        out = Path(box) / "site"
        return {("/" + str(p.parent.relative_to(out)).strip(".") if p.name == "index.html" else p.name).rstrip("/") or "/": p.read_text(encoding="utf-8")
                for p in sorted(out.rglob("*.html"))}


def mark_of(pages: Dict[str, Page], day: str) -> str:
    """The words of the policy pages without their date."""
    said = "\n".join(pages[f"/{name}"].text.replace(day, "") for name in LEGAL if f"/{name}" in pages)
    return hashlib.sha256(said.encode("utf-8")).hexdigest()[:16]


def bright(colour: str) -> float:
    parts = [int(colour[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    r, g, b = (c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in parts)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(one: str, two: str) -> float:
    high, low = sorted((bright(one), bright(two)), reverse=True)
    return (high + 0.05) / (low + 0.05)


def short(permission: str) -> str:
    return permission.rsplit(".", 1)[-1]


def asked_permissions(root: Path) -> Dict[str, bool]:
    """Name -> True when it goes to Play. From our own manifest and the scripts that add to it; what packages add is read from the bundle."""
    text = re.sub(r"<!--.*?-->", "", (root / "android/app/src/main/AndroidManifest.xml").read_text(encoding="utf-8"), flags=re.S)
    found = {short(m[1]) for m in re.finditer(r'<uses-permission[^>]*android:name="([^"]+)"[^>]*>', text) if 'tools:node="remove"' not in m[0]}
    for script in files(root, "tool/*.sh", "tool/*.xml"):
        found |= {short(p) for p in re.findall(r'uses-permission android:name="(android\.permission\.[A-Z_]+)"', (root / script).read_text(encoding="utf-8"))}
        found |= {short(p) for p in re.findall(r'android\.permission\.(BIND_[A-Z_]+)', (root / script).read_text(encoding="utf-8"))}
    drop = re.search(r"DROP_PERMISSIONS = \((.*?)\)", (root / "tool/play_manifest_strip.py").read_text(encoding="utf-8"), flags=re.S)
    dropped = {short(p) for p in re.findall(r'"([^"]+)"', drop[1])} if drop else set()
    return {p: p not in dropped for p in found}


def bundle_permissions(path: Path) -> set:
    """Read straight from the file for Play (its manifest keeps names as plain letters)."""
    with zipfile.ZipFile(path) as box:
        raw = box.read("base/manifest/AndroidManifest.xml")
    return {short(m.decode()) for m in re.findall(rb"[a-z][a-z0-9_.]*\.(?:permission\.)?[A-Z][A-Z0-9_]{2,}(?=[^A-Za-z0-9_])", raw) if b"permission" in m or b"PERMISSION" in m}


def check(root: Path = ROOT, *, register: Optional[Dict[str, Any]] = None, bundle: Optional[Path] = None, nightly: bool = False,
          today: Optional[date] = None, built: Optional[Dict[str, str]] = None) -> Findings:
    f = Findings()
    reg = register or json.loads((root / "docs/legal/register.json").read_text(encoding="utf-8"))
    config = json.loads((root / "website/config/site.json").read_text(encoding="utf-8"))
    today = today or date.today()
    raw = built if built is not None else site(root)
    pages = {name: Page(text) for name, text in raw.items()}
    words = {name: plain(page.text) for name, page in pages.items()}
    policy, cookie = words.get("/privacy", ""), words.get("/cookies", "")
    everything = " ".join(words.values())

    def says(text: str, where: str = policy) -> bool:
        return plain(text) in where

    # 1, 2, 3, 5: the pages, and a date that moves when their words move
    for number, name in ((1, "privacy"), (2, "terms"), (3, "cookies"), (5, "refunds")):
        if len(words.get(f"/{name}", "")) < 600:
            f.fix(number, f"The page askodox.com/{name}/ is missing or nearly empty.")
    day = config["site"]["policies_effective_date"]
    try:
        if datetime.strptime(day, "%d %B %Y").date() > today + timedelta(days=1):
            f.fix(1, f"The policies carry a date that has not come yet ({day}).")
    except ValueError:
        f.fix(1, f"The date of the policies cannot be read: {day} (write it like 1 January 2027).")
    kept = reg["said_in_policies"]
    if mark_of(pages, day) != kept["mark"]:
        f.fix(1, "The words of a policy page changed. Raise `policies_effective_date` in website/config/site.json, then run: python3 tool/legal_ready.py --policies-read"
              if day == kept["date"] else "The policies have new words and a new date. Run: python3 tool/legal_ready.py --policies-read")
    # 4, 8: nothing that follows people; every cookie and browser note is told
    for name, text in raw.items():
        if TRACKERS.search(text):
            f.fix(8, f"{name}: a tracker came into the page. The cookie page says there is none: take it out, or ask for consent first and say so.")
    for path in files(root, "website/static/js", "backend/app"):
        if not path.endswith((".js", ".py", ".html")):
            continue
        text, name = (root / path).read_text(encoding="utf-8"), path.rsplit("/", 1)[-1]
        if path.endswith((".js", ".html")) and TRACKERS.search(text):
            f.fix(8, f"{path}: a tracker came in.")
        for what, pattern in (("cookies", r"\.set_cookie\(|document\.cookie\s*="), ("browser_storage", r"(?:local|session)Storage\.setItem")):
            if re.search(pattern, text):
                told = reg[what].get(name)
                if not told:
                    f.fix(4, f"{path} keeps something in the browser ({what}) that the cookie page does not tell. Write it there and in the register.")
                elif told != "staff only" and not says(told, cookie):
                    f.fix(4, f"The cookie page no longer tells what {name} keeps (\"{told}\").")
    # 6, 13, 14, 9, 10, 11: every page of the website
    for name, page in pages.items():
        if page.forms > page.ticks:
            f.fix(6, f"{name}: a form without the consent line of the privacy policy (use form_tail in website/pages.py).")
        for box, labelled, what in page.boxes:
            if not labelled and not (box and box in page.for_ids):
                f.fix(13, f"{name}: the box \"{what}\" has no label.")
        for said in page.buttons:
            if not said or said.lower() in EMPTY_LABELS:
                f.fix(14, f"{name}: a button does not say what it does (\"{said}\").")
        for where in page.outside:
            f.fix(9, f"{name}: a file comes from outside ({where[:80]}). Keep it on our own server, or tell it in the privacy policy.")
        if not page.lang:
            f.fix(10, f"{name}: the page does not say its language.")
        for picture in page.no_alt:
            f.fix(11, f"{name}: the picture {picture} has no alt text.")
    if "/accessibility" not in words:
        f.fix(10, "The accessibility page is missing.")
    colours = dict(re.findall(r"(--ax-[\w-]+):\s*(#[0-9A-Fa-f]{6})", (root / "website/static/css/tokens.css").read_text(encoding="utf-8")))
    for ink, paper in CONTRAST:
        if ink in colours and paper in colours and contrast(colours[ink], colours[paper]) < 4.5:
            f.fix(12, f"The letters {ink} on {paper} are too pale ({contrast(colours[ink], colours[paper]):.1f}, at least 4.5).")
    # 15, 16: what is said about ourselves
    for name, page in pages.items():
        for number, pattern, why in ((15, REVIEWS, "sounds like a review or a number of customers nobody can prove"), (16, CLAIMS, "is a claim nobody can prove")):
            hit = pattern.search(page.text)
            if hit:
                f.fix(number, f"{name}: \"{hit[0]}\" {why}. Take it out.")
    for path in files(root, "lib/*.dart", "lib/**/*.dart"):
        for line in re.findall(r"'(?:[^'\\\n]|\\.)*'", (root / path).read_text(encoding="utf-8")):
            hit = CLAIMS.search(line)
            if hit and "{" not in line and "$" not in line:
                f.fix(16, f"{path}: \"{hit[0]}\" is a claim nobody can prove.")
    # 17: who we are
    for key in ("legal_name", "legal_address", "grievance_officer"):
        if not config["site"].get(key) or plain(config["site"][key]) not in policy:
            f.fix(17, f"The privacy policy does not show `{key}`.")
    if plain(config["contact"]["support_email"]) not in words.get("/contact", ""):
        f.fix(17, "The contact page does not show our e-mail.")
    # 18: whose pictures, letters and sounds
    folders = sorted({str(Path(p).parent) for p in files(root) if p.endswith(PICTURES) and not p.startswith(NOT_SHIPPED)})
    for folder in folders:
        source = reg["pictures"].get(folder)
        if not source:
            f.fix(18, f"{folder}: nobody wrote down whose pictures / letters / sounds these are. Add a row in `pictures`.")
        elif source == "?":
            f.look(18, f"{folder}: whose pictures are these? Ask the owner, then write it in `pictures`.")
    # 19: the laws we answer to
    site_facts = {key: plain(str(config["site"].get(key) or "")) for key in ("legal_name", "legal_address")}
    for law in reg["laws"]:
        for needed in law["words"]:
            if not says(site_facts.get(needed, needed), everything):
                f.fix(19, f"{law['name']}: the pages no longer say \"{needed}\".")
    if nightly and (today - date.fromisoformat(reg["laws_read_on"])).days > reg["laws_every_days"]:
        f.look(19, f"The laws and Google Play's rules were last read on {reg['laws_read_on']}. Read them again, then raise `laws_read_on`.")
    # 7 + 20: what the app really takes, and what the policy says about it
    asked = asked_permissions(root)
    if bundle:
        asked = {**{p: False for p in asked}, **{p: True for p in bundle_permissions(bundle)}}
        if not any(asked.values()):
            f.fix(20, "The permissions inside the file for Play could not be read.")
    for name in sorted(asked):
        row = reg["permissions"].get(name)
        if not row:
            f.fix(7, f"The app asks for a new permission {name}. Is it needed? If yes: a row in `permissions`, its words in the privacy policy, and Play's Data safety answers.")
            continue
        if row.get("policy") and not says(row["policy"]):
            f.fix(7, f"{name}: the privacy policy no longer says \"{row['policy']}\".")
        # the scripts can add these, a switch decides; only the finished file proves it
        if bundle and asked[name] and row.get("not_in_play"):
            f.fix(20, f"{name} is inside the file for Play, and it may not be: {row.get('play') or row['why']}.")
        if not bundle and asked[name] and row.get("not_in_play") and not name.startswith("BIND_"):
            f.fix(20, f"{name} would go to Play (tool/play_manifest_strip.py no longer takes it out): {row.get('play') or row['why']}.")
    hosts: Dict[str, str] = {}
    for path in files(root, "lib", "backend/app"):
        if path.endswith((".dart", ".py")):
            for host in re.findall(r"https?://([A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+)", (root / path).read_text(encoding="utf-8")):
                hosts.setdefault(host.lower(), path)
    for host, path in sorted(hosts.items()):
        if host in reg["services"]:
            if not says(reg["services"][host]):
                f.fix(9, f"{host} works for us, and the privacy policy does not name \"{reg['services'][host]}\".")
        elif host not in reg["not_used_now"] and not any(fnmatch.fnmatch(host, p) for p in reg["only_links"]):
            f.fix(9, f"A new outside address {host} in {path}. Does anything of a user go there? Yes: name it in the privacy policy and in `services`. Only a link: `only_links`.")
    spec = (root / "pubspec.yaml").read_text(encoding="utf-8")
    spec = spec[spec.index("\ndependencies:"):]
    spec = spec[:re.search(r"\n(?!dependencies:)[a-z_]+:", spec).start()]
    for package in re.findall(r"^  ([a-z][a-z0-9_]*):", spec, flags=re.M):
        told = reg["packages"]["policy"].get(package)
        if told and not says(told):
            f.fix(20, f"The package {package}: the privacy policy no longer says \"{told}\".")
        elif not told and package not in reg["packages"]["nothing_leaves"]:
            f.fix(20, f"A new package {package}. What does it take from the phone? Write it in `packages`, and in the privacy policy when it takes something.")
    for door in reg["doors"]:
        if not re.search(door["today"], (root / door["file"]).read_text(encoding="utf-8"), flags=re.M):
            f.fix(20, f"\"{door['name']}\" was opened or changed ({door['file']}). Before it goes out: {door['when_changed']}. Put that right, then change the row in `doors`.")
    return f


def as_page(f: Findings) -> str:
    red = {r["check"] for r in f.red}
    look = {r["check"] for r in f.rows if r["level"] == "look"}
    lines = [f"**Law and Play Store check: {'nothing to put right' if not red else str(len(f.red)) + ' to put right'}**", "", "| | |", "|---|---|"]
    lines += [f"| {'❌' if i in red else '👀' if i in look else '✅'} | {i}. {name} |" for i, name in enumerate(TWENTY, 1)]
    if f.rows:
        lines += [""] + [f"- {'❌' if r['level'] == 'fix' else '👀'} {TWENTY[r['check'] - 1]}: {r['text']}" for r in f.rows]
    return "\n".join(lines) + "\n"


def remember(root: Path = ROOT, today: Optional[date] = None) -> str:
    path = root / "docs/legal/register.json"
    reg = json.loads(path.read_text(encoding="utf-8"))
    day = json.loads((root / "website/config/site.json").read_text(encoding="utf-8"))["site"]["policies_effective_date"]
    mark = mark_of({n: Page(t) for n, t in site(root).items()}, day)
    if mark != reg["said_in_policies"]["mark"] and day == reg["said_in_policies"]["date"] and datetime.strptime(day, "%d %B %Y").date() != (today or date.today()):
        raise SystemExit("The words changed and the date did not: raise `policies_effective_date` in website/config/site.json first.")
    reg["said_in_policies"] = {"date": day, "mark": mark}
    path.write_text(json.dumps(reg, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    return f"Remembered: {day}, {mark}"


def main() -> int:
    ask = argparse.ArgumentParser(description="The law and Play Store check")
    ask.add_argument("--bundle", type=Path)
    ask.add_argument("--nightly", action="store_true")
    ask.add_argument("--policies-read", action="store_true")
    ask.add_argument("--json", type=Path)
    ask.add_argument("--md", type=Path)
    a = ask.parse_args()
    if a.policies_read:
        print(remember())
        return 0
    found = check(bundle=a.bundle, nightly=a.nightly)
    text = as_page(found)
    print(text)
    if a.md:
        a.md.write_text(text, encoding="utf-8")
    if a.json:
        a.json.write_text(json.dumps({"red": len(found.red), "rows": found.rows}, ensure_ascii=False), encoding="utf-8")
    return 1 if found.red else 0


if __name__ == "__main__":
    sys.exit(main())
