"""ASKODOX POS -- UPI payment voice alerts ("soundbox on the phone").

What this is
* The shop's own phone reads the incoming-payment notification of the shop's
  OWN payment app (PhonePe Business, Google Pay, Paytm, BHIM ...) through the
  Android notification-access permission the owner turns on, speaks it
  (Telugu by default) and reports a minimal event here.
* This server normalises, de-duplicates, keeps a short history, and fans the
  event out to the shop's other authorised devices (owner / staff).

What this is NOT
* ASKODOX never takes, initiates, collects, redirects or settles a payment.
* A notification is NOT a bank confirmation. Every event reported by a phone
  is stored as ``notification_unverified`` -- the client cannot set any other
  verification. ``provider_verified`` comes only from the shop's OWN connected
  payment provider (``pos_payment_providers``: signed webhook + the provider's
  API re-check), never from a phone.
* Unverified events are never revenue, never a payment against a bill and
  never touch ``pos_payments`` / the customer ledger.

Privacy / retention
* No notification text is ever sent or stored: only amount, source app,
  times, the last 4 characters of a transaction reference and a salted hash of
  the full reference (for de-duplication). No payer name, no phone, no OTP.
* Events older than ``RETENTION_DAYS`` are deleted.
"""
from __future__ import annotations

import hashlib
import json
import logging
import re
import sqlite3
import uuid
from datetime import datetime, timedelta
from typing import Any, Callable, Dict, List, Optional

from app.database.columns import add_column
from app.services import person_ref
from app.services.pos_store import (ALERT_DEFAULT_ROLES, PERMISSIONS, ROLES, TOOL_PERMISSIONS, WELCOME_BACK, PosError,
                                    PosStore, role_tools)
from app.services.shop_changes import bump as shop_changed


def _razorpay_signup_url() -> str:
    """ASKODOX's Razorpay partner sign-up link for the setup flow ("" when not configured)."""
    try:
        from app.services.commerce_finance import razorpay_partner_signup_url

        return razorpay_partner_signup_url()
    except Exception:
        return ""

SAME_PAYMENT_WINDOW_MIN = 2  # the same payment reported again inside this window speaks once; the repeat is kept as a duplicate
RETENTION_DAYS = 90
MAX_AMOUNT_PAISE = 10_000_000_00  # ₹1 crore: anything above is not a counter UPI alert
MAX_DELAY = timedelta(days=3)  # an event detected earlier than this (phone offline long) is refused
# Owner 2026-11-23: earlier payments the owner moves from "My own" to the shop (the account is now ON for the shop).
MOVED_MAX_AGE = timedelta(days=40)
# Owner 2026-11-14: every Indian language an ElevenLabs voice speaks (elevenlabs_tts.VOICES), not only te / hi / en.
LANGUAGES = ("te", "hi", "en", "ta", "kn", "ml", "bn", "mr", "gu", "pa", "or", "ur")

# (test word, unclear sentence, verified "{amount}", unverified "{amount}", rupees "{n}", paise "{n}")
_WORDS = {
    "ta": ("சோதனை.", "பணம் வந்ததாக அறிவிப்பு வந்தது, ஆனால் தொகை தெளிவாக இல்லை. ஆப்பில் பாருங்கள்.",
           "உங்களுக்கு {amount} வந்தது.", "{amount} வந்ததாக அறிவிப்பு வந்தது. பேங்கில் பார்த்து உறுதி செய்யுங்கள்.",
           "{n} ரூபாய்", "{n} பைசா"),
    "kn": ("ಟೆಸ್ಟ್.", "ಪಾವತಿ ಅಧಿಸೂಚನೆ ಬಂದಿದೆ, ಆದರೆ ಮೊತ್ತ ಸ್ಪಷ್ಟವಾಗಿಲ್ಲ. ಆ್ಯಪ್‌ನಲ್ಲಿ ನೋಡಿ.",
           "ನಿಮಗೆ {amount} ಬಂದಿದೆ.", "{amount} ಪಾವತಿ ಅಧಿಸೂಚನೆ ಬಂದಿದೆ. ಬ್ಯಾಂಕ್‌ನಲ್ಲಿ ಖಚಿತಪಡಿಸಿಕೊಳ್ಳಿ.",
           "{n} ರೂಪಾಯಿ", "{n} ಪೈಸೆ"),
    "ml": ("ടെസ്റ്റ്.", "പേയ്‌മെന്റ് അറിയിപ്പ് വന്നു, പക്ഷേ തുക വ്യക്തമല്ല. ആപ്പിൽ നോക്കൂ.",
           "നിങ്ങൾക്ക് {amount} കിട്ടി.", "{amount} വന്നതായി അറിയിപ്പ് കിട്ടി. ബാങ്കിൽ നോക്കി ഉറപ്പാക്കൂ.",
           "{n} രൂപ", "{n} പൈസ"),
    "bn": ("পরীক্ষা।", "পেমেন্টের নোটিফিকেশন এসেছে, কিন্তু টাকার পরিমাণ পরিষ্কার নয়। অ্যাপে দেখুন।",
           "আপনি {amount} পেয়েছেন।", "{amount}-এর পেমেন্ট নোটিফিকেশন এসেছে। ব্যাংকে মিলিয়ে নিন।",
           "{n} টাকা", "{n} পয়সা"),
    "mr": ("चाचणी.", "पेमेंटची सूचना आली, पण रक्कम स्पष्ट नाही. ॲपमध्ये पाहा.",
           "तुम्हाला {amount} मिळाले.", "{amount} पेमेंटची सूचना आली आहे. बँकेत खात्री करा.",
           "{n} रुपये", "{n} पैसे"),
    "gu": ("ટેસ્ટ.", "પેમેન્ટની સૂચના આવી, પણ રકમ સ્પષ્ટ નથી. એપમાં જુઓ.",
           "તમને {amount} મળ્યા.", "{amount} નું પેમેન્ટ નોટિફિકેશન આવ્યું. બેંકમાં ખાતરી કરો.",
           "{n} રૂપિયા", "{n} પૈસા"),
    "pa": ("ਟੈਸਟ।", "ਭੁਗਤਾਨ ਦੀ ਸੂਚਨਾ ਆਈ, ਪਰ ਰਕਮ ਸਾਫ਼ ਨਹੀਂ ਹੈ। ਐਪ ਵਿੱਚ ਦੇਖੋ।",
           "ਤੁਹਾਨੂੰ {amount} ਮਿਲੇ।", "{amount} ਦੀ ਭੁਗਤਾਨ ਸੂਚਨਾ ਆਈ ਹੈ। ਬੈਂਕ ਵਿੱਚ ਪੱਕਾ ਕਰੋ।",
           "{n} ਰੁਪਏ", "{n} ਪੈਸੇ"),
    "or": ("ପରୀକ୍ଷା।", "ପେମେଣ୍ଟ ସୂଚନା ଆସିଛି, କିନ୍ତୁ ରାଶି ସ୍ପଷ୍ଟ ନାହିଁ। ଆପ୍‌ରେ ଦେଖନ୍ତୁ।",
           "ଆପଣ {amount} ପାଇଛନ୍ତି।", "{amount} ପେମେଣ୍ଟ ସୂଚନା ଆସିଛି। ବ୍ୟାଙ୍କରେ ନିଶ୍ଚିତ କରନ୍ତୁ।",
           "{n} ଟଙ୍କା", "{n} ପଇସା"),
    "ur": ("ٹیسٹ۔", "ادائیگی کی اطلاع آئی ہے، لیکن رقم واضح نہیں ہے۔ ایپ میں دیکھیں۔",
           "آپ کو {amount} ملے۔", "{amount} کی ادائیگی کی اطلاع آئی ہے۔ بینک میں تصدیق کریں۔",
           "{n} روپے", "{n} پیسے"),
}
VOICES = ("female", "male", "female2", "male2")  # *2 = the second ElevenLabs voice (elevenlabs_tts)
# Package ids of payment apps whose incoming-payment notifications may be read. The owner can
# narrow this per shop; anything not listed is never read on the phone.
DEFAULT_APPS: Dict[str, str] = {
    "com.phonepe.app.business": "PhonePe Business",
    "com.phonepe.app": "PhonePe",
    "com.google.android.apps.nbu.paisa.merchant": "Google Pay for Business",
    "com.google.android.apps.nbu.paisa.user": "Google Pay",
    "com.paytm.business": "Paytm for Business",
    "net.one97.paytm": "Paytm",
    "in.org.npci.upiapp": "BHIM",
    # Owner 2026-11-14: the other UPI apps and the big bank apps money also arrives through (20 = the per-shop cap).
    "in.amazon.mShop.android.shopping": "Amazon Pay",
    "com.myairtelapp": "Airtel Thanks (Airtel Payments Bank)",
    "com.dreamplug.androidapp": "CRED",
    "com.mobikwik_new": "MobiKwik",
    "com.naviapp": "Navi",
    "money.super.payments": "super.money",
    "com.freecharge.android": "Freecharge",
    "com.sbi.lotusintouch": "SBI YONO",
    "com.csam.icici.bank.imobile": "ICICI iMobile",
    "com.snapwork.hdfc": "HDFC Bank",
    "com.axis.mobile": "Axis Mobile",
    "com.msf.kbank.mobile": "Kotak",
    "com.bankofbaroda.mconnect": "bob World",
}
# The list shops were given before 2026-11-14: a shop still on exactly this list never chose its own,
# so it follows the new default list.
_FIRST_DEFAULT_APPS = frozenset({
    "com.phonepe.app.business", "com.phonepe.app", "com.google.android.apps.nbu.paisa.merchant",
    "com.google.android.apps.nbu.paisa.user", "com.paytm.business", "net.one97.paytm", "in.org.npci.upiapp"})


def _shop_apps(stored: Dict[str, str]) -> Dict[str, str]:
    return dict(DEFAULT_APPS) if frozenset(stored) == _FIRST_DEFAULT_APPS else stored
DEFAULT_ROLES = ALERT_DEFAULT_ROLES  # one list (pos_store), the staff list reads it too
# Extra wording the phones use on top of the phrases built into the app (PaymentAlertParser.kt), so new
# payment-app wording is fixed with a server deploy instead of a new app build. Lower case.
EXTRA_INCOMING_PHRASES = ("money received", "has sent you", "transferred to your")
# Owner 2026-12-14 (super.money adverts "32\" led tvs at ₹1954/m. grab now!" asked "is this money you received?"):
# reach the phones already installed at once; the next app build also knows them itself (looksAdvert).
EXTRA_REJECT_PHRASES: tuple = ("grab now", "at just ₹", "hurry!", "invite a friend", "share your link", "shop now",
                               "buy now", "/m. go!")
# Bank / provider confirmation comes ONLY through pos_payment_providers (signed webhook + API re-check),
# which calls record_verified(). A phone can never mark an event verified.
VERIFIED_PROVIDERS: Dict[str, str] = {"razorpay": "Razorpay"}
EVENT_STATUSES = ("notification_unverified", "provider_verified", "ambiguous", "failed")
# Owner 2026-11-20 (staff phones "announced" but nobody heard): every state says what really happened --
# duplicate_local = this phone had already spoken the same money itself; stuck = the voice did not finish in time
# (the phone played a beep instead).
ACK_STATES = ("announced", "delivered", "quiet_hours", "muted", "tts_failed", "seen", "duplicate_local", "stuck")
_TIME = re.compile(r"^([01]\d|2[0-3]):[0-5]\d$")
_REF = re.compile(r"^[A-Za-z0-9]{4,40}$")

