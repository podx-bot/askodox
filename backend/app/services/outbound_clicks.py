"""Outbound taps: how many people ASKODOX sends to Amazon, Flipkart, insurance and other sites (owner 2026-12-11).

Amazon refused affiliate access until ASKODOX shows real traffic. Every tap in the app that opens another site is
counted here, so the Command Center shows taps per site / category / search / day and staff can hand a partner a
one-tap PDF with TOTALS only (design: ``docs/designs/outbound-clicks/design_draft.md``, section 6 binding).

Privacy (section 6.5): only the site's host is kept (never the path or query); searches with numbers, e-mail, ids
or health / money-trouble words are dropped; the visitor is the app install id hashed with a server secret (never a
name or number); raw rows 90 days, then a daily total table without visitors or searches for 400 days. Partner
reports leave out ASKODOX staff / tester phones and show a search or city only when enough different people made it.
Purchases are NOT known (no affiliate / conversion data yet): every report says so.
"""
from __future__ import annotations

import collections
import hashlib
import hmac
import re
import sqlite3
import threading
import time
from contextlib import closing
from datetime import date, datetime, timedelta, timezone
from typing import Any, Dict, Iterable, List, Optional, Tuple
from urllib.parse import unquote, urlsplit

from app.database.reader import read_conn

IST = timezone(timedelta(hours=5, minutes=30))
RAW_DAYS = 90
DAILY_DAYS = 400
DEDUPE_S = 10.0
MIN_SEARCH_VISITORS = 3
MIN_CITY_VISITORS = 5
MIN_STATE_VISITORS = 3
GROWTH_MIN_BASE = 100
PERIODS = (1, 7, 30, 90)

SOURCES = {"result_card", "reply_chip", "chat_link", "answer_card", "shop_link", "trip", "service", "news", "video",
           "ride", "money", "other"}
KINDS = ("shopping", "insurance_finance", "travel", "food", "jobs", "video", "social", "news", "maps", "other")
KIND_LABELS = {"shopping": "Shopping", "insurance_finance": "Insurance / loans / cards", "travel": "Travel & tickets",
               "food": "Food & grocery delivery", "jobs": "Jobs", "video": "Video", "social": "Social",
               "news": "News", "maps": "Maps", "other": "Other sites"}

