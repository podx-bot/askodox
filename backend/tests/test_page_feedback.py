"""Page feedback + tester groups (owner 2026-12-09, design docs/designs/page-feedback)."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services.page_feedback import FeedbackError, PageFeedback, erase_in, group_of_words

USER = "app-phone-9876543210"


def _svc(tmp_path, clock=None, told=None):
    def notify(user, title, body, route, key):
        if told is not None:
            told.append((user, title, key))

    return PageFeedback(str(tmp_path / "pf.db"), notify=notify,
                        **({"clock": clock} if clock else {}))


def test_needs_consent_and_a_page_pattern(tmp_path):
    svc = _svc(tmp_path)
    with pytest.raises(FeedbackError):
        svc.submit(USER, page="/me/bills", understood=True)
    with pytest.raises(FeedbackError):
        svc.submit(USER, page="/pos/123456/sale", understood=True, consent=True)  # a real id, not a pattern
    with pytest.raises(FeedbackError):
        svc.submit(USER, page="/me/bills", understood=None, text="  ", consent=True)
    out = svc.submit(USER, page="/pos/:id/sale", understood=False, text="call 98765 43210 https://x.y bill slow",
                     lang="te", build="1960", consent=True)
    item = svc.items()[0]
    assert item["id"] == out["id"] and item["understood"] is False
    assert "98765" not in item["text"] and "https" not in item["text"] and "bill slow" in item["text"]


def test_staff_never_get_the_user_id_or_full_number(tmp_path):
    svc = _svc(tmp_path)
    svc.submit(USER, page="/me/bills", understood=False, text="hard", consent=True)
    item = svc.items()[0]
    assert "user_id" not in item and item["phone_last4"] == "3210"
    assert "9876543210" not in str(item)


def test_group_comes_from_the_tester_list_not_the_app(tmp_path):
    svc = _svc(tmp_path)
    svc.set_group("+91 98765 43210", "delivery")
    assert svc.submit(USER, page="/me/deliveries", understood=True, consent=True)["tester_group"] == "delivery"
    assert svc.seen(USER)["tester_group"] == "delivery"
    with pytest.raises(FeedbackError):
        svc.set_group("9876543210", "boss")


def test_csv_import_from_the_sign_up_form(tmp_path):
    svc = _svc(tmp_path)
    csv = ("Name,Phone,Gmail,What work do you do\nA,9000000001,a@gmail.com,Kirana shop owner\n"
           "B,9000000002,b@gmail.com,Delivery bike\nC,123,c@gmail.com,shop\nD,9000000004,d@gmail.com,???\n")
    assert svc.import_csv(csv) == {"added": 2, "unclear": 2}
    assert svc.group_for("app-phone-9000000001") == "shop_owner"
    assert group_of_words("తక్కువ చదువు, పెద్దవాళ్ళం") == "low_tech"


def test_summary_puts_most_people_hurt_first(tmp_path):
    svc = _svc(tmp_path)
    for n in range(3):
        svc.submit(f"app-phone-900000000{n}", page="/pos/:id/sale", understood=False, consent=True)
    svc.submit("app-phone-9000000009", page="/me/bills", understood=False, consent=True)
    svc.submit("app-phone-9000000008", page="/me/bills", understood=True, consent=True)
    rows = svc.summary()
    assert rows[0]["page"] == "/pos/:id/sale" and rows[0]["people_hurt"] == 3 and rows[0]["no_pct"] == 100
    assert rows[1]["yes_pct"] == 50


def test_media_caps_and_owner_only(tmp_path):
    svc = _svc(tmp_path)
    fid = svc.submit(USER, page="/me/bills", understood=False, text="x", consent=True)["id"]
    with pytest.raises(FeedbackError):
        svc.add_media("app-phone-9000000001", fid, kind="photo", mime="image/jpeg", data=b"x")  # not theirs
    with pytest.raises(FeedbackError):
        svc.add_media(USER, fid, kind="photo", mime="image/gif", data=b"x")
    with pytest.raises(FeedbackError):
        svc.add_media(USER, fid, kind="photo", mime="image/jpeg", data=b"x" * (700 * 1024 + 1))
    for _ in range(3):
        svc.add_media(USER, fid, kind="photo", mime="image/jpeg", data=b"jpg")
    with pytest.raises(FeedbackError):
        svc.add_media(USER, fid, kind="video", mime="video/mp4", data=b"mp4")  # 3 a piece
    media = svc.items()[0]["media"]
    assert len(media) == 3 and svc.media(media[0]["id"])["data"] == b"jpg"


def test_done_tells_the_person_once(tmp_path):
    told = []
    svc = _svc(tmp_path, told=told)
    fid = svc.submit(USER, page="/me/bills", understood=False, text="x", lang="en", consent=True)["id"]
    assert svc.set_status(fid, "doing")["told"] is False
    assert svc.set_status(fid, "done")["told"] is True
    assert svc.set_status(fid, "done")["told"] is False
    assert told == [(USER, "We changed what you told us", f"page_feedback_done:{fid}")]


def test_seen_and_stop_never_again(tmp_path):
    svc = _svc(tmp_path)
    svc.mark_seen(USER, "/me/bills")
    svc.mark_seen(USER, "/me/dues", never=True)
    svc.mark_seen(USER, "/me/dues")  # a later plain mark never undoes "never"
    seen = svc.seen(USER)
    assert set(seen["pages"]) == {"/me/bills", "/me/dues"} and seen["never"] == ["/me/dues"]


def test_purge_and_account_erase(tmp_path):
    now = [datetime(2026, 12, 9, tzinfo=timezone.utc)]
    svc = _svc(tmp_path, clock=lambda: now[0])
    svc.set_group("9876543210", "buyer")
    fid = svc.submit(USER, page="/me/bills", understood=False, text="x", consent=True)["id"]
    svc.add_media(USER, fid, kind="photo", mime="image/jpeg", data=b"jpg")
    now[0] += timedelta(days=91)
    assert svc.purge() == {"media": 1, "items": 0}
    now[0] += timedelta(days=300)
    assert svc.purge()["items"] == 1
    svc.submit(USER, page="/me/bills", understood=True, consent=True)
    with svc._connect() as conn:
        erase_in(conn, USER)
    assert svc.items() == [] and svc.seen(USER) == {"pages": [], "never": [], "tester_group": ""}


def test_retention_row_matches_the_code():
    from app.services import data_notices, page_feedback

    row = next(r for r in data_notices.RETENTION if r["id"] == "page_feedback")
    assert row["days"] == page_feedback.MEDIA_KEEP_DAYS


def test_routes_need_sign_in_and_staff():
    from fastapi.testclient import TestClient

    from server import app

    client = TestClient(app)
    for method, path in (("get", "/api/me/page-feedback/seen"), ("post", "/api/me/page-feedback"),
                         ("get", "/admin/cc/page-feedback"), ("post", "/admin/cc/testers/import")):
        assert getattr(client, method)(path).status_code in (401, 403, 422), path


def test_signed_in_round_trip():
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    auth = {"Authorization": f"Bearer {issue_token('app-phone-9111111111', container.settings.session_token_secret)}"}
    client = TestClient(app)
    resp = client.post("/api/me/page-feedback", json={"page": "/me/bills", "understood": False, "text": "hard",
                                                       "consent": True}, headers=auth)
    assert resp.status_code == 200, resp.text
    fid = resp.json()["id"]
    up = client.post(f"/api/me/page-feedback/{fid}/media", data={"kind": "photo"},
                     files={"file": ("a.jpg", b"jpg", "image/jpeg")}, headers=auth)
    assert up.status_code == 200, up.text
    plain = client.post(f"/api/me/page-feedback/{fid}/media",
                        files={"file": ("clip.mp4", b"mp4", "application/octet-stream")}, headers=auth)
    assert plain.status_code == 200 and plain.json()["url"].startswith("page-feedback-media:"), plain.text
    assert client.post("/api/me/page-feedback/seen", json={"page": "/me/bills", "never": True},
                       headers=auth).status_code == 200
    assert client.get("/api/me/page-feedback/seen", headers=auth).json()["never"] == ["/me/bills"]


def test_claude_test_rows_keep_longer_text_never_mark_the_page_and_filter_by_kind(tmp_path):
    svc = _svc(tmp_path)
    long_words = "screen: GST step 3 button grey. " * 60  # ~1900 chars, over the normal 1200
    svc.submit(USER, page="/me/bills", understood=None, text=long_words, consent=True, kind="claude_test")
    svc.submit(USER, page="/me/bills", understood=False, text="hard", consent=True)
    rows = svc.items(kind="claude_test")
    assert len(rows) == 1 and rows[0]["kind"] == "claude_test" and len(rows[0]["text"]) > 1200
    assert len(svc.items()) == 2



def test_claude_test_rows_take_more_pictures_without_eating_the_advice_quota(tmp_path):
    from app.services import page_feedback as pf
    svc = _svc(tmp_path)
    png = b"\x89PNG\r\n\x1a\n" + b"0" * 100
    for _ in range(pf.CLAUDE_TEST_MEDIA_PER_DAY // pf.CLAUDE_TEST_MEDIA_PER_ITEM):
        if not svc:
            break
        row = svc.submit(USER, page="/", understood=None, text="screen broken", kind=pf.CLAUDE_TEST, consent=True)
        for _ in range(pf.CLAUDE_TEST_MEDIA_PER_ITEM):
            svc.add_media(USER, row["id"], kind="photo", mime="image/png", data=png)
        if row["id"] >= 25:  # the 30-a-day row cap comes first; 25 rows x 4 already far above the old 6
            break
    advice = svc.submit(USER, page="/me/bills", understood=False, text="hard to read", consent=True)
    svc.add_media(USER, advice["id"], kind="photo", mime="image/png", data=png)
    with pytest.raises(FeedbackError):
        svc.add_media(USER, row["id"], kind="photo", mime="image/png", data=png)
