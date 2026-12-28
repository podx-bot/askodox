"""Server OTP delivery (Integration Platform, auth category).

Owner decision 2026-12-07: ASKODOX does NOT use WhatsApp. Sign-in codes are Firebase SMS (Google sends the SMS
from the phone app; the server only verifies the Firebase ID token). This server sender is only a spare: the
registry SMS gateway (MSG91 DLT flow / Twilio) when one is set up. ASKODOX_OTP_CHANNELS may only name "sms";
any WhatsApp name in it (old deployments: "whatsapp_template,whatsapp,sms") is ignored, so a code is never sent
to WhatsApp and no Meta error (131047 / 133010 ...) can come back from a sign-in.

When no channel can send, callers answer with ``USE_FIREBASE`` (code "use_firebase" + Telugu line) so the app
switches to Firebase SMS at once instead of showing a raw 503.

A channel that is not configured is skipped (never "failed"). The code itself is never logged or returned --
callers get the channel used and per-channel outcomes.
"""
from __future__ import annotations

import logging
import os
from typing import Any, Callable, Dict, List, Tuple

_log = logging.getLogger("uvicorn.error")
DEFAULT_ORDER = ("sms",)
CHANNELS = DEFAULT_ORDER
# Names an old deployment may still list; never used for codes (owner 2026-12-07: WhatsApp is not used).
RETIRED_CHANNELS = ("whatsapp_template", "whatsapp")

# The one answer for "the server cannot send a code": the app switches to Firebase SMS at once (never a dead end).
USE_FIREBASE = {
    "code": "use_firebase",
    "message": "Sign-in codes come by Google SMS. Tap Send OTP again and the code will come by SMS.",
    "message_te": "సైన్-ఇన్ కోడ్ Google SMS ద్వారా వస్తుంది. 'మళ్ళీ OTP పంపండి' నొక్కండి, కోడ్ SMS లో వస్తుంది.",
}


def order(env: Dict[str, str] | None = None) -> List[str]:
    raw = (env if env is not None else os.environ).get("ASKODOX_OTP_CHANNELS", "")
    picked = [c.strip().lower() for c in raw.split(",") if c.strip().lower() in CHANNELS]
    return picked or list(DEFAULT_ORDER)


def _registry_ready(reg: Any, provider: str) -> bool:
    try:
        return reg.status(provider)["status"] in ("LIVE", "TEST")
    except Exception:
        return False


def channels(container: Any) -> List[Dict[str, Any]]:
    """Each channel with whether it can send right now (for the Setup Wizard)."""
    out = []
    reg = _registry(container)
    for name in order():
        ready = bool(reg and _registry_ready(reg, "sms"))
        need = "SMS gateway credentials (MSG91 with an approved DLT template, or Twilio)"
        out.append({"channel": name, "ready": ready, "needs": "" if ready else need})
    return out


def _registry(container: Any) -> Any:
    try:
        from app.api.routes.platform import platform

        return platform(container).registry
    except Exception:
        return None


def deliver(container: Any, mobile: str, text: str, *,
            http: Callable[..., Tuple[int, Any]] | None = None) -> Dict[str, Any]:
    from app.services import comms

    reg = _registry(container)
    http = http or getattr(container, "comms_http", None) or comms.default_http
    attempts: List[Dict[str, Any]] = []
    for item in channels(container):
        name = item["channel"]
        if not item["ready"]:
            attempts.append({"channel": name, "outcome": "not_configured"})
            continue
        try:
            ok, _mid, err = comms.send_sms(reg, http, mobile, "", text)
        except Exception as error:  # a provider failing never raises into the sign-in route
            ok, err = False, type(error).__name__
        attempts.append({"channel": name, "outcome": "sent" if ok else "failed",
                         **({} if ok else {"reason": str(err)[:240]})})
        if ok:
            _log.info("otp.delivery channel=%s mobile=...%s", name, str(mobile)[-4:])
            return {"success": True, "channel": name, "attempts": attempts}
        _log.warning("otp.delivery channel=%s failed mobile=...%s reason=%s", name, str(mobile)[-4:], str(err)[:120])
    if all(a["outcome"] == "not_configured" for a in attempts):
        # Normal today: sign-in is Firebase SMS, the server has no sender of its own.
        _log.info("otp.delivery none_configured mobile=...%s -> use_firebase", str(mobile)[-4:])
    else:
        _log.warning("otp.delivery failed mobile=...%s attempts=%s -> use_firebase", str(mobile)[-4:],
                     ",".join(f"{a['channel']}:{a['outcome']}" for a in attempts))
    return {"success": False, "channel": None, "attempts": attempts}


# Meta error codes worth explaining to the person (never shows the number).
META_REASONS = {
    "131047": "WhatsApp delivers this code only if you sent a message to the ASKODOX WhatsApp number in the last "
              "24 hours",
    "131026": "this number cannot receive WhatsApp messages",
    "131049": "WhatsApp did not deliver the message (Meta limited delivery to this number)",
    "130472": "WhatsApp did not deliver the message (this number is part of a Meta experiment)",
    "131056": "too many messages were sent to this number; wait and try again",
}


def _wait_seconds(env: Dict[str, str] | None = None) -> float:
    raw = (env if env is not None else os.environ).get("ASKODOX_OTP_DELIVERY_WAIT_SECONDS", "4")
    try:
        return max(0.0, min(float(raw), 10.0))
    except ValueError:
        return 4.0


def delivery_confirmation(container: Any, message_id: str, *, wait: float | None = None,
                          sleep: Callable[[float], None] | None = None) -> Dict[str, Any]:
    """failed / delivered / unknown for a WhatsApp message id, from the webhook
    statuses stored by /webhook (delivery_statuses). Waits up to ``wait`` s."""
    import time

    repo = getattr(container, "delivery_log_repository", None)
    if repo is None or not message_id:
        return {"state": "unknown", "reason": ""}
    sleep = sleep or time.sleep
    deadline = _wait_seconds() if wait is None else wait
    waited = 0.0
    while True:
        try:
            row = repo.latest_for_message(message_id)
        except Exception:
            row = None
        status = str((row or {}).get("status") or "").lower()
        if status in ("failed", "undelivered", "error"):
            detail = str((row or {}).get("error_message") or "")
            code = ""
            if "META_CODE=" in detail:
                code = detail.split("META_CODE=", 1)[1].split()[0].strip(" ;,|")
            reason = META_REASONS.get(code, "WhatsApp could not deliver the message")
            return {"state": "failed", "reason": reason + (f" (Meta error {code})" if code else ""), "code": code}
        if status in ("sent", "delivered", "read"):
            return {"state": "delivered", "reason": status}
        if waited >= deadline:
            return {"state": "unknown", "reason": "no delivery report yet"}
        sleep(0.25)
        waited += 0.25