# host suffix -> (site key, label, kind). Longest suffix wins.
_SITE_ROWS: List[Tuple[str, str, str, Tuple[str, ...]]] = [
    ("amazon", "Amazon", "shopping", ("amazon.in", "amazon.com", "amzn.to", "amzn.in", "amzn.eu", "a.co")),
    ("flipkart", "Flipkart", "shopping", ("flipkart.com", "fkrt.it", "fkrt.cc", "fktr.in", "fkrt.co")),
    ("meesho", "Meesho", "shopping", ("meesho.com", "msho.in")),
    ("myntra", "Myntra", "shopping", ("myntra.com", "myntr.it")),
    ("ajio", "AJIO", "shopping", ("ajio.com", "ajiio.in")),
    ("nykaa", "Nykaa", "shopping", ("nykaa.com", "nykaafashion.com")),
    ("jiomart", "JioMart", "shopping", ("jiomart.com",)),
    ("tatacliq", "Tata CLiQ", "shopping", ("tatacliq.com",)),
    ("snapdeal", "Snapdeal", "shopping", ("snapdeal.com",)),
    ("croma", "Croma", "shopping", ("croma.com",)),
    ("reliancedigital", "Reliance Digital", "shopping", ("reliancedigital.in",)),
    ("firstcry", "FirstCry", "shopping", ("firstcry.com",)),
    ("lenskart", "Lenskart", "shopping", ("lenskart.com",)),
    ("pepperfry", "Pepperfry", "shopping", ("pepperfry.com",)),
    ("shopsy", "Shopsy", "shopping", ("shopsy.in",)),
    ("earnkaro", "EarnKaro", "shopping", ("earnkaro.com", "ekaro.in", "ekaro.co")),
    ("wishlink", "Wishlink", "shopping", ("wishlink.com", "wishlink.in")),
    ("cuelinks", "Cuelinks", "shopping", ("cuelinks.com", "clnk.in", "linksredirect.com")),
    ("bigbasket", "BigBasket", "food", ("bigbasket.com",)),
    ("blinkit", "Blinkit", "food", ("blinkit.com",)),
    ("zepto", "Zepto", "food", ("zeptonow.com", "zepto.com")),
    ("swiggy", "Swiggy", "food", ("swiggy.com",)),
    ("zomato", "Zomato", "food", ("zomato.com",)),
    ("policybazaar", "PolicyBazaar", "insurance_finance", ("policybazaar.com", "pbpartners.com")),
    ("acko", "ACKO", "insurance_finance", ("acko.com",)),
    ("digit", "Digit Insurance", "insurance_finance", ("godigit.com",)),
    ("bajaj", "Bajaj Finserv", "insurance_finance", ("bajajfinserv.in", "bajajallianz.com", "bajajfinservmarkets.in")),
    ("paisabazaar", "Paisabazaar", "insurance_finance", ("paisabazaar.com",)),
    ("bankbazaar", "BankBazaar", "insurance_finance", ("bankbazaar.com",)),
    ("businesskoti", "BusinessKoti", "insurance_finance", ("businesskoti.com",)),
    ("hdfc", "HDFC", "insurance_finance", ("hdfcbank.com", "hdfclife.com", "hdfcergo.com")),
    ("icici", "ICICI", "insurance_finance", ("icicibank.com", "iciciprulife.com", "icicilombard.com")),
    ("sbi", "SBI", "insurance_finance", ("sbi.co.in", "onlinesbi.sbi", "sbicard.com", "sbilife.co.in",
                                         "sbigeneral.in")),
    ("axis", "Axis Bank", "insurance_finance", ("axisbank.com",)),
    ("lic", "LIC", "insurance_finance", ("licindia.in",)),
    ("starhealth", "Star Health", "insurance_finance", ("starhealth.in",)),
    ("makemytrip", "MakeMyTrip", "travel", ("makemytrip.com",)),
    ("goibibo", "Goibibo", "travel", ("goibibo.com",)),
    ("redbus", "redBus", "travel", ("redbus.in",)),
    ("irctc", "IRCTC", "travel", ("irctc.co.in",)),
    ("ixigo", "ixigo", "travel", ("ixigo.com",)),
    ("cleartrip", "Cleartrip", "travel", ("cleartrip.com",)),
    ("yatra", "Yatra", "travel", ("yatra.com",)),
    ("abhibus", "AbhiBus", "travel", ("abhibus.com",)),
    ("apsrtc", "APSRTC", "travel", ("apsrtconline.in",)),
    ("tsrtc", "TGSRTC", "travel", ("tsrtconline.in", "tgsrtcbus.in")),
    ("naukri", "Naukri", "jobs", ("naukri.com",)),
    ("indeed", "Indeed", "jobs", ("indeed.com",)),
    ("linkedin", "LinkedIn", "jobs", ("linkedin.com", "lnkd.in")),
    ("apna", "apna", "jobs", ("apna.co",)),
    ("youtube", "YouTube", "video", ("youtube.com", "youtu.be")),
    ("instagram", "Instagram", "social", ("instagram.com",)),
    ("facebook", "Facebook", "social", ("facebook.com", "fb.com", "fb.me")),
    ("google_maps", "Google Maps", "maps", ("maps.google.com", "maps.app.goo.gl", "goo.gl/maps")),
]
_HOSTS: Dict[str, Tuple[str, str, str]] = {h: (k, l, kind) for k, l, kind, hosts in _SITE_ROWS for h in hosts}
SITE_LABELS: Dict[str, str] = {k: l for k, l, _, _ in _SITE_ROWS}
SITE_KINDS: Dict[str, str] = {k: kind for k, _, kind, _ in _SITE_ROWS}
# App deep links (scheme or Android package) -> site key.
_SCHEMES = {"amazon": "amazon", "flipkart": "flipkart", "meesho": "meesho", "myntra": "myntra", "ajio": "ajio",
            "nykaa": "nykaa", "jiomart": "jiomart", "swiggy": "swiggy", "zomato": "zomato", "redbus": "redbus",
            "makemytrip": "makemytrip", "mmyt": "makemytrip", "goibibo": "goibibo", "youtube": "youtube",
            "vnd.youtube": "youtube", "instagram": "instagram", "fb": "facebook", "blinkit": "blinkit",
            "bigbasket": "bigbasket", "zepto": "zepto", "naukri": "naukri", "linkedin": "linkedin"}
_PACKAGES = {"in.amazon.mshop.android.shopping": "amazon", "com.amazon.mshop.android.shopping": "amazon",
             "com.flipkart.android": "flipkart", "com.meesho.supply": "meesho", "com.myntra.android": "myntra",
             "com.ril.ajio": "ajio", "com.fsn.nykaa": "nykaa", "com.jpl.jiomart": "jiomart",
             "in.swiggy.android": "swiggy", "com.application.zomato": "zomato", "in.redbus.android": "redbus",
             "com.makemytrip": "makemytrip", "com.goibibo": "goibibo", "com.google.android.youtube": "youtube",
             "com.instagram.android": "instagram", "com.facebook.katana": "facebook",
             "com.grofers.customerapp": "blinkit", "com.bigbasket.mobileapp": "bigbasket",
             "com.zeptoconsumerapp": "zepto", "naukriapp.appmodules.login": "naukri",
             "com.policybazaar": "policybazaar", "com.acko.android": "acko"}
# Links that ARE affiliate / partner links by their host (decided on the server, never by the phone).
PARTNER_HOSTS = {"amzn.to", "fkrt.it", "fkrt.cc", "fktr.in", "fkrt.co", "msho.in", "myntr.it", "ajiio.in", "ekaro.in",
                 "ekaro.co", "earnkaro.com", "wishlink.com", "wishlink.in", "clnk.in", "linksredirect.com",
                 "cuelinks.com", "pbpartners.com"}
