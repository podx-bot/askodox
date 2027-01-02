"""Schema + lifecycle for the configurable Command Center resources.

One definition per resource drives validation, the admin API and the admin UI
(forms, tables, filters, action buttons). Adding a resource here gives it
create / edit / view / delete / archive / restore / duplicate / search /
filter / sort / export / audit history and its lifecycle actions -- nothing is
a visual placeholder.

Validation is strict: https-only web links (no open redirects), app deep
links restricted to an allow-listed scheme syntax, bounded numbers, enums,
dates. Secrets never live in these records (integrations keep them encrypted
server-side, see integration_registry.py).
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from datetime import datetime
from typing import Any, Callable, Dict, List, Optional, Tuple


class SchemaError(ValueError):
    pass


@dataclass(frozen=True)
class F:
    name: str
    label: str
    kind: str = "text"  # text | longtext | url | deeplink | number | int | bool | date | enum | list | json | ref
    required: bool = False
    options: Tuple[str, ...] = ()
    min: float | None = None
    max: float | None = None
    ref: str = ""  # resource name (or "partners") for kind=ref
    help: str = ""
    list_column: bool = False
    filter: bool = False


@dataclass(frozen=True)
class Action:
    name: str
    label: str
    to_status: str | None = None           # status transition
    from_status: Tuple[str, ...] = ()      # allowed current statuses (empty = any non-terminal)
    confirm: bool = False
    manage: bool = True                    # needs the manage permission
    effect: str = ""                       # special effect handled by the service
    perm: str = ""                         # verb override, e.g. "approve" -> <area>:approve


@dataclass(frozen=True)
class Resource:
    name: str
    label: str
    group: str
    prefix: str
    permission: str                        # "<area>" -> <area>:view / <area>:manage
    fields: Tuple[F, ...]
    statuses: Tuple[str, ...]
    initial_status: str
    actions: Tuple[Action, ...] = ()
    name_field: str = "title"
    description: str = ""
    owner_scoped: bool = False             # may be created by an app user (merchant self-service)
    flag: str = ""                         # feature flag gating customer-facing use
    four_eyes: bool = False                # the creator may not approve their own record

    def field(self, name: str) -> Optional[F]:
        return next((f for f in self.fields if f.name == name), None)


_URL = re.compile(r"^https://[^\s/$.?#][^\s]*$", re.IGNORECASE)
_DEEPLINK = re.compile(r"^[a-z][a-z0-9+.\-]{1,30}://[^\s]*$", re.IGNORECASE)
_BLOCKED_SCHEMES = {"javascript", "data", "file", "vbscript", "about", "content"}
_SLUG = re.compile(r"^[a-z0-9][a-z0-9\-]{1,62}$")


def _date(value: str) -> str:
    text = str(value).strip()
    try:
        datetime.fromisoformat(text.replace("Z", "+00:00"))
    except ValueError:
        raise SchemaError("must be a date (YYYY-MM-DD) or date-time") from None
    return text


def clean_value(spec: F, value: Any) -> Any:
    if value is None or (isinstance(value, str) and value.strip() == ""):
        if spec.required:
            raise SchemaError(f"{spec.label} is required")
        return [] if spec.kind == "list" else ({} if spec.kind == "json" else None)
    kind = spec.kind
    if kind in ("text", "longtext"):
        text = str(value).strip()
        limit = 4000 if kind == "longtext" else 300
        if len(text) > limit:
            raise SchemaError(f"{spec.label} is longer than {limit} characters")
        return text
    if kind == "url":
        text = str(value).strip()
        if not _URL.match(text):
            raise SchemaError(f"{spec.label} must be an https:// URL")
        return text[:2000]
    if kind == "deeplink":
        text = str(value).strip()
        scheme = text.split(":", 1)[0].lower()
        if scheme in _BLOCKED_SCHEMES or not (_DEEPLINK.match(text) or _URL.match(text)):
            raise SchemaError(f"{spec.label} must be an app link (scheme://...) or https URL")
        return text[:2000]
    if kind in ("number", "int"):
        try:
            number = float(value)
        except (TypeError, ValueError):
            raise SchemaError(f"{spec.label} must be a number") from None
        if spec.min is not None and number < spec.min:
            raise SchemaError(f"{spec.label} must be at least {spec.min:g}")
        if spec.max is not None and number > spec.max:
            raise SchemaError(f"{spec.label} must be at most {spec.max:g}")
        return int(number) if kind == "int" else round(number, 4)
    if kind == "bool":
        if isinstance(value, bool):
            return value
        return str(value).strip().lower() in ("1", "true", "yes", "on")
    if kind == "date":
        return _date(value)
    if kind == "enum":
        text = str(value).strip().lower()
        if text not in spec.options:
            raise SchemaError(f"{spec.label} must be one of: {', '.join(spec.options)}")
        return text
    if kind == "list":
        items = value.split(",") if isinstance(value, str) else list(value or [])
        out: List[str] = []
        for item in items:
            text = str(item).strip()
            if text and text.lower() not in (o.lower() for o in out):
                out.append(text[:120])
        if spec.options:
            bad = [o for o in out if o.lower() not in spec.options]
            if bad:
                raise SchemaError(f"{spec.label}: unknown {', '.join(bad)}")
            out = [o.lower() for o in out]
        return out[:60]
    if kind == "json":
        if not isinstance(value, dict):
            raise SchemaError(f"{spec.label} must be an object")
        return {str(k)[:60]: v for k, v in list(value.items())[:40]}
    if kind == "ref":
        text = str(value).strip()
        if len(text) > 80:
            raise SchemaError(f"{spec.label} is not a valid reference")
        return text
    raise SchemaError(f"unsupported field kind {kind}")


# --------------------------------------------------------------- common --

LIFECYCLE = ("DRAFT", "PENDING_REVIEW", "SCHEDULED", "ACTIVE", "PAUSED", "REJECTED", "EXPIRED", "DISABLED")
_A = Action
COMMON_ACTIONS = (
    _A("submit", "Submit for review", "PENDING_REVIEW", ("DRAFT", "REJECTED")),
    _A("approve", "Approve", "ACTIVE", ("PENDING_REVIEW", "DRAFT")),
    _A("reject", "Reject", "REJECTED", ("PENDING_REVIEW", "DRAFT"), confirm=True),
    _A("schedule", "Schedule", "SCHEDULED", ("DRAFT", "PENDING_REVIEW", "PAUSED"), effect="schedule"),
    _A("enable", "Enable", "ACTIVE", ("DISABLED", "DRAFT", "EXPIRED")),
    _A("disable", "Disable", "DISABLED", (), confirm=True),
    _A("pause", "Pause", "PAUSED", ("ACTIVE", "SCHEDULED")),
    _A("resume", "Resume", "ACTIVE", ("PAUSED",)),
    _A("expire", "Expire now", "EXPIRED", ("ACTIVE", "PAUSED", "SCHEDULED"), confirm=True),
)
VALIDITY = (F("valid_from", "Valid from", "date"), F("valid_to", "Valid to", "date", list_column=True))

AFFILIATE_LINK_TYPES = ("product", "service", "travel", "food", "ticket", "insurance", "commerce", "custom")
COMMISSION_TYPES = ("percent", "fixed", "tiered", "none")
RELATIONSHIPS = ("organic", "merchant", "creator", "affiliate", "sponsored")
PLATFORMS = ("youtube", "instagram", "facebook", "merchant", "creator", "askodox", "other")
VIDEO_TYPES = ("review", "user_review", "unboxing", "comparison", "howto", "demo", "explanation", "service_demo",
               "shop_intro", "deal", "influencer", "short", "long")
OFFER_KINDS = ("flat", "percent", "cashback", "voucher", "gift", "free_item", "bogo", "bundle", "points",
               "free_delivery", "special_price", "custom")
NOTIFICATION_CHANNELS = ("in_app", "push", "email", "sms", "whatsapp")
NOTIFICATION_TYPES = ("order", "offer", "coupon", "reward", "payment", "seller_response", "support", "referral",
                      "campaign", "system")

RESOURCES: Dict[str, Resource] = {}


def _register(resource: Resource) -> Resource:
    RESOURCES[resource.name] = resource
    return resource


_register(Resource(
    name="affiliate_programs", label="Affiliate programs", group="Affiliate", prefix="afp",
    permission="affiliate", name_field="name", initial_status="DRAFT", statuses=LIFECYCLE,
    description="Networks / merchants / programs ASKODOX earns commission from. Credentials stay in Integrations.",
    fields=(
        F("name", "Program name", required=True, list_column=True),
        F("network", "Network / merchant", list_column=True, filter=True),
        F("partner_id", "Partner Hub partner id", "ref", ref="partners"),
        F("program_id", "Program id"),
        F("affiliate_id", "Affiliate id"),
        F("tracking_id", "Tracking id"),
        F("commission_type", "Commission type", "enum", options=COMMISSION_TYPES, list_column=True),
        F("commission_percent", "Commission %", "number", min=0, max=100),
        F("commission_fixed", "Fixed commission ₹", "number", min=0),
        F("attribution_days", "Cookie / attribution window (days)", "int", min=0, max=365),
        F("categories", "Categories", "list", filter=True),
        F("countries", "Countries", "list"),
        *VALIDITY,
        F("notes", "Notes", "longtext"),
    ),
    actions=COMMON_ACTIONS,
))

_register(Resource(
    name="affiliate_links", label="Affiliate links", group="Affiliate", prefix="afl",
    permission="affiliate", initial_status="DRAFT", statuses=LIFECYCLE, flag="results.affiliate",
    description="Paste affiliate / tracking / deep links. ACTIVE links matching a search are shown as disclosed "
                "affiliate options and open through ASKODOX's tracked redirect.",
    fields=(
        F("title", "Title shown to customers", required=True, list_column=True),
        F("program_id", "Affiliate program", "ref", ref="affiliate_programs", required=True, list_column=True),
        F("link_type", "Link type", "enum", options=AFFILIATE_LINK_TYPES, required=True, list_column=True,
          filter=True),
        F("original_url", "Original URL", "url"),
        F("affiliate_url", "Affiliate / tracking URL", "url", required=True),
        F("deep_link", "App deep link", "deeplink"),
        F("image_url", "Image URL", "url"),
        F("keywords", "Match keywords", "list", filter=True),
        F("category", "Category", filter=True),
        F("country", "Country"),
        F("commission_type", "Commission type (override)", "enum", options=COMMISSION_TYPES),
        F("commission_percent", "Commission % (override)", "number", min=0, max=100),
        F("commission_fixed", "Fixed commission ₹ (override)", "number", min=0),
        *VALIDITY,
    ),
    actions=COMMON_ACTIONS,
))

_register(Resource(
    name="smart_links", label="Smart links", group="Links", prefix="lnk",
    permission="links", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="One ASKODOX link that tries the installed app, then the deep link, then the web, then a safe page.",
    fields=(
        F("title", "Title", required=True, list_column=True),
        F("slug", "Slug (askodox.link/l/<slug>)", required=True, list_column=True),
        F("link_type", "Type", "enum", required=True, list_column=True, filter=True,
          options=("web", "app_link", "universal_link", "deep_link", "affiliate", "campaign", "merchant",
                   "whatsapp", "call", "maps", "product", "service")),
        F("web_url", "Web URL", "url"),
        F("android_app_link", "Android App Link", "url"),
        F("ios_universal_link", "iOS Universal Link", "url"),
        F("deep_link", "Deep link (scheme://...)", "deeplink"),
        F("android_package", "Android package"),
        F("phone", "Phone (for call / WhatsApp)"),
        F("message", "Prefilled message (WhatsApp)"),
        F("latitude", "Latitude (maps)", "number", min=-90, max=90),
        F("longitude", "Longitude (maps)", "number", min=-180, max=180),
        F("fallback_url", "Safe fallback URL", "url"),
        F("campaign_id", "Campaign id", "ref"),
        F("utm", "UTM parameters", "json"),
    ),
    actions=(
        _A("enable", "Enable", "ACTIVE", ("DISABLED",)),
        _A("disable", "Disable", "DISABLED", ("ACTIVE",), confirm=True),
        _A("test", "Test link health", None, (), effect="link_test"),
    ),
))

_register(Resource(
    name="merchant_offers", label="Merchant offers", group="Offers", prefix="mof",
    permission="offers", initial_status="PENDING_REVIEW", statuses=LIFECYCLE, owner_scoped=True,
    flag="offers.merchant",
    description="Offers local merchants / sellers / providers give ASKODOX customers. Approved offers appear on "
                "that merchant's results; claims and redemptions are tracked.",
    fields=(
        F("title", "Offer title", required=True, list_column=True),
        F("merchant_name", "Merchant", list_column=True, filter=True),
        F("offer_kind", "Offer type", "enum", options=OFFER_KINDS, required=True, list_column=True, filter=True),
        F("value", "Value (₹ or %)", "number", min=0),
        F("max_discount", "Maximum discount ₹", "number", min=0),
        F("min_bill", "Minimum bill ₹", "number", min=0),
        F("description", "Description", "longtext"),
        F("products", "Products / services", "list"),
        F("categories", "Categories", "list", filter=True),
        F("location", "Location", filter=True),
        F("radius_km", "Radius km", "number", min=0, max=500),
        F("redemption_limit", "Total redemptions", "int", min=1),
        F("per_user_limit", "Per customer", "int", min=1, max=100),
        F("budget", "Budget ₹", "number", min=0),
        F("eligibility", "Customers", "enum", options=("all", "new", "existing")),
        F("terms", "Terms", "longtext"),
        *VALIDITY,
    ),
    actions=COMMON_ACTIONS,
))

_register(Resource(
    name="creators", label="Creators & influencers", group="Video & Social", prefix="cre",
    permission="content", name_field="name", initial_status="PENDING_REVIEW", statuses=LIFECYCLE,
    fields=(
        F("name", "Name", required=True, list_column=True),
        F("platform", "Platform", "enum", options=PLATFORMS, required=True, list_column=True, filter=True),
        F("profile_url", "Profile URL", "url"),
        F("handle", "Handle"),
        F("categories", "Content categories", "list", filter=True),
        F("languages", "Languages", "list"),
        F("relationship", "Commercial relationship", "enum", options=("none", "affiliate", "sponsored", "campaign"),
          list_column=True),
        F("verified", "Verified", "bool", list_column=True),
        F("notes", "Notes", "longtext"),
    ),
    actions=COMMON_ACTIONS + (
        _A("verify", "Verify", None, (), effect="verify"),
        _A("unverify", "Unverify", None, (), effect="unverify"),
    ),
))

_register(Resource(
    name="video_sources", label="Video sources", group="Video & Social", prefix="vsr",
    permission="content", name_field="name", initial_status="DISABLED", statuses=LIFECYCLE,
    description="Where videos come from. API providers need credentials in Integrations; manual / embed sources "
                "work without them.",
    fields=(
        F("name", "Name", required=True, list_column=True),
        F("platform", "Platform", "enum", options=PLATFORMS, required=True, list_column=True, filter=True),
        F("provider", "Provider", "enum", options=("api", "embed", "manual"), list_column=True),
        F("channel_url", "Channel / profile URL", "url"),
        F("creator_id", "Creator", "ref", ref="creators"),
        F("category", "Category", filter=True),
        F("language", "Language"),
        F("location", "Location relevance"),
        F("priority", "Priority", "int", min=0, max=100),
        F("relationship", "Relationship", "enum", options=RELATIONSHIPS),
    ),
    actions=COMMON_ACTIONS,
))

_register(Resource(
    name="videos", label="Videos", group="Video & Social", prefix="vid",
    permission="content", initial_status="PENDING_REVIEW", flag="results.videos",
    statuses=("DRAFT", "PENDING_REVIEW", "SCHEDULED", "ACTIVE", "PAUSED", "REJECTED", "EXPIRED", "DISABLED"),
    description="Approved (ACTIVE) videos join search results when their keywords / category / products match. "
                "Sponsored and affiliate videos are always disclosed.",
    fields=(
        F("title", "Title", required=True, list_column=True),
        F("platform", "Platform", "enum", options=PLATFORMS, required=True, list_column=True, filter=True),
        F("url", "Video URL", "url", required=True),
        F("thumbnail_url", "Thumbnail URL", "url"),
        F("duration", "Duration (mm:ss)"),
        F("language", "Language", filter=True),
        F("video_type", "Type", "enum", options=VIDEO_TYPES, list_column=True, filter=True),
        F("description", "Description", "longtext"),
        F("keywords", "Keywords", "list", filter=True),
        F("categories", "Categories", "list", filter=True),
        F("products", "Related products", "list"),
        F("services", "Related services", "list"),
        F("location", "Location relevance"),
        F("creator_id", "Creator", "ref", ref="creators", list_column=True),
        F("merchant_ref", "Merchant / seller (user ref)", "ref"),
        F("provider_ref", "Service provider (user ref)", "ref"),
        F("source_id", "Source", "ref", ref="video_sources"),
        F("source_ref", "Discovered as (web video reference yt_/wv_)"),
        F("relationship", "Relationship", "enum", options=RELATIONSHIPS, required=True, list_column=True,
          filter=True),
        F("affiliate_link_id", "Affiliate link", "ref", ref="affiliate_links"),
        F("store_item_id", "Store item (Staff Workspace item id)"),
        F("buy_url", "Buy link shown under the video", "url"),
        F("buy_title", "Buy card title"),
        F("buy_price", "Buy card price"),
        F("description_te", "Description (Telugu)", "longtext"),
        F("description_ta", "Description (Tamil)", "longtext"),
        F("translations", "Machine translations, saved once per language (JSON)", "longtext"),
        F("campaign_id", "Sponsored campaign id", "ref"),
        F("transcript", "Transcript / captions (only if legitimately provided)", "longtext"),
        F("featured", "Featured", "bool", list_column=True),
        F("start_at", "Show from", "date"),
        F("end_at", "Show until", "date"),
    ),
    actions=(
        _A("approve", "Approve", "ACTIVE", ("PENDING_REVIEW",)),
        _A("reject", "Reject", "REJECTED", ("PENDING_REVIEW",), confirm=True),
        _A("schedule", "Schedule", "SCHEDULED", ("PENDING_REVIEW", "PAUSED"), effect="schedule"),
        _A("pause", "Pause", "PAUSED", ("ACTIVE", "SCHEDULED")),
        _A("resume", "Resume", "ACTIVE", ("PAUSED",)),
        _A("disable", "Disable", "DISABLED", (), confirm=True),
        _A("enable", "Enable", "ACTIVE", ("DISABLED",)),
        _A("feature", "Feature", None, (), effect="feature"),
        _A("unfeature", "Unfeature", None, (), effect="unfeature"),
    ),
))

_register(Resource(
    name="reviews", label="Reviews", group="Video & Social", prefix="rev",
    permission="content", name_field="subject_name", initial_status="PENDING_REVIEW",
    statuses=("PENDING_REVIEW", "ACTIVE", "REJECTED", "DISABLED"),
    description="Written, rating, video and creator reviews with their source. Promotional content is never "
                "labelled an independent review.",
    fields=(
        F("subject_name", "Product / service / business", required=True, list_column=True),
        F("subject_type", "Subject", "enum", options=("product", "service", "merchant"), required=True,
          list_column=True, filter=True),
        F("subject_ref", "Subject reference", "ref"),
        F("rating", "Rating (1-5)", "number", min=1, max=5, list_column=True),
        F("text", "Review", "longtext"),
        F("review_kind", "Kind", "enum", options=("written", "rating", "video", "creator"), required=True,
          filter=True),
        F("author_type", "Author", "enum", options=("user", "creator", "merchant", "expert"), required=True,
          list_column=True, filter=True),
        F("relationship", "Relationship", "enum", options=("independent", "sponsored", "affiliate", "merchant"),
          required=True, list_column=True, filter=True),
        F("source", "Source (askodox / youtube / ...)"),
        F("source_url", "Source URL", "url"),
        F("video_id", "Video", "ref", ref="videos"),
        F("keywords", "Keywords", "list"),
        F("merchant_response", "Merchant response", "longtext"),
    ),
    actions=(
        _A("approve", "Approve", "ACTIVE", ("PENDING_REVIEW",)),
        _A("reject", "Reject", "REJECTED", ("PENDING_REVIEW",), confirm=True),
        _A("disable", "Disable", "DISABLED", ("ACTIVE",), confirm=True),
        _A("enable", "Enable", "ACTIVE", ("DISABLED",)),
    ),
))

_register(Resource(
    name="notification_templates", label="Notification templates", group="Notifications", prefix="ntp",
    permission="notifications", name_field="key", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="Message text per channel / type / language. {placeholders} are filled from the event.",
    fields=(
        F("key", "Template key", required=True, list_column=True),
        F("channel", "Channel", "enum", options=NOTIFICATION_CHANNELS, required=True, list_column=True,
          filter=True),
        F("type", "Type", "enum", options=NOTIFICATION_TYPES, required=True, list_column=True, filter=True),
        F("language", "Language", list_column=True),
        F("title", "Title", required=True),
        F("body", "Body", "longtext", required=True),
    ),
    actions=(
        _A("enable", "Enable", "ACTIVE", ("DISABLED",)),
        _A("disable", "Disable", "DISABLED", ("ACTIVE",), confirm=True),
        _A("preview", "Preview", None, (), manage=False, effect="preview"),
    ),
))

_register(Resource(
    name="notification_rules", label="Notification rules", group="Notifications", prefix="nrl",
    permission="notifications", name_field="name", initial_status="DISABLED", statuses=("ACTIVE", "DISABLED"),
    fields=(
        F("name", "Rule name", required=True, list_column=True),
        F("event", "When this event happens", required=True, list_column=True),
        F("template_key", "Template key", required=True, list_column=True),
        F("channels", "Channels", "list", options=NOTIFICATION_CHANNELS, list_column=True),
        F("throttle_minutes", "At most once per (minutes)", "int", min=0, max=10080),
    ),
    actions=(
        _A("enable", "Enable", "ACTIVE", ("DISABLED",)),
        _A("disable", "Disable", "DISABLED", ("ACTIVE",), confirm=True),
    ),
))

_register(Resource(
    name="subscription_promos", label="Subscription promotions", group="Subscriptions", prefix="spr",
    permission="growth", initial_status="DRAFT", statuses=LIFECYCLE,
    description="Coupons, waivers, free periods, special-day offers, promotional credit and usage benefits for "
                "plans (prices stay editable in Plans).",
    fields=(
        F("title", "Title", required=True, list_column=True),
        F("kind", "Kind", "enum", required=True, list_column=True, filter=True,
          options=("coupon", "waiver", "free_period", "special_day", "promo_credit", "usage_benefit")),
        F("plan_code", "Plan code", list_column=True),
        F("code", "Promo code"),
        F("value", "Value (₹ / % / credit)", "number", min=0),
        F("days", "Free days", "int", min=0, max=3650),
        F("max_uses", "Maximum uses", "int", min=1),
        *VALIDITY,
    ),
    actions=COMMON_ACTIONS,
))

TERMINAL = {"REJECTED", "EXPIRED"}


class UnknownResource(SchemaError, KeyError):
    pass


_register(Resource(
    name="promotion_campaigns", label="Targeted promotions", group="Notifications", prefix="prm",
    permission="notifications", name_field="title", initial_status="DRAFT", statuses=LIFECYCLE, four_eyes=True,
    flag="notifications.promotions",
    description="Targeted in-app cards and (with the customer's opt-in) push / SMS / WhatsApp / e-mail. "
                "Audience from ASKODOX data only, frequency-capped, reviewed by a second person before it runs. "
                "Compact / quarter / half-screen cards only -- never full-screen.",
    fields=(
        F("title", "Title", required=True, list_column=True),
        F("body", "Message", "longtext", required=True),
        F("size", "Card size", "enum", options=("compact", "quarter", "half"), required=True, list_column=True),
        F("image_url", "Small image (https)", "url"),
        F("cta_label", "Button label"),
        F("deep_link", "Button opens (app link or https)", "deeplink"),
        F("channels", "Channels", "list", options=NOTIFICATION_CHANNELS, required=True, list_column=True),
        F("pricing", "Pricing", "enum", options=("free", "paid", "promo_credit", "subscription", "custom"),
          required=True, list_column=True, filter=True),
        F("price", "Price (₹)", "number", min=0, max=10000000),
        F("advertiser", "Advertiser / merchant"),
        F("sponsored", "Sponsored (shows a 'Sponsored' label)", "bool"),
        F("audience", "Audience", "enum", options=("all", "users", "roles", "party_a", "party_b"), required=True,
          filter=True),
        F("user_refs", "User references (u_...)", "list"),
        F("roles", "Roles", "list", options=("buyers", "sellers", "service_providers", "job_seekers",
                                              "delivery_ride")),
        F("categories", "Categories", "list"),
        F("intents", "Intents", "list", options=("buy", "sell", "hire", "work", "rent", "book", "service",
                                                  "deliver", "ride")),
        F("interests", "Interests (keywords)", "list"),
        F("town", "Town / city"),
        F("district", "District"),
        F("pincode", "PIN code"),
        F("state", "State"),
        F("country", "Country"),
        F("latitude", "Centre latitude", "number", min=-90, max=90),
        F("longitude", "Centre longitude", "number", min=-180, max=180),
        F("radius_km", "Radius (km)", "number", min=0.1, max=500),
        F("schedule", "Schedule", "enum", required=True, list_column=True,
          options=("immediate", "one_time", "hourly", "daily", "weekly", "monthly", "yearly", "custom")),
        F("start_at", "Start", "date", list_column=True),
        F("end_at", "End", "date"),
        F("interval_hours", "Custom interval (hours)", "int", min=1, max=8760),
        F("cap_per_user_day", "Max per user per day", "int", min=1, max=5),
        F("cap_per_user_week", "Max per user per week", "int", min=1, max=20),
        F("max_sends", "Stop after this many messages", "int", min=1, max=10000000),
    ),
    actions=(
        _A("submit", "Submit for review", "PENDING_REVIEW", ("DRAFT", "REJECTED")),
        _A("approve", "Approve", "ACTIVE", ("PENDING_REVIEW",), perm="approve"),
        _A("reject", "Reject", "REJECTED", ("PENDING_REVIEW",), confirm=True, perm="approve"),
        _A("pause", "Pause", "PAUSED", ("ACTIVE",)),
        _A("resume", "Resume", "ACTIVE", ("PAUSED",)),
        _A("disable", "Stop", "DISABLED", (), confirm=True),
        _A("estimate", "Estimate audience", effect="promo_estimate", manage=False),
        _A("preview", "Preview card", effect="promo_preview", manage=False),
        _A("send_now", "Send due messages now", effect="promo_run", confirm=True),
    ),
))


# --- Owner OS configuration (staging round) --------------------------------
ENABLE_DISABLE = (
    _A("enable", "Enable", "ACTIVE", ("DISABLED",)),
    _A("disable", "Disable", "DISABLED", ("ACTIVE",), confirm=True),
)
USER_ROLES = ("buyer", "seller", "service_provider", "job_seeker", "employer", "delivery_partner", "driver",
              "creator", "any")
PRIORITY_TYPES = ("nearby_request", "opportunity", "offer", "lead", "job", "delivery", "campaign")

_register(Resource(
    name="referral_credit_rules", label="Referral credit rules", group="Growth", prefix="rcr",
    permission="growth", name_field="name", initial_status="DISABLED", statuses=("ACTIVE", "DISABLED"),
    description="Referrals earn ASKODOX Priority Notification Credits (not cash). Every number here is "
                "configurable; the ACTIVE rule with the highest priority applies. Staging defaults are for testing.",
    fields=(
        F("name", "Rule name", required=True, list_column=True),
        F("priority", "Priority (higher wins)", "int", min=0, max=1000),
        F("referrals_required", "Referrals required per award", "int", required=True, min=1, max=1000,
          list_column=True),
        F("credits_awarded", "Credits per award", "int", required=True, min=0, max=100000, list_column=True),
        F("bonus_slabs", "Bonus slabs", "json",
          help='{"<referrals>": <extra credits>}, e.g. {"5": 5, "10": 10}: extra credits when the referrer '
               'reaches that many registered referrals.'),
        F("expiry_days", "Credits expire after (days, 0 = never)", "int", min=0, max=3650, list_column=True),
        F("max_balance", "Maximum balance (0 = no cap)", "int", min=0, max=1000000),
        F("eligible_roles", "Eligible referrer roles", "list", options=USER_ROLES),
        F("eligible_notification_types", "Credits can boost", "list", options=PRIORITY_TYPES),
        F("daily_limit", "Max credits earned per day (0 = none)", "int", min=0, max=100000),
        F("monthly_limit", "Max credits earned per month (0 = none)", "int", min=0, max=1000000),
        F("spend_daily_limit", "Max priority sends per user per day (0 = none)", "int", min=0, max=1000),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="greeting_templates", label="Greetings & conversation texts", group="Conversation", prefix="grt",
    permission="content", name_field="text", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="Chosen automatically from the user's local time, language and context. Language is any "
                "BCP-47 tag (e.g. en, te, hi, ta, es, ar, fr-CA); blank = fallback for every language. "
                "{name} is replaced by the user's first name when known. Several texts per kind rotate so "
                "the same greeting is not repeated.",
    fields=(
        F("kind", "Kind", "enum", required=True, list_column=True, filter=True,
          options=("morning", "afternoon", "evening", "night", "returning", "signoff", "signoff_night",
                   "role_switch", "no_result",
                   "fallback")),
        F("language", "Language (BCP-47, blank = any)", list_column=True, filter=True),
        F("text", "Text", "longtext", required=True, list_column=True),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="email_roles", label="Domain & e-mail roles", group="Setup", prefix="eml",
    permission="integrations", name_field="role", initial_status="DISABLED", statuses=("ACTIVE", "DISABLED"),
    description="Which address serves each purpose and how (forwarding such as Namecheap, a mailbox, or "
                "send-only through a mail provider). Nothing here buys or creates a mailbox; passwords/API keys "
                "stay in Integrations.",
    fields=(
        F("role", "Purpose", "enum", required=True, list_column=True, filter=True,
          options=("support", "admin", "partners", "notifications", "no_reply", "security", "billing", "other")),
        F("address", "Address (e.g. support@your-domain)", required=True, list_column=True),
        F("mode", "Mode", "enum", required=True, list_column=True,
          options=("forwarding", "mailbox", "send_only", "not_configured")),
        F("forwards_to", "Forwards to (owner inbox)"),
        F("needs_inbound", "Must receive mail", "bool"),
        F("needs_outbound", "ASKODOX sends from it", "bool"),
        F("verified_on", "Last verified (test mail received)", "date", list_column=True),
        F("notes", "Notes (DNS: MX / SPF / DKIM / DMARC status)", "longtext"),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="delivery_partners", label="Delivery partners", group="Delivery", prefix="dlp",
    permission="delivery", name_field="name", initial_status="PENDING_REVIEW", statuses=LIFECYCLE,
    four_eyes=True,
    description="Party B for delivery requests: ASKODOX-registered independent partners/drivers and external "
                "logistics partners (connected later through Integrations). Matching uses service type, "
                "availability and distance -- never one hard-wired provider.",
    fields=(
        F("name", "Name", required=True, list_column=True),
        F("kind", "Kind", "enum", required=True, list_column=True, filter=True,
          options=("independent", "external")),
        F("user_ref", "ASKODOX user (u_...) for independents"),
        F("integration_key", "Integration key (external partners)"),
        F("services", "Services", "list", required=True, list_column=True,
          options=("food", "grocery", "parcel", "product", "pickup_drop", "documents", "other", "ride_taxi",
                   "ride_auto", "ride_bike", "ride_outstation", "ride_airport", "driver_only",
                   "goods_mini_truck", "goods_tempo", "goods_lorry", "packers_movers", "courier_intercity",
                   "cold_chain", "home_service", "medical", "local_delivery")),
        F("trades", "Works at home (which)", "list", options=("ac_fridge", "electrician", "plumber", "carpenter", "painter", "cleaning", "appliances", "phone_computer",
                                                              "mason", "beauty", "care", "cook", "other"),
          help="Only for home service: empty = asked for every work."),
        F("vehicle", "Vehicle", "enum", options=("walk", "bicycle", "two_wheeler", "three_wheeler", "car",
                                                  "van", "truck", "any")),
        F("fleet_size", "Fleet: vehicles", "int", min=0, max=10000,
          help="Fleet / enterprise operators: how many vehicles; drivers are added as their own partners."),
        F("capacity_kg", "Load capacity (kg)", "number", min=0, max=100000),
        F("vehicle_number", "Vehicle number"),
        F("licence_last4", "Licence number (last 4 digits only)", help="Documents are checked in person and never uploaded or stored."),
        F("phone_masked", "Phone (masked)"),
        F("review_note", "Correction asked by reviewer"),
        F("town", "Town / city", filter=True, list_column=True),
        F("country", "Country"),
        F("latitude", "Base latitude", "number", min=-90, max=90),
        F("longitude", "Base longitude", "number", min=-180, max=180),
        F("radius_km", "Serves within (km)", "number", min=0.1, max=500),
        F("available", "Available now", "bool", list_column=True),
        F("verified", "Identity / licence verified", "bool"),
        F("rc_last4", "Vehicle RC (last 4 characters only)"),
        F("docs_checked", "Documents checked in person", "list",
          options=("driving_licence", "vehicle_rc", "insurance", "id_proof", "fitness_certificate"),
          help="Tick only what a staff member saw in person. Motor vehicles need licence + RC + insurance; "
               "others need an ID proof. A partner can go online only when the required ones are ticked."),
        F("docs_note", "Document check note (no numbers)"),
    ),
    actions=(
        _A("submit", "Submit for review", "PENDING_REVIEW", ("DRAFT", "REJECTED")),
        _A("approve", "Approve", "ACTIVE", ("PENDING_REVIEW",), perm="approve"),
        _A("reject", "Reject", "REJECTED", ("PENDING_REVIEW",), confirm=True, perm="approve"),
        _A("pause", "Suspend", "PAUSED", ("ACTIVE",), confirm=True),
        _A("resume", "Reinstate", "ACTIVE", ("PAUSED",)),
        _A("request_correction", "Request correction", "DRAFT", ("PENDING_REVIEW",), perm="approve"),
        _A("disable", "Disable", "DISABLED", ("ACTIVE", "PAUSED", "PENDING_REVIEW"), confirm=True, perm="approve"),
    ),
))

_register(Resource(
    name="mobility_services", label="Mobility services & fares", group="Delivery", prefix="mob",
    permission="delivery", name_field="name", initial_status="ACTIVE", statuses=LIFECYCLE,
    description="Which ride / delivery services ASKODOX offers and their configured rate. A fare estimate is "
                "shown ONLY from an ACTIVE row here; a DISABLED row switches the service off. No row = the "
                "service is offered without an estimate (the partner states the fare).",
    fields=(
        F("name", "Name", required=True, list_column=True),
        F("kind", "Service", "enum", required=True, list_column=True, filter=True,
          options=("parcel", "food", "grocery", "product", "pickup_drop", "documents", "local_delivery", "other",
                   "ride_taxi", "ride_auto", "ride_bike", "ride_outstation", "ride_airport", "driver_only",
                   "goods_mini_truck", "goods_tempo", "goods_lorry", "packers_movers", "courier_intercity",
                   "cold_chain", "home_service")),
        F("town", "Town / city (blank = everywhere)", filter=True, list_column=True),
        F("pricing_model", "Pricing model", "enum",
          options=("base_plus_distance", "fixed", "per_km", "per_kg", "per_hour", "per_stop", "quotation"),
          help="quotation = no estimate; offered partners send quotes and the customer accepts one."),
        F("base_fare", "Base fare (INR)", "number", min=0, max=100000),
        F("per_km", "Per km (INR)", "number", min=0, max=10000),
        F("per_kg", "Per kg (INR)", "number", min=0, max=10000),
        F("per_hour", "Per hour (INR)", "number", min=0, max=100000),
        F("per_stop", "Per extra stop (INR)", "number", min=0, max=100000),
        F("fixed_fare", "Fixed fare (INR)", "number", min=0, max=1000000),
        F("minimum_fare", "Minimum fare (INR)", "number", min=0, max=100000),
    ),
    actions=COMMON_ACTIONS,
))

CAPABILITY_OPTIONS = ("search", "compare", "request", "order", "book", "quote", "pre_order", "request_delivery",
                      "request_ride", "carpool", "join_as_partner", "list_item", "apply_job", "post_job",
                      "upload_video", "ask_video", "advice", "contact_after_accept")

QA_STATUSES = ("OPEN", "NOT TESTED", "CODE READY", "STAGING VERIFIED", "PHONE VERIFIED", "LIVE VERIFIED")

_register(Resource(
    name="qa_checks", label="Phone-test / QA center", group="Setup", prefix="qac",
    permission="qa", name_field="title", initial_status="OPEN", statuses=QA_STATUSES,
    description="Every phone-test finding with its evidence. A finding moves to PHONE VERIFIED only with an "
                "evidence link / note from a real phone test.",
    fields=(
        F("title", "Finding / check", required=True, list_column=True),
        F("area", "Area", filter=True, list_column=True),
        F("build", "Build tested", list_column=True),
        F("result", "What happened", "longtext"),
        F("evidence", "Evidence (link or note)", "longtext"),
        F("tested_on", "Tested on", "date", list_column=True),
    ),
    actions=tuple(_A(s.lower().replace(" ", "_"), "Mark " + s, s, ()) for s in QA_STATUSES),
))

# ----------------------------------------------- advisor / demand / auto --
# Configuration that used to need code changes: the Universal Advisor's
# category questions, demand-alert rules for sellers, business auto-response
# rules and bounded platform settings. One generic engine (this schema) gives
# them create / edit / enable / disable / archive / history / CSV export.

ADVISOR_FIELDS = ("budget", "brand", "usage", "size", "quantity", "condition", "model", "variant", "timing",
                  "location", "quality", "material", "capacity", "duration", "guests", "travel_dates",
                  "experience", "property_type", "income", "coverage", "requirement", "goal", "other")
ANSWER_TYPES = ("text", "number", "money", "choice", "multi_choice", "yes_no", "date")

def _flag_keys() -> tuple:
    from app.repositories.command_center_repository import FEATURE_FLAGS

    return tuple(FEATURE_FLAGS)


ROLLOUT_PLATFORMS = ("android", "ios", "web", "admin")

_register(Resource(
    name="prohibited_terms", label="Prohibited listing terms", group="Moderation", prefix="prt",
    permission="catalog", name_field="term", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="Listings mentioning an ACTIVE term are refused with the reason (weapons, drugs, counterfeit, "
                "wildlife, identity documents...). Whole-word match, case-insensitive.",
    fields=(
        F("term", "Term", required=True, list_column=True),
        F("why", "Why it is prohibited", list_column=True),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="listing_reviews", label="Listing reviews", group="Moderation", prefix="lrv",
    permission="catalog", name_field="subject", initial_status="PENDING_REVIEW",
    statuses=("PENDING_REVIEW", "APPROVED", "REJECTED"),
    description="Listings held back by the spam / abuse check (contact details or links in the text, one contact "
                "number listing from several accounts). Approve makes the listing searchable; reject keeps it hidden.",
    fields=(
        F("product_id", "Listing id", "int", required=True, list_column=True),
        F("seller_ref", "Seller", list_column=True),
        F("subject", "Listing", required=True, list_column=True),
        F("reasons", "Why it was held", "list"),
        F("note", "Reviewer note", "longtext"),
    ),
    actions=(
        _A("approve", "Approve (make searchable)", "APPROVED", ("PENDING_REVIEW", "REJECTED"),
           effect="listing_approve"),
        _A("reject", "Reject (keep hidden)", "REJECTED", ("PENDING_REVIEW", "APPROVED"), confirm=True,
           effect="listing_reject"),
    ),
))

_register(Resource(
    name="social_dm_accounts", label="Social auto-DM accounts", group="Conversation", prefix="sda",
    permission="autoresponse", name_field="name", initial_status="PENDING_VERIFICATION",
    statuses=("PENDING_VERIFICATION", "ACTIVE", "DISABLED"),
    description="Links a business's Facebook Page / Instagram account to its ASKODOX auto-response rule. Activate "
                "only after checking the business owns the account. The Page access token is set separately "
                "(Social auto-DM view, write-only, encrypted). Replies reach Meta only when Integrations -> Meta "
                "messaging is verified (LIVE); in mock mode they are recorded, never sent. EXTERNAL SETUP "
                "REQUIRED: Meta App Review + the business connecting its Page.",
    fields=(
        F("name", "Name", required=True, list_column=True),
        F("channel", "Channel", "enum", options=("facebook", "instagram"), required=True, list_column=True,
          filter=True),
        F("account_id", "Page id / Instagram account id", required=True, list_column=True),
        F("business_ref", "Business (seller user id)", required=True, list_column=True, filter=True),
        F("verified_how", "How ownership was checked", "longtext"),
    ),
    actions=(
        _A("activate", "Activate (ownership checked)", "ACTIVE", ("PENDING_VERIFICATION", "DISABLED")),
        _A("disable", "Disable", "DISABLED", ("PENDING_VERIFICATION", "ACTIVE"), confirm=True),
    ),
))

# --- Universal Sources / Staff Workspace / Early Access ------------------
from app.services.universal_sources import (  # noqa: E402
    CARD_FIELDS as _SRC_CARD_FIELDS,
    CONNECTORS as _SRC_CONNECTORS,
    FEED_FORMATS as _SRC_FEED_FORMATS,
    MONETIZATION as _SRC_MONETIZATION,
    SOURCE_TYPES as _SRC_TYPES,
)

_register(Resource(
    name="sources", label="Sources", group="Catalog", prefix="src",
    permission="sources", name_field="name", initial_status="DISABLED", statuses=("ACTIVE", "DISABLED"),
    description="Any web / marketplace / feed / API source -- no app update per source. Connector: manual "
                "(staff paste links), feed (approved JSON/CSV feed synced into the item store -- works without "
                "web search), json_search (approved JSON search endpoint called live), site_search (organic rows "
                "from this domain via web search), api (official API adapter). Only official APIs, feeds, approved "
                "endpoints or a page's own metadata are used -- never scraping. A failing source is skipped and "
                "shown in its health; it never breaks results. Amazon / Flipkart / Meesho / Wishlink organic and "
                "monetization switches stay in Affiliate sources.",
    fields=(
        F("name", "Source name", required=True, list_column=True),
        F("domains", "Domains (e.g. example.com)", "list", list_column=True),
        F("logo_url", "Logo URL", "url"),
        F("source_type", "Source type", "enum", options=_SRC_TYPES, required=True, list_column=True, filter=True),
        F("sectors", "Categories / sectors (blank = all)", "list"),
        F("countries", "Countries (ISO, blank = all)", "list"),
        F("states", "States (blank = all)", "list"),
        F("cities", "Cities (blank = all)", "list"),
        F("pincodes", "Pincodes (blank = all)", "list"),
        F("priority", "Priority (higher first)", "int", min=0, max=1000, list_column=True),
        F("monetization", "Monetization", "enum", options=_SRC_MONETIZATION, list_column=True),
        F("connector", "Connector mode", "enum", options=_SRC_CONNECTORS, required=True, list_column=True,
          filter=True),
        F("search_url_template", "JSON search URL template ({q} {city} {category})", "text",
          help="json_search only; must be an approved https endpoint."),
        F("feed_url", "Feed URL (https)", "url"),
        F("feed_format", "Feed format", "enum", options=_SRC_FEED_FORMATS),
        F("field_map", "Field mapping", "json",
          help='{"items": "data.products", "title": "name", "url": "link", "price": "price.value", '
               '"image": "img", "stock": "availability"} -- blank uses common names.'),
        F("affiliate_link_template", "Affiliate deep-link template ({url})", "text",
          help="Used only when monetization = affiliate AND commission = ACTIVE."),
        F("commission_status", "Commission status", "enum", options=("unknown", "active", "inactive")),
        F("stock_behaviour", "Out-of-stock behaviour", "enum", options=("hide", "show_labelled")),
        F("card_fields", "Card fields to show", "list", options=_SRC_CARD_FIELDS),
        F("auto_publish", "Feed items go live without review", "bool"),
        F("max_results", "Max results per search", "int", min=1, max=10),
        F("product_path", "Product page pattern (site_search)", "text",
          help="Regex part of ONE product's page on this store, e.g. /p/\\d+ -- its search pages are never shown."),
        F("notes", "Notes (terms, contact, approval reference)", "longtext"),
    ),
    actions=(
        _A("enable", "Enable", "ACTIVE", ("DISABLED",)),
        _A("disable", "Disable", "DISABLED", ("ACTIVE",), confirm=True),
    ),
))

_RESULT_SECTIONS = ("local", "ondc", "deals", "online", "affiliate", "partner", "content", "videos", "shorts",
                    "jobs", "sponsored")

_register(Resource(
    name="result_orchestration", label="Result order", group="Catalog", prefix="ro",
    permission="sources", name_field="name", initial_status="DISABLED", statuses=("ACTIVE", "DISABLED"),
    description="The ONE result contract's section order and per-section limits for every client (app, web "
                "chat). Sections are additive: changing the order never removes a section, a failing source "
                "only empties its own section, and sections not listed keep the built-in order after the "
                "listed ones. Only the first ACTIVE record is used. Diagnostics: Result diagnostics view.",
    fields=(
        F("name", "Name", required=True, list_column=True),
        F("section_order", "Section order (first = top)", "list", options=_RESULT_SECTIONS, list_column=True),
        F("section_limits", "Max rows per section", "json",
          help='{"online": 8, "videos": 6} -- blank / 0 = no limit. Hidden rows are counted in diagnostics.'),
        F("notes", "Notes", "longtext"),
    ),
    actions=(
        _A("enable", "Enable", "ACTIVE", ("DISABLED",)),
        _A("disable", "Disable", "DISABLED", ("ACTIVE",), confirm=True),
    ),
))

TASK_KINDS = ("demand_opportunity", "add_products", "review_items", "support", "content", "qa", "seller_call", "other")
STAFF_ROLES = ("affiliate_staff", "source_staff", "offers_staff", "content_staff", "video_staff",
               "seller_support", "customer_support", "demand_staff", "qa_staff", "supervisor", "admin", "any")

_register(Resource(
    name="staff_tasks", label="Staff tasks", group="Staff", prefix="tsk",
    permission="tasks", name_field="title", initial_status="OPEN",
    statuses=("OPEN", "IN_PROGRESS", "WAITING", "DONE", "CANCELLED"),
    description="Work for staff -- from demand opportunities (with the reason it was generated), support or "
                "admins. Assign to a staff member or a role; it appears in that person's Staff Workspace inbox.",
    fields=(
        F("title", "Task", required=True, list_column=True),
        F("kind", "Kind", "enum", options=TASK_KINDS, list_column=True, filter=True),
        F("why", "Why this task exists", "longtext"),
        F("expected_action", "What to do", "longtext"),
        F("priority", "Priority", "enum", options=("low", "normal", "high", "urgent"), list_column=True,
          filter=True),
        F("assignee_staff", "Assigned staff id", list_column=True, filter=True),
        F("assignee_role", "Assigned role", "enum", options=STAFF_ROLES, filter=True),
        F("region", "Region / city", filter=True),
        F("due_at", "Due / follow-up", "date", list_column=True),
        F("dedupe_key", "Dedupe key (one open task per key)"),
        F("evidence", "Demand evidence", "json"),
        F("result_note", "Outcome", "longtext"),
    ),
    actions=(
        _A("start", "Start", "IN_PROGRESS", ("OPEN", "WAITING")),
        _A("wait", "Waiting on someone", "WAITING", ("OPEN", "IN_PROGRESS")),
        _A("done", "Done", "DONE", ("OPEN", "IN_PROGRESS", "WAITING")),
        _A("cancel", "Cancel", "CANCELLED", ("OPEN", "IN_PROGRESS", "WAITING"), confirm=True),
        _A("reopen", "Reopen", "OPEN", ("DONE", "CANCELLED")),
    ),
))

ANSWER_CORRECTION_REASONS = ("wrong", "outdated", "not_helpful", "other")

_register(Resource(
    name="answer_corrections", label="Wrong answers & corrections", group="Customers", prefix="acr",
    permission="feedback", name_field="summary", initial_status="NEW",
    statuses=("NEW", "APPROVED", "REJECTED"),
    description="Self-correction (owner 2026-11-10): replies people marked wrong (the 'Wrong answer' button) or "
                "corrected in their next message. Write the right answer in 'Correct answer' and Approve: from then "
                "on the AI follows it for the same question. Question and reply are masked; never who asked.",
    fields=(
        F("summary", "Summary", required=True, list_column=True),
        F("reason", "Reason", "enum", options=ANSWER_CORRECTION_REASONS, list_column=True, filter=True),
        F("source", "How it was caught", "enum", options=("button", "typed", "agent", "checker"), list_column=True, filter=True),
        F("scope", "Applies to (question = this question only; everyone = a general rule in every answer)", "enum",
          options=("question", "everyone"), list_column=True, filter=True),
        F("question", "User's question (masked)", "longtext"),
        F("answer", "ASKODOX reply (masked)", "longtext"),
        F("note", "What the user said (masked)", "longtext"),
        F("corrected", "Correct answer (staff) -- the AI follows this after Approve", "longtext"),
        F("agent_draft", "AI draft of the correct answer (check it, then copy into Correct answer)", "longtext"),
        F("agent_seen", "Read by the night agent"),
        F("language", "Language", filter=True),
        F("user_ref", "User (hashed)"),
    ),
    actions=(
        _A("approve", "Approve -- AI learns it", "APPROVED", ("NEW", "REJECTED"), perm="edit"),
        _A("reject", "Reject (the reply was fine)", "REJECTED", ("NEW", "APPROVED"), confirm=True, perm="edit"),
        _A("reopen", "Reopen", "NEW", ("APPROVED", "REJECTED"), perm="edit"),
    ),
))

_register(Resource(
    name="interview_lessons", label="Interview lessons (shared with the next people)", group="Customers",
    prefix="ilq", permission="feedback", name_field="summary", initial_status="SHARED",
    statuses=("SHARED", "BLOCKED"),
    description="Owner 2026-12-07: what people raised in the sign-up interview beyond the usual questions (a need, a "
                "question, 'anything else') -- written by the AI as a GENERAL question + answer for that kind of "
                "business, so the next person of the same kind is asked / answered it. Never who said it; masked. "
                "SHARED = used in the next interviews; Block anything wrong or odd.",
    fields=(
        F("summary", "Question (short)", required=True, list_column=True),
        F("kind", "For (Business Kit key, or me = personal side)", list_column=True, filter=True),
        F("question", "Question", "longtext"),
        F("answer", "Answer / way out", "longtext"),
        F("action", "ASKODOX page key that solves it", list_column=True),
        F("users", "People who raised it", "int", list_column=True),
        F("key", "Match key (do not edit)"),
        F("user_refs", "People (hashed, do not edit)", "longtext"),
        F("language", "Language", filter=True),
    ),
    actions=(
        _A("block", "Block -- never use it", "BLOCKED", ("SHARED",), confirm=True, perm="edit"),
        _A("share", "Share again", "SHARED", ("BLOCKED",), perm="edit"),
    ),
))

FEEDBACK_KINDS = ("bug", "wrong_result", "idea", "praise", "other")

_register(Resource(
    name="feedback_reports", label="Feedback & problem reports", group="Customers", prefix="fbk",
    permission="feedback", name_field="summary", initial_status="NEW",
    statuses=("NEW", "TRIAGED", "IN_PROGRESS", "RESOLVED", "WONT_FIX"),
    description="Reports from the app / web (Early Access). Text is masked (phone, email, OTP, card, Aadhaar, "
                "PAN) before it is stored; diagnostics are only kept when the user agreed.",
    fields=(
        F("summary", "Summary", required=True, list_column=True),
        F("kind", "Kind", "enum", options=FEEDBACK_KINDS, list_column=True, filter=True),
        F("feature", "Feature / screen", list_column=True, filter=True),
        F("message", "Message (masked)", "longtext"),
        F("app_version", "App version", list_column=True, filter=True),
        F("platform", "Platform", filter=True),
        F("user_ref", "User (hashed)"),
        F("early_access", "Early Access user", "bool", filter=True),
        F("diagnostics", "Diagnostics (with consent)", "json"),
        F("staff_note", "Staff note", "longtext"),
    ),
    actions=(
        _A("triage", "Triage", "TRIAGED", ("NEW",), perm="edit"),
        _A("start", "Working on it", "IN_PROGRESS", ("NEW", "TRIAGED"), perm="edit"),
        _A("resolve", "Resolved", "RESOLVED", ("NEW", "TRIAGED", "IN_PROGRESS"), perm="edit"),
        _A("wont_fix", "Won't fix", "WONT_FIX", ("NEW", "TRIAGED", "IN_PROGRESS"), confirm=True),
        _A("reopen", "Reopen", "NEW", ("RESOLVED", "WONT_FIX"), perm="edit"),
    ),
))

_register(Resource(
    name="early_access", label="Early Access programme", group="Configuration", prefix="eap",
    permission="early_access", name_field="name", initial_status="DISABLED", statuses=("ACTIVE", "DISABLED"),
    description="Early Access / public testing. The ACTIVE programme decides who sees the Early Access label, "
                "free trial rules and the feedback prompt -- no app update needed. Blank lists = everyone.",
    fields=(
        F("name", "Name", required=True, list_column=True),
        F("label", "Label shown in the app", list_column=True),
        F("start_at", "Start", "date", list_column=True),
        F("end_at", "End", "date", list_column=True),
        F("eligible_percent", "Eligible people (%)", "int", min=0, max=100, list_column=True),
        F("regions", "Regions / cities (blank = all)", "list"),
        F("roles", "Roles (blank = all)", "list", options=("guest", "buyer", "seller", "staff")),
        F("include_users", "Always include (app user ids)", "list"),
        F("free_trial", "Free trial (no payment collected)", "bool"),
        F("trial_days", "Trial length (days, 0 = whole programme)", "int", min=0, max=3650),
        F("feedback_prompt", "Show 'Report a problem' prompt", "bool"),
        F("features", "Early Access features (flag keys)", "list"),
        F("consent_text", "Diagnostics consent text", "longtext"),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="flag_rollouts", label="Feature flag targeting", group="Configuration", prefix="flr",
    permission="config", name_field="name", initial_status="DISABLED", statuses=("ACTIVE", "DISABLED"),
    description="Narrow a feature flag to some categories / sub-categories / roles / platforms / locations and a "
                "percentage of people. The global flag stays the master switch: OFF is off everywhere. With "
                "ACTIVE 'only for' rules the feature is on only where one matches; an ACTIVE 'never for' rule "
                "switches it off where it matches. Blank lists match everything. The percentage bucket is "
                "stable per person (same answer every time).",
    fields=(
        F("name", "Name", required=True, list_column=True),
        F("flag", "Feature flag", "enum", options=_flag_keys(), required=True, list_column=True, filter=True),
        F("effect", "Effect", "enum", options=("only_for", "never_for"), required=True, list_column=True),
        F("categories", "Categories (advisor category keys or detected categories)", "list"),
        F("subcategories", "Sub-categories", "list"),
        F("roles", "Roles", "list", options=("buyer", "seller", "service_provider", "job_seeker", "employer",
                                              "delivery_partner", "driver", "staff", "admin", "guest")),
        F("platforms", "Platforms", "list", options=ROLLOUT_PLATFORMS),
        F("locations", "Locations (city / area words)", "list"),
        F("percentage", "Percentage of people (0-100)", "int", min=0, max=100, list_column=True),
        F("notes", "Why", "longtext"),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="advisor_categories", label="Advisor categories", group="Advisor", prefix="adc",
    permission="advisor", name_field="label", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="Which details change the decision for each kind of need. A request is matched to a category "
                "from the AI-detected category first, then from the HEAD noun of what was asked ('car phone "
                "holder' -> holder -> accessories), then from any alias. Required fields hold final results until "
                "answered; optional fields are asked once. Questions come from 'Advisor questions' (this "
                "category's wording first, then the generic one for the field).",
    fields=(
        F("key", "Key (stable id)", required=True, list_column=True, filter=True,
          help="lower_case_id, e.g. footwear, hotel, loans. Questions use it as their category."),
        F("label", "Label", required=True, list_column=True),
        F("group", "Group", list_column=True, filter=True,
          help="ecommerce, grocery_food, travel, finance, health, education, jobs, real_estate, home_services, "
               "logistics, used, b2b, entertainment, saas, automobile ..."),
        F("aliases", "Matches (AI category names and nouns, any language)", "list", required=True),
        F("broad_aliases", "Too broad to act on (asks requirement / goal / type)", "list",
          help="e.g. doctor, repair, loan: 'requirement', 'goal' and 'property_type' count as already known "
               "when the request names something more specific (dentist, AC repair, home loan)."),
        F("required_fields", "Required before results (in order)", "list", options=ADVISOR_FIELDS),
        F("optional_fields", "Optional, asked once (in order)", "list", options=ADVISOR_FIELDS),
        F("high_stakes", "High-stakes (no guarantees; suggest a professional)", "bool", list_column=True),
        F("priority", "Priority when two categories match equally", "int", min=0, max=1000),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="taxonomy_nodes", label="Category hierarchy", group="Advisor", prefix="txn",
    permission="advisor", name_field="label", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="Universal domain -> category -> subcategory tree. A child inherits its parent's capabilities "
                "(actions ASKODOX may offer: request delivery, request ride, join as partner, order, book, "
                "compare ...) and attributes, and may add or remove some. Chat, voice, Profile and search all "
                "resolve requests through this one tree.",
    fields=(
        F("key", "Key (stable id)", required=True, list_column=True, filter=True),
        F("label", "Label", required=True, list_column=True),
        F("parent", "Parent key (blank = top-level domain)", list_column=True, filter=True),
        F("aliases", "Matches (any language)", "list", required=True),
        F("capabilities", "Adds capabilities", "list", options=CAPABILITY_OPTIONS),
        F("removes", "Removes inherited capabilities", "list", options=CAPABILITY_OPTIONS),
        F("attributes", "Decision attributes", "list"),
        F("mobility_kind", "Mobility service (for delivery / ride nodes)"),
        F("advisor_category", "Advisor category key"),
        F("high_stakes", "High-stakes", "bool"),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="role_verifications", label="Role verifications", group="Delivery", prefix="rvf",
    permission="delivery", name_field="role", initial_status="PENDING_REVIEW", statuses=LIFECYCLE,
    description="A person asks ASKODOX to verify one of their roles (seller, driver, restaurant, fleet ...). "
                "Documents are checked in person or by the official issuer -- never uploaded or stored here; "
                "only the last 4 characters of a reference are kept. Approve = verified badge for that role.",
    fields=(
        F("user_ref", "Person (reference)", required=True, list_column=True, filter=True),
        F("role", "Role", required=True, list_column=True, filter=True),
        F("business_name", "Business / display name", list_column=True),
        F("reference_kind", "Reference type", "enum",
          options=("gstin", "fssai", "driving_licence", "vehicle_rc", "trade_licence", "udyam", "other")),
        F("reference_last4", "Reference (last 4 only)"),
        F("note", "Applicant note", "longtext"),
        F("staff_note", "Staff note (how it was checked)", "longtext"),
    ),
    actions=COMMON_ACTIONS,
))

_register(Resource(
    name="catalog_templates", label="Catalogue templates", group="Advisor", prefix="ctl",
    permission="advisor", name_field="label_en", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="Ready-made seller catalogues and their category attributes (ONE data-driven engine). A "
                "template inherits every attribute of its parent (product_base / service_base or any other "
                "template) and may override one by using the same key. Attribute: {key, label {en, te, hi}, "
                "kind text|choice|number, options, required, multi, group, unit, min, max, depends_on {key, "
                "values}, filterable}. Items: categories [{key, name, items [{key, name, unit, sizes}]}]. "
                "Abstract templates are parents only. Disabling a template hides it from sellers.",
    fields=(
        F("key", "Key (stable id)", required=True, list_column=True, filter=True),
        F("label_en", "Name (English)", required=True, list_column=True),
        F("label_te", "Name (Telugu)"),
        F("label_hi", "Name (Hindi)"),
        F("parent", "Parent template key (inherits its attributes)", list_column=True, filter=True),
        F("category_tag", "Listing category tag", list_column=True),
        F("abstract", "Parent only (not offered to sellers)", "bool"),
        F("attributes", "Attributes", "json"),
        F("categories", "Item categories", "json"),
    ),
    actions=ENABLE_DISABLE,
))

# Keep equal to pos_store.TEMPLATES (tests/test_business_kit.py checks it).
POS_SHOP_KINDS = ("general", "kirana", "supermarket", "meat_fish", "restaurant", "pharmacy", "salon", "repair",
                  "wholesale", "clothing", "electronics", "jewellery", "bakery", "vegetables", "hardware", "stationery")

_register(Resource(
    name="work_types", label="Work types (workers)", group="Advisor", prefix="wkt",
    permission="advisor", name_field="label_en", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="Kinds of work people sign up for (delivery, driver, cook, security ...) and WHICH businesses need them: "
                "a worker's card goes to every GST / Udyam business of these Business Kit categories in the worker's "
                "area (manpower / HR agencies see every work type). Needs = the checklist suggested to the business "
                "(licence, RC, police verification ...). Home entry = the business is asked once before sending a "
                "person without police verification. Monthly posting = can be posted to a site for a month.",
    fields=(
        F("key", "Key (stable id)", required=True, list_column=True, filter=True, help="lower_case_id, e.g. car_driver"),
        F("label_en", "Name (English)", required=True, list_column=True),
        F("label_te", "Name (Telugu)", list_column=True),
        F("categories", "Business Kit categories that need it", "list", list_column=True),
        F("needs", "Suggested checklist (licence, rc, seats, police_verification ...)", "list"),
        F("home_entry", "Goes inside a home", "bool"),
        F("posting", "Monthly posting to a site", "bool"),
        F("order", "Order", "int"),
    ),
    actions=ENABLE_DISABLE,
))

# Assisted service requests (owner 2026-12-04): recharge / bills done by nearby shops (assisted_services.py).
# Every list here is DATA the staff edit; the code only has the built-in defaults.
_SVC_APPS = ("", "biznext", "jiopos_lite", "airtel_retailer", "vi_smart_connect", "other")
_SVC_OPERATORS = ("jio", "airtel", "vi", "bsnl", "dish_tv", "sun_direct", "airtel_dth", "tata_play", "videocon_dth")

_register(Resource(
    name="svc_types", label="Service types (recharge / bills)", group="Advisor", prefix="svt",
    permission="advisor", name_field="label_en", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="Kinds of requests a nearby shop can do for a user: mobile prepaid, DTH, postpaid, electricity, gas, "
                "water, FASTag, broadband ... A row with a built-in key changes that type; a new key adds a type (a "
                "bill type only needs a number + amount). Lookup = guess the operator from the number (always asks "
                "the user to confirm). Plans = the plan table must hold today's plan at that price before pay.",
    fields=(
        F("key", "Key (stable id)", required=True, list_column=True, filter=True, help="e.g. mobile_prepaid, gas"),
        F("label_en", "Name (English)", required=True, list_column=True),
        F("label_te", "Name (Telugu)", list_column=True),
        F("field_en", "What number to ask (English)"),
        F("field_te", "What number to ask (Telugu)"),
        F("operators", "Operators / billers (keys)", "list"),
        F("lookup", "Guess the operator from the number", "bool"),
        F("plans", "Needs a plan from the plan table", "bool"),
        F("order", "Order", "int"),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="svc_plans", label="Recharge plans (checked by staff)", group="Advisor", prefix="svp",
    permission="advisor", name_field="plan_id", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="Plans users can pick. A user can pay only when a plan of that operator, circle and PRICE is valid "
                "TODAY here (valid from / till). Circle blank or 'All' = every circle. Keep prices as the operator "
                "shows them; disable a plan the day it stops.",
    fields=(
        F("plan_id", "Plan id (stable)", required=True, list_column=True, help="e.g. jio-ap-299"),
        F("service", "Service type key", list_column=True, filter=True, help="mobile_prepaid (default) or dth"),
        F("operator", "Operator", "enum", options=_SVC_OPERATORS, required=True, list_column=True, filter=True),
        F("circle", "Circle (state) or All", list_column=True, filter=True),
        F("price", "Price ₹", "number", min=1, max=10000, required=True, list_column=True),
        F("days", "Validity days", "int", min=0, max=400, list_column=True),
        F("data_gb_day", "Data GB per day", "number", min=0, max=100),
        F("data_gb_total", "Data GB total", "number", min=0, max=5000),
        F("calls", "Calls"),
        F("sms", "SMS"),
        F("extras", "Extras (OTT etc.)"),
        F("valid_from", "Valid from", "date"),
        F("valid_till", "Valid till", "date", list_column=True),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="svc_operator_prefixes", label="Mobile number series -> operator", group="Advisor", prefix="svx",
    permission="advisor", name_field="prefix", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="First 4-5 digits of a mobile number -> the operator it was issued to. Only a GUESS (numbers move "
                "between operators): the user always confirms. The longest matching prefix wins.",
    fields=(
        F("prefix", "Prefix (4-5 digits)", required=True, list_column=True, filter=True),
        F("operator", "Operator", "enum", options=_SVC_OPERATORS, required=True, list_column=True),
        F("circle", "Circle (state)", list_column=True),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="svc_commissions", label="Recharge commission table", group="Advisor", prefix="svm",
    permission="advisor", name_field="operator", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="Retailer commission % per operator (as the recharge app pays the shop) and the distributor's "
                "share. Used only for the shop's ESTIMATED commission in its daily summary and ledger.",
    fields=(
        F("operator", "Operator", "enum", options=_SVC_OPERATORS, required=True, list_column=True),
        F("app", "Recharge app (blank = any)", "enum", options=_SVC_APPS, list_column=True),
        F("retailer_pct", "Retailer %", "number", min=0, max=20, list_column=True),
        F("distributor_pct", "Distributor %", "number", min=0, max=20, list_column=True),
        F("seen_on", "Rates seen on", "date"),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="business_kit", label="Business Kit (shop categories)", group="Advisor", prefix="bkt",
    permission="advisor", name_field="label_en", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="Every kind of business a shop owner can pick, and how ASKODOX sets it up. Parent blank = a "
                "CATEGORY (Grocery, Real estate ...); with a parent = a SUB-CATEGORY under it. A shop picks one main "
                "sub-category and any number more (mixed shops); its pages follow the union of their ways of "
                "working: 1 counter sale, 2 menu + table + kitchen, 3 booking / rental by date & time, 4 job card / "
                "order ahead, 5 monthly, 6 enquiry -> visit -> deal. Shop kind + catalogue template come from the "
                "MAIN pick. Customer questions: one per line; shop owners answer them once and customers get those "
                "answers. Keys are stable: never reuse a key for another business. Disable = hidden from new picks.",
    fields=(
        F("key", "Key (stable id)", required=True, list_column=True, filter=True,
          help="lower_case_id, e.g. motors_pumps. Shops store this key."),
        F("parent", "Category key (blank = this row IS a category)", list_column=True, filter=True),
        F("label_en", "Name (English)", required=True, list_column=True),
        F("label_te", "Name (Telugu)", list_column=True),
        F("label_hi", "Name (Hindi)"),
        F("flows", "Ways of working (1-8)", "list", options=("1", "2", "3", "4", "5", "6", "7", "8"), list_column=True),
        F("shop_kind", "Shop kind (POS type) for a shop whose MAIN pick is this", "enum", options=POS_SHOP_KINDS),
        F("catalogue_template", "Catalogue template key (ready items + item details)"),
        F("details", "Item / service details (what each item carries)", "longtext"),
        F("customer_questions", "What customers usually ask (one per line)", "list"),
        F("try_on", "Photo try-on", "enum", options=("", "on_me", "in_home")),
        F("try_on_note", "Try-on note (shown)"),
        F("aliases", "Other names people use (any language)", "list"),
        F("high_stakes", "High-stakes (answers only from the shop's own data, no advice)", "bool"),
        F("order", "Order (smaller first)", "int", min=0, max=100000),
    ),
    actions=ENABLE_DISABLE,
))

CAMERA_WAYS = ("line", "scale", "counter", "spot", "people", "night", "load", "rack", "herd", "aid", "label", "count",
               "paper", "show", "condition", "progress", "pick", "estimate", "machine")

_register(Resource(
    name="camera_task_library", label="Camera tasks", group="Advisor", prefix="ctk",
    permission="advisor", name_field="label_en", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="Every kind of work a camera can do (owner 2026-12-22). One row = one task; kits pick tasks by key. "
                "'Way' is how ASKODOX looks (only ways it has). Work that touches bills, stock, job cards or "
                "attendance always asks a person first, whatever is chosen here.",
    fields=(
        F("key", "Key (stable id)", required=True, list_column=True, filter=True),
        F("label_en", "Name (English)", required=True, list_column=True),
        F("label_te", "Name (Telugu)", list_column=True),
        F("way", "Way of looking", "enum", options=CAMERA_WAYS, required=True, list_column=True, filter=True),
        F("place", "Place (camera eyes place key, or photo)", list_column=True),
        F("look", "What the AI looks for (English; never a person)", "longtext"),
        F("writes", "What it does with it", "enum", options=("report", "alert", "ask")),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="camera_kits", label="Camera tasks of each business", group="Advisor", prefix="ckt",
    permission="advisor", name_field="key", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="One row per Business Kit sub-category: its camera tasks in order, and the lowest shop plan that opens "
                "them (owner's map of 213 kits, 2026-12-22).",
    fields=(
        F("key", "Business Kit sub-category key", required=True, list_column=True, filter=True),
        F("tasks", "Camera task keys, most useful first", "list", list_column=True),
        F("plan", "Lowest plan", "enum", options=("silver", "gold", "platinum", "diamond"), list_column=True, filter=True),
        F("first", "Do first", "bool", list_column=True),
        F("see_te", "What the camera sees (owner's words)", "longtext"),
        F("do_te", "What the app does (owner's words)", "longtext"),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="advisor_questions", label="Advisor questions", group="Advisor", prefix="adq",
    permission="advisor", name_field="question_en", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="Questions the Universal Advisor may ask before recommending, per category (or 'any'). Only the "
                "highest-priority UNANSWERED questions that matter are asked, at most the configured number per "
                "turn; an answer of 'any / no preference' settles only that one field. Required = results wait "
                "for this answer; optional = asked once, results still shown.",
    fields=(
        F("category", "Category key (or 'any' = generic wording)", required=True, list_column=True, filter=True,
          help="An 'Advisor categories' key (footwear, tv, hotel, loans ...) for category-specific wording, or "
               "'any' for the generic question of that field."),
        F("keywords", "Legacy: only when the need mentions (any of)", "list",
          help="Only used when no advisor category matches the request."),
        F("field", "Fills field", "enum", options=ADVISOR_FIELDS, required=True, list_column=True, filter=True),
        F("question_en", "Question (English)", required=True, list_column=True),
        F("question_te", "Question (Telugu)"),
        F("question_hi", "Question (Hindi)"),
        F("answer_type", "Answer type", "enum", options=ANSWER_TYPES),
        F("choices", "Suggested answers (optional chips)", "list"),
        F("required", "Required before results", "bool", list_column=True),
        F("priority", "Priority (higher first)", "int", min=0, max=1000, list_column=True),
        F("depends_on", "Ask only after these fields are known", "list", options=ADVISOR_FIELDS),
        F("skip_if", "Skip when these fields are known", "list", options=ADVISOR_FIELDS),
        F("why", "Why it matters (shown to staff, used in the reply)", "longtext"),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="advisor_rules", label="Advisor guidance rules", group="Advisor", prefix="adr",
    permission="advisor", name_field="title", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="What matters for a kind of need, used to explain trade-offs (e.g. standing all day -> comfort, "
                "cushioning, grip). Shown as guidance only; never forces the user's choice.",
    fields=(
        F("title", "Title", required=True, list_column=True),
        F("category", "Category (domain or 'any')", required=True, list_column=True, filter=True),
        F("keywords", "When the need mentions (any of)", "list", required=True),
        F("factors", "Factors that matter", "list", required=True, list_column=True),
        F("advice_en", "Guidance (English)", "longtext", required=True),
        F("advice_te", "Guidance (Telugu)", "longtext"),
        F("advice_hi", "Guidance (Hindi)", "longtext"),
        F("high_stakes", "High-stakes domain (no guarantees, suggest a professional)", "bool"),
        F("priority", "Priority", "int", min=0, max=1000),
    ),
    actions=ENABLE_DISABLE,
))

_register(Resource(
    name="demand_alert_rules", label="Demand alert rules", group="Demand", prefix="dar",
    permission="demand", name_field="name", initial_status="DISABLED", statuses=("ACTIVE", "DISABLED"),
    description="When unmet customer demand reaches a threshold, matching registered sellers / providers get an "
                "in-app opportunity (never the customers' identity or contact). Recipients are ranked by "
                "relevance, area, price fit and response history; cooldown and daily maximum stop spam.",
    fields=(
        F("name", "Rule name", required=True, list_column=True),
        F("category", "Category (domain or 'any')", list_column=True, filter=True),
        F("keywords", "Only for needs mentioning (any of)", "list"),
        F("area", "Area / locality (blank = any)", list_column=True),
        F("window_days", "Look back (days)", "int", min=1, max=90),
        F("min_searches", "Minimum demand (searches + requests)", "int", required=True, min=1, max=100000,
          list_column=True),
        F("max_local_results", "Only when local results are at most", "int", min=0, max=100),
        F("require_budget_fit", "Seller price must fit the demand budget", "bool"),
        F("require_in_stock", "Seller listing must be active", "bool"),
        F("mode", "Delivery", "enum", options=("instant", "digest"), list_column=True),
        F("cooldown_hours", "Same seller + same demand at most once per (hours)", "int", min=1, max=720),
        F("daily_max_per_seller", "Max alerts per seller per day", "int", min=1, max=50),
        F("max_recipients", "Max sellers per opportunity", "int", min=1, max=100),
        F("channels", "Channels", "list", options=NOTIFICATION_CHANNELS),
        F("business_hours", "Send only between (e.g. 09-21, blank = any time)"),
        F("priority", "Priority", "int", min=0, max=1000),
    ),
    actions=ENABLE_DISABLE,
))

AUTO_TRIGGERS = ("any_message", "video", "image", "catalog", "product", "offer", "listing", "creator_content")
AUTO_CHANNELS = ("askodox_chat", "instagram", "facebook", "whatsapp", "snapchat")

_register(Resource(
    name="auto_response_rules", label="Auto responses", group="Conversation", prefix="arr",
    permission="autoresponse", name_field="name", initial_status="DISABLED", statuses=("ACTIVE", "DISABLED"),
    owner_scoped=True,
    description="A registered business's automatic answers to common customer questions, using ONLY approved "
                "knowledge (these FAQ answers + the business's studied videos / catalog). Unknown questions, "
                "out-of-hours messages and handoff words go to the human owner. In ASKODOX only; external social "
                "channels need the owner's authorised platform API.",
    fields=(
        F("name", "Name", required=True, list_column=True),
        F("business_ref", "Business (seller user id)", list_column=True, filter=True),
        F("language", "Reply language (blank = customer's)", list_column=True),
        F("business_hours", "Business hours (e.g. 09-21, blank = always)"),
        F("faq", "Approved answers", "json",
          help='{"delivery": "We deliver in Vijayawada within 2 days", "returns": "7-day returns"}'),
        F("knowledge", "Also answer from", "list", options=("video_study", "catalog")),
        F("handoff_words", "Hand to a human when the message mentions", "list"),
        F("out_of_hours_reply", "Out-of-hours reply", "longtext"),
        F("share_contact", "Contact sharing", "enum", options=("after_consent",),
          help="Contact details are only shared through the request -> acceptance flow."),
        F("trigger_type", "Trigger", "enum", options=AUTO_TRIGGERS, list_column=True,
          help="any_message = deal chats; the others fire when a customer asks about that kind of content."),
        F("targets", "Only for these items (ids / slugs, blank = all)", "list"),
        F("trigger_words", "Only when the message mentions (any of)", "list",
          help="e.g. price, link, details -- the 'comment a keyword' pattern."),
        F("reply_text", "Trigger reply (when no FAQ answer fits)", "longtext"),
        F("channels", "Channels", "list", options=AUTO_CHANNELS,
          help="askodox_chat is live. Instagram / Facebook / WhatsApp / Snapchat need the owner's authorised "
               "platform API and stay EXTERNAL SETUP REQUIRED -- nothing is sent there."),
        F("start_at", "Start", "date"),
        F("end_at", "End", "date"),
        F("daily_limit", "Max auto-replies per day (0 = no limit)", "int", min=0, max=100000),
        F("per_customer_daily_limit", "Max per customer per day (0 = no limit)", "int", min=0, max=1000),
    ),
    actions=ENABLE_DISABLE,
))

SETTING_BOUNDS: Dict[str, Tuple[float, float, float]] = {
    # key: (minimum, maximum, default)
    # The lines made for each person's Home (home_for_you.py): small AI calls a day for everybody together, about Rs 0.2 each; 0 = off.
    "home_lines.daily_max": (0, 1000000, 2000),
    # Commission way (owner 2026-12-26, docs/designs/market-money): starting figures at the low end of the known apps; no money moves yet.
    "market.food_percent": (0, 40, 18),
    "market.goods_percent": (0, 40, 4),
    "market.goods_free_below_inr": (0, 100000, 1000),  # under this a thing is sold without commission
    "market.service_percent": (0, 40, 20),
    "market.ride_day_inr": (0, 1000, 19),  # a fee for a day he works, no share of the fare
    "market.parcel_day_inr": (0, 1000, 19),
    "price.gateway_percent": (0, 10, 2.25),  # payment company: 2 + 0.25 for splitting the money, 18% GST is added in code
    # Camera trial (owner 2026-12-18, docs/designs/camera-trial): money is NOT decided -- 0 = "not decided yet" in the app.
    "trial.fees_decided": (0, 1, 0),  # 1 = the monthly fee below is real
    "trial.fee_base_inr": (0, 1000000, 0),  # monthly base fee a shop
    "trial.fee_per_camera_inr": (0, 100000, 0),  # monthly fee a camera
    "trial.prices_decided": (0, 1, 0),  # 1 = the camera price range below is real
    "trial.cam_price_low_inr": (0, 1000000, 0),
    "trial.cam_price_high_inr": (0, 1000000, 0),
    "trial.free_reads_day": (0, 5000, 300),  # DVR readings a shop a day on ASKODOX during a trial
    # Camera alerts (docs/designs/camera-alerts): minutes before a DVR item nobody took goes on to the next person.
    "jobs.pass_min_bill": (1, 240, 10),
    "jobs.pass_min_goods_in": (1, 240, 15),
    "jobs.pass_min_stock": (1, 480, 30),
    "jobs.pass_min_floor": (1, 240, 15),
    "team.goods_wait_min": (0, 1440, 180),  # minutes after camera-seen goods before "no supplier bill yet?"
    # Assisted service requests (recharge / bills by shops): timers + trust numbers (assisted_services.SETTINGS).
    "svc.accept_seconds": (30, 900, 120),
    "svc.complete_minutes": (2, 120, 10),
    "svc.refund_hours": (1, 168, 24),
    "svc.strikes_pause": (1, 10, 2),
    "svc.strikes_hide": (1, 20, 3),
    "svc.shop_radius_km": (1, 200, 25),
    "svc.match_minutes": (5, 240, 30),
    "svc.outside_shops": (0, 1, 0),
    "video_study.max_seconds": (10, 600, 180),
    # Store compare (owner 2026-12-10): stores searched for one product ask, web-search calls for one ask.
    "compare.max_stores": (1, 10, 6),
    "compare.max_calls": (1, 8, 5),
    # ONDC buyer app (owner 2026-12-19): how long the chat waits for ONDC shops, rows shown, our finder fee %.
    "ondc.wait_ms": (500, 6000, 2500),
    "ondc.max_rows": (3, 30, 12),
    # Automations (owner 2026-11-25 / 26): every number here, never in the app.
    "automation.habit_times": (2, 12, 3),  # same shop, same weekday, this many times = a habit
    "automation.winback_days": (3, 120, 15),  # a regular with no bill for this many days
    "automation.stopped_push_gap_days": (1, 90, 7),  # one help push per shop in this many days
    "automation.ai_cost_daily_inr": (0, 1000000, 0),  # AI cost guard: the day's budget in rupees (0 = off)
    "automation.ai_cost_user_daily_inr": (0, 100000, 0),  # one person's AI cost in a day worth a look (0 = off)
    # Stock loop (owner 2026-12-18, counter camera P8): speed from the shop's own sales, never a fixed list.
    "automation.stock_speed_days": (7, 120, 28),  # sales speed is measured over this many days
    "automation.stock_min_days": (1, 30, 3),  # an item younger than this gets no speed yet
    "automation.stock_soon_days": (1, 60, 7),  # "runs out within this many days" makes an order card
    "automation.stock_cover_days": (3, 120, 14),  # the order covers this many days of sales
    # ASKODOX's own company agents (owner 2026-12-26, company_agents.py): on since his yes of 2026-12-29; AI rupees of one night.
    "company.on": (0, 1, 1),
    "company.rupees_a_night": (0, 500, 10),
    "company.meeting_rupees_a_day": (0, 500, 25),  # AI team meeting (company_meeting.py): listening + answers + voices of one day
    # The agent that checks the chat's answers (owner 2026-12-29, answer_checker.py): staff and testers' chats only.
    "checker.on": (0, 1, 1),
    "checker.rupees_a_day": (0, 1000, 50),
    "checker.again_rupees_a_day": (0, 500, 15),  # repaired mistakes are asked again (answer_again.py)
    # What reaches the seller's hand from an online sale (owner 2026-12-26; sell_price.py). Estimates: change them here.
    "price.gateway_percent": (0, 10, 2.25),  # payment company: 2 + 0.25 for splitting the money, 18% GST is added in code
    "price.food_gst_percent": (0, 18, 5),  # restaurant food sold through an app: the app pays it
    "price.food_app_percent": (0, 50, 22),  # what a big food app may take (reports say 18 to 25), before 18% GST on it
    # Workers' independent (స్వతంత్రుడు) badge (owner plan 2026-11-24 rule 9).
    "workforce.badge_days": (0, 730, 90),
    "workforce.badge_jobs": (0, 1000, 50),
    "workforce.badge_min_rating": (1, 5, 4.5),
    "workforce.badge_lose_below": (1, 5, 4.0),
    "workforce.first_jobs_capped": (0, 200, 20),
    "workforce.first_jobs_cap_rupees": (100, 100000, 2000),
    "image_edit.daily_per_user": (0, 50, 5),
    # Paid notifications (owner 2026-11-24): paise per person reached, limits per sender / per receiver per day.
    "notices.rate_paise": (0, 100, 10),
    # Baaki reminders sent by ASKODOX's own WhatsApp number (owner 2026-11-25): 0 = off (the owner taps each one).
    "dues.auto_whatsapp": (0, 1, 0),
    "dues.auto_whatsapp_daily_per_shop": (0, 200, 30),
    # Bills sent by ASKODOX itself (owner 2026-11-27, the paid automatic option): 0 = off. Needs the owner's switch per
    # shop (same one as the baaki reminders), an approved bill template for people not on ASKODOX, and AI Credits.
    "bills.auto_send": (0, 1, 0),
    "bills.auto_daily_per_shop": (0, 1000, 100),
    "notices.max_recipients": (10, 5000, 1000),
    "notices.per_day_sender": (1, 20, 3),
    "notices.per_day_receiver": (1, 10, 3),
    "video_ai.daily_max": (0, 500, 40),  # AI product videos per day (all staff); 0 = off
    "demand.visit_fee": (49, 999, 199),  # coming and looking at home, when neither the worker nor the services table says it
    "demand.visit_cancel": (0, 500, 50),  # they cancel while the worker is already on the way (0 = nothing); never more than his coming costs
    "studio.voice_line_cost": (0.0, 100.0, 3.0),  # ₹ per NEW Studio voice line (cached lines cost 0)
    "video_upload.max_mb": (1, 200, 60),
    "advisor.max_questions_per_turn": (0, 3, 1),
    "advisor.ask_budget": (0, 1, 1),
    "demand.default_window_days": (1, 90, 7),
    "demand.opportunity_expiry_hours": (1, 720, 72),
    "listings.max_per_hour": (1, 1000, 20),
    "listings.cross_seller_limit": (2, 100, 3),
    # Automatic product health (1 = on): hide out-of-stock items; keep an
    # item through its organic link when commission goes inactive; pause
    # items when they go out of stock and resume them when stock returns.
    "catalog.hide_out_of_stock": (0, 1, 1),
    "catalog.organic_when_commission_inactive": (0, 1, 1),
    "catalog.pause_on_out_of_stock": (0, 1, 0),
    # Staff alert when an item's commission % drops below this (item_health_alerts).
    "catalog.min_commission_rate": (0, 50, 1),
    # Universal sources: live connector timeout (s) and feed refresh (h).
    "sources.timeout_seconds": (1, 15, 4),
    "sources.feed_refresh_hours": (1, 168, 24),
    # Travel Radio add-on: per-user daily minute cap, repeat window, area
    # cache, and the ESTIMATE unit costs behind the cost model (admin-set,
    # never a provider bill).
    "radio.daily_minutes": (5, 600, 120),
    "radio.repeat_hours": (1, 168, 24),
    "radio.area_cache_hours": (1, 168, 6),
    "radio.chars_per_minute": (300, 2000, 900),
    "radio.segment_chars": (80, 1500, 300),
    "radio.tts_inr_per_10k_chars": (0, 1000, 15),
    "radio.places_inr_per_call": (0, 50, 2.7),
    "radio.geocode_inr_per_call": (0, 50, 0.42),
    "radio.cell_km": (0.5, 20, 5),
    "radio.nearby_places": (0, 1, 1),
    # Care for orders (owner 2026-12-26): how long a shop has to answer before an ASKODOX person looks.
    "care.food_minutes": (5, 240, 30),
    "care.other_hours": (1, 72, 24),
    "care.close_days": (1, 14, 3),  # silence after an answer closes a case, never while money or goods are owed
    "chief.on": (0, 1, 1),  # the buy-and-sell CEO watches every running sale (owner 2027-01-01)
    "care.everybody": (0, 1, 0),  # 0 = staff and tester numbers only
}

_register(Resource(
    name="platform_settings", label="Platform settings", group="Setup", prefix="pst",
    permission="config", name_field="key", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="Bounded numeric settings that used to need a deployment. Values outside the safe range are "
                "refused. Disabled = the built-in default applies.",
    fields=(
        F("key", "Setting", "enum", options=tuple(SETTING_BOUNDS), required=True, list_column=True),
        F("value", "Value", "number", required=True, list_column=True),
        F("reason", "Reason for the change", "longtext"),
    ),
    actions=ENABLE_DISABLE,
))


# Facts that differ per record: a template may never carry them.
TEMPLATE_FACT_FIELDS = frozenset({
    "price", "mrp", "list_price", "offer_price", "stock", "stock_status", "commission_status", "commission_percent",
    "commission_fixed", "verified_commission_rate", "rating", "reviews", "title", "name", "source_url", "url",
    "original_product_url", "affiliate_url", "destination_url", "coupon_code", "coupons", "budget", "daily_budget",
    "discount_percent", "discount_amount", "max_discount", "min_purchase"})

_register(Resource(
    name="entry_templates", label="Entry templates", group="Catalog", prefix="etp",
    permission="catalog", name_field="name", initial_status="ACTIVE", statuses=("ACTIVE", "DISABLED"),
    description="Templates staff saved from a Smart Entry / Quick Add form. They prefill structure and "
                "defaults only (category, platform, offer type, country ...) -- never a price, stock, rating "
                "or commission. Built-in templates (Amazon, Flipkart, coupon, YouTube video ...) are always "
                "available in every form.",
    fields=(
        F("name", "Template name", required=True, list_column=True),
        F("target", "Form", "enum", options=("catalog", "content", "affiliate_link", "offer", "merchant_offer",
                                             "source", "video", "sponsored"),
          required=True, list_column=True, filter=True),
        F("defaults", "Default values", "json", required=True,
          help='{"category": "electronics", "platform": "amazon"} -- form field names of that form.'),
        F("notes", "Notes", "longtext"),
    ),
    actions=ENABLE_DISABLE,
))

def resource(name: str) -> Resource:
    try:
        return RESOURCES[name]
    except KeyError:
        raise UnknownResource(f"unknown resource {name}") from None


def clean_data(res: Resource, data: Dict[str, Any], *, partial: bool = False,
               existing: Dict[str, Any] | None = None) -> Dict[str, Any]:
    known = {f.name for f in res.fields}
    unknown = sorted(set(data) - known)
    if unknown:
        raise SchemaError(f"unknown field(s): {', '.join(unknown)}")
    out = dict(existing or {})
    for spec in res.fields:
        if partial and spec.name not in data:
            continue
        try:
            out[spec.name] = clean_value(spec, data.get(spec.name))
        except SchemaError as error:
            raise SchemaError(f"{spec.name}: {error}") from None
    # Cross-field rules.
    frm, to = out.get("valid_from") or out.get("start_at"), out.get("valid_to") or out.get("end_at")
    if frm and to and str(to) < str(frm):
        raise SchemaError("end date is before start date")
    if res.name == "smart_links":
        if out.get("slug"):
            out["slug"] = str(out["slug"]).strip().lower()
        if not _SLUG.match(str(out.get("slug") or "")):
            raise SchemaError("slug: lowercase letters, digits and dashes (2-63)")
        lt = out.get("link_type")
        if lt in ("whatsapp", "call") and not out.get("phone"):
            raise SchemaError("phone is required for call / WhatsApp links")
        if lt == "maps" and (out.get("latitude") is None or out.get("longitude") is None) and not out.get("web_url"):
            raise SchemaError("maps links need latitude + longitude or a web URL")
        if lt not in ("whatsapp", "call", "maps") and not any(
                out.get(k) for k in ("web_url", "android_app_link", "ios_universal_link", "deep_link",
                                     "fallback_url")):
            raise SchemaError("give at least one destination (web, app link, deep link or fallback)")
    if res.name in ("affiliate_links", "affiliate_programs"):
        if out.get("commission_type") == "percent" and out.get("commission_percent") is None:
            raise SchemaError("commission_percent is required for a percent commission")
        if out.get("commission_type") == "fixed" and out.get("commission_fixed") is None:
            raise SchemaError("commission_fixed is required for a fixed commission")
    if res.name == "platform_settings" and out.get("key") in SETTING_BOUNDS and out.get("value") is not None:
        low, high, _ = SETTING_BOUNDS[out["key"]]
        if not low <= float(out["value"]) <= high:
            raise SchemaError(f"value: {out['key']} must be between {low:g} and {high:g}")
    if res.name == "demand_alert_rules" and out.get("business_hours"):
        if not re.match(r"^\d{1,2}-\d{1,2}$", str(out["business_hours"]).strip()):
            raise SchemaError("business_hours: use HH-HH, e.g. 09-21")
    if res.name == "videos" and out.get("relationship") == "affiliate" and not out.get("affiliate_link_id"):
        raise SchemaError("an affiliate video must name its affiliate link")
    if res.name == "videos" and out.get("relationship") == "sponsored" and not out.get("campaign_id"):
        raise SchemaError("a sponsored video must name its campaign")
    if res.name == "entry_templates":
        facts = sorted(set(out.get("defaults") or {}) & TEMPLATE_FACT_FIELDS)
        if facts:
            raise SchemaError("defaults: a template holds structure only, never " + ", ".join(facts))
    return out


def record_name(res: Resource, data: Dict[str, Any]) -> str:
    return str(data.get(res.name_field) or data.get("title") or data.get("name") or res.label)[:200]


def allowed_action(res: Resource, action_name: str, status: str) -> Action:
    action = next((a for a in res.actions if a.name == action_name), None)
    if action is None:
        raise SchemaError(f"{res.label} has no action {action_name}")
    if action.to_status is None:
        return action
    if action.from_status and status not in action.from_status:
        raise SchemaError(f"cannot {action.label.lower()} from {status}")
    if not action.from_status and status in TERMINAL and action.to_status not in ("DISABLED",):
        raise SchemaError(f"cannot {action.label.lower()} from {status}")
    if action.to_status not in res.statuses:
        raise SchemaError(f"{action.to_status} is not a {res.label} status")
    return action


def public_schema() -> List[Dict[str, Any]]:
    """The admin UI's description of every resource (no secrets)."""
    out = []
    for res in RESOURCES.values():
        out.append({
            "name": res.name, "label": res.label, "group": res.group, "description": res.description,
            "statuses": list(res.statuses), "initial_status": res.initial_status, "name_field": res.name_field,
            "permission": res.permission, "flag": res.flag,
            "fields": [{"name": f.name, "label": f.label, "kind": f.kind, "required": f.required,
                        "options": list(f.options), "ref": f.ref, "list_column": f.list_column,
                        "filter": f.filter, "min": f.min, "max": f.max} for f in res.fields],
            "actions": [{"name": a.name, "label": a.label, "to_status": a.to_status,
                         "from_status": list(a.from_status), "confirm": a.confirm, "manage": a.manage}
                        for a in res.actions],
        })
    return out


def is_live(record: Dict[str, Any], *, now: datetime | None = None) -> bool:
    """ACTIVE (or SCHEDULED and inside its window) and not past its end."""
    from datetime import timezone

    now = now or datetime.now(timezone.utc)
    status = record.get("status")
    if record.get("archived") or status not in ("ACTIVE", "SCHEDULED"):
        return False
    data = record.get("data") or {}

    def parse(value: Any) -> Optional[datetime]:
        if not value:
            return None
        try:
            parsed = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
        except ValueError:
            return None
        return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)

    start = parse(data.get("valid_from") or data.get("start_at"))
    end = parse(data.get("valid_to") or data.get("end_at"))
    if status == "SCHEDULED" and (start is None or now < start):
        return False
    if start and now < start:
        return False
    if end:
        day_end = end if len(str(data.get("valid_to") or data.get("end_at"))) > 10 else end.replace(
            hour=23, minute=59, second=59)
        if now > day_end:
            return False
    return True


PERMISSION_AREAS: Tuple[str, ...] = tuple(sorted({r.permission for r in RESOURCES.values()} | {
    "payments", "finance", "support", "analytics", "insights", "integrations", "accounts", "rewards"}))

Hook = Callable[..., Any]
