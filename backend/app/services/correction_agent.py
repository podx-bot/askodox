"""Night agent: learns from people's corrections, staff decide (owner 2026-11-29).

Word-by-word fixes cannot scale to lakhs of words in 20+ languages. People already tell ASKODOX when a reply was
wrong ("Wrong answer" button, or "kaadu / that's wrong" in their next message) -> ``answer_corrections`` rows. This
agent reads the NEW ones in batches and, with ONE model call per batch:

* drafts the correct answer for each report into ``agent_draft`` (staff check it and copy it into Correct answer), and
* proposes up to 3 GENERAL rules when 3+ reports show the same KIND of mistake (e.g. "an English-letter word is read
  as a town / brand name") -> new rows ``source=agent``, ``scope=everyone``, status NEW.

Nothing goes live without a staff Approve; an approved ``everyone`` rule reaches every answer through
``answer_corrections.lessons_for`` (max 4). No new report = no model call (cost). Never raises.
"""
from __future__ import annotations

import json
import logging
import re
from typing import Any, Callable

from app.services import answer_corrections as ac
from app.services.pii_mask import mask_sensitive

logger = logging.getLogger(__name__)

MIN_BATCH = 3
MAX_BATCH = 40
MAX_PATTERNS = 3

_PROMPT = """You review replies that people of an Indian everyday-help app marked WRONG. Each report has an id, the
person's question, the app's reply and what the person said. Return ONLY JSON:
{"drafts": [{"id": "...", "answer": "the correct reply, short, in the question's language and script; if you cannot
know the right fact say what to check instead"}],
 "patterns": [{"name": "short name of the KIND of mistake", "rule": "one general instruction for the assistant that
prevents this kind of mistake for every topic and language", "ids": ["..."]}]}
Rules for patterns: only when 3 or more reports show the SAME kind of mistake; general (never one fact, never a list of
words, places, brands or categories); at most %(max)d.

REPORTS:
%(reports)s
"""


def _new_reports(pf: Any) -> list[dict[str, Any]]:
    out = []
    for row in pf.resources.list(ac.RESOURCE, status="NEW", limit=500):
        data = row.get("data") or {}
        if data.get("agent_seen") or data.get("source") == "agent":
            continue
        out.append(row)
    return out[:MAX_BATCH]


def _parse(text: str) -> dict[str, Any]:
    match = re.search(r"\{.*\}", str(text or ""), re.S)
    try:
        data = json.loads(match.group(0)) if match else {}
    except ValueError:
        data = {}
    return data if isinstance(data, dict) else {}


def run(pf: Any, writer: Callable[[str], str] | None) -> dict[str, Any]:
    try:
        rows = _new_reports(pf)
        if len(rows) < MIN_BATCH or writer is None:
            return {"reports": len(rows), "called": False}
        reports = "\n".join(json.dumps({"id": r["id"], "question": (r["data"].get("question") or "")[:400],
                                        "reply": (r["data"].get("answer") or "")[:600],
                                        "person_said": (r["data"].get("note") or "")[:300]}, ensure_ascii=False)
                            for r in rows)
        data = _parse(writer(_PROMPT % {"max": MAX_PATTERNS, "reports": reports}))
        known = {r["id"] for r in rows}
        drafts = {str(d.get("id")): mask_sensitive(str(d.get("answer") or ""))[:2000]
                  for d in data.get("drafts") or [] if isinstance(d, dict) and str(d.get("id")) in known}
        for row in rows:
            change = {"agent_seen": "yes"}
            if drafts.get(row["id"]):
                change["agent_draft"] = drafts[row["id"]]
            pf.resources.update(ac.RESOURCE, row["id"], change, actor="system:correction_agent")
        made = 0
        for item in (data.get("patterns") or [])[:MAX_PATTERNS]:
            if not isinstance(item, dict):
                continue
            ids = [i for i in (item.get("ids") or []) if i in known]
            rule = mask_sensitive(str(item.get("rule") or "").strip())[:600]
            if len(ids) < MIN_BATCH or not rule:
                continue
            name = mask_sensitive(str(item.get("name") or "pattern").strip())[:70]
            pf.resources.create(ac.RESOURCE, {
                "summary": f"Pattern: {name}", "reason": "wrong", "source": "agent", "scope": "everyone",
                "question": "", "answer": "", "corrected": rule,
                "note": "Proposed by the night agent from reports: " + ", ".join(ids)[:900],
                "language": "", "user_ref": "", "agent_seen": "yes"}, actor="system:correction_agent")
            made += 1
        logger.warning("ASKODOX CORRECTION AGENT reports=%s drafts=%s patterns=%s", len(rows), len(drafts), made)
        return {"reports": len(rows), "called": True, "drafts": len(drafts), "patterns": made}
    except Exception as exc:  # noqa: BLE001 -- isolated job
        logger.warning("ASKODOX CORRECTION AGENT failed: %s", type(exc).__name__)
        return {"error": type(exc).__name__}
