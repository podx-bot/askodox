"""Camera demo TEST server: the normal ASKODOX app on a temp database, with every push ALSO written to a JSONL file
so the demo can show what each person's phone would have got. Never the live server (temp db, no FCM key)."""
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "..", "backend")))
os.chdir(os.path.normpath(os.path.join(HERE, "..", "..", "backend")))

from app.services import push_service as ps  # noqa: E402

LOG = os.environ.get("CAMERA_DEMO_PUSHES", "/tmp/camera_demo/pushes.jsonl")
os.makedirs(os.path.dirname(LOG), exist_ok=True)


def _log(kind, user_id, **kw):
    with open(LOG, "a", encoding="utf-8") as f:
        f.write(json.dumps({"at": time.time(), "kind": kind, "user": user_id, **kw}, ensure_ascii=False) + "\n")


_notify, _data = ps.PushService.notify, ps.PushService.send_data


def notify(self, user_id, **kw):
    _log("notify", user_id, **{k: v for k, v in kw.items() if k in ("title", "body", "route", "event_key")})
    return _notify(self, user_id, **kw)


def send_data(self, user_id, **kw):
    _log("data", user_id, data=kw.get("data"), event_key=kw.get("event_key"))
    return _data(self, user_id, **kw)


ps.PushService.notify, ps.PushService.send_data = notify, send_data
# callers that skip pushes when FCM is not set up must still reach notify() so the demo can show the push
ps.PushService.configured = property(lambda self: True)

import uvicorn  # noqa: E402
from server import app  # noqa: E402

uvicorn.run(app, host=os.environ.get("HOST", "127.0.0.1"), port=int(os.environ.get("PORT", "8765")), log_level="warning")