_TWO_LEVEL = {"co.in", "gov.in", "org.in", "ac.in", "net.in", "firm.in", "gen.in", "ind.in", "edu.in", "res.in",
              "co.uk", "org.uk", "ac.uk", "com.au", "co.jp", "com.sg", "co.za", "com.br"}
_NOT_A_SITE = {"tel", "upi", "sms", "smsto", "mailto", "geo", "whatsapp", "market", "file", "content", "data",
               "javascript", "about", "phonepe", "paytmmp", "tez", "gpay", "bhim", "credpay"}
_NOT_A_SITE_HOSTS = {"wa.me", "api.whatsapp.com", "chat.whatsapp.com", "whatsapp.com", "play.google.com",
                     "localhost"}
OWN_HOSTS = ("askodox.com", "askodox.in", "railway.app", "up.railway.app")

# Searches never kept: numbers / ids (same rule as search_cache) and health, body, money-trouble words (te / hi / en).
_PRIVATE = re.compile(r"\d{6,}|@|\d[\d\s-]{8,}\d|\b[A-Z]{5}\d{4}[A-Z]\b|\b[A-Z]{2}\s?\d{1,2}\s?[A-Z]{1,3}\s?\d{4}\b",
                      re.IGNORECASE)
_SENSITIVE = re.compile(
    r"\b(hiv|aids|std|sti|cancer|tumou?r|pregnan\w*|abortion|contracept\w*|condom\w*|viagra|sex\w*|erectile|"
    r"infertil\w*|ivf|piles|fistula|depress\w*|anxiety|suicid\w*|psychiat\w*|rehab|addiction|diabet\w*|tb|"
    r"tuberculosis|thyroid|period pain|pcos|pcod|disease|medicine for|tablet for|dating|escort|loan default|"
    r"default\w*|debt|bankrupt\w*|cibil|recovery agent|bail|police case|fir|divorce|caste|religion)\b|"
    r"గర్భ|ప్రెగ్నెన్|లైంగిక|క్యాన్సర్|షుగర్|అప్పు|లోన్ కట్ట|విడాకు|पीरियड|गर्भ|कर्ज",
    re.IGNORECASE)

_STATES = [
    ("Andhra Pradesh", ("andhra pradesh", "andhra", "ఆంధ్ర", " ap")), ("Telangana", ("telangana", "తెలంగాణ", " ts")),
    ("Karnataka", ("karnataka",)), ("Tamil Nadu", ("tamil nadu", "tamilnadu")), ("Kerala", ("kerala",)),
    ("Maharashtra", ("maharashtra",)), ("Odisha", ("odisha", "orissa")), ("West Bengal", ("west bengal",)),
    ("Gujarat", ("gujarat",)), ("Rajasthan", ("rajasthan",)), ("Madhya Pradesh", ("madhya pradesh",)),
    ("Uttar Pradesh", ("uttar pradesh",)), ("Bihar", ("bihar",)), ("Punjab", ("punjab",)), ("Haryana", ("haryana",)),
    ("Delhi", ("delhi",)), ("Goa", ("goa",)), ("Assam", ("assam",)), ("Jharkhand", ("jharkhand",)),
    ("Chhattisgarh", ("chhattisgarh",)), ("Uttarakhand", ("uttarakhand",)), ("Himachal Pradesh", ("himachal",)),
    ("Jammu and Kashmir", ("jammu", "kashmir")), ("Puducherry", ("puducherry", "pondicherry")),
]
_CITY_STATE = {"hyderabad": "Telangana", "secunderabad": "Telangana", "warangal": "Telangana",
               "vijayawada": "Andhra Pradesh", "visakhapatnam": "Andhra Pradesh", "vizag": "Andhra Pradesh",
               "guntur": "Andhra Pradesh", "vuyyuru": "Andhra Pradesh", "nellore": "Andhra Pradesh",
               "tirupati": "Andhra Pradesh", "kakinada": "Andhra Pradesh", "rajahmundry": "Andhra Pradesh",
               "machilipatnam": "Andhra Pradesh", "eluru": "Andhra Pradesh", "kurnool": "Andhra Pradesh",
               "విజయవాడ": "Andhra Pradesh", "ఉయ్యూరు": "Andhra Pradesh", "గుంటూరు": "Andhra Pradesh",
               "హైదరాబాద్": "Telangana", "bengaluru": "Karnataka", "bangalore": "Karnataka",
               "chennai": "Tamil Nadu", "mumbai": "Maharashtra", "pune": "Maharashtra", "kolkata": "West Bengal"}


def ist_day(at: Optional[datetime] = None) -> str:
    return (at or datetime.now(timezone.utc)).astimezone(IST).date().isoformat()


def registrable(host: str) -> str:
    parts = [p for p in host.split(".") if p]
    if len(parts) <= 2:
        return ".".join(parts)
    if ".".join(parts[-2:]) in _TWO_LEVEL:
        return ".".join(parts[-3:])
    return ".".join(parts[-2:])


def _site_for_host(host: str, path: str = "") -> Tuple[str, str, str]:
    host = host.lower().strip(".")
    if host.startswith("www."):
        host = host[4:]
    if host in ("google.com", "google.co.in") and path.startswith("/maps"):
        return _HOSTS["maps.google.com"]
    labels = host.split(".")
    for i in range(len(labels)):
        hit = _HOSTS.get(".".join(labels[i:]))
        if hit:
            return hit
    root = registrable(host)
    return root, root, "other"


