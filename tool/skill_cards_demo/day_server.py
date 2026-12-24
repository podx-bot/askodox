"""The test server with offers allowed at any hour (they go out 8 am - 9 pm): run from backend/ as
``PYTHONPATH=.:../tool/skill_cards_demo uvicorn day_server:app``. Never the live server."""
from app.services.notice_broadcast import NoticeBroadcast

NoticeBroadcast.quiet_now = lambda self: False
from server import app  # noqa: E402,F401
