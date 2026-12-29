"""Who joins ASKODOX, by which way, where they stop, do they come back, what do they use (owner 2026-12-29, docs/designs/users-and-cost section 3).

Reads only. People = accounts of ``auth_accounts`` that have no shop, shops = ``pos_businesses``. Our own staff never count; testers by a switch.
Counts only: no name, no number, no shop's name. "Used" = did something (``usage_days``); a look alone is not kept, so these are the least.
Town and way of installing come from ``app_counts`` (counts the phones send without a sign-in, so testers and staff are in them, said on the page).
"""
from __future__ import annotations

import re
import sqlite3
from collections import Counter, defaultdict
from contextlib import closing
from datetime import date, datetime, timedelta, timezone
from typing import Any, Dict, Iterable, List, Optional, Set

from app.services import app_counts, company_today, online_plans
from app.services.account_identity import phone_key
from app.services.usage_report import AREA_NAMES

IST = company_today.IST
PERIODS = (7, 30, 90)
MIN_SHARE = 5   # fewer people than this = the numbers alone, no percent
TALK_SINCE = "2026-12-29"  # the mic, joining and buying by talk have names of their own from this day; before it they stood under "other"
_OUTCOME = re.compile(r'"outcome":\s*"([a-z_]+)"')
SIGN_IN = ("code_sent", "signed_in", "failed")  # the app tells no "left in the middle" at sign-in


def _india_day(at: Any) -> str:
    try:
        when = datetime.fromisoformat(str(at).replace("Z", "+00:00"))
    except ValueError:
        return ""
    return (when if when.tzinfo else when.replace(tzinfo=timezone.utc)).astimezone(IST).date().isoformat()


def _back(joined: Dict[str, str], used: Dict[str, Set[str]], today: date, since: str) -> List[Dict[str, Any]]:
    """Of those who joined long enough ago to tell: how many did something again on another day."""
    out = []
    for key, least, first, last in (("week", 8, 1, 7), ("month", 31, 8, 30)):
        can = {u: date.fromisoformat(d) for u, d in joined.items() if d >= since and (today - date.fromisoformat(d)).days >= least}
        came = sum(1 for u, d in can.items() if any((d + timedelta(days=first)).isoformat() <= x <= (d + timedelta(days=last)).isoformat() for x in used.get(u, ())))
        out.append({"key": key, "of": len(can), "came": came, "percent": round(100 * came / len(can)) if len(can) >= MIN_SHARE else None})
    return out