def classify(url: str) -> Optional[Dict[str, Any]]:
    """(site, label, kind, domain, partner) for a tapped link, or None when it is not a visit to another site
    (phone call, UPI, WhatsApp, ASKODOX's own pages, junk)."""
    raw = (url or "").strip()
    if not raw or len(raw) > 4000:
        return None
    try:
        parts = urlsplit(raw)
    except ValueError:
        return None
    scheme = (parts.scheme or "").lower()
    if scheme == "intent":
        package = re.search(r"package=([A-Za-z0-9_.]+)", raw)
        fallback = re.search(r"S\.browser_fallback_url=([^;]+)", raw)
        if package and package.group(1).lower() in _PACKAGES:
            key = _PACKAGES[package.group(1).lower()]
            return {"site": key, "label": SITE_LABELS[key], "kind": SITE_KINDS[key], "domain": key, "partner": False}
        if fallback:
            return classify(unquote(fallback.group(1)))
        host = (parts.hostname or "").lower()
        return classify(f"https://{host}{parts.path}") if host else None
    if scheme in ("http", "https"):
        host = (parts.hostname or "").lower().strip(".")
        if not host or "." not in host or re.fullmatch(r"[\d.]+", host) or ":" in host:
            return None
        bare = host[4:] if host.startswith("www.") else host
        if bare in _NOT_A_SITE_HOSTS or any(bare == own or bare.endswith("." + own) for own in OWN_HOSTS):
            return None
        site, label, kind = _site_for_host(bare, parts.path or "")
        return {"site": site, "label": label, "kind": kind, "domain": bare[:120], "partner": bare in PARTNER_HOSTS}
    if scheme in _NOT_A_SITE or not scheme:
        return None
    key = _SCHEMES.get(scheme)
    if key:
        return {"site": key, "label": SITE_LABELS[key], "kind": SITE_KINDS[key], "domain": key, "partner": False}
    return None


def clean_search(words: str) -> str:
    text = re.sub(r"\s+", " ", (words or "").strip().lower())[:80]
    if not text or _PRIVATE.search(text) or _SENSITIVE.search(" " + text + " "):
        return ""
    return text


def clean_category(category: str) -> str:
    slug = re.sub(r"[^a-z0-9]+", "_", (category or "").strip().lower()).strip("_")[:40]
    return slug or "other"


def region(place: str) -> Tuple[str, str]:
    """(state, city) from the deal's place words. City only when it is plain words (no door number / PIN)."""
    text = (place or "").strip()
    if not text:
        return "", ""
    low = " " + text.lower() + " "
    state = ""
    for name, keys in _STATES:
        if any(k in low for k in keys):
            state = name
            break
    first = text.split(",")[0].strip()
    city = ""
    if 2 <= len(first) <= 30 and not re.search(r"[\d#/@]", first):
        city = first.title() if first.isascii() else first
        state = state or _CITY_STATE.get(first.lower(), "")
    return state, city


def _pct(now: int, before: int) -> Optional[float]:
    if before < GROWTH_MIN_BASE:
        return None
    return round((now - before) * 100.0 / before, 1)