SCHEMA = [
    # Who hears a person's OWN payments (sender's choice): all allowed people / none / chosen refs.
    "CREATE TABLE IF NOT EXISTS pos_alert_share (business_id TEXT NOT NULL, source TEXT NOT NULL,"
    " mode TEXT NOT NULL DEFAULT 'all', listeners TEXT NOT NULL DEFAULT '[]', updated_at TEXT NOT NULL,"
    " PRIMARY KEY (business_id, source))",
    # What a person hears (listener's choice): mute / pause one source, or '*' = everyone.
    "CREATE TABLE IF NOT EXISTS pos_alert_listen (business_id TEXT NOT NULL, listener TEXT NOT NULL,"
    " source TEXT NOT NULL, muted INTEGER NOT NULL DEFAULT 0, paused_until TEXT NOT NULL DEFAULT '',"
    " updated_at TEXT NOT NULL, PRIMARY KEY (business_id, listener, source))",
    # Owner 2026-12-14: the owner's one polite "please let everyone hear the shop money your phone gets" (a day apart).
    "CREATE TABLE IF NOT EXISTS pos_alert_share_asks (business_id TEXT NOT NULL, target TEXT NOT NULL,"
    " asked_at TEXT NOT NULL, answered_at TEXT NOT NULL DEFAULT '', noes INTEGER NOT NULL DEFAULT 0,"
    " PRIMARY KEY (business_id, target))",
    "CREATE TABLE IF NOT EXISTS pos_alert_settings (business_id TEXT PRIMARY KEY, enabled INTEGER NOT NULL DEFAULT 0,"
    " language TEXT NOT NULL DEFAULT 'te', voice TEXT NOT NULL DEFAULT 'female', rate_pct INTEGER NOT NULL DEFAULT 100,"
    " volume_pct INTEGER NOT NULL DEFAULT 100, quiet_start TEXT NOT NULL DEFAULT '', quiet_end TEXT NOT NULL DEFAULT '',"
    " roles TEXT NOT NULL, apps TEXT NOT NULL, updated_by TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_alert_devices (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, user_id TEXT NOT NULL,"
    " device_key TEXT NOT NULL, label TEXT NOT NULL DEFAULT '', listener_on INTEGER NOT NULL DEFAULT 0,"
    " speaks_remote INTEGER NOT NULL DEFAULT 1, alerts_on INTEGER NOT NULL DEFAULT 1, revoked INTEGER NOT NULL DEFAULT 0,"
    " last_seen_at TEXT NOT NULL, created_at TEXT NOT NULL, UNIQUE (business_id, user_id, device_key))",
    "CREATE TABLE IF NOT EXISTS pos_payment_events (id TEXT PRIMARY KEY, business_id TEXT NOT NULL,"
    " fingerprint TEXT NOT NULL, amount_paise INTEGER, source_app TEXT NOT NULL, source_label TEXT NOT NULL,"
    " ref_tail TEXT NOT NULL DEFAULT '', status TEXT NOT NULL, verification TEXT NOT NULL, reason TEXT NOT NULL DEFAULT '',"
    " detected_at TEXT NOT NULL, received_at TEXT NOT NULL, device_id TEXT, reported_by TEXT NOT NULL,"
    " test INTEGER NOT NULL DEFAULT 0, duplicates INTEGER NOT NULL DEFAULT 0, expires_at TEXT NOT NULL,"
    " UNIQUE (business_id, fingerprint))",
    "CREATE INDEX IF NOT EXISTS idx_pos_payment_events_biz ON pos_payment_events(business_id, received_at)",
    "CREATE INDEX IF NOT EXISTS idx_pos_payment_events_end ON pos_payment_events(expires_at)",
    "CREATE TABLE IF NOT EXISTS pos_collect_settings (business_id TEXT PRIMARY KEY, method_id TEXT NOT NULL,"
    " updated_by TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_payment_requests (id TEXT PRIMARY KEY, business_id TEXT NOT NULL,"
    " amount_paise INTEGER NOT NULL, label TEXT NOT NULL DEFAULT '', upi_id TEXT NOT NULL, payee TEXT NOT NULL,"
    " status TEXT NOT NULL, matched_event_id TEXT, created_by TEXT NOT NULL, confirmed_by TEXT,"
    " created_at TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_pos_payment_requests_biz ON pos_payment_requests(business_id, status, created_at)",
    "CREATE TABLE IF NOT EXISTS pos_payment_acks (event_id TEXT NOT NULL, device_id TEXT NOT NULL, user_id TEXT NOT NULL,"
    " state TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY (event_id, device_id))",
    # Owner 2026-11-18: which phone a payment's sound was SENT to, so a phone that never answered (no ack) is found
    # and the owner is warned once (warned = 1). Rows go with the event (retention purge).
    "CREATE TABLE IF NOT EXISTS pos_alert_deliveries (event_id TEXT NOT NULL, business_id TEXT NOT NULL,"
    " device_id TEXT NOT NULL, user_id TEXT NOT NULL, sent_at TEXT NOT NULL, warned INTEGER NOT NULL DEFAULT 0,"
    " PRIMARY KEY (event_id, device_id))",
    "CREATE INDEX IF NOT EXISTS idx_pos_alert_deliveries_sent ON pos_alert_deliveries(warned, sent_at)",
]

# What a phone says about itself (app `AskodoxAlertHealth`): ok, or the ONE thing that stops its payment sound.
HEALTH_STATES = ("ok", "off", "needs_access", "no_listener", "no_apps", "no_voice", "unknown")
# A sent sound with no answer from the phone after this long = missed (the push + speaking takes seconds).
MISSED_AFTER = timedelta(minutes=3)
# Only recent misses are warned about (an old one found late is not news any more).
WARN_WINDOW = timedelta(minutes=60)
# Owner 2026-12-14: the owner may ask one person once a day to let everyone hear the shop money that reaches them.
SHARE_ASK_GAP = timedelta(hours=20)
SHARE_ASK_AFTER_ANSWER = timedelta(days=7)  # after any answer the owner waits a week; two "no"s = never again
# Best phone state first: one person with two phones shows the better one.
PHONE_STATE_ORDER = ("working", "not_answering", "permission_off", "unknown", "off")
HEARD_STATES = ("announced", "delivered", "seen", "quiet_hours", "muted", "duplicate_local")


def _hash(*parts: str) -> str:
    return hashlib.sha256("|".join(parts).encode("utf-8")).hexdigest()[:40]


def _parse_time(value: Any) -> Optional[datetime]:
    if not value:
        return None
    try:
        at = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    except ValueError:
        return None
    return at if at.tzinfo else None


ROLE_NAMES = {
    "te": {"owner": "యజమాని", "manager": "మేనేజర్", "cashier": "క్యాషియర్", "attendant": "అటెండెంట్",
           "accountant": "అకౌంటెంట్", "waiter": "వెయిటర్", "kitchen": "వంటగది", "delivery": "డెలివరీ"},
    "hi": {"owner": "मालिक", "manager": "मैनेजर", "cashier": "कैशियर"},
}


def spoken_name(label: str, role: str, language: str) -> str:
    """The name spoken before a person's payment: the name the owner gave, else the role."""
    if label:
        return label
    return ROLE_NAMES.get(language, {}).get(role) or role.capitalize()


def announcement(amount_paise: Optional[int], language: str, verified: bool = False, test: bool = False) -> str:
    """The sentence a phone speaks. Unverified wording always asks the shop to check the bank."""
    words = _WORDS.get(language)
    if amount_paise is None:
        if words:
            return words[1]
        return {"te": "పేమెంట్ నోటిఫికేషన్ వచ్చింది, కానీ మొత్తం స్పష్టంగా లేదు. యాప్‌లో చూడండి.",
                "hi": "पेमेंट नोटिफिकेशन आया, पर रकम साफ़ नहीं है। ऐप में देखें।",
                "en": "A payment notification arrived but the amount is not clear. Please check the app."}.get(language, "")
    rupees, paise = divmod(int(amount_paise), 100)
    if words:
        amount = words[4].format(n=rupees) + (" " + words[5].format(n=paise) if paise else "")
        text = words[2].format(amount=amount)  # same short sentence; no "check the bank" (owner 2026-11-14)
        return (words[0] + " " + text) if test else text
    if language == "te":
        amount = f"{rupees} రూపాయల" + (f" {paise} పైసల" if paise else "")
        # Owner 2026-11-14: no "check the bank" on every alert -- the alert screen already says alerts come from
        # the payment app's notification. Bank-confirmed = "you received"; phone notification = "came".
        text = f"మీకు {amount.replace('రూపాయల', 'రూపాయలు')} అందాయి." if verified else \
            f"{amount.replace('రూపాయల', 'రూపాయలు').replace('పైసల', 'పైసలు')} వచ్చాయి."
        return ("టెస్ట్. " + text) if test else text
    if language == "hi":
        amount = f"{rupees} रुपये" + (f" {paise} पैसे" if paise else "")
        text = f"आपको {amount} मिले।" if verified else f"{amount} आए हैं।"
        return ("टेस्ट। " + text) if test else text
    amount = f"{rupees} rupees" + (f" {paise} paise" if paise else "")
    text = f"You received {amount}." if verified else f"{amount} received."
    return ("Test. " + text) if test else text


_MISSED_REASON = {
    "te": {"no_answer": "ఫోన్ జవాబు ఇవ్వలేదు (ఫోన్ ఆఫ్ / నెట్ లేదు / ఫోన్ యాప్‌ను ఆపేసింది)",
           "needs_access": "నోటిఫికేషన్ అనుమతి ఆఫ్", "no_listener": "యాప్ పాత వెర్షన్", "no_apps": "పేమెంట్ యాప్ ఎంచుకోలేదు",
           "off": "ఆ ఫోన్‌లో పేమెంట్ సౌండ్ ఆఫ్", "no_voice": "ఫోన్ వాయిస్ పనిచేయలేదు"},
    "en": {"no_answer": "the phone did not answer (switched off / no internet / the phone stopped the app)",
           "needs_access": "notification access is off", "no_listener": "old app version", "no_apps": "no payment app chosen",
           "off": "payment sound is off on that phone", "no_voice": "the phone voice failed"},
}


def missed_texts(item: Dict[str, Any]) -> Dict[str, Any]:
    """(owner title, owner body, phone title, phone body) for one missed sound (owner 2026-11-18)."""
    te = item.get("language") == "te"
    words = _MISSED_REASON["te" if te else "en"]
    reason = words.get(item.get("reason") or "", words["no_answer"])
    amount = item.get("amount_paise")
    money = f"₹{amount // 100}" if isinstance(amount, int) else ("పేమెంట్" if te else "payment")
    test = " (టెస్ట్)" if te and item.get("test") else (" (test)" if item.get("test") else "")
    name = item.get("name") or ("మీ ఫోన్" if te else "Your phone")
    if te:
        return {"owner_title": f"{item.get('shop') or 'షాప్'}: సౌండ్ రాలేదు",
                "owner_body": f"{name} ఫోన్‌లో {money}{test} సౌండ్ రాలేదు. కారణం: {reason}.",
                "phone_title": "పేమెంట్ సౌండ్ రాలేదు",
                "phone_body": f"{money}{test} సౌండ్ మీ ఫోన్‌లో రాలేదు. ASKODOX తెరిచి చూపించే ఒక్క స్టెప్ చేయండి."}
    return {"owner_title": f"{item.get('shop') or 'Shop'}: sound missed",
            "owner_body": f"{name}: the {money}{test} sound did not play. Why: {reason}.",
            "phone_title": "Payment sound missed",
            "phone_body": f"The {money}{test} sound did not play on this phone. Open ASKODOX and do the one step it shows."}


