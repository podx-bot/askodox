"""Who sees ONDC and which network it talks to (design section 8.7). Read from the environment each call (cheap), so a
Railway variable change needs no code. Default = OFF: nothing changes for anyone until the owner says."""
from __future__ import annotations

import os
from dataclasses import dataclass
from typing import Dict

MODES = ("off", "mock", "preprod", "prod")
AUDIENCES = ("staff", "everyone")
IGM_READY = False  # complaints flow (ONDC IGM) not built: real buyers stay out until it is (design 8.7 / 8.15)
CORE_VERSION = "1.2.0"
COUNTRY = "IND"
ENVIRONMENTS: Dict[str, Dict[str, str]] = {
    # gateway: where /search goes; registry: where /lookup and /subscribe go (ONDC developer-docs, registry onboarding)
    "preprod": {"gateway": "https://preprod.gateway.ondc.org", "registry": "https://preprod.registry.ondc.org",
                "subscribe_path": "/ondc/subscribe",
                "ondc_encryption_public": "MCowBQYDK2VuAyEARa/WcMCzNQp4DWjvTI4DK7vHL6EdaHqN4GjFIu9wxxM="},
    "prod": {"gateway": "https://prod.gateway.ondc.org", "registry": "https://prod.registry.ondc.org",
             "subscribe_path": "/subscribe",
             "ondc_encryption_public": "MCowBQYDK2VuAyEAwASk2D4O3p/tuD8f9sNQAQlwOU2w3DAumcOK9qHCFwI="},
}
MOCK_SUBSCRIBER = "mock-seller.ondc.askodox.test"


def _env(name: str, default: str = "") -> str:
    return str(os.environ.get(name, default) or default).strip()


@dataclass(frozen=True)
class OndcConfig:
    mode: str = "off"
    audience: str = "staff"
    subscriber_id: str = ""  # our FQDN on the network, e.g. ondc.askodox.com (owner's DNS yes first)
    bap_uri: str = ""  # https://<subscriber_id>/ondc -- callbacks land at <bap_uri>/on_search etc.
    ukid: str = ""
    gateway_url: str = ""
    registry_url: str = ""

    @property
    def on(self) -> bool:
        return self.mode != "off"

    @property
    def real(self) -> bool:
        return self.mode in ("preprod", "prod")

    @property
    def open_to_everyone(self) -> bool:
        return self.mode == "prod" and self.audience == "everyone" and IGM_READY


def config() -> OndcConfig:
    mode = _env("ASKODOX_ONDC_MODE", "off").lower()
    mode = mode if mode in MODES else "off"
    audience = _env("ASKODOX_ONDC_AUDIENCE", "staff").lower()
    audience = audience if audience in AUDIENCES else "staff"
    env = ENVIRONMENTS.get(mode, {})
    subscriber = _env("ASKODOX_ONDC_SUBSCRIBER_ID")
    bap_uri = _env("ASKODOX_ONDC_BAP_URI") or (f"https://{subscriber}/ondc" if subscriber else "")
    if mode == "mock":
        subscriber = subscriber or "askodox-buyer.ondc.askodox.test"
        bap_uri = bap_uri or f"https://{subscriber}/ondc"
    return OndcConfig(mode=mode, audience=audience, subscriber_id=subscriber, bap_uri=bap_uri,
                      ukid=_env("ASKODOX_ONDC_UKID"),
                      gateway_url=_env("ASKODOX_ONDC_GATEWAY_URL") or env.get("gateway", ""),
                      registry_url=_env("ASKODOX_ONDC_REGISTRY_URL") or env.get("registry", ""))


def may_see(cfg: OndcConfig, *, signed_in: bool, staff_or_tester: bool) -> bool:
    """Mock is ALWAYS staff / testers only; real modes open to everyone only when IGM is ready (design 8.6 / 8.7)."""
    if not cfg.on or not signed_in:
        return False
    if staff_or_tester:
        return True
    return cfg.mode != "mock" and cfg.open_to_everyone