class OutboundClicks:
    def __init__(self, db_path: str, visitor_secret: str) -> None:
        self.db_path = db_path
        self._secret = (visitor_secret or "askodox-outbound").encode()
        self._recent: "collections.OrderedDict[Tuple[str, str], float]" = collections.OrderedDict()
        self._lock = threading.Lock()
        with closing(sqlite3.connect(db_path, timeout=5.0)) as conn:
            conn.execute(
                "CREATE TABLE IF NOT EXISTS outbound_clicks (id INTEGER PRIMARY KEY AUTOINCREMENT, at TEXT NOT NULL, "
                "day TEXT NOT NULL, site TEXT NOT NULL, domain TEXT NOT NULL, kind TEXT NOT NULL, "
                "category TEXT NOT NULL DEFAULT 'other', source TEXT NOT NULL DEFAULT 'other', "
                "search TEXT NOT NULL DEFAULT '', visitor TEXT NOT NULL DEFAULT '', verified INTEGER NOT NULL DEFAULT 0, "
                "team INTEGER NOT NULL DEFAULT 0, partner INTEGER NOT NULL DEFAULT 0, state TEXT NOT NULL DEFAULT '', "
                "city TEXT NOT NULL DEFAULT '')")
            conn.execute("CREATE INDEX IF NOT EXISTS outbound_clicks_day ON outbound_clicks(day, site)")
            conn.execute(
                "CREATE TABLE IF NOT EXISTS outbound_daily (day TEXT NOT NULL, site TEXT NOT NULL, kind TEXT NOT NULL, "
                "category TEXT NOT NULL, team INTEGER NOT NULL, taps INTEGER NOT NULL, visitors INTEGER NOT NULL, "
                "PRIMARY KEY (day, site, kind, category, team))")
            conn.commit()

    # ------------------------------------------------------------------ write --
    def visitor_of(self, install_id: str) -> str:
        install = re.sub(r"[^A-Za-z0-9_-]", "", install_id or "")[:64]
        if len(install) < 8:
            return ""
        return hmac.new(self._secret, ("outbound:" + install).encode(), hashlib.sha256).hexdigest()[:20]

    def _duplicate(self, visitor: str, domain: str, now: float) -> bool:
        if not visitor:
            return False
        key = (visitor, domain)
        with self._lock:
            while self._recent and len(self._recent) > 5000:
                self._recent.popitem(last=False)
            last = self._recent.get(key)
            self._recent[key] = now
            self._recent.move_to_end(key)
        return last is not None and now - last < DEDUPE_S

    def record(self, url: str, *, source: str = "", category: str = "", search: str = "", place: str = "",
               install_id: str = "", verified: bool = False, team: bool = False, partner: bool = False,
               now: Optional[datetime] = None, clock: Optional[float] = None) -> Dict[str, Any]:
        hit = classify(url)
        if hit is None:
            return {"counted": False, "reason": "not_a_site"}
        visitor = self.visitor_of(install_id)
        if self._duplicate(visitor, hit["domain"], time.monotonic() if clock is None else clock):
            return {"counted": False, "reason": "duplicate"}
        at = (now or datetime.now(timezone.utc)).astimezone(timezone.utc)
        state, city = region(place)
        src = source if source in SOURCES else "other"
        conn = read_conn(self.db_path)
        conn.execute(
            "INSERT INTO outbound_clicks(at, day, site, domain, kind, category, source, search, visitor, verified, "
            "team, partner, state, city) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            (at.isoformat(timespec="seconds"), ist_day(at), hit["site"], hit["domain"], hit["kind"],
             clean_category(category), src, clean_search(search), visitor, 1 if verified else 0, 1 if team else 0,
             1 if (partner or hit["partner"]) else 0, state[:40], city[:40]))
        return {"counted": True, "site": hit["site"], "kind": hit["kind"]}

    # ------------------------------------------------------------------- read --
    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=5.0)
        conn.row_factory = sqlite3.Row
        return conn

    @staticmethod
    def _window(days: int, today: Optional[date] = None) -> Tuple[str, str, str, str]:
        end = today or datetime.now(IST).date()
        start = end - timedelta(days=days - 1)
        before_end = start - timedelta(days=1)
        before_start = before_end - timedelta(days=days - 1)
        return start.isoformat(), end.isoformat(), before_start.isoformat(), before_end.isoformat()

    def _where(self, start: str, end: str, *, site: str = "", kind: str = "", team: Optional[bool] = False
               ) -> Tuple[str, List[Any]]:
        sql, args = "day BETWEEN ? AND ?", [start, end]
        if site:
            sql += " AND site=?"
            args.append(site)
        if kind:
            sql += " AND kind=?"
            args.append(kind)
        if team is not None:
            sql += " AND team=?"
            args.append(1 if team else 0)
        return sql, args

    def _totals(self, conn, where: str, args: List[Any]) -> Dict[str, int]:
        row = conn.execute(
            f"SELECT COUNT(*) taps, COUNT(DISTINCT NULLIF(visitor,'')) visitors, SUM(verified) signed_in, "
            f"SUM(partner) partner_taps FROM outbound_clicks WHERE {where}", args).fetchone()
        return {"taps": row["taps"] or 0, "visitors": row["visitors"] or 0, "signed_in_taps": row["signed_in"] or 0,
                "partner_taps": row["partner_taps"] or 0}

    def _group(self, conn, col: str, where: str, args: List[Any], limit: int = 50, min_visitors: int = 0
               ) -> List[Dict[str, Any]]:
        rows = conn.execute(
            f"SELECT {col} k, COUNT(*) taps, COUNT(DISTINCT NULLIF(visitor,'')) visitors FROM outbound_clicks "
            f"WHERE {where} AND {col}<>'' GROUP BY {col} HAVING COUNT(DISTINCT NULLIF(visitor,''))>=? "
            f"ORDER BY taps DESC LIMIT ?", [*args, min_visitors, limit]).fetchall()
        return [{"key": r["k"], "taps": r["taps"], "visitors": r["visitors"]} for r in rows]

    def stats(self, days: int = 7, *, kind: str = "", site: str = "", partner_view: bool = False,
              today: Optional[date] = None) -> Dict[str, Any]:
        """Numbers for the Command Center (``partner_view`` = the same rules as a partner report)."""
        days = days if days in PERIODS else 7
        kind = kind if kind in KINDS else ""
        start, end, b_start, b_end = self._window(days, today)
        where, args = self._where(start, end, site=site, kind=kind)
        b_where, b_args = self._where(b_start, b_end, site=site, kind=kind)
        with closing(self._connect()) as conn:
            totals = self._totals(conn, where, args)
            before = self._totals(conn, b_where, b_args)
            team_where, team_args = self._where(start, end, site=site, kind=kind, team=True)
            team_taps = conn.execute(f"SELECT COUNT(*) FROM outbound_clicks WHERE {team_where}", team_args
                                     ).fetchone()[0]
            new_row = conn.execute(
                f"SELECT COUNT(DISTINCT visitor) FROM outbound_clicks o WHERE {where} AND visitor<>'' AND NOT EXISTS "
                f"(SELECT 1 FROM outbound_clicks p WHERE p.visitor=o.visitor AND p.day<? AND p.team=0)",
                [*args, start]).fetchone()
            sites = []
            for row in conn.execute(
                    f"SELECT site, kind, COUNT(*) taps, COUNT(DISTINCT NULLIF(visitor,'')) visitors, SUM(partner) pt "
                    f"FROM outbound_clicks WHERE {where} GROUP BY site, kind ORDER BY taps DESC LIMIT 60", args):
                top = conn.execute(
                    f"SELECT category FROM outbound_clicks WHERE {where} AND site=? GROUP BY category "
                    f"ORDER BY COUNT(*) DESC LIMIT 1", [*args, row["site"]]).fetchone()
                prev = conn.execute(f"SELECT COUNT(*) FROM outbound_clicks WHERE {b_where} AND site=?",
                                    [*b_args, row["site"]]).fetchone()[0]
                sites.append({"site": row["site"], "label": SITE_LABELS.get(row["site"], row["site"]),
                              "kind": row["kind"], "taps": row["taps"], "visitors": row["visitors"],
                              "partner_taps": row["pt"] or 0, "top_category": top[0] if top else "",
                              "taps_before": prev, "growth_pct": _pct(row["taps"], prev)})
            daily = [{"day": r["day"], "taps": r["taps"], "visitors": r["visitors"]} for r in conn.execute(
                f"SELECT day, COUNT(*) taps, COUNT(DISTINCT NULLIF(visitor,'')) visitors FROM outbound_clicks "
                f"WHERE {where} GROUP BY day ORDER BY day", args)]
            months = [{"month": r["m"], "taps": r["taps"]} for r in conn.execute(
                "SELECT substr(day,1,7) m, SUM(taps) taps FROM outbound_daily WHERE team=0" +
                (" AND site=?" if site else "") + " GROUP BY m ORDER BY m", [site] if site else [])]
            out = {
                "days": days, "from": start, "to": end, "kind": kind, "site": site,
                "totals": {**totals, "new_visitors": new_row[0] or 0,
                           "taps_per_visitor": round(totals["taps"] / totals["visitors"], 2) if totals["visitors"]
                           else None},
                "before": before, "growth_pct": _pct(totals["taps"], before["taps"]),
                "visitors_growth_pct": _pct(totals["visitors"], before["visitors"]) if before["visitors"] >= 30
                else None,
                "team_taps": team_taps,
                "sites": sites,
                "categories": self._group(conn, "category", where, args, 20),
                "sources": self._group(conn, "source", where, args, 20),
                "states": self._group(conn, "state", where, args, 20, MIN_STATE_VISITORS if partner_view else 0),
                "cities": self._group(conn, "city", where, args, 15, MIN_CITY_VISITORS),
                "searches": self._group(conn, "search", where, args, 25, MIN_SEARCH_VISITORS),
                "daily": daily,
                "months": months,
            }
        return out

    def report(self, site: str = "", days: int = 30, *, today: Optional[date] = None) -> Dict[str, Any]:
        """A partner-safe report: totals only, staff / testers left out, small groups hidden."""
        data = self.stats(days, site=site, partner_view=True, today=today)
        label = SITE_LABELS.get(site, site) if site else "All partner sites"
        made = datetime.now(IST).strftime("%d %b %Y, %I:%M %p IST")
        t = data["totals"]
        signed_share = round(t["signed_in_taps"] * 100.0 / t["taps"]) if t["taps"] else 0
        data.update({
            "title": f"ASKODOX traffic to {label}", "label": label, "made": made,
            "signed_in_share_pct": signed_share,
            "how_counted": [
                f"Taps in the ASKODOX Android app that opened {'this site' if site else 'these sites'} (counted when the "
                "person taps the link).",
                "The same phone tapping the same site again within 10 seconds counts once.",
                "ASKODOX staff and test phones are left out.",
                f"Users = different app installs (no names or phone numbers are kept). {signed_share}% of taps came "
                "from signed-in users.",
                f"A search or place is shown only when at least {MIN_SEARCH_VISITORS} different people made it.",
            ],
            "not_measured": [
                f"Purchases: not measured. ASKODOX has no affiliate or conversion tracking with "
                f"{'this partner' if site else 'these partners'} yet, "
                "so we do not know which taps became orders.",
                "Views of the results before the tap (impressions / click-through rate): not measured yet.",
            ],
        })
        return data

    # ------------------------------------------------------------- retention --
    def purge(self, today: Optional[date] = None) -> Dict[str, int]:
        """Roll finished days into ``outbound_daily`` (no visitors, no searches), drop raw rows after 90 days and
        daily totals after 400."""
        end = today or datetime.now(IST).date()
        raw_cut = (end - timedelta(days=RAW_DAYS)).isoformat()
        daily_cut = (end - timedelta(days=DAILY_DAYS)).isoformat()
        with closing(self._connect()) as conn:
            conn.execute(
                "INSERT OR REPLACE INTO outbound_daily(day, site, kind, category, team, taps, visitors) "
                "SELECT day, site, kind, category, team, COUNT(*), COUNT(DISTINCT NULLIF(visitor,'')) "
                "FROM outbound_clicks WHERE day<? GROUP BY day, site, kind, category, team", (end.isoformat(),))
            raw = conn.execute("DELETE FROM outbound_clicks WHERE day<?", (raw_cut,)).rowcount
            daily = conn.execute("DELETE FROM outbound_daily WHERE day<?", (daily_cut,)).rowcount
            conn.commit()
        return {"raw_removed": raw, "daily_removed": daily}


