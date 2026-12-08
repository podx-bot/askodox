"""Google Play policy guard (owner 2026-12-08): ASKODOX never declares SMS / call-log / background-location
permissions. Bank SMS reach ASKODOX through the SMS app's notification (notification access); sign-in codes through
the SMS User Consent API. A plugin that adds one of these is overruled by tools:node="remove" in our manifest."""
import pathlib
import re

MANIFEST = pathlib.Path(__file__).resolve().parents[2] / "android" / "app" / "src" / "main" / "AndroidManifest.xml"
BANNED = ("READ_SMS", "RECEIVE_SMS", "SEND_SMS", "RECEIVE_MMS", "RECEIVE_WAP_PUSH", "READ_CALL_LOG",
          "ACCESS_BACKGROUND_LOCATION")


def test_banned_permissions_are_removed_never_declared():
    text = MANIFEST.read_text(encoding="utf-8")
    for name in BANNED:
        tags = re.findall(r"<uses-permission[^>]*android\.permission\." + name + r"\"[^>]*>", text)
        assert tags, f"{name} must be listed with tools:node=remove (a plugin may add it)"
        assert all('tools:node="remove"' in t for t in tags), f"{name} is declared: Play policy forbids it"


def test_no_code_reads_or_sends_sms_directly():
    root = MANIFEST.parents[1]
    for path in list(root.rglob("*.kt")):
        code = path.read_text(encoding="utf-8")
        assert "SmsManager" not in code, f"{path.name}: never send SMS from ASKODOX"
        assert "Telephony.Sms.Inbox" not in code and "content://sms" not in code, f"{path.name}: never read the SMS inbox"
