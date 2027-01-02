import hashlib
import os
from dataclasses import dataclass
from pathlib import Path

from dotenv import load_dotenv

from app.services.openai_models import TEXT_MODEL as OPENAI_TEXT_DEFAULT

load_dotenv()


@dataclass(frozen=True)
class Settings:
    database_path: str
    whatsapp_access_token: str
    whatsapp_phone_number_id: str
    whatsapp_api_version: str
    whatsapp_webhook_verify_token: str
    sarvam_api_key: str
    sarvam_stt_model: str
    sarvam_stt_timeout_seconds: int
    gemini_api_key: str
    gemini_text_model: str
    gemini_voice_model: str
    gemini_voice_max_bytes: int
    gemini_tts_model: str
    gemini_tts_voice: str
    openai_api_key: str
    openai_vision_model: str
    openai_text_model: str
    openai_image_model: str
    image_ai_min_confidence: float
    voice_reply_enabled: bool
    voice_reply_max_chars: int
    google_maps_api_key: str
    brave_search_api_key: str
    brave_search_timeout_seconds: int
    admin_seed_key: str
    session_token_secret: str
    # Market the discovery engine serves first (Brave country, Places region).
    search_country: str = "IN"
    # Claude (Anthropic) is the PRIMARY chat brain when ANTHROPIC_API_KEY is
    # set (owner 2026-10-30: Haiku for routing, Sonnet for full answers);
    # Gemini, then OpenAI, stay as fallbacks.
    anthropic_api_key: str = ""
    anthropic_text_model: str = "claude-haiku-5-5"
    anthropic_reasoning_model: str = "claude-sonnet-5-6"
    # Public https base of this backend (tracked partner redirects, postback
    # URLs). Empty -> taken from the request (x-forwarded-proto/host).
    public_base_url: str = ""
    # Partner credentials at rest (Fernet keys; see docs/EXTERNAL_SETUP.md).
    secrets_key: str = ""
    secrets_key_previous: str = ""
    # Raw funnel events older than this are rolled up per day, then deleted.
    event_retention_days: int = 90
    # How long a shown partner result accepts card-view / click events.
    click_ttl_hours: int = 48


def _database_path() -> str:
    """Resolve a database path that persists on Railway when a Volume is attached."""
    configured = os.getenv("PODX_DATABASE_PATH", "").strip()
    volume_mount = os.getenv("RAILWAY_VOLUME_MOUNT_PATH", "").strip()

    if volume_mount:
        configured_path = Path(configured) if configured else Path("podx_v2.db")
        if not configured_path.is_absolute():
            return str(Path(volume_mount) / configured_path.name)

    return configured or "podx_v2.db"


def _positive_int_env(name: str, default: int) -> int:
    raw = os.getenv(name, "").strip()
    if not raw:
        return default
    try:
        value = int(raw)
    except ValueError:
        return default
    return value if value > 0 else default


def _float_env(name: str, default: float) -> float:
    raw = os.getenv(name, "").strip()
    if not raw:
        return default
    try:
        value = float(raw)
    except ValueError:
        return default
    return max(0.0, min(value, 1.0))


def _bool_env(name: str, default: bool) -> bool:
    raw = os.getenv(name, "").strip().lower()
    if not raw:
        return default
    if raw in {"1", "true", "yes", "on"}:
        return True
    if raw in {"0", "false", "no", "off"}:
        return False
    return default


def _session_token_secret() -> str:
    """Resolve the secret used to sign/verify session tokens (see session_tokens.py).

    Added 2026-09-16 (round 10) to fix the identity-spoofing gap from the
    full audit. Prefers a dedicated SESSION_TOKEN_SECRET so it can be
    rotated independently of ADMIN_SEED_KEY. Falls back to a value derived
    from ADMIN_SEED_KEY (already configured in every real deployment --
    see .env.example) so this fix needs zero new required configuration to
    work correctly in production immediately. Only falls all the way back
    to a fixed string when neither is set, which only happens in a local
    dev environment with no .env at all -- never in a real deployment.
    """
    explicit = os.getenv("SESSION_TOKEN_SECRET", "").strip()
    if explicit:
        return explicit
    admin_seed_key = os.getenv("ADMIN_SEED_KEY", "").strip()
    if admin_seed_key:
        return hashlib.sha256(f"askodox-session-token:{admin_seed_key}".encode()).hexdigest()
    if os.getenv("RAILWAY_ENVIRONMENT") or os.getenv("APP_ENV", "").strip().lower() == "production":
        # This repo is public: a fixed fallback would let anyone sign tokens for any account. On a real server with
        # no secret set, use a random one for this process instead (people sign in again after a restart, but
        # nobody can forge a session).
        together = os.getenv("ASKODOX_START_SECRET", "").strip()  # made by serve.py: the same for all its processes
        if together:
            return together
        global _RANDOM_SESSION_SECRET
        if not _RANDOM_SESSION_SECRET:
            import secrets

            _RANDOM_SESSION_SECRET = secrets.token_hex(32)
            print("ASKODOX SECURITY: SESSION_TOKEN_SECRET / ADMIN_SEED_KEY not set -- using a random per-process "
                  "session secret (sessions end on restart). Set SESSION_TOKEN_SECRET.", flush=True)
        return _RANDOM_SESSION_SECRET
    return "askodox-dev-only-insecure-session-secret-set-SESSION_TOKEN_SECRET"