class PosPaymentAlerts:
    def __init__(self, store: PosStore,
                 notify: Optional[Callable[..., None]] = None,
                 feature_on: Optional[Callable[[], bool]] = None, methods: Any = None) -> None:
        self.store = store
        # The shop owner's OWN payment methods (payment_methods.PaymentMethods) for "collect to this UPI".
        self.methods = methods
        # notify(user_id, title, body, route, event_key, speak_data) -- best effort, never raises into the caller.
        # speak_data goes to the phone as a high-priority data push so it can SPEAK even when ASKODOX is closed.
        self.notify = notify or (lambda *args: None)
        self.feature_on = feature_on or (lambda: True)
        with store._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)
            try:  # added 2026-11-13: speak the payer's name in the thank-you (ALTER, never recreate)
                add_column(conn, "ALTER TABLE pos_alert_settings ADD COLUMN say_name INTEGER NOT NULL DEFAULT 1")
            except sqlite3.OperationalError:
                pass
            for column in ("health TEXT NOT NULL DEFAULT ''", "health_at TEXT NOT NULL DEFAULT ''",  # 2026-11-18
                           "revoked_by TEXT NOT NULL DEFAULT ''"):  # 2026-12-28: who pressed Remove
                try:
                    add_column(conn, f"ALTER TABLE pos_alert_devices ADD COLUMN {column}")
                except sqlite3.OperationalError:
                    pass
            for column in ("confirm_basis TEXT", "confirmed_at TEXT", "ref_key TEXT"):  # added 2026-10-27 (ALTER, never recreate)
                try:
                    add_column(conn, f"ALTER TABLE pos_payment_requests ADD COLUMN {column}")
                except sqlite3.OperationalError:
                    pass

    # ------------------------------------------------------------- helpers
    def _now(self) -> datetime:
        return self.store.clock()

    def _settings_row(self, conn: sqlite3.Connection, business_id: str) -> Dict[str, Any]:
        row = conn.execute("SELECT * FROM pos_alert_settings WHERE business_id = ?", (business_id,)).fetchone()
        if row is None:
            return {"enabled": False, "language": "te", "voice": "female", "rate_pct": 100, "volume_pct": 100,
                    "say_name": True, "quiet_start": "", "quiet_end": "", "roles": list(DEFAULT_ROLES), "apps": dict(DEFAULT_APPS),
                    "updated_at": None}
        return {"enabled": bool(row["enabled"]), "language": row["language"], "voice": row["voice"],
                "rate_pct": row["rate_pct"], "volume_pct": row["volume_pct"], "quiet_start": row["quiet_start"],
                "say_name": bool(row["say_name"]) if "say_name" in row.keys() else True,
                "quiet_end": row["quiet_end"], "roles": json.loads(row["roles"]), "apps": _shop_apps(json.loads(row["apps"])),
                "updated_at": row["updated_at"]}

    def _member(self, conn: sqlite3.Connection, business_id: str, user: str) -> str:
        """The caller's role, or 404 (not a member) / 403 (role not allowed to see payment alerts)."""
        self.store._business_row(conn, business_id)
        role = self.store.role_of(conn, business_id, user)
        if role is None:
            raise PosError(404, "business", "Business not found.")
        settings = self._settings_row(conn, business_id)
        # The shop's role list, or the owner's per-person tick "Payment sound" (owner 2026-12-13: a ticked attendant
        # must open it even though attendants are not in the role list).
        if role != "owner" and role not in settings["roles"] and not self._may_hear(conn, business_id, user, role, settings):
            raise PosError(403, "payment_alerts", "The owner has not allowed your role to see payment alerts.")
        return role

    def _in_shop(self, conn: sqlite3.Connection, business_id: str, user: str) -> str:
        """Owner 2026-12-14: a person's OWN choices (who hears the shop money reaching their phone, their own mute)
        need only membership -- a person the owner switched OFF can still answer the owner's ask."""
        self.store._business_row(conn, business_id)
        role = self.store.role_of(conn, business_id, user)
        if role is None:
            raise PosError(404, "business", "Business not found.")
        return role

    def _may_hear(self, conn: sqlite3.Connection, business_id: str, user: str, role: str,
                  settings: Dict[str, Any]) -> bool:
        """Owner 2026-12-13: the owner's per-person tick "Payment sound" decides first (a ticked attendant hears,
        an unticked manager does not); only a person with no ticks yet falls back to the shop's role list."""
        if role == "owner":
            return True
        ticked = self.store._member_tools(conn, business_id, user, role)
        if ticked is not None:
            return "payalerts" in ticked
        return role in settings["roles"]

    def _require_feature(self) -> None:
        if not self.feature_on():
            raise PosError(503, "feature_disabled", "Payment voice alerts are switched off by ASKODOX for now.")

    def _purge(self, conn: sqlite3.Connection) -> None:
        if conn.execute("SELECT 1 FROM pos_payment_events WHERE expires_at < ? LIMIT 1", (self._now().isoformat(),)).fetchone() is None:
            return
        conn.execute("DELETE FROM pos_alert_deliveries WHERE event_id IN (SELECT id FROM pos_payment_events WHERE expires_at < ?)",
                     (self._now().isoformat(),))
        conn.execute("DELETE FROM pos_payment_acks WHERE event_id IN (SELECT id FROM pos_payment_events WHERE expires_at < ?)",
                     (self._now().isoformat(),))
        conn.execute("DELETE FROM pos_payment_events WHERE expires_at < ?", (self._now().isoformat(),))

    # ------------------------------------------------------------ settings
    def settings(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            role = self._member(conn, business_id, user)
            out = self._settings_row(conn, business_id)
            out.update(self._sharing_view(conn, business_id, user))
            # The shop name the phone speaks in "... reached <shop>" (the phone never sends the payer's name anywhere).
            out["shop_name"] = str(self.store._business_row(conn, business_id)["name"] or "")
        out.update({"my_role": role, "feature_on": self.feature_on(), "can_edit": role == "owner",
                    # Owner 2026-11-18: a phone that only HEARS (no collect permission) needs no notification access.
                    "reports_payments": self.reports_payments(role),
                    "all_roles": [r for r in ROLES if r != "owner"],
                    "verified_provider": self._provider_connected(business_id),
                    "razorpay_signup_url": _razorpay_signup_url(),
                    "phrases": {"incoming": list(EXTRA_INCOMING_PHRASES), "reject": list(EXTRA_REJECT_PHRASES)}})
        return out

    # ------------------------------------------------------------- sharing
    @staticmethod
    def _ref(business_id: str, user: str) -> str:
        """An opaque per-shop id for a person (never their phone / user id), made with the server's secret."""
        return person_ref.ref(user, f"payalert:{business_id}")

    @staticmethod
    def _kept_ref(business_id: str, user: str) -> str:
        """What stands in ``pos_alert_share.listeners``. It never leaves the server: a plain hash can be turned back into the
        number (full audit 2026-12-28). It stays as it was, so the choices people made go on working, also when the
        server's secret changes one day. A phone whose page was opened before sends it back: still understood."""
        return hashlib.sha256(f"{business_id}|{user}".encode()).hexdigest()[:12]

    def _means(self, business_id: str, code: str, user: str) -> bool:
        """Whether a code sent by a phone stands for this person (the new one, or the one older answers gave)."""
        return code in (self._ref(business_id, user), self._kept_ref(business_id, user))

    def _people(self, conn: sqlite3.Connection, business_id: str) -> List[Dict[str, Any]]:
        owner = self.store._business_row(conn, business_id)["owner_user_id"]
        people = [{"user": owner, "role": "owner", "label": ""}]
        for r in conn.execute("SELECT app_user_id, role, label FROM pos_members WHERE business_id = ? AND active = 1"
                              " AND app_user_id IS NOT NULL ORDER BY created_at", (business_id,)):
            if r["app_user_id"] == owner:
                people[0]["label"] = r["label"] or ""
                continue
            people.append({"user": r["app_user_id"], "role": r["role"], "label": r["label"] or ""})
        for person in people:
            person["ref"] = self._ref(business_id, person["user"])
        return people

    def _sharing_view(self, conn: sqlite3.Connection, business_id: str, user: str) -> Dict[str, Any]:
        people = self._people(conn, business_id)
        share = conn.execute("SELECT mode, listeners FROM pos_alert_share WHERE business_id = ? AND source = ?",
                             (business_id, user)).fetchone()
        shown = {self._kept_ref(business_id, p["user"]): p["ref"] for p in people}
        now = self._now().isoformat()
        listening = {}
        for r in conn.execute("SELECT source, muted, paused_until FROM pos_alert_listen WHERE business_id = ? AND listener = ?",
                              (business_id, user)):
            key = "*" if r["source"] == "*" else self._ref(business_id, r["source"])
            listening[key] = {"muted": bool(r["muted"]),
                              "paused_until": r["paused_until"] if r["paused_until"] > now else ""}
        # Owner 2026-11-19: the staff list is the OWNER's. A staff member sees only the owner and the people who chose
        # to let them hear their payments -- never the other staff the owner added.
        owner = people[0]["user"]
        if user != owner:
            my_ref = self._kept_ref(business_id, user)
            shares_with_me = set()
            for r in conn.execute("SELECT source, mode, listeners FROM pos_alert_share WHERE business_id = ?", (business_id,)):
                if r["mode"] == "all" or (r["mode"] == "some" and my_ref in json.loads(r["listeners"] or "[]")):
                    shares_with_me.add(r["source"])
            people = [p for p in people if p["user"] in (user, owner) or p["user"] in shares_with_me]
        return {
            "people": [{"ref": p["ref"], "name": p["label"], "role": p["role"], "me": p["user"] == user} for p in people],
            "my_share": {"mode": share["mode"] if share else ("all" if user == owner else "some"),
                         "listeners": ([shown[x] for x in json.loads(share["listeners"]) if x in shown] if share
                                       else ([] if user == owner else [self._ref(business_id, owner)]))},
            "my_listening": listening,
        }

    def set_share(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        mode = str(data.get("mode") or "")
        if mode not in ("all", "none", "some"):
            raise PosError(400, "mode", "mode must be all, none or some.")
        with self.store._tx() as conn:
            self._in_shop(conn, business_id, user)
            others = [p["user"] for p in self._people(conn, business_id) if p["user"] != user]
            sent = {str(x) for x in data.get("listeners") or []}
            chosen = [self._kept_ref(business_id, u) for u in others if any(self._means(business_id, x, u) for x in sent)][:50]
            now = self._now().isoformat()
            conn.execute("INSERT INTO pos_alert_share (business_id, source, mode, listeners, updated_at) VALUES (?,?,?,?,?)"
                         " ON CONFLICT(business_id, source) DO UPDATE SET mode = excluded.mode,"
                         " listeners = excluded.listeners, updated_at = excluded.updated_at",
                         (business_id, user, mode, json.dumps(chosen if mode == "some" else []), now))
            # Owner 2026-12-14: any answer of theirs closes the owner's ask (a week's rest; two "no"s end the asking).
            conn.execute("UPDATE pos_alert_share_asks SET answered_at = ?, noes = noes + ? WHERE business_id = ? AND"
                         " target = ? AND answered_at = ''", (now, 0 if mode == "all" else 1, business_id, user))
            self.store._audit(conn, business_id, user, "payment_alerts.share", business_id,
                              {"mode": mode, "listeners": len(chosen)}, now)
        return self._settings_or_people(business_id, user)

    def set_listening(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        """The listener's own choice for one source ('*' = everyone): mute, or pause for N minutes (0 = resume).
        A listener can always quiet their own phone; only the sender decides who may hear (set_share)."""
        source_ref = str(data.get("source") or "")
        with self.store._tx() as conn:
            self._in_shop(conn, business_id, user)
            if source_ref == "*":
                source = "*"
            else:
                match = [p for p in self._people(conn, business_id) if self._means(business_id, source_ref, p["user"])]
                if not match:
                    raise PosError(404, "source", "This person is not in the shop.")
                source = match[0]["user"]
            row = conn.execute("SELECT muted, paused_until FROM pos_alert_listen WHERE business_id = ? AND listener = ?"
                               " AND source = ?", (business_id, user, source)).fetchone()
            muted = bool(row["muted"]) if row else False
            paused = row["paused_until"] if row else ""
            if data.get("muted") is not None:
                muted = bool(data["muted"])
            if data.get("pause_minutes") is not None:
                minutes = max(0, min(1440, int(data["pause_minutes"])))
                paused = (self._now() + timedelta(minutes=minutes)).isoformat() if minutes else ""
            now = self._now().isoformat()
            conn.execute("INSERT INTO pos_alert_listen (business_id, listener, source, muted, paused_until, updated_at)"
                         " VALUES (?,?,?,?,?,?) ON CONFLICT(business_id, listener, source) DO UPDATE SET"
                         " muted = excluded.muted, paused_until = excluded.paused_until, updated_at = excluded.updated_at",
                         (business_id, user, source, int(muted), paused, now))
        return self._settings_or_people(business_id, user)

    # ------------------------------------------------- payment sound people (owner 2026-12-14)
    def _settings_or_people(self, business_id: str, user: str) -> Dict[str, Any]:
        """After a person's own choice: the settings, or -- when the owner has not switched them on -- the people list."""
        try:
            return self.settings(business_id, user)
        except PosError as e:
            if e.status != 403:
                raise
            return self.sound_people(business_id, user)

    def _tells(self, conn: sqlite3.Connection, business_id: str, user: str, owner: str) -> str:
        """Where the shop money reaching [user]'s phone goes: all / owner / none / some (the sender's own choice)."""
        row = conn.execute("SELECT mode, listeners FROM pos_alert_share WHERE business_id = ? AND source = ?",
                           (business_id, user)).fetchone()
        if row is None:
            return "all" if user == owner else "owner"
        if row["mode"] == "some":
            chosen = set(json.loads(row["listeners"] or "[]"))
            if chosen == {self._kept_ref(business_id, owner)}:
                return "owner"
            return "some"
        return row["mode"]

    def _muted_self(self, conn: sqlite3.Connection, business_id: str, user: str, everyone: bool = False) -> bool:
        """The person quieted their own phone: '*' (everyone), or -- unless [everyone] -- any one person too."""
        now = self._now().isoformat()
        for row in conn.execute("SELECT source, muted, paused_until FROM pos_alert_listen WHERE business_id = ? AND"
                                " listener = ?", (business_id, user)):
            if everyone and row["source"] != "*":
                continue
            if row["muted"] or (row["paused_until"] or "") > now:
                return True
        return False

    def _ask_state(self, conn: sqlite3.Connection, business_id: str, target: str) -> str:
        """The owner's ask to [target]: can / asked (waiting) / wait (answered this week) / no_more (two "no"s)."""
        row = conn.execute("SELECT asked_at, answered_at, noes FROM pos_alert_share_asks WHERE business_id = ? AND"
                           " target = ?", (business_id, target)).fetchone()
        if row is None:
            return "can"
        if row["noes"] >= 2:
            return "no_more"
        now = self._now()
        if not row["answered_at"]:
            asked = _parse_time(row["asked_at"])
            return "asked" if asked is not None and now - asked < SHARE_ASK_GAP else "can"
        answered = _parse_time(row["answered_at"])
        return "wait" if answered is not None and now - answered < SHARE_ASK_AFTER_ANSWER else "can"

    def _best_phone(self, conn: sqlite3.Connection, business_id: str, user: str, role: str) -> Dict[str, Any]:
        states = [self._device_state(conn, d, role) for d in conn.execute(
            "SELECT * FROM pos_alert_devices WHERE business_id = ? AND user_id = ? AND revoked = 0", (business_id, user))]
        if not states:
            return {"state": "none", "reason": ""}
        states.sort(key=lambda st: PHONE_STATE_ORDER.index(st["state"]) if st["state"] in PHONE_STATE_ORDER else 9)
        return {"state": states[0]["state"], "reason": states[0].get("reason", "")}

    def sound_people(self, business_id: str, user: str) -> Dict[str, Any]:
        """Owner 2026-12-14 ("ON means ON, OFF means OFF, this person off, that person on"): one list -- who HEARS the
        shop's payments (the owner's switch; the role never decides once a switch was used), whether that phone really
        works, and where the shop money reaching that person's phone goes (their own choice). Owner / manager see
        everyone, including people not signed in yet; anyone else sees only the owner and themselves."""
        with self.store._connect() as conn:
            biz = self.store._business_row(conn, business_id)
            role = self.store.role_of(conn, business_id, user)
            if role is None:
                raise PosError(404, "business", "Business not found.")
            owner = biz["owner_user_id"]
            settings = self._settings_row(conn, business_id)
            sees_all = role in ("owner", "manager")
            language = settings["language"]
            people: List[Dict[str, Any]] = []
            owner_row = conn.execute("SELECT label FROM pos_members WHERE business_id = ? AND app_user_id = ?",
                                     (business_id, owner)).fetchone()
            owner_tells = self._tells(conn, business_id, owner, owner)
            owner_share = conn.execute("SELECT listeners FROM pos_alert_share WHERE business_id = ? AND source = ?",
                                       (business_id, owner)).fetchone()
            owner_chosen = set(json.loads(owner_share["listeners"] or "[]")) if owner_share else set()
            people.append({
                "key": "owner", "ref": self._ref(business_id, owner),
                "name": (owner_row["label"] if owner_row and owner_row["label"] else ""),
                "role": "owner", "last4": "", "me": owner == user, "is_owner": True, "signed_in": True,
                "hears": not self._muted_self(conn, business_id, owner, everyone=True), "hears_by": "owner",
                "muted_self": False, "can_tell": True,
                # a staff phone never gets the owner's phone state / choices
                "tells": owner_tells if sees_all else "", "ask": "",
                "phone": self._best_phone(conn, business_id, owner, "owner") if sees_all else {"state": "", "reason": ""},
            })
            for r in conn.execute("SELECT phone_key, role, label, app_user_id, tools FROM pos_members"
                                  " WHERE business_id = ? AND active = 1 ORDER BY created_at", (business_id,)):
                if r["role"] == "owner" or (r["app_user_id"] and r["app_user_id"] == owner):
                    continue
                uid = r["app_user_id"] or ""
                if not sees_all and uid != user:
                    continue
                ticked = None
                if r["tools"] is not None:
                    try:
                        ticked = [t for t in json.loads(r["tools"]) if isinstance(t, str)]
                    except (TypeError, ValueError):
                        ticked = None
                hears = ("payalerts" in ticked) if ticked is not None else r["role"] in settings["roles"]
                ref = self._ref(business_id, uid) if uid else ""
                people.append({
                    "key": r["phone_key"][-4:], "ref": ref,
                    "name": r["label"] or spoken_name("", r["role"], language),
                    # the last digits only on the owner's phone (owner 2026-11-19: the staff list is the owner's)
                    "role": r["role"], "last4": r["phone_key"][-4:] if role == "owner" else "",
                    "me": uid == user and bool(uid), "is_owner": False, "signed_in": bool(uid), "hears": hears,
                    "hears_by": "tick" if ticked is not None else "role",
                    "muted_self": bool(uid) and self._muted_self(conn, business_id, uid),
                    # owner 2026-11-15: only roles that collect money are a payment SOURCE ("tells"); the others hear
                    "can_tell": self.reports_payments(r["role"]),
                    "tells": self._tells(conn, business_id, uid, owner) if uid else "owner",
                    # the owner's own choice can keep the owner's money away from this person
                    "gets_owner_money": owner_tells == "all" or (
                        owner_tells == "some" and self._kept_ref(business_id, uid) in owner_chosen),
                    "ask": self._ask_state(conn, business_id, uid) if uid else "",
                    "phone": self._best_phone(conn, business_id, uid, r["role"]) if uid else {"state": "none", "reason": ""},
                })
        return {"enabled": settings["enabled"], "feature_on": self.feature_on(), "can_edit": role == "owner",
                "my_role": role, "people": people}

    def set_hears(self, business_id: str, user: str, key: str, on: bool) -> Dict[str, Any]:
        """The owner's one switch per person. Staff: the person's own ticks get / lose "payalerts" (a person with no
        ticks yet starts from everything the role allows, so nothing else they could open changes). The owner's own
        row: the owner's phone hears / stops hearing the staff phones' payments (own mute)."""
        with self.store._tx() as conn:
            biz = self.store._business_row(conn, business_id)
            if self.store.role_of(conn, business_id, user) != "owner":
                raise PosError(403, "owner_only", "Only the shop owner turns payment sound on or off for a person.")
            now = self._now().isoformat()
            wake: Optional[tuple] = None
            if key == "owner":
                conn.execute("INSERT INTO pos_alert_listen (business_id, listener, source, muted, paused_until, updated_at)"
                             " VALUES (?,?,'*',?,'',?) ON CONFLICT(business_id, listener, source) DO UPDATE SET"
                             " muted = excluded.muted, paused_until = '', updated_at = excluded.updated_at",
                             (business_id, biz["owner_user_id"], 0 if on else 1, now))
            else:
                tail = "".join(ch for ch in str(key) if ch.isdigit())[-4:]
                rows = conn.execute("SELECT phone_key, role, tools FROM pos_members WHERE business_id = ? AND active = 1"
                                    " AND phone_key LIKE ? AND role != 'owner'", (business_id, "%" + tail)).fetchall() \
                    if len(tail) == 4 else []
                if not rows:
                    raise PosError(404, "member", "No such staff member.")
                if len(rows) > 1:
                    raise PosError(409, "member", "Two staff share these last 4 digits; use the full number.")
                r = rows[0]
                try:
                    tools = [t for t in json.loads(r["tools"]) if t in TOOL_PERMISSIONS] if r["tools"] is not None \
                        else role_tools(r["role"])
                except (TypeError, ValueError):
                    tools = role_tools(r["role"])
                tools = [t for t in tools if t != "payalerts"] + (["payalerts"] if on else [])
                conn.execute("UPDATE pos_members SET tools = ? WHERE business_id = ? AND phone_key = ?",
                             (json.dumps(list(dict.fromkeys(tools))), business_id, r["phone_key"]))
                target = conn.execute("SELECT app_user_id FROM pos_members WHERE business_id = ? AND phone_key = ?",
                                      (business_id, r["phone_key"])).fetchone()["app_user_id"]
                if on and target:  # the owner wants him to hear again: a phone he had removed may come back
                    conn.execute(WELCOME_BACK, (business_id, target))
                if on and target and conn.execute("SELECT 1 FROM pos_alert_devices WHERE business_id = ? AND user_id = ?"
                                                  " AND revoked = 0 AND alerts_on = 1", (business_id, target)).fetchone() is None:
                    wake = (target, str(biz["name"] or "ASKODOX"))
            self.store._audit(conn, business_id, user, "payment_sound.hears", key[-4:], {"on": bool(on)}, now)
        if wake:
            # ON with no phone set up yet: one push so their phone starts hearing at once (opening ASKODOX registers it).
            try:
                self.notify(wake[0], wake[1], "మీ ఫోన్‌లో పేమెంట్ సౌండ్ ఆన్ చేశారు. ASKODOX ఒకసారి తెరవండి.",
                            f"/me/payment-alerts/{business_id}/who", f"paysound:{business_id}:{self._ref(business_id, wake[0])}:{now[:10]}")
            except Exception:
                pass
        return self.sound_people(business_id, user)

    def ask_tells(self, business_id: str, user: str, key: str) -> Dict[str, Any]:
        """Owner 2026-12-14: ONE polite push asking a staff member to let everyone hear the shop money that reaches
        their phone. Their phone, their choice: the answer is theirs (set_share); the owner can ask once a day."""
        with self.store._tx() as conn:
            biz = self.store._business_row(conn, business_id)
            if self.store.role_of(conn, business_id, user) != "owner":
                raise PosError(403, "owner_only", "Only the shop owner can ask this.")
            tail = "".join(ch for ch in str(key) if ch.isdigit())[-4:]
            rows = conn.execute("SELECT app_user_id FROM pos_members WHERE business_id = ? AND active = 1 AND"
                                " phone_key LIKE ? AND role != 'owner'", (business_id, "%" + tail)).fetchall() \
                if len(tail) == 4 else []
            if not rows:
                raise PosError(404, "member", "No such staff member.")
            if len(rows) > 1:
                raise PosError(409, "member", "Two staff share these last 4 digits; use the full number.")
            target = rows[0]["app_user_id"]
            if not target:
                raise PosError(409, "not_signed_in", "This person has not signed in to ASKODOX yet.")
            now = self._now()
            state = self._ask_state(conn, business_id, target)
            if state == "asked":
                raise PosError(429, "asked_today", "You already asked today.")
            if state == "wait":
                raise PosError(429, "answered_recently", "They answered this week. You can ask again after a week.")
            if state == "no_more":
                raise PosError(409, "said_no", "They said no twice. ASKODOX will not ask again.")
            conn.execute("INSERT INTO pos_alert_share_asks (business_id, target, asked_at) VALUES (?,?,?)"
                         " ON CONFLICT(business_id, target) DO UPDATE SET asked_at = excluded.asked_at, answered_at = ''",
                         (business_id, target, now.isoformat()))
            self.store._audit(conn, business_id, user, "payment_sound.ask", tail, {}, now.isoformat())
            shop = str(biz["name"] or "")
        try:
            self.notify(target, shop or "ASKODOX",
                        "యజమాని అడుగుతున్నారు: మీ ఫోన్‌కి వచ్చే షాపు డబ్బు, షాపులో అందరికీ వినిపించాలా? అవును / కాదు",
                        f"/me/payment-alerts/{business_id}/who", f"payask:{business_id}:{self._ref(business_id, target)}:{now.date().isoformat()}")
        except Exception:
            pass
        return self.sound_people(business_id, user)

    def _display_name(self, conn: sqlite3.Connection, business_id: str, user: str, language: str) -> str:
        for p in self._people(conn, business_id):
            if p["user"] == user:
                return spoken_name(p["label"], p["role"], language)
        return ""

    def update_settings(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "settings")
            if self.store.role_of(conn, business_id, user) != "owner":
                raise PosError(403, "owner_only", "Only the shop owner can change payment alert settings.")
            cur = self._settings_row(conn, business_id)
            if "enabled" in data and data["enabled"] is not None:
                cur["enabled"] = bool(data["enabled"])
            if data.get("language") is not None:
                if data["language"] not in LANGUAGES:
                    raise PosError(400, "language", "language must be te, hi or en.")
                cur["language"] = data["language"]
            if data.get("voice") is not None:
                if data["voice"] not in VOICES:
                    raise PosError(400, "voice", "voice must be female, male, female2 or male2.")
                cur["voice"] = data["voice"]
            if data.get("say_name") is not None:
                cur["say_name"] = bool(data["say_name"])
            for key, low, high in (("rate_pct", 50, 200), ("volume_pct", 10, 100)):
                if data.get(key) is not None:
                    value = int(data[key])
                    if not low <= value <= high:
                        raise PosError(400, key, f"{key} must be between {low} and {high}.")
                    cur[key] = value
            for key in ("quiet_start", "quiet_end"):
                if data.get(key) is not None:
                    value = str(data[key]).strip()
                    if value and not _TIME.match(value):
                        raise PosError(400, key, f"{key} must look like 22:00 (or be empty).")
                    cur[key] = value
            if bool(cur["quiet_start"]) != bool(cur["quiet_end"]):
                raise PosError(400, "quiet_hours", "Give both a quiet-hours start and end, or neither.")
            if data.get("roles") is not None:
                roles = [r for r in dict.fromkeys(str(x) for x in data["roles"]) if r in ROLES and r != "owner"]
                cur["roles"] = roles
            if data.get("apps") is not None:
                apps = data["apps"]
                if not isinstance(apps, dict) or not apps or len(apps) > 20:
                    raise PosError(400, "apps", "Choose 1-20 payment apps.")
                clean: Dict[str, str] = {}
                for pkg, label in apps.items():
                    pkg = str(pkg).strip()
                    if not re.match(r"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$", pkg) or len(pkg) > 120:
                        raise PosError(400, "apps", f"'{pkg}' is not an Android package id.")
                    clean[pkg] = str(label or pkg).strip()[:40]
                cur["apps"] = clean
            now = self._now().isoformat()
            conn.execute(
                "INSERT INTO pos_alert_settings (business_id, enabled, language, voice, rate_pct, volume_pct, quiet_start,"
                " quiet_end, roles, apps, updated_by, updated_at, say_name) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)"
                " ON CONFLICT(business_id) DO UPDATE SET enabled=excluded.enabled, language=excluded.language,"
                " voice=excluded.voice, rate_pct=excluded.rate_pct, volume_pct=excluded.volume_pct,"
                " quiet_start=excluded.quiet_start, quiet_end=excluded.quiet_end, roles=excluded.roles,"
                " apps=excluded.apps, updated_by=excluded.updated_by, updated_at=excluded.updated_at,"
                " say_name=excluded.say_name",
                (business_id, int(cur["enabled"]), cur["language"], cur["voice"], cur["rate_pct"], cur["volume_pct"],
                 cur["quiet_start"], cur["quiet_end"], json.dumps(cur["roles"]), json.dumps(cur["apps"]), user, now,
                 int(cur.get("say_name", True))))
            self.store._audit(conn, business_id, user, "payment_alerts.settings", business_id,
                              {k: cur[k] for k in ("enabled", "language", "roles")}, now)
        return self.settings(business_id, user)

    def _provider_connected(self, business_id: str) -> bool:
        try:
            with self.store._connect() as conn:
                return conn.execute("SELECT 1 FROM pos_provider_accounts WHERE business_id = ? AND active = 1",
                                    (business_id,)).fetchone() is not None
        except sqlite3.OperationalError:
            return False

    def record_verified(self, business_id: str, *, provider: str, label: str, amount_paise: int, payment_id: str,
                        reference: str, detected_at: Optional[datetime] = None, test: bool = False) -> Dict[str, Any]:
        """Called ONLY by pos_payment_providers after a signed webhook + the provider's own API confirmed it."""
        if provider not in VERIFIED_PROVIDERS:
            raise PosError(400, "provider", "Unknown provider.")
        now = self._now()
        detected = detected_at or now
        with self.store._tx() as conn:
            settings = self._settings_row(conn, business_id)
            self._purge(conn)
            fingerprint = _hash(business_id, "provider", provider, payment_id)
            existing = conn.execute("SELECT * FROM pos_payment_events WHERE business_id = ? AND fingerprint = ?",
                                    (business_id, fingerprint)).fetchone()
            if existing is not None:
                conn.execute("UPDATE pos_payment_events SET duplicates = duplicates + 1 WHERE id = ?", (existing["id"],))
                event = self._event_out(conn, existing, "")
                event["duplicate"] = True
                return event
            seen = self._same_payment_recent(conn, business_id, int(amount_paise), now)
            if seen is not None and not test:
                # The phone already reported this payment: confirm that event, speak nothing twice.
                conn.execute("UPDATE pos_payment_events SET status = 'provider_verified', verification = ?,"
                             " duplicates = duplicates + 1 WHERE id = ?", (f"provider:{provider}", seen["id"]))
                event = self._event_out(conn, conn.execute("SELECT * FROM pos_payment_events WHERE id = ?",
                                                           (seen["id"],)).fetchone(), "")
                event["duplicate"] = True
                return event
            event_id = f"ppe_{uuid.uuid4().hex[:20]}"
            ref = re.sub(r"[^A-Za-z0-9]", "", reference or "")
            conn.execute(
                "INSERT INTO pos_payment_events (id, business_id, fingerprint, amount_paise, source_app, source_label,"
                " ref_tail, status, verification, reason, detected_at, received_at, device_id, reported_by, test,"
                " expires_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                (event_id, business_id, fingerprint, int(amount_paise), f"provider.{provider}", label, ref[-4:],
                 "provider_verified", f"provider:{provider}", "", detected.isoformat(), now.isoformat(), None,
                 f"provider:{provider}", int(test), (now + timedelta(days=RETENTION_DAYS)).isoformat()))
            self._match_request(conn, business_id, event_id, int(amount_paise))
            row = conn.execute("SELECT * FROM pos_payment_events WHERE id = ?", (event_id,)).fetchone()
            event = self._event_out(conn, row, "")
            receivers = self._receivers(conn, business_id, settings, exclude="")
            sends = self.feature_on() and (settings["enabled"] or test)
            if sends:
                self._plan_deliveries(conn, business_id, event_id, receivers)
            shop = self.store._business_row(conn, business_id)["name"]
        event["duplicate"] = False
        if sends:
            title = f"{shop}: payment received ({label})" + (" (test)" if test else "")
            body = announcement(int(amount_paise), settings["language"], verified=True, test=test)
            speak = {"type": "payalert", "event_id": event_id, "business_id": business_id, "text": body,
                     "title": title, "language": settings["language"], "verified": "1", "test": "1" if test else "0"}
            for receiver in receivers:
                try:
                    self.notify(receiver, title, body, f"/pos/{business_id}/payment-alerts", f"payalert:{event_id}", speak)
                except Exception:
                    pass
        return event

    # ------------------------------------------------------------- devices
    def register_device(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        device_key = str(data.get("device_key") or "").strip()
        if not re.match(r"^[A-Za-z0-9_.:-]{8,80}$", device_key):
            raise PosError(400, "device_key", "device_key must be 8-80 letters / digits.")
        now = self._now().isoformat()
        with self.store._tx() as conn:
            self._member(conn, business_id, user)
            row = conn.execute("SELECT id, revoked, revoked_by FROM pos_alert_devices WHERE business_id = ? AND user_id = ? AND device_key = ?",
                               (business_id, user, device_key)).fetchone()
            if row is not None and row["revoked"] and row["revoked_by"] not in ("", user):
                # The phone registers by itself at every start of the app, so "Remove" lasted until the next start (full audit
                # 2026-12-28). The way back is the owner's: he turns that person's payment sound on again.
                raise PosError(403, "device_revoked", "This device was removed from the shop's payment alerts.")
            fields = (str(data.get("label") or "")[:60], int(bool(data.get("listener_on"))),
                      int(data.get("speaks_remote", True) is not False), int(data.get("alerts_on", True) is not False))
            if row is None:
                device_id = f"pad_{uuid.uuid4().hex[:20]}"
                conn.execute("INSERT INTO pos_alert_devices (id, business_id, user_id, device_key, label, listener_on,"
                             " speaks_remote, alerts_on, last_seen_at, created_at) VALUES (?,?,?,?,?,?,?,?,?,?)",
                             (device_id, business_id, user, device_key, *fields, now, now))
                self.store._audit(conn, business_id, user, "payment_alerts.device", device_id, {"label": fields[0]}, now)
            else:
                device_id = row["id"]
                conn.execute("UPDATE pos_alert_devices SET label = ?, listener_on = ?, speaks_remote = ?, alerts_on = ?,"
                             " last_seen_at = ?, revoked = 0, revoked_by = '' WHERE id = ?", (*fields, now, device_id))
        return {"device_id": device_id, "devices": self.devices(business_id, user)}

    def devices(self, business_id: str, user: str) -> List[Dict[str, Any]]:
        with self.store._connect() as conn:
            role = self._member(conn, business_id, user)
            rows = conn.execute("SELECT * FROM pos_alert_devices WHERE business_id = ? ORDER BY created_at",
                                (business_id,)).fetchall()
            roles = {r["user_id"]: r["role"] for r in conn.execute(
                "SELECT app_user_id AS user_id, role FROM pos_members WHERE business_id = ? AND active = 1",
                (business_id,)) if r["user_id"]}
            owner = self.store._business_row(conn, business_id)["owner_user_id"]
        out = []
        for r in rows:
            if role not in ("owner", "manager") and r["user_id"] != user:
                continue  # staff see only their own devices
            out.append({"id": r["id"], "label": r["label"], "mine": r["user_id"] == user,
                        "role": "owner" if r["user_id"] == owner else roles.get(r["user_id"], "removed"),
                        "listener_on": bool(r["listener_on"]), "speaks_remote": bool(r["speaks_remote"]),
                        "alerts_on": bool(r["alerts_on"]), "revoked": bool(r["revoked"]),
                        "last_seen_at": r["last_seen_at"]})
        return out

    def revoke_device(self, business_id: str, user: str, device_id: str) -> List[Dict[str, Any]]:
        with self.store._tx() as conn:
            role = self._member(conn, business_id, user)
            row = conn.execute("SELECT user_id FROM pos_alert_devices WHERE id = ? AND business_id = ?",
                               (device_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "device", "Device not found.")
            if role != "owner" and row["user_id"] != user:
                raise PosError(403, "owner_only", "Only the owner can remove another person's device.")
            now = self._now().isoformat()
            conn.execute("UPDATE pos_alert_devices SET revoked = 1, alerts_on = 0, revoked_by = ? WHERE id = ?", (user, device_id))
            self.store._audit(conn, business_id, user, "payment_alerts.revoke", device_id, {}, now)
        return self.devices(business_id, user)

    def _device(self, conn: sqlite3.Connection, business_id: str, user: str, device_id: Optional[str]) -> Optional[str]:
        if not device_id:
            return None
        row = conn.execute("SELECT user_id, revoked FROM pos_alert_devices WHERE id = ? AND business_id = ?",
                           (device_id, business_id)).fetchone()
        if row is None or row["user_id"] != user:
            raise PosError(403, "device", "This device is not registered to you for this shop.")
        if row["revoked"]:
            raise PosError(403, "device_revoked", "This device was removed from the shop's payment alerts.")
        conn.execute("UPDATE pos_alert_devices SET last_seen_at = ? WHERE id = ?", (self._now().isoformat(), device_id))
        return device_id

    # ------------------------------------------------------- phone status (owner 2026-11-18)
    def _plan_deliveries(self, conn: sqlite3.Connection, business_id: str, event_id: str, receivers: List[str]) -> None:
        """Remember every phone this event's sound is sent to (active devices of each receiver)."""
        if not receivers:
            return
        now = self._now().isoformat()
        marks = ",".join("?" * len(receivers))
        for d in conn.execute(f"SELECT id, user_id FROM pos_alert_devices WHERE business_id = ? AND revoked = 0"
                              f" AND alerts_on = 1 AND speaks_remote = 1 AND user_id IN ({marks})",
                              (business_id, *receivers)).fetchall():
            conn.execute("INSERT OR IGNORE INTO pos_alert_deliveries (event_id, business_id, device_id, user_id, sent_at)"
                         " VALUES (?,?,?,?,?)", (event_id, business_id, d["id"], d["user_id"], now))

    def heartbeat(self, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        """A phone tells how its payment sound is (app start / alerts page): every shop row of this install."""
        device_key = str(data.get("device_key") or "").strip()
        if not re.match(r"^[A-Za-z0-9_.:-]{8,80}$", device_key):
            raise PosError(400, "device_key", "device_key must be 8-80 letters / digits.")
        health = str(data.get("health") or "unknown")
        if health not in HEALTH_STATES:
            raise PosError(400, "health", "Unknown health state.")
        now = self._now().isoformat()
        with self.store._tx() as conn:
            cur = conn.execute("UPDATE pos_alert_devices SET health = ?, health_at = ?, last_seen_at = ?"
                               " WHERE user_id = ? AND device_key = ? AND revoked = 0", (health, now, now, user, device_key))
        # Owner 2026-12-27 ("the sound comes only on my staff phone"): nothing on the server said how the other phone was.
        # One line per app start; no amount, no payer, no app -- the same last 4 as the ACK line.
        sound = data.get("sound")
        print(f"ASKODOX PAYALERT HEALTH: user=..{user[-4:]} state={health}"
              f" sound={'?' if sound is None else 'on' if sound else 'off'} shops={cur.rowcount}", flush=True)
        return {"updated": cur.rowcount, "health": health}

    @staticmethod
    def reports_payments(role: str) -> bool:
        """Owner + roles that collect money report payments (need notification access); the rest only HEAR."""
        return role == "owner" or "collect" in PERMISSIONS.get(role, frozenset())

    def _device_state(self, conn: sqlite3.Connection, d: sqlite3.Row, role: str) -> Dict[str, Any]:
        """working / permission_off / not_answering / off / unknown, with the reason and the last missed sound."""
        health = (d["health"] if "health" in d.keys() else "") or ""
        health_at = _parse_time(d["health_at"] if "health_at" in d.keys() else "")
        if not d["alerts_on"]:
            return {"state": "off", "reason": "alerts_off"}
        hear_only = not self.reports_payments(role)
        bad = {"off", "no_voice"} | (set() if hear_only else {"needs_access", "no_listener", "no_apps"})
        if health in bad:
            return {"state": "permission_off", "reason": health, "at": d["health_at"]}
        cutoff = (self._now() - MISSED_AFTER).isoformat()
        last = conn.execute(
            "SELECT x.event_id, x.sent_at, e.amount_paise, a.state, a.at FROM pos_alert_deliveries x"
            " JOIN pos_payment_events e ON e.id = x.event_id"
            " LEFT JOIN pos_payment_acks a ON a.event_id = x.event_id AND a.device_id = x.device_id"
            " WHERE x.device_id = ? AND x.sent_at <= ? ORDER BY x.sent_at DESC LIMIT 1", (d["id"], cutoff)).fetchone()
        good = [t for t in (_parse_time(last["at"]) if last and last["state"] in HEARD_STATES else None,
                            health_at if health == "ok" else None) if t is not None]
        last_good = max(good) if good else None
        if last is not None and (last["state"] is None or last["state"] == "tts_failed"):
            sent = _parse_time(last["sent_at"])
            if sent is not None and (last_good is None or last_good < sent):
                return {"state": "not_answering", "reason": "no_voice" if last["state"] == "tts_failed" else "no_answer",
                        "missed_amount_paise": last["amount_paise"], "missed_at": last["sent_at"]}
        if last_good is not None:
            return {"state": "working", "reason": "", "at": last_good.isoformat()}
        return {"state": "unknown", "reason": "no_signal"}

    def phone_status(self, business_id: str, user: str) -> Dict[str, Any]:
        """Each phone that hears this shop's payments and how its sound is. Owner / manager see every phone; others
        see only their own (with the ONE step to fix it on the phone)."""
        with self.store._connect() as conn:
            role = self._member(conn, business_id, user)
            owner = self.store._business_row(conn, business_id)["owner_user_id"]
            members = {r["app_user_id"]: r for r in conn.execute(
                "SELECT * FROM pos_members WHERE business_id = ? AND active = 1", (business_id,)) if r["app_user_id"]}
            settings = self._settings_row(conn, business_id)
            rows = conn.execute("SELECT * FROM pos_alert_devices WHERE business_id = ? AND revoked = 0 ORDER BY created_at",
                                (business_id,)).fetchall()
            phones = []
            for d in rows:
                if role not in ("owner", "manager") and d["user_id"] != user:
                    continue
                who_role = "owner" if d["user_id"] == owner else (members[d["user_id"]]["role"] if d["user_id"] in members else "")
                if not who_role:
                    continue  # removed staff
                name = self._display_name(conn, business_id, d["user_id"], settings["language"]) if d["user_id"] != owner else ""
                phones.append({"id": d["id"], "mine": d["user_id"] == user, "role": who_role, "name": name,
                               "label": d["label"], "last_seen_at": d["last_seen_at"],
                               "hear_only": not self.reports_payments(who_role),
                               **self._device_state(conn, d, who_role)})
        problems = sum(1 for p in phones if p["state"] in ("permission_off", "not_answering"))
        return {"phones": phones, "problems": problems, "my_role": role, "hear_only": not self.reports_payments(role)}

    def missed_sounds(self) -> List[Dict[str, Any]]:
        """Sounds sent 3-60 min ago that no phone answered: warned ONCE each (warned = 1). For the periodic job."""
        now = self._now()
        lo, hi = (now - WARN_WINDOW).isoformat(), (now - MISSED_AFTER).isoformat()
        out: List[Dict[str, Any]] = []
        with self.store._tx() as conn:
            rows = conn.execute(
                "SELECT x.*, e.amount_paise, e.test, a.state FROM pos_alert_deliveries x"
                " JOIN pos_payment_events e ON e.id = x.event_id"
                " LEFT JOIN pos_payment_acks a ON a.event_id = x.event_id AND a.device_id = x.device_id"
                " WHERE x.warned = 0 AND x.sent_at BETWEEN ? AND ?", (lo, hi)).fetchall()
            for r in rows:
                conn.execute("UPDATE pos_alert_deliveries SET warned = 1 WHERE event_id = ? AND device_id = ?",
                             (r["event_id"], r["device_id"]))
                if r["state"] is not None and r["state"] != "tts_failed":
                    continue  # the phone answered
                biz = self.store._business_row(conn, r["business_id"])
                settings = self._settings_row(conn, r["business_id"])
                d = conn.execute("SELECT * FROM pos_alert_devices WHERE id = ?", (r["device_id"],)).fetchone()
                if d is None or d["revoked"]:
                    continue
                role = "owner" if r["user_id"] == biz["owner_user_id"] else (self.store.role_of(conn, r["business_id"], r["user_id"]) or "")
                health = (d["health"] or "") if "health" in d.keys() else ""
                reason = "no_voice" if r["state"] == "tts_failed" else (
                    health if health in ("off", "no_voice") or (health in ("needs_access", "no_listener", "no_apps")
                                                                 and self.reports_payments(role)) else "no_answer")
                out.append({"business_id": r["business_id"], "shop": biz["name"], "owner": biz["owner_user_id"],
                            "user_id": r["user_id"], "device_id": r["device_id"], "event_id": r["event_id"],
                            "amount_paise": r["amount_paise"], "test": bool(r["test"]), "reason": reason,
                            "name": self._display_name(conn, r["business_id"], r["user_id"], settings["language"]),
                            "language": settings["language"]})
        return out

    # -------------------------------------------------------------- events
    def report(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        """A phone reports one detected notification. Idempotent: the same payment twice -> duplicate."""
        self._require_feature()
        if data.get("verification") not in (None, "", "notification_only") or data.get("status") == "provider_verified":
            raise PosError(400, "verification", "A phone can only report a notification. Bank / provider verification "
                                                "comes only from a connected provider (none is connected).")
        test = bool(data.get("test"))
        source = str(data.get("source_app") or "").strip()
        client_event_id = str(data.get("client_event_id") or "").strip()
        if not re.match(r"^[A-Za-z0-9_.:|-]{8,120}$", client_event_id):
            raise PosError(400, "client_event_id", "client_event_id must be 8-120 characters.")
        amount = data.get("amount_paise")
        if amount is not None:
            amount = int(amount)
            if amount <= 0 or amount > MAX_AMOUNT_PAISE:
                raise PosError(400, "amount", "Amount is out of range.")
        ref = str(data.get("reference") or "").strip()
        if ref and not _REF.match(ref):
            ref = ""  # malformed reference: ignored, never stored
        now = self._now()
        detected = _parse_time(data.get("detected_at")) or now
        if detected > now + timedelta(minutes=10):
            raise PosError(400, "detected_at", "detected_at is in the future.")
        moved = bool(data.get("moved")) and not test
        if now - detected > (MOVED_MAX_AGE if moved else MAX_DELAY):
            raise PosError(400, "too_old", "This notification is too old to announce.")
        with self.store._tx() as conn:
            role = self._member(conn, business_id, user)
            if moved and role != "owner":
                raise PosError(403, "owner_only", "Only the shop owner can move earlier payments to the shop.")
            # Owner 2026-11-15: staff added for the SOUND only (attendant, waiter, kitchen, accountant) hear alerts
            # but their phone is never a payment source: money they receive privately must never reach the shop.
            if role != "owner" and "collect" not in PERMISSIONS.get(role, frozenset()):
                raise PosError(403, "sound_only", "This phone only hears payment alerts for the shop; it does not "
                                                  "report payments.")
            settings = self._settings_row(conn, business_id)
            if not settings["enabled"] and not test:
                raise PosError(409, "not_enabled", "Payment alerts are not turned on for this shop.")
            if test:
                source, label = "askodox.test", "ASKODOX test"
            else:
                if source not in settings["apps"] and not moved:
                    raise PosError(400, "unsupported_app", "This payment app is not in the shop's allowed list.")
                # a moved payment came through the owner's own app / SMS (its ACCOUNT is the shop's)
                label = settings["apps"].get(source) or ("Bank SMS" if "messag" in source.lower() else "Phone")
            device_id = self._device(conn, business_id, user, data.get("device_id"))
            self._purge(conn)
            # Same payment = same reference in the same app; without a reference, the phone's own event id.
            fingerprint = _hash(business_id, source, "ref", ref) if ref else _hash(business_id, source, "evt", client_event_id)
            existing = conn.execute("SELECT * FROM pos_payment_events WHERE business_id = ? AND fingerprint = ?",
                                    (business_id, fingerprint)).fetchone()
            if existing is not None:
                conn.execute("UPDATE pos_payment_events SET duplicates = duplicates + 1 WHERE id = ?", (existing["id"],))
                event = self._event_out(conn, existing, user)
                event["duplicate"] = True
                return event
            if amount is not None and not test and not moved:
                seen = self._same_payment_recent(conn, business_id, int(amount), self._now())
                # Owner 2026-11-15: every real payment is recorded. A second notification from the SAME phone and
                # the SAME payment app is a new payment (same reference / notification key is caught above); only
                # a copy from ANOTHER device or source (provider webhook, a staff phone) merges into the one event.
                if seen is not None and device_id and seen["device_id"] == device_id and seen["source_app"] == source:
                    seen = None
                if seen is not None:
                    conn.execute("UPDATE pos_payment_events SET duplicates = duplicates + 1 WHERE id = ?", (seen["id"],))
                    event = self._event_out(conn, seen, user)
                    event["duplicate"] = True
                    return event
            status = "notification_unverified" if amount is not None else "ambiguous"
            reason = "" if amount is not None else str(data.get("reason") or "amount_missing")[:40]
            event_id = f"ppe_{uuid.uuid4().hex[:20]}"
            conn.execute(
                "INSERT INTO pos_payment_events (id, business_id, fingerprint, amount_paise, source_app, source_label,"
                " ref_tail, status, verification, reason, detected_at, received_at, device_id, reported_by, test,"
                " expires_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                (event_id, business_id, fingerprint, amount, source, label, ref[-4:] if ref else "", status,
                 "notification_only", reason, detected.isoformat(), now.isoformat(), device_id, user, int(test),
                 (now + timedelta(days=RETENTION_DAYS)).isoformat()))
            if device_id and data.get("spoken"):
                spoken = str(data["spoken"])
                if spoken in ACK_STATES:
                    conn.execute("INSERT OR REPLACE INTO pos_payment_acks (event_id, device_id, user_id, state, at)"
                                 " VALUES (?,?,?,?,?)", (event_id, device_id, user, spoken, now.isoformat()))
            self._match_request(conn, business_id, event_id, None if test else amount)
            row = conn.execute("SELECT * FROM pos_payment_events WHERE id = ?", (event_id,)).fetchone()
            event = self._event_out(conn, row, user)
            receivers = self._receivers(conn, business_id, settings, exclude=user, source=user)
            # Owner 2026-11-18: a message with no amount is kept in the history, never spoken on any phone.
            # Owner 2026-11-23: an earlier payment moved in is history too -- never said as new money.
            if (amount is None and not test) or moved:
                receivers = []
            self._plan_deliveries(conn, business_id, event_id, receivers)
            shop = self.store._business_row(conn, business_id)["name"]
            who = self._display_name(conn, business_id, user, settings["language"])
        event["duplicate"] = False
        title = f"{shop}: payment notification" + (f" · {who}" if who else "") + (" (test)" if test else "")
        # Several people's payments can reach one phone: say whose it is first.
        body = (f"{who}: " if who else "") + announcement(amount, settings["language"], test=test)
        speak = {"type": "payalert", "event_id": event_id, "business_id": business_id, "text": body, "title": title,
                 "language": settings["language"], "verified": "0", "test": "1" if test else "0"}
        if not test and now - detected > timedelta(minutes=3):
            # Sent long after it came (no net, a sign-in that was over): the phones show it, none says it as new money.
            speak["sent_at"] = str(int(detected.timestamp() * 1000))
        logging.getLogger(__name__).info("payalert.fanout event=%s receivers=%d", event_id, len(receivers))
        for receiver in receivers:
            try:
                self.notify(receiver, title, body, f"/pos/{business_id}/payment-alerts", f"payalert:{event_id}", speak)
            except Exception:
                pass  # a push failure never fails the report; the feed still has it
        return event

    def _same_payment_recent(self, conn: sqlite3.Connection, business_id: str, amount_paise: int, now: datetime) -> Optional[sqlite3.Row]:
        """The same amount already seen for this shop in the last few minutes: the SAME payment reported twice
        (the phone's PhonePe notification + the Razorpay webhook, or PhonePe re-posting one notification).
        The repeat is never spoken or pushed again; it is counted on the one event as a duplicate."""
        since = (now - timedelta(minutes=SAME_PAYMENT_WINDOW_MIN)).isoformat()
        return conn.execute(
            "SELECT * FROM pos_payment_events WHERE business_id = ? AND amount_paise = ? AND test = 0"
            " AND received_at >= ? ORDER BY received_at DESC LIMIT 1",
            (business_id, int(amount_paise), since)).fetchone()

    def _receivers(self, conn: sqlite3.Connection, business_id: str, settings: Dict[str, Any], exclude: str,
                   source: str = "") -> List[str]:
        """Allowed people with an active device, minus the reporter; then the SENDER's share choice (source = the
        person whose phone detected it) and each listener's own mute / pause."""
        people = self._allowed_with_devices(conn, business_id, settings, exclude)
        if source:
            share = conn.execute("SELECT mode, listeners FROM pos_alert_share WHERE business_id = ? AND source = ?",
                                 (business_id, source)).fetchone()
            if share and share["mode"] == "none":
                return []
            # No choice made yet: the owner's payments go to the allowed people; a staff member's go to the owner only
            # (never to the other staff) until that person chooses otherwise.
            owner = self.store._business_row(conn, business_id)["owner_user_id"]
            if not share and source != owner:
                people = [u for u in people if u == owner]
            if share and share["mode"] == "some":
                chosen = set(json.loads(share["listeners"] or "[]"))
                people = [u for u in people if self._kept_ref(business_id, u) in chosen]
        now = self._now().isoformat()
        out = []
        for u in people:
            quiet = conn.execute("SELECT 1 FROM pos_alert_listen WHERE business_id = ? AND listener = ? AND source IN (?, '*')"
                                 " AND (muted = 1 OR paused_until > ?) LIMIT 1", (business_id, u, source or "*", now)).fetchone()
            if not quiet:
                out.append(u)
        return out

    def _allowed_with_devices(self, conn: sqlite3.Connection, business_id: str, settings: Dict[str, Any],
                              exclude: str) -> List[str]:
        owner = self.store._business_row(conn, business_id)["owner_user_id"]
        allowed = {owner}
        for r in conn.execute("SELECT app_user_id, role FROM pos_members WHERE business_id = ? AND active = 1",
                              (business_id,)):
            # The owner's per-person tick "Payment sound" decides first (None = nothing ticked yet = role default).
            if r["app_user_id"] and self._may_hear(conn, business_id, r["app_user_id"], r["role"], settings):
                allowed.add(r["app_user_id"])
        with_devices = {r["user_id"] for r in conn.execute(
            "SELECT DISTINCT user_id FROM pos_alert_devices WHERE business_id = ? AND revoked = 0 AND alerts_on = 1",
            (business_id,))}
        return sorted(u for u in allowed & with_devices if u != exclude)

    def _event_out(self, conn: sqlite3.Connection, row: sqlite3.Row, user: str) -> Dict[str, Any]:
        acks = conn.execute("SELECT a.device_id, a.state, a.at, d.label, d.user_id FROM pos_payment_acks a"
                            " LEFT JOIN pos_alert_devices d ON d.id = a.device_id WHERE a.event_id = ?",
                            (row["id"],)).fetchall()
        reporter = conn.execute("SELECT label FROM pos_alert_devices WHERE id = ?", (row["device_id"],)).fetchone() \
            if row["device_id"] else None
        active = {r["id"] for r in conn.execute(
            "SELECT id FROM pos_alert_devices WHERE business_id = ? AND revoked = 0 AND alerts_on = 1",
            (row["business_id"],))}
        acked = {a["device_id"] for a in acks}
        expired = _parse_time(row["expires_at"]) is not None and _parse_time(row["expires_at"]) < self._now()
        return {
            "id": row["id"], "amount_paise": row["amount_paise"], "source_app": row["source_app"],
            "source_label": row["source_label"], "reference_tail": row["ref_tail"], "status": row["status"],
            "verification": row["verification"], "verified": row["status"] == "provider_verified",
            "reason": row["reason"], "detected_at": row["detected_at"], "received_at": row["received_at"],
            "receiving_device": reporter["label"] if reporter else "", "reported_by_me": row["reported_by"] == user,
            "test": bool(row["test"]), "duplicates": row["duplicates"], "expired": expired,
            "matched_request": self._request_for_event(conn, row["id"]),
            "acks": [{"device": a["label"] or "", "mine": a["user_id"] == user, "state": a["state"], "at": a["at"]}
                     for a in acks],
            "delivery_pending": len(active - acked),
            "announcement": {lang: announcement(row["amount_paise"], lang, verified=row["status"] == "provider_verified",
                                                test=bool(row["test"])) for lang in LANGUAGES},
        }

    def events(self, business_id: str, user: str, *, status: str = "", q: str = "", since: str = "",
               include_test: bool = True, limit: int = 100) -> Dict[str, Any]:
        with self.store._connect() as conn:
            role = self._member(conn, business_id, user)
            # Who paid and how much: the owner's un-tick counts here too, not only for the voice (full audit 2026-12-28). Who works
            # with the shop's money (bills, collecting, reports) reads it without hearing it.
            if not self._may_hear(conn, business_id, user, role, self._settings_row(conn, business_id)) and not {
                    "sell", "collect", "reports", "day_close"} & self.store.permissions_of(conn, business_id, user, role):
                raise PosError(403, "payment_alerts", "The owner has not allowed your role to see payment alerts.")
            self._purge(conn)
            sql, args = "SELECT * FROM pos_payment_events WHERE business_id = ?", [business_id]
            if status:
                if status not in EVENT_STATUSES + ("duplicate",):
                    raise PosError(400, "status", "Unknown status.")
                if status == "duplicate":
                    sql += " AND duplicates > 0"
                else:
                    sql += " AND status = ?"
                    args.append(status)
            if since:
                sql += " AND received_at > ?"
                args.append(since)
            if not include_test:
                sql += " AND test = 0"
            q = q.strip()
            if q:
                digits = re.sub(r"[^0-9.]", "", q)
                clauses, extra = ["source_label LIKE ?", "ref_tail LIKE ?"], [f"%{q}%", f"%{q}%"]
                if digits:
                    try:
                        clauses.append("amount_paise = ?")
                        extra.append(int(round(float(digits) * 100)))
                    except ValueError:
                        pass
                sql += " AND (" + " OR ".join(clauses) + ")"
                args.extend(extra)
            sql += " ORDER BY received_at DESC LIMIT ?"
            args.append(max(1, min(int(limit), 500)))
            rows = conn.execute(sql, args).fetchall()
            items = [self._event_out(conn, r, user) for r in rows]
            today = self.store._local(self._now())
            verified = conn.execute(
                "SELECT COUNT(*) AS n, COALESCE(SUM(amount_paise), 0) AS total FROM pos_payment_events"
                " WHERE business_id = ? AND test = 0 AND status = 'provider_verified' AND received_at >= ?",
                (business_id, (self._now() - timedelta(hours=24)).isoformat())).fetchone()
            counts = conn.execute(
                "SELECT COUNT(*) AS n, COALESCE(SUM(amount_paise), 0) AS total FROM pos_payment_events"
                " WHERE business_id = ? AND test = 0 AND status = 'notification_unverified' AND received_at >= ?",
                (business_id, (self._now() - timedelta(hours=24)).isoformat())).fetchone()
        return {"events": items, "today": today,
                "last_24h": {"count": counts["n"], "notified_total_paise": counts["total"],
                             "verified_count": verified["n"], "verified_total_paise": verified["total"],
                             "note": "Notification totals are not bank-verified and not revenue; verified totals come "
                                     "from the shop's connected payment provider."}}

    def ack(self, business_id: str, user: str, event_id: str, data: Dict[str, Any]) -> Dict[str, Any]:
        state = str(data.get("state") or "")
        if state not in ACK_STATES:
            raise PosError(400, "state", "Unknown acknowledgement state.")
        with self.store._tx() as conn:
            self._member(conn, business_id, user)
            device_id = self._device(conn, business_id, user, data.get("device_id"))
            if device_id is None:
                raise PosError(400, "device_id", "device_id is required.")
            row = conn.execute("SELECT * FROM pos_payment_events WHERE id = ? AND business_id = ?",
                               (event_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "event", "Event not found.")
            conn.execute("INSERT OR REPLACE INTO pos_payment_acks (event_id, device_id, user_id, state, at)"
                         " VALUES (?,?,?,?,?)", (event_id, device_id, user, state, self._now().isoformat()))
            # What the phone did with it (announced / tts_failed / muted / quiet_hours ...): the one trail that tells
            # "notification came, no sound" apart from "never arrived".
            detail = " ".join(str(data.get("detail") or "").split())[:160]
            print(f"ASKODOX PAYALERT ACK: event={event_id[-6:]} user=..{user[-4:]} state={state}"
                  + (f" detail={detail}" if detail else ""), flush=True)
            return self._event_out(conn, row, user)

    def export_csv(self, business_id: str, user: str) -> str:
        data = self.events(business_id, user, limit=500)
        lines = ["detected_at,amount_rupees,source,reference_last4,status,verification,test,duplicates"]
        for e in data["events"]:
            amount = "" if e["amount_paise"] is None else f"{e['amount_paise'] / 100:.2f}"
            lines.append(",".join([e["detected_at"], amount, e["source_label"].replace(",", " "), e["reference_tail"],
                                   e["status"], e["verification"], str(int(e["test"])), str(e["duplicates"])]))
        lines.append("# Received per phone notifications only - check your bank app. Not revenue or settled collections.")
        return "\n".join(lines) + "\n"

    # ------------------------------------------------------- collect to the shop's OWN UPI
    MATCH_WINDOW = timedelta(minutes=30)

    def _collect_method(self, conn: sqlite3.Connection, business_id: str) -> Optional[Dict[str, Any]]:
        if self.methods is None:
            return None
        owner = self.store._business_row(conn, business_id)["owner_user_id"]
        row = conn.execute("SELECT method_id FROM pos_collect_settings WHERE business_id = ?", (business_id,)).fetchone()
        chosen = self.methods.get(owner, row["method_id"]) if row else None
        if chosen is None or chosen.get("kind") != "upi":
            chosen = self.methods.default_upi(owner)
        return chosen

    def collect_settings(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            role = self._member(conn, business_id, user)
            method = self._collect_method(conn, business_id)
            owner = self.store._business_row(conn, business_id)["owner_user_id"]
        options = [m for m in (self.methods.list(owner) if self.methods and role == "owner" else []) if m["kind"] == "upi"]
        return {"method": {k: method.get(k) for k in ("id", "upi_id", "payee_name", "app", "label")} if method else None,
                "options": [{k: m.get(k) for k in ("id", "upi_id", "payee_name", "app", "label", "is_default")}
                            for m in options],
                "can_edit": role == "owner",
                "note": "Customers pay the shop's own UPI directly. ASKODOX never holds money."}

    def set_collect_method(self, business_id: str, user: str, method_id: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            self.store._business_row(conn, business_id)
            if self.store.role_of(conn, business_id, user) != "owner":
                raise PosError(403, "owner_only", "Only the shop owner chooses where payments go.")
            chosen = self.methods.get(user, method_id) if self.methods else None
            if chosen is None or chosen.get("kind") != "upi":
                raise PosError(404, "method", "Choose one of your own UPI IDs (Profile -> Payment methods).")
            now = self._now().isoformat()
            conn.execute("INSERT INTO pos_collect_settings (business_id, method_id, updated_by, updated_at) VALUES"
                         " (?,?,?,?) ON CONFLICT(business_id) DO UPDATE SET method_id=excluded.method_id,"
                         " updated_by=excluded.updated_by, updated_at=excluded.updated_at",
                         (business_id, method_id, user, now))
            self.store._audit(conn, business_id, user, "payment_alerts.collect_method", method_id, {}, now)
        return self.collect_settings(business_id, user)

    def _request_out(self, row: sqlite3.Row) -> Dict[str, Any]:
        from app.services.payment_gateway import upi_intent

        link = upi_intent(row["upi_id"], row["payee"], row["amount_paise"] / 100, row["label"] or "ASKODOX bill",
                          row["id"].replace("_", "")[:35])
        return {"id": row["id"], "amount_paise": row["amount_paise"], "label": row["label"], "upi_id": row["upi_id"],
                "payee": row["payee"], "upi_link": link, "status": row["status"],
                "matched_event_id": row["matched_event_id"], "created_at": row["created_at"],
                "confirmed": row["status"] == "confirmed",
                # notification_matched = a payment notification with this amount arrived before the shop confirmed;
                # shop_checked = the shop confirmed WITHOUT a matching notification (said it checked its UPI / bank app).
                "confirm_basis": row["confirm_basis"] if "confirm_basis" in row.keys() else None,
                "confirmed_at": row["confirmed_at"] if "confirmed_at" in row.keys() else None,
                "can_reopen": self._can_reopen(row),
                "note": "Matched means a payment NOTIFICATION with this amount arrived -- confirm it in your bank app."}

    REOPEN_WINDOW = timedelta(minutes=15)

    def _can_reopen(self, row: sqlite3.Row) -> bool:
        if row["status"] != "confirmed" or "confirmed_at" not in row.keys() or not row["confirmed_at"]:
            return False
        return self._now() - datetime.fromisoformat(row["confirmed_at"]) <= self.REOPEN_WINDOW

    def create_request(self, business_id: str, user: str, data: Dict[str, Any], *, any_member: bool = False) -> Dict[str, Any]:
        """``any_member``: a staff person showing the owner's QR for a job given to them (delivery jobs) -- a member of
        the shop is enough; they never see the shop's payment history."""
        amount = int(data.get("amount_paise") or 0)
        if amount <= 0 or amount > MAX_AMOUNT_PAISE:
            raise PosError(400, "amount", "Enter the amount to collect.")
        with self.store._tx() as conn:
            if any_member:
                self.store._business_row(conn, business_id)
                if self.store.role_of(conn, business_id, user) is None:
                    raise PosError(404, "business", "Business not found.")
            else:
                self._member(conn, business_id, user)
            method = self._collect_method(conn, business_id)
            if not method:
                raise PosError(409, "no_upi", "The shop owner has not added a UPI ID yet (Profile -> Payment methods).")
            shop = self.store._business_row(conn, business_id)["name"]
            # Owner 2026-11-24 (one-paise rule): bank SMS / app notices carry no order number, so two open QRs of the
            # SAME amount at the same time could not be told apart -- the later one becomes ₹250.01 by itself (never
            # asking the owner which). Both amounts arriving = both paid.
            asked = amount
            since = (self._now() - self.MATCH_WINDOW).isoformat()
            day = (self._now() - timedelta(hours=24)).isoformat()
            taken = {int(r["amount_paise"]) for r in conn.execute(
                "SELECT amount_paise FROM pos_payment_requests WHERE business_id = ? AND status = 'pending'"
                " AND (created_at >= ? OR (created_at >= ? AND (ref_key LIKE 'print:%' OR ref_key LIKE 'order:%')))"
                " AND amount_paise BETWEEN ? AND ?", (business_id, since, day, amount, amount + 99))}
            while amount in taken and amount < asked + 99:
                amount += 1
            now = self._now().isoformat()
            rid = f"ppr_{uuid.uuid4().hex[:16]}"
            conn.execute("INSERT INTO pos_payment_requests (id, business_id, amount_paise, label, upi_id, payee, status,"
                         " created_by, created_at, updated_at, ref_key) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
                         (rid, business_id, amount, str(data.get("label") or "")[:60], method["upi_id"],
                          method.get("payee_name") or shop, "pending", user, now, now, str(data.get("ref_key") or "")[:80]))
            row = conn.execute("SELECT * FROM pos_payment_requests WHERE id = ?", (rid,)).fetchone()
            out = self._request_out(row)
            out["asked_paise"] = asked
            out["paise_added"] = amount - asked
            return out

    def request_public(self, request_id: str) -> Optional[Dict[str, Any]]:
        """For the customer's token-bound pay page only (no membership: the token proves the shop shared it)."""
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM pos_payment_requests WHERE id = ?", (request_id,)).fetchone()
        return self._request_out(row) if row else None

    def requests(self, business_id: str, user: str, status: str = "", request_id: str = "") -> List[Dict[str, Any]]:
        """``request_id`` = only that one: the desk phone waits for ONE payment and asked for all 50 every three seconds."""
        with self.store._connect() as conn:
            self._member(conn, business_id, user)
            sql, args = "SELECT * FROM pos_payment_requests WHERE business_id = ?", [business_id]
            if status:
                sql += " AND status = ?"
                args.append(status)
            if request_id:
                sql += " AND id = ?"
                args.append(request_id)
            rows = conn.execute(sql + " ORDER BY created_at DESC LIMIT 50", args).fetchall()
        return [self._request_out(r) for r in rows]

    def decide_request(self, business_id: str, user: str, request_id: str, action: str, *,
                       checked_bank: bool = False) -> Dict[str, Any]:
        was = None
        with self.store._connect() as conn:
            was = conn.execute("SELECT status FROM pos_payment_requests WHERE id = ?", (request_id,)).fetchone()
        out = self._decide_request(business_id, user, request_id, action, checked_bank=checked_bank)
        if action == "confirm" and out.get("status") == "confirmed" and was is not None and was["status"] != "confirmed":
            try:  # record the money on the job card / monthly due (never fails the confirmation)
                from app.services import pos_collect_refs

                with self.store._connect() as conn:
                    row = conn.execute("SELECT * FROM pos_payment_requests WHERE id = ?", (request_id,)).fetchone()
                pos_collect_refs.settle(self.store, business_id, row)
            except Exception:
                logging.getLogger(__name__).exception("collect: settle failed for %s", request_id)
        return out

    def _decide_request(self, business_id: str, user: str, request_id: str, action: str, *,
                        checked_bank: bool = False) -> Dict[str, Any]:
        """confirm / cancel / reopen. Confirming a request NO payment notification matched needs ``checked_bank``
        (the cashier says they saw the money in the UPI / bank app) and is recorded as such. A confirmation pressed
        by mistake can be reopened within 15 minutes (audited)."""
        if action not in ("confirm", "cancel", "reopen"):
            raise PosError(400, "action", "action must be confirm, cancel or reopen.")
        with self.store._tx() as conn:
            self._member(conn, business_id, user)
            row = conn.execute("SELECT * FROM pos_payment_requests WHERE id = ? AND business_id = ?",
                               (request_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "request", "Payment request not found.")
            now = self._now().isoformat()
            if action == "reopen":
                if not self._can_reopen(row):
                    raise PosError(409, "reopen_window", "Only a confirmation from the last 15 minutes can be undone.")
                if str(row["ref_key"] or "").startswith("order:"):
                    raise PosError(409, "billed", "బిల్ చేశాం · బిల్‌లో సరిచేయండి (already billed: fix it on the bill).")
                if str(row["ref_key"] or "").startswith("print:"):
                    billed = conn.execute("SELECT billed_at FROM pos_print_jobs WHERE order_id = ?",
                                          (str(row["ref_key"])[6:],)).fetchone()
                    if billed is not None and billed["billed_at"]:
                        raise PosError(409, "billed", "బిల్ చేశాం · బిల్‌లో సరిచేయండి (already billed: fix it on the bill).")
                status = "matched" if row["matched_event_id"] else "pending"
                conn.execute("UPDATE pos_payment_requests SET status = ?, confirm_basis = NULL, confirmed_at = NULL,"
                             " confirmed_by = NULL, updated_at = ? WHERE id = ?", (status, now, request_id))
                self.store._audit(conn, business_id, user, "payment_request.reopen", request_id,
                                  {"amount_paise": row["amount_paise"], "was_confirmed_by": row["confirmed_by"]}, now)
                return self._request_out(conn.execute("SELECT * FROM pos_payment_requests WHERE id = ?",
                                                      (request_id,)).fetchone())
            if row["status"] in ("confirmed", "cancelled"):
                return self._request_out(row)
            basis = None
            if action == "confirm":
                if row["status"] == "matched":
                    basis = "notification_matched"
                elif checked_bank:
                    basis = "shop_checked"
                else:
                    raise PosError(409, "not_matched", "No payment notification for this amount yet. Check your UPI /"
                                                       " bank app first, then confirm that you saw the money.")
            conn.execute("UPDATE pos_payment_requests SET status = ?, confirmed_by = ?, confirm_basis = ?,"
                         " confirmed_at = ?, updated_at = ? WHERE id = ?",
                         ("confirmed" if action == "confirm" else "cancelled", user, basis,
                          now if action == "confirm" else None, now, request_id))
            self.store._audit(conn, business_id, user, f"payment_request.{action}", request_id,
                              {"amount_paise": row["amount_paise"], "basis": basis}, now)
            return self._request_out(conn.execute("SELECT * FROM pos_payment_requests WHERE id = ?",
                                                  (request_id,)).fetchone())

    def _match_request(self, conn: sqlite3.Connection, business_id: str, event_id: str,
                       amount: Optional[int]) -> None:
        """The oldest pending request with the same amount in the last 30 minutes -> 'matched' (never 'confirmed')."""
        if not amount:
            return
        since = (self._now() - self.MATCH_WINDOW).isoformat()
        # QR print (owner 2026-12-13): a print order's request matches for 24 h (its paise are unique for that long)
        print_since = (self._now() - timedelta(hours=24)).isoformat()
        row = conn.execute("SELECT id FROM pos_payment_requests WHERE business_id = ? AND status = 'pending'"
                           " AND amount_paise = ? AND (created_at >= ? OR ((ref_key LIKE 'print:%' OR ref_key LIKE"
                           " 'order:%') AND created_at >= ?))"
                           " ORDER BY created_at LIMIT 1",
                           (business_id, int(amount), since, print_since)).fetchone()
        if row:
            conn.execute("UPDATE pos_payment_requests SET status = 'matched', matched_event_id = ?, updated_at = ?"
                         " WHERE id = ?", (event_id, self._now().isoformat(), row["id"]))
            self._tell_both(conn, business_id, row["id"])
            self._service_money_seen(conn, row["id"])
            try:  # a QR print order: READY TO PRINT (one staff tap), never billed or printed by itself
                from app.services import pos_print

                pos_print.money_seen(conn, row["id"], self._now())
            except Exception:
                pass
            shop_changed(business_id)  # the desk / collect page waiting on this money moves on now (speed fix 5)

    def _service_money_seen(self, conn: sqlite3.Connection, request_id: str) -> None:
        """A recharge / bill request (assisted_services, ref_key svc:<id>): the shop card shows the money came."""
        try:
            got = conn.execute("SELECT ref_key FROM pos_payment_requests WHERE id = ?", (request_id,)).fetchone()
            key = str(got["ref_key"] or "") if got else ""
            if key.startswith("svc:"):
                from app.services.assisted_services import payment_seen_in

                payment_seen_in(conn, key[4:], self._now().isoformat())
        except Exception:
            pass

    def _tell_both(self, conn: sqlite3.Connection, business_id: str, request_id: str) -> None:
        """Owner 2026-11-24: when the owner's phone sees the money of an open QR, BOTH the owner and the person who
        showed the QR hear "#12 ₹250 వచ్చింది" (a notice the bank / app sent -- the owner still checks the bank)."""
        req = conn.execute("SELECT label, amount_paise, created_by, ref_key FROM pos_payment_requests WHERE id = ?",
                           (request_id,)).fetchone()
        owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
        if req is None:
            return
        paise = int(req["amount_paise"])
        amount = f"₹{paise // 100}" if paise % 100 == 0 else f"₹{paise / 100:.2f}"
        title = f"{req['label'] or ''} {amount} వచ్చింది".strip()
        for user in dict.fromkeys([req["created_by"], owner["owner_user_id"] if owner else ""]):
            if not user:
                continue
            order = str(req["ref_key"] or "").startswith("order:")
            try:
                self.notify(user, title, "Payment notice matched · bank లో ఒకసారి చూడండి",
                            f"/desk/{business_id}" if order and owner and user == owner["owner_user_id"] else
                            f"/pos/{business_id}/payment-alerts" if req["ref_key"] and not order else "/me/deliveries",
                            f"collect:{request_id}:matched:{user}")
            except Exception:
                pass

    @staticmethod
    def _request_for_event(conn: sqlite3.Connection, event_id: str) -> Optional[Dict[str, Any]]:
        row = conn.execute("SELECT id, label, status FROM pos_payment_requests WHERE matched_event_id = ?",
                           (event_id,)).fetchone()
        return {"id": row["id"], "label": row["label"], "status": row["status"]} if row else None

    # --------------------------------------------------------------- admin
    def admin_summary(self) -> Dict[str, Any]:
        since = (self._now() - timedelta(hours=24)).isoformat()
        with self.store._connect() as conn:
            def one(sql: str, *args: Any) -> int:
                return int(conn.execute(sql, args).fetchone()[0] or 0)

            return {
                "feature_on": self.feature_on(),
                "shops_enabled": one("SELECT COUNT(*) FROM pos_alert_settings WHERE enabled = 1"),
                "devices_active": one("SELECT COUNT(*) FROM pos_alert_devices WHERE revoked = 0"),
                "devices_listening": one("SELECT COUNT(*) FROM pos_alert_devices WHERE revoked = 0 AND listener_on = 1"),
                "events_24h": one("SELECT COUNT(*) FROM pos_payment_events WHERE received_at >= ? AND test = 0", since),
                "test_events_24h": one("SELECT COUNT(*) FROM pos_payment_events WHERE received_at >= ? AND test = 1", since),
                "ambiguous_24h": one("SELECT COUNT(*) FROM pos_payment_events WHERE received_at >= ? AND status = 'ambiguous'",
                                     since),
                "duplicates_24h": one("SELECT COALESCE(SUM(duplicates), 0) FROM pos_payment_events WHERE received_at >= ?",
                                      since),
                "acks_24h": one("SELECT COUNT(*) FROM pos_payment_acks WHERE at >= ?", since),
                "verified_providers": list(VERIFIED_PROVIDERS),
                "supported_apps": DEFAULT_APPS,
            }
