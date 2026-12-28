"""Work a restart cut in the middle is finished, given back or said to have failed (full audit 2026-12-28).

Every deploy stops the server for some seconds. What was being sent or made at that moment stayed "being sent" or "being
made" for ever, and the page then refused a second try. One periodic job looks after all of it, first at every start:

* paid notifications: the rest is sent the same day, else the money for who did not get it goes back (notice_broadcast.py);
* Studio edits and staff videos: "failed, make it again" after half an hour;
* agent actions: done if the shop's books already hold it, else "failed, do it again" (never run by themselves).

Something new that is made or sent in the background needs one function here.
"""
from __future__ import annotations

import glob
import os
import re
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, Tuple

MAKING_AFTER_S = 1800  # no video takes this long
STOPPED = "సర్వర్ మధ్యలో ఆగింది"  # shown to our staff after "it did not come out"


def _before(now: datetime, seconds: int) -> str:
    return (now - timedelta(seconds=seconds)).isoformat()


def notices(container: Any, now: datetime) -> int:
    from app.api.routes.ai_credits import ai_credits
    from app.services import platform_settings
    from app.services.notice_broadcast import NoticeBroadcast
    from app.services.push_service import push_service

    cast = NoticeBroadcast(container.settings.database_path, setting=platform_settings.get)  # its own clock: it takes a while
    return cast.unfinished(push_service(container), ai_credits(container))


def studio_edits(container: Any, now: datetime) -> int:
    from app.api.routes.studio import studio

    return studio(container).stop_old_edits(_before(now, MAKING_AFTER_S), STOPPED)


def staff_videos(container: Any, now: datetime) -> int:
    """Videos of the Staff Workspace (reel, AI video, collection): platform records whose `reel` still says MAKING."""
    from app.api.routes.platform import platform

    repo = platform(container).resources.repo
    folder = os.path.join(os.path.dirname(os.path.abspath(container.settings.database_path)), "video_uploads")
    with closing(repo._connect()) as conn:
        ids = [r[0] for r in conn.execute(
            "SELECT id FROM pf_records WHERE resource = 'videos' AND archived = 0 AND status = 'DRAFT' AND updated_at < ?"
            " AND data_json LIKE '%\"status\": \"MAKING\"%' LIMIT 50", (_before(now, MAKING_AFTER_S),))]
    stopped = 0
    for record_id in ids:
        data = dict((repo.get(record_id) or {}).get("data") or {})
        reel = data.get("reel")
        if not isinstance(reel, dict) or reel.get("status") != "MAKING":
            continue
        data["reel"] = {**reel, "status": "FAILED", "reason": STOPPED}
        repo.update(record_id, actor="system:unfinished", action="reel", data=data)
        stem = os.path.basename(str(data.get("url") or "")).split(".")[0]
        if re.fullmatch(r"[0-9a-f]{32}", stem):  # its half-made pieces only fill the disk
            for path in glob.glob(os.path.join(folder, stem + ".*")):
                try:
                    os.remove(path)
                except OSError:
                    pass
        stopped += 1
    return stopped


def agent_actions(container: Any, now: datetime) -> int:
    from app.services.pos_agents import PosAgents
    from app.services.pos_store import PosStore

    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
    return PosAgents(store).unfinished(now)


KINDS: Tuple[Tuple[str, Callable[[Any, datetime], int]], ...] = (
    ("notices", notices), ("studio_edits", studio_edits), ("staff_videos", staff_videos), ("agent_actions", agent_actions))


def run(container: Any, now: datetime | None = None) -> Dict[str, Any]:
    now = now or datetime.now(timezone.utc)
    out: Dict[str, Any] = {}
    for name, look in KINDS:
        try:
            out[name] = look(container, now)
        except Exception as error:  # one kind that fails never hides the others
            out[name] = type(error).__name__
    if any(out.values()):
        print("ASKODOX UNFINISHED " + " ".join(f"{k}={v}" for k, v in out.items()), flush=True)
    return out