_RANDOM_SESSION_SECRET = ""


def load_settings() -> Settings:
    return Settings(
        database_path=_database_path(),
        whatsapp_access_token=os.getenv("WHATSAPP_ACCESS_TOKEN", "").strip(),
        whatsapp_phone_number_id=os.getenv("WHATSAPP_PHONE_NUMBER_ID", "").strip(),
        whatsapp_api_version=os.getenv("WHATSAPP_API_VERSION", "v23.0").strip(),
        # No built-in value (this repo is public): unset = webhook verification refused (fail closed).
        whatsapp_webhook_verify_token=os.getenv("WHATSAPP_WEBHOOK_VERIFY_TOKEN", "").strip(),
        sarvam_api_key=os.getenv("SARVAM_API_KEY", "").strip(),
        sarvam_stt_model=os.getenv("SARVAM_STT_MODEL", "saaras:v3").strip(),
        sarvam_stt_timeout_seconds=_positive_int_env("SARVAM_STT_TIMEOUT_SECONDS", 8),
        gemini_api_key=os.getenv("GEMINI_API_KEY", "").strip(),
        gemini_text_model=os.getenv(
            "GEMINI_TEXT_MODEL",
            "gemini-3.6-flash",
        ).strip(),
        gemini_voice_model=os.getenv(
            "GEMINI_VOICE_MODEL",
            "gemini-3.6-flash",
        ).strip(),
        gemini_voice_max_bytes=_positive_int_env(
            "GEMINI_VOICE_MAX_BYTES",
            18 * 1024 * 1024,
        ),
        gemini_tts_model=os.getenv(
            "GEMINI_TTS_MODEL",
            "gemini-3.1-flash-tts-preview",
        ).strip(),
        gemini_tts_voice=os.getenv(
            "GEMINI_TTS_VOICE",
            "Sulafat",
        ).strip(),
        openai_api_key=os.getenv("OPENAI_API_KEY", "").strip(),
        openai_vision_model=os.getenv("OPENAI_VISION_MODEL", OPENAI_TEXT_DEFAULT).strip(),
        openai_text_model=os.getenv("OPENAI_TEXT_MODEL", OPENAI_TEXT_DEFAULT).strip(),
        openai_image_model=os.getenv("OPENAI_IMAGE_MODEL", "gpt-image-2.5-sunburst").strip(),
        image_ai_min_confidence=_float_env("PODX_IMAGE_AI_MIN_CONFIDENCE", 0.65),
        voice_reply_enabled=_bool_env("PODX_VOICE_REPLY_ENABLED", True),
        voice_reply_max_chars=_positive_int_env(
            "PODX_VOICE_REPLY_MAX_CHARS",
            900,
        ),
        google_maps_api_key=os.getenv("GOOGLE_MAPS_API_KEY", "").strip(),
        brave_search_api_key=os.getenv("BRAVE_SEARCH_API_KEY", "").strip(),
        brave_search_timeout_seconds=_positive_int_env("BRAVE_SEARCH_TIMEOUT_SECONDS", 8),
        search_country=(os.getenv("ASKODOX_SEARCH_COUNTRY", "IN").strip().upper() or "IN"),
        anthropic_api_key=os.getenv("ANTHROPIC_API_KEY", "").strip(),
        anthropic_text_model=os.getenv("ANTHROPIC_TEXT_MODEL", "claude-haiku-5-5").strip() or "claude-haiku-5-5",
        anthropic_reasoning_model=(os.getenv("ANTHROPIC_REASONING_MODEL", "claude-sonnet-5-6").strip()
                                   or "claude-sonnet-5-6"),
        admin_seed_key=os.getenv("ADMIN_SEED_KEY", "").strip(),
        session_token_secret=_session_token_secret(),
        public_base_url=os.getenv("ASKODOX_PUBLIC_BASE_URL", "").strip().rstrip("/"),
        secrets_key=os.getenv("ASKODOX_SECRETS_KEY", "").strip(),
        secrets_key_previous=os.getenv("ASKODOX_SECRETS_KEY_PREVIOUS", "").strip(),
        event_retention_days=_positive_int_env("ASKODOX_EVENT_RETENTION_DAYS", 90),
        click_ttl_hours=_positive_int_env("ASKODOX_CLICK_TTL_HOURS", 48),
    )
