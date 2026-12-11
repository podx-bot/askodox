"""Ticket inventory that only a partner can give (owner 2026-12-11, "BookMyShow marichi poyam").

ASKODOX's own seats engine (pos_seats.py) already sells any venue's own seats with no partner. What needs a partner
(an agreement / API / licence the Owner signs, never Claude) waits here behind the Command Center flag
``tickets.partner_inventory`` (default OFF):

* ``chain_cinema`` -- big cinema chains' seats (their booking API),
* ``bus_api``      -- every bus operator in one place (a bus-ticket API partner),
* ``rail_agent``   -- train tickets (only through an IRCTC-authorised agent partner).

No real partner is wired: ``providers()`` gives nothing unless ``ASKODOX_TICKET_PARTNER=sandbox`` (tests / testers),
and even then the route merges partner shows only when the flag is ON and the person is a tester. Sandbox shows are
marked TEST and cannot be booked.
"""
from __future__ import annotations

import os
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Mapping, Optional

FLAG = "tickets.partner_inventory"
PROVIDER_ENV = "ASKODOX_TICKET_PARTNER"
KINDS: Dict[str, Dict[str, str]] = {
    "chain_cinema": {"en": "Cinema chains (partner API)", "te": "పెద్ద cinema chains (partner API)"},
    "bus_api": {"en": "All bus operators (bus-ticket API partner)", "te": "అన్ని bus operators (bus ticket API partner)"},
    "rail_agent": {"en": "Train tickets (IRCTC-authorised agent partner)", "te": "Train tickets (IRCTC అనుమతి ఉన్న agent partner)"},
}


class SandboxTicketPartner:
    """Fixed TEST shows near the asked place. No network, no money, never bookable."""

    test = True

    def __init__(self, clock: Optional[Callable[[], datetime]] = None) -> None:
        self.clock = clock or (lambda: datetime.now(timezone.utc))

    def shows(self, lat: float, lng: float, q: str = "", date: str = "") -> List[Dict[str, Any]]:
        start = self.clock() + timedelta(hours=3)
        rows = [
            {"kind": "chain_cinema", "title": "TEST Movie (chain)", "venue": "TEST Multiplex", "free": 120},
            {"kind": "bus_api", "title": "TEST Bus Vijayawada → Hyderabad", "venue": "TEST Travels", "free": 18},
            {"kind": "rail_agent", "title": "TEST Train 12345", "venue": "TEST Railway", "free": 40},
        ]
        words = [w for w in (q or "").lower().split() if w]
        out = []
        for i, r in enumerate(rows):
            if words and not all(w in r["title"].lower() for w in words):
                continue
            at = start + timedelta(hours=i)
            out.append({"id": f"partner-test-{r['kind']}", "title": r["title"], "venue": r["venue"], "unit": r["venue"],
                        "starts_at": at.isoformat(), "free": r["free"], "kind": r["kind"], "test": True,
                        "bookable": False, "distance_km": 0.0, "business_id": "",
                        "when": at.strftime("%d %b %H:%M UTC")})
        return out


def providers(env: Optional[Mapping[str, str]] = None, *, clock: Optional[Callable[[], datetime]] = None) -> List[Any]:
    """The partner sources that may be asked. Only the sandbox exists today; real partners come after the Owner's yes."""
    name = str((env if env is not None else os.environ).get(PROVIDER_ENV, "") or "").strip().lower()
    return [SandboxTicketPartner(clock)] if name == "sandbox" else []


def partner_shows(sources: List[Any], lat: float, lng: float, q: str = "", date: str = "") -> List[Dict[str, Any]]:
    """Asks each source; one failing source never breaks the list."""
    out: List[Dict[str, Any]] = []
    for source in sources:
        try:
            out.extend(source.shows(lat, lng, q, date)[:20])
        except Exception:
            continue
    return out
