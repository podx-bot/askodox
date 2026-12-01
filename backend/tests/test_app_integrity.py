"""Play Integrity in watch mode: verdicts are counted, nothing is blocked, tokens are never kept."""
import sqlite3

from app.services.app_integrity import AppIntegrity, summarize


def _payload(nonce, app="PLAY_RECOGNIZED", device=("MEETS_DEVICE_INTEGRITY",), package="com.askodox.askodox"):
    return {"requestDetails": {"nonce": nonce}, "appIntegrity": {"appRecognitionVerdict": app, "packageName": package},
            "deviceIntegrity": {"deviceRecognitionVerdict": list(device)},
            "accountDetails": {"appLicensingVerdict": "LICENSED"}}


def test_summarize_genuine_changed_and_emulator():
    assert summarize(_payload("n"), nonce_ok=True)["outcome"] == "ok"
    bad = summarize(_payload("n", app="UNRECOGNIZED_VERSION"), nonce_ok=True)
    assert bad["outcome"] == "suspect" and "changed_app" in bad["reason"]
    emu = summarize(_payload("n", device=()), nonce_ok=True)
    assert emu["outcome"] == "suspect" and emu["device"] == "none"
    assert summarize(_payload("n"), nonce_ok=False)["reason"] == "nonce"
    assert "package" in summarize(_payload("n", package="com.copy.app"), nonce_ok=True)["reason"]
    assert summarize(_payload("n", app="UNEVALUATED"), nonce_ok=True)["outcome"] == "unknown"


def test_report_flow_nonce_once_and_nothing_secret_kept(tmp_path, monkeypatch):
    monkeypatch.delenv("PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON", raising=False)
    monkeypatch.delenv("FIREBASE_SERVICE_ACCOUNT_JSON", raising=False)
    db = str(tmp_path / "i.db")
    svc = AppIntegrity(db)
    assert svc.report(token="t", nonce=svc.nonce())["outcome"] == "not_configured"

    svc._account = {"client_email": "x", "private_key": "y"}
    n = svc.nonce()
    monkeypatch.setattr(svc, "_decode", lambda token: (_payload(n), ""))
    assert svc.report(token="SECRET-TOKEN", nonce=n, user_id="app-phone-1")["outcome"] == "ok"
    # the same nonce again is refused (one use)
    assert svc.report(token="SECRET-TOKEN", nonce=n)["reason"] == "nonce"
    assert svc.report(token="", nonce="", error="play_services_missing")["outcome"] == "no_token"
    dump = "\n".join(sqlite3.connect(db).iterdump())
    assert "SECRET-TOKEN" not in dump
    s = svc.summary()
    assert s["mode"] == "watch" and s["total"] == 4


def test_routes_watch_only(tmp_path, monkeypatch):
    monkeypatch.setenv("DATABASE_PATH", str(tmp_path / "r.db"))
    from fastapi.testclient import TestClient
    from server import app

    client = TestClient(app)
    nonce = client.post("/api/app-integrity/nonce").json()
    assert nonce["mode"] == "watch" and len(nonce["nonce"]) > 20
    got = client.post("/api/app-integrity/report", json={"token": "x", "nonce": nonce["nonce"], "build": "1830"})
    assert got.status_code == 200 and got.json()["mode"] == "watch"
    assert client.get("/admin/cc/app-integrity").status_code in (401, 403)
