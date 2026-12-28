"""The test server with offers allowed at any hour (they go out 8 am - 9 pm): run from backend/ as
``PYTHONPATH=.:../tool/skill_cards_demo uvicorn day_server:app``. Never the live server."""
from app.services.notice_broadcast import NoticeBroadcast

NoticeBroadcast.quiet_now = lambda self: False
from app.services import photo_count  # noqa: E402

# No AI key here: the reader's answer is written by the test (12 things on a shelf). It proves the card, never the AI.
photo_count.count = lambda service, photo, what="", grades=(): photo_count.clean(
    {"what": what, "points": [[120 + 250 * (i % 4), 200 + 300 * (i // 4)] for i in range(12)]}, what, grades)
from server import app  # noqa: E402,F401
