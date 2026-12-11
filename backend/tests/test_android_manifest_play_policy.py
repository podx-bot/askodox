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


def _no_comments(text: str) -> str:
    return re.sub(r"<!--.*?-->", "", text, flags=re.S)


def test_assistant_is_an_assist_activity_and_the_launcher_is_off_until_the_person_turns_it_on():
    """Owner 2026-12-08 (phone-as-OS): ASKODOX may be the digital assistant (ACTION_ASSIST activity, nothing
    requested by itself) and an OPTIONAL home screen that stays disabled until the person's own switch."""
    text = _no_comments(MANIFEST.read_text(encoding="utf-8"))
    assist = re.search(r"<activity\s[^>]*android:name=\"\.AskodoxAssistActivity\".*?</activity>", text, flags=re.S)
    assert assist and "android.intent.action.ASSIST" in assist.group(0)
    alias = re.search(r"<activity-alias\s[^>]*android:name=\"\.AskodoxHome\"[^>]*>.*?</activity-alias>", text, flags=re.S)
    assert alias, "the optional ASKODOX home screen alias"
    assert 'android:enabled="false"' in alias.group(0), "the launcher is OFF by default"
    assert "android.intent.category.HOME" in alias.group(0)
    main = re.search(r"<activity\b[^>]*android:name=\"\.MainActivity\".*?</activity>", text, flags=re.S).group(0)
    assert "category.HOME" not in main, "MainActivity itself is never a home screen"
    assert "BIND_VOICE_INTERACTION" not in text, "no half-built VoiceInteractionService (it needs a recognizer too)"


def test_camera_eyes_keep_service_is_camera_type_never_exported_and_stops_with_the_task():
    """Owner 2026-12-11 (camera phone keeps watching with the screen off): the one camera foreground service.
    Play Console needs its foreground service declaration (+ video) at upload: it must stay camera-only, private,
    and stop when ASKODOX is removed from recent apps."""
    text = _no_comments(MANIFEST.read_text(encoding="utf-8"))
    assert 'android.permission.FOREGROUND_SERVICE_CAMERA"' in text
    svc = re.search(r"<service\b[^>]*android:name=\"\.AskodoxEyesKeepService\"[^>]*/?>", text, flags=re.S)
    assert svc, "AskodoxEyesKeepService is declared"
    tag = svc.group(0)
    assert 'android:foregroundServiceType="camera"' in tag
    assert 'android:exported="false"' in tag
    assert 'android:stopWithTask="true"' in tag
    services = re.findall(r'android:foregroundServiceType="([^"]+)"', text)
    assert services.count("camera") == 1, "only the camera eyes service uses the camera type"