# --------------------------------------------------------------------- report files --
def report_html(rep: Dict[str, Any]) -> str:
    import html as _h

    e = _h.escape
    t = rep["totals"]

    def table(rows: Iterable[Dict[str, Any]], key_name: str, label=lambda k: k) -> str:
        body = "".join(f"<tr><td>{e(str(label(r['key'])))}</td><td>{r['taps']}</td><td>{r['visitors']}</td></tr>"
                       for r in rows)
        return (f"<table><tr><th>{e(key_name)}</th><th>Taps</th><th>Users</th></tr>{body}</table>" if body
                else "<p class=m>Not enough different people yet to show this.</p>")

    growth = f"{rep['growth_pct']:+.1f}%" if rep.get("growth_pct") is not None else \
        f"previous {rep['days']} days: {rep['before']['taps']} taps"
    sites = "".join(f"<tr><td>{e(s['label'])}</td><td>{s['taps']}</td><td>{s['visitors']}</td></tr>"
                    for s in rep["sites"])
    daily = "".join(f"<tr><td>{d['day']}</td><td>{d['taps']}</td><td>{d['visitors']}</td></tr>" for d in rep["daily"])
    return (
        "<!doctype html><html><head><meta charset=utf-8><meta name=viewport content='width=device-width'>"
        f"<title>{e(rep['title'])}</title><style>body{{font:14px/1.45 system-ui,sans-serif;max-width:760px;margin:24px auto;"
        "padding:0 16px;color:#13252b}h1{color:#0b6e6e;margin-bottom:0}.m{color:#5b6b70}table{border-collapse:collapse;"
        "width:100%;margin:6px 0 16px}td,th{border-bottom:1px solid #dde5e6;padding:5px 6px;text-align:left}"
        ".big{display:flex;gap:18px;flex-wrap:wrap}.big div{background:#eef6f5;border-radius:10px;padding:10px 14px}"
        ".big b{display:block;font-size:22px}@media print{button{display:none}}</style></head><body>"
        f"<h1>{e(rep['title'])}</h1><p class=m>{rep['from']} to {rep['to']} ({rep['days']} days) · made {e(rep['made'])}"
        "</p><div class=big>"
        f"<div><b>{t['taps']}</b>taps to {'the site' if rep.get('site') else 'these sites'}</div><div><b>{t['visitors']}</b>different users</div>"
        f"<div><b>{t['new_visitors']}</b>new users</div><div><b>{t['taps_per_visitor'] or '-'}</b>taps per user</div>"
        f"<div><b>{e(growth)}</b>vs previous period</div></div>"
        + (f"<h3>By site</h3><table><tr><th>Site</th><th>Taps</th><th>Users</th></tr>{sites}</table>"
           if not rep.get("site") else "")
        + "<h3>By kind of item</h3>" + table(rep["categories"], "Category", lambda k: k.replace("_", " "))
        + "<h3>Top searches that led here</h3>" + table(rep["searches"], "Search")
        + "<h3>By state</h3>" + table(rep["states"], "State")
        + f"<h3>Day by day</h3><table><tr><th>Day</th><th>Taps</th><th>Users</th></tr>{daily}</table>"
        + "<h3>How we count</h3><ul>" + "".join(f"<li>{e(x)}</li>" for x in rep["how_counted"]) + "</ul>"
        + "<h3>Not measured</h3><ul>" + "".join(f"<li>{e(x)}</li>" for x in rep["not_measured"]) + "</ul>"
        + "<p class=m>ASKODOX AI · admin@askodox.com · askodox.com</p>"
        + "<button onclick='print()'>Print / Save as PDF</button></body></html>")


