"""Test session isolation: every pytest run gets its own fresh database.

The app's server container resolves its sqlite path from PODX_DATABASE_PATH
at import time; without this, runs shared ./podx_v2.db and data from a
previous run (listings, leads, offers) leaked into the next one. Set it
before `server` is imported by any test, unless the caller chose a path.
"""
import os
import tempfile

if not os.getenv("PODX_DATABASE_PATH"):
    _session_dir = tempfile.mkdtemp(prefix="askodox-tests-")
    os.environ["PODX_DATABASE_PATH"] = os.path.join(_session_dir, "podx_test.db")


import pytest  # noqa: E402


@pytest.fixture()
def plans_shown(monkeypatch):
    """The paid plans as they will be from April (owner 2026-12-29 hid them till then): `shown` is on, so their rules run."""
    from app.services import shop_plans

    monkeypatch.setattr(shop_plans, "SHOWN", True)
    monkeypatch.setattr(shop_plans, "_SEEN", {})


@pytest.fixture(autouse=True)
def _fresh_rate_limits():
    """Per-client limits (incl. the Command Center sign-in lockout) are
    process-wide; every test starts with a clean slate."""
    from app.services import rate_limit

    rate_limit.reset_for_tests()
    yield