def report(db_path: str, *, days: int = 30, staff: Iterable[str] = (), testers: Iterable[str] = (), with_testers: bool = False,
           now: Optional[datetime] = None) -> Dict[str, Any]:
    now = now or datetime.now(timezone.utc)
    today = now.astimezone(IST).date()
    days = days if days in PERIODS else 30
    start = (today - timedelta(days=days - 1)).isoformat()
    left_out = set(staff) | (set() if with_testers else set(testers))
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        online_plans.ensure_schema(conn)
        sizes = sorted(online_plans.boxes(conn)[f"orders.{code}"] for code in ("online_100", "online_300"))  # what each plan holds today
        r = company_today._Read(conn, today)
        gone = {u for (u,) in r.all("SELECT a.user_id FROM account_deletions d JOIN auth_accounts a ON a.user_id = d.user_id"
                                    " WHERE d.deleted_at >= CAST(strftime('%s', a.last_sign_in_at) AS INTEGER)")}  # came back with the same number = here again
        ours = lambda user: phone_key(user) in left_out  # noqa: E731
        left = sum(1 for u in gone if not ours(u))
        shops = [(b, o, _india_day(at)) for b, o, at in r.all("SELECT id, owner_user_id, created_at FROM pos_businesses") if not ours(o)]
        owners = {o for _b, o, _d in shops}
        people = {}
        for user, at in r.all("SELECT user_id, created_at FROM auth_accounts"):
            if user not in owners and not ours(user) and user not in gone:
                people[user] = _india_day(at)
        since = (r.all("SELECT MIN(day) FROM usage_days") or [(None,)])[0][0]
        rows = [x for x in r.all("SELECT day, user_id, side, area, uses FROM usage_days") if not ours(x[1])]
        links = r.all("SELECT SUM(n) FROM shop_link_counts WHERE kind = 'install' AND day >= ?", (start,))
        invited = [u for u, at in r.all("SELECT registered_user_id, updated_at FROM growth_referrals WHERE status = 'REGISTERED'") if _india_day(at) >= start and u and not ours(u)]
        called = [1 for (at,) in r.all("SELECT outcome_at FROM staff_call_shops WHERE outcome = 'joined'") if _india_day(at) >= start]
        first_utc = datetime.combine(date.fromisoformat(start), datetime.min.time(), IST).astimezone(timezone.utc).isoformat()
        tries = Counter()
        for (detail,) in r.all("SELECT detail_json FROM pf_events WHERE event = 'signin_trace' AND at >= ?", (first_utc,)):
            found = _OUTCOME.search(str(detail)[:200])  # a long trail is cut at its end, so it is not read as JSON
            if found:
                tries["code_sent" if found.group(1) == "late_code_sent" else found.group(1)] += 1
        orders = dict(r.all("SELECT business_id, COUNT(*) FROM online_orders WHERE back_at IS NULL AND day >= ? GROUP BY business_id",
                            ((today - timedelta(days=29)).isoformat(),)))
        r.from_month, r.from_day = first_utc, datetime.combine(today, datetime.min.time(), IST).astimezone(timezone.utc).isoformat()
        ways = company_today.ways(r, left_out)
        told = r.all("SELECT day, what, which, n FROM app_count_days")
    joined = {"people": Counter(d for d in people.values() if d), "shops": Counter(d for _b, _o, d in shops if d)}

    def sums(per: Counter) -> Dict[str, int]:
        ago = lambda n: (today - timedelta(days=n - 1)).isoformat()  # noqa: E731
        return {"today": per[today.isoformat()], "days_7": sum(n for d, n in per.items() if d >= ago(7)), "days_30": sum(n for d, n in per.items() if d >= ago(30)),
                "period": sum(n for d, n in per.items() if d >= start), "all": sum(per.values())}

    used: Dict[str, Set[str]] = defaultdict(set)
    areas: Dict[tuple, List[Any]] = defaultdict(lambda: [0, set()])
    for day, user, side, area, uses in rows:
        used[user].add(day)
        if day >= start:
            areas[(side, area)][0] += uses
            areas[(side, area)][1].add(user)
    here = {u: d for u, d in people.items() if d}
    owned: Dict[str, str] = {}
    for _b, owner, day in shops:
        if day and owner not in gone:
            owned[owner] = min(day, owned.get(owner, day))
    span = [(date.fromisoformat(start) + timedelta(days=i)).isoformat() for i in range(days)]
    period = {k: sums(v) for k, v in joined.items()}
    speaks = areas.get(("own", "mic"), [0, set()])
    chats = [sum(areas[(s, "chat")][0] for s in ("own", "business") if (s, "chat") in areas), set().union(*(areas[(s, "chat")][1] for s in ("own", "business") if (s, "chat") in areas))]
    return {
        "days": days, "as_of": today.isoformat(), "start": start, "with_testers": with_testers, "since": since, "talk_since": TALK_SINCE,
        "joined": period, "left": left, "trend": [{"day": d, "people": joined["people"][d], "shops": joined["shops"][d]} for d in span],
        "ways": [{"key": "shop_link", "n": (links[0][0] or 0) if links else 0}, {"key": "invite", "n": len(invited)}, {"key": "staff_call", "n": len(called)}],
        "app": app_counts.report(told, today, start),
        "sign_in": {k: tries.get(k, 0) for k in SIGN_IN} if tries else None,
        "steps": ways,
        "back": {"people": _back(here, used, today, since) if since else None, "shops": _back(owned, used, today, since) if since else None, "min": MIN_SHARE},
        "areas": sorted(({"side": s, "area": a, "name": AREA_NAMES.get(a, a), "uses": n, "people": len(who)} for (s, a), (n, who) in areas.items()), key=lambda x: (-x["people"], -x["uses"])),
        "talk": {"mic": speaks[0], "mic_people": len(speaks[1]), "chat": chats[0], "chat_people": len(chats[1])},
        "orders": [{"from": lo, "to": hi, "shops": sum(1 for b, _o, _d in shops if lo <= orders.get(b, 0) and (hi is None or orders.get(b, 0) <= hi))} for lo, hi in ((0, 0), (1, sizes[0]), (sizes[0] + 1, sizes[1]), (sizes[1] + 1, None))],
    }