def _pdf_text(text: str) -> str:
    safe = text.replace("₹", "Rs.").encode("latin-1", "replace").decode("latin-1")
    return safe.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")


def report_pdf(rep: Dict[str, Any]) -> bytes:
    """A small A4 PDF (Helvetica, English) built without any extra library."""
    pages: List[List[str]] = [[]]
    y = [800.0]
    margin = 50

    def need(height: float) -> None:
        if y[0] - height < 50:
            pages.append([])
            y[0] = 800.0

    def text(s: str, size: float = 10, bold: bool = False, x: float = margin, color: str = "0.08 0.15 0.17") -> None:
        need(size + 6)
        font = "F2" if bold else "F1"
        pages[-1].append(f"BT {color} rg /{font} {size} Tf {x:.1f} {y[0]:.1f} Td ({_pdf_text(s)}) Tj ET")
        y[0] -= size + 6

    def row(cells: List[str], widths: List[float], bold: bool = False) -> None:
        need(16)
        x = margin
        for cell, w in zip(cells, widths):
            font = "F2" if bold else "F1"
            pages[-1].append(f"BT 0.08 0.15 0.17 rg /{font} 9.5 Tf {x:.1f} {y[0]:.1f} Td ({_pdf_text(cell[:60])}) Tj ET")
            x += w
        pages[-1].append(f"0.87 0.9 0.9 RG 0.5 w {margin} {y[0] - 4:.1f} m {margin + sum(widths):.1f} {y[0] - 4:.1f} l S")
        y[0] -= 16

    def table(title: str, rows: List[Dict[str, Any]], head: str, label=lambda k: k) -> None:
        text(title, 12, True)
        if not rows:
            text("Not enough different people yet to show this.", 9.5, color="0.36 0.42 0.44")
        else:
            row([head, "Taps", "Users"], [300, 90, 90], True)
            for r in rows:
                row([str(label(r["key"])), str(r["taps"]), str(r["visitors"])], [300, 90, 90])
        y[0] -= 6

    t = rep["totals"]
    text(rep["title"], 18, True, color="0.04 0.43 0.43")
    text(f"{rep['from']} to {rep['to']} ({rep['days']} days)  -  made {rep['made']}", 9.5, color="0.36 0.42 0.44")
    y[0] -= 6
    growth = (f"{rep['growth_pct']:+.1f}% vs previous {rep['days']} days" if rep.get("growth_pct") is not None
              else f"Previous {rep['days']} days: {rep['before']['taps']} taps")
    where = "the site" if rep.get("site") else "these sites"
    for line in (f"Taps to {where}: {t['taps']}", f"Different users: {t['visitors']}  (new: {t['new_visitors']})",
                 f"Taps per user: {t['taps_per_visitor'] or '-'}", growth):
        text(line, 12, True)
    y[0] -= 6
    if not rep.get("site") and rep["sites"]:
        text("By site", 12, True)
        row(["Site", "Taps", "Users"], [300, 90, 90], True)
        for s in rep["sites"][:25]:
            row([s["label"], str(s["taps"]), str(s["visitors"])], [300, 90, 90])
        y[0] -= 6
    table("By kind of item", rep["categories"], "Category", lambda k: k.replace("_", " "))
    table("Top searches that led here", rep["searches"], "Search")
    table("By state", rep["states"], "State")
    if rep["daily"]:
        text("Day by day", 12, True)
        top = max(d["taps"] for d in rep["daily"]) or 1
        bar_w = min(14.0, 480.0 / len(rep["daily"]))
        need(90)
        base = y[0] - 70
        for i, d in enumerate(rep["daily"]):
            h = 64.0 * d["taps"] / top
            pages[-1].append(f"0.04 0.43 0.43 rg {margin + i * bar_w:.1f} {base:.1f} {max(bar_w - 2, 1):.1f} {h:.1f} re f")
        y[0] = base - 16
        text(f"{rep['daily'][0]['day']}  ...  {rep['daily'][-1]['day']}   (highest day: {top} taps)", 8.5,
             color="0.36 0.42 0.44")
        y[0] -= 6
    text("How we count", 12, True)
    for line in rep["how_counted"]:
        for part in _wrap("- " + line, 95):
            text(part, 9.5)
    y[0] -= 4
    text("Not measured", 12, True)
    for line in rep["not_measured"]:
        for part in _wrap("- " + line, 95):
            text(part, 9.5)
    y[0] -= 8
    text("ASKODOX AI  -  admin@askodox.com  -  askodox.com", 9, color="0.36 0.42 0.44")

    objects: List[bytes] = []
    objects.append(b"<< /Type /Catalog /Pages 2 0 R >>")
    kids = " ".join(f"{5 + i * 2} 0 R" for i in range(len(pages)))
    objects.append(f"<< /Type /Pages /Kids [{kids}] /Count {len(pages)} >>".encode())
    objects.append(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>")
    objects.append(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>")
    for i, ops in enumerate(pages):
        stream = "\n".join(ops).encode("latin-1", "replace")
        objects.append(f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R "
                       f"/F2 4 0 R >> >> /Contents {6 + i * 2} 0 R >>".encode())
        objects.append(b"<< /Length " + str(len(stream)).encode() + b" >>\nstream\n" + stream + b"\nendstream")
    out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = []
    for n, body in enumerate(objects, start=1):
        offsets.append(len(out))
        out += f"{n} 0 obj\n".encode() + body + b"\nendobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode()
    for off in offsets:
        out += f"{off:010d} 00000 n \n".encode()
    out += f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    return bytes(out)


def _wrap(line: str, width: int) -> List[str]:
    words, out, cur = line.split(), [], ""
    for w in words:
        if cur and len(cur) + 1 + len(w) > width:
            out.append(cur)
            cur = "  " + w
        else:
            cur = (cur + " " + w).strip() if not cur.startswith("  ") or cur.strip() else cur + w
    if cur:
        out.append(cur)
    return out or [""]
