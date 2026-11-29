"""Guard (production log 2026-11-29: firebase.confirm_failed code=no-app): FirebasePhoneAuth.confirm() must initialise
the Firebase app before it builds the phone credential."""
from pathlib import Path

SRC = Path(__file__).resolve().parents[2] / "lib" / "core" / "auth" / "phone_auth.dart"


def test_confirm_initialises_firebase_before_the_credential():
    text = SRC.read_text(encoding="utf8")
    body = text[text.index("Future<String> confirm(String verificationId, String code) async {"):]
    body = body[: body.index("Future<void> signOut()")]
    assert "AskodoxFirebaseConfig.ensureInitialized()" in body
    assert body.index("AskodoxFirebaseConfig.ensureInitialized()") < body.index("PhoneAuthProvider.credential(")
