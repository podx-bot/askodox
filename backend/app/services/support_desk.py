"""Everything that waits for customer support, on one page (owner 2026-12-16). Read only.

Each block is a count from the page that owns it; a staff member sees only blocks they may open. "Waiting" = not resolved
or closed. The tickets listed are those waiting for US (not WAITING_FOR_USER), the longest wait first.
"""
from __future__ import annotations

import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List

from app.repositories.hybrid_support_repository import SupportEscalationRepository

LIST_LIMIT = 20
# (id, permission, page it opens, label, why, colour, SQL; :week = 7 days ago)
BLOCKS = (
    ("wrong_answers", "feedback:view", "r:answer_corrections", "తప్పు జవాబులు", "యూజర్లు 'తప్పు' అన్న కొత్త జవాబులు", "orange",
     "SELECT COUNT(*) FROM pf_records WHERE resource = 'answer_corrections' AND archived = 0 AND status = 'NEW'"),
    ("page_advice", "analytics:view", "pagefeedback", "పేజీ సలహాలు", "ఇంకా చూడని సలహాలు", "orange",
     "SELECT COUNT(*) FROM page_feedback WHERE status = 'new'"),
    ("features", "analytics:view", "featurerequests", "కావాలన్న ఫీచర్లు", "ఇంకా నిర్ణయించనివి", "blue",
     "SELECT COUNT(*) FROM guide_feature_requests WHERE status = 'new'"),
    ("recharge", "support:view", "rechargeshops", "రీఛార్జ్ / బిల్ సమస్యలు", "డబ్బు సమస్య: ముందు ఇవి చూడండి", "red",
     "SELECT COUNT(*) FROM svc_tickets WHERE status = 'open'"),
    ("order_care", "support:view", "fairdesk", "ఆర్డర్ సమస్యలు", "షాపు జవాబు ఇవ్వలేదు, మనిషి చూడాలి", "red",
     "SELECT COUNT(*) FROM care_cases WHERE closed_at = '' AND staff_at != ''"),
    ("phones", "analytics:view", "phonereports", "Phone reports", "గత 7 రోజుల్లో పంపినవి", "blue",
     "SELECT COUNT(*) FROM phone_health_reports WHERE at >= :week"),
)


def desk(db_path: str, can: Callable[[str], bool], *, now: datetime | None = None) -> Dict[str, Any]:
    now = now or datetime.now(timezone.utc)
    blocks: List[Dict[str, Any]] = []
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        conn.row_factory = sqlite3.Row
        try:
            rows = [SupportEscalationRepository._row(r) for r in conn.execute(
                "SELECT * FROM support_escalations WHERE status NOT IN ('RESOLVED', 'CLOSED') ORDER BY created_at, id")]
        except sqlite3.OperationalError:
            rows = []
        ours = [r for r in rows if r["status"] != "WAITING_FOR_USER"]
        overdue = sum(1 for r in ours if r["sla_state"] == "OVERDUE")
        blocks.append({"id": "tickets", "view": "support", "label": "Support tickets", "count": len(ours),
                       "note": f"సమయం దాటినవి {overdue}" if overdue else "సమయం దాటినవి లేవు",
                       "level": "red" if overdue else "orange"})
        for key, perm, view, label, note, level, sql in BLOCKS:
            if not can(perm):
                continue
            try:
                count = int(conn.execute(sql, {"week": (now - timedelta(days=7)).isoformat()} if ":week" in sql else {})
                            .fetchone()[0])
            except sqlite3.OperationalError:  # its table is made on first use: nothing has come yet
                count = 0
            blocks.append({"id": key, "view": view, "label": label, "count": count, "note": note, "level": level})
    for b in blocks:
        if not b["count"]:
            b["level"] = "ok"
    ours.sort(key=lambda r: (r["sla_state"] != "OVERDUE", not r["critical"], r["created_at"]))
    waiting = []
    for r in ours[:LIST_LIMIT]:
        try:
            hours = int((now - datetime.fromisoformat(r["created_at"])).total_seconds() // 3600)
        except (TypeError, ValueError):
            hours = None
        waiting.append({"id": r["id"], "issue": str(r.get("issue") or "")[:140], "priority": r["priority"],
                        "status": r["status"], "sla_state": r["sla_state"], "hours": hours,
                        "assigned_to": r.get("assigned_to") or ""})
    return {"blocks": blocks, "waiting": waiting, "overdue": overdue,
            "waiting_for_user": len(rows) - len(ours), "total": sum(b["count"] for b in blocks)}
