"""ONDC signing (ed25519 over a BLAKE2b-512 digest of the exact body bytes), the Authorization header, x25519 + AES
for the registry's /on_subscribe challenge, and the site-verification page. Only ``cryptography`` (in requirements)."""
from __future__ import annotations

import base64
import hashlib
import re
import time
from typing import Dict, Optional, Tuple

from cryptography.hazmat.primitives import padding, serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

HEADER_FIELDS = ("keyId", "algorithm", "created", "expires", "headers", "signature")
_PAIR = re.compile(r'(\w+)="([^"]*)"')
SKEW_SECONDS = 60  # a callback signed this far in the future is still taken (clock drift)


class SignatureError(ValueError):
    pass


def b64(data: bytes) -> str:
    return base64.b64encode(data).decode()


def unb64(text: str) -> bytes:
    return base64.b64decode(str(text or "").strip())


def digest(body: bytes) -> str:
    return b64(hashlib.blake2b(body, digest_size=64).digest())


def signing_string(created: int, expires: int, body: bytes) -> str:
    return f"(created): {created}\n(expires): {expires}\ndigest: BLAKE-512={digest(body)}"


# ------------------------------------------------------------------------------------------------- keys ---
def new_signing_pair() -> Tuple[str, str]:
    """(private, public) base64; the private part is the 32-byte seed (libsodium's 64-byte form is also read)."""
    key = Ed25519PrivateKey.generate()
    private = key.private_bytes(serialization.Encoding.Raw, serialization.PrivateFormat.Raw, serialization.NoEncryption())
    public = key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    return b64(private), b64(public)


def new_encryption_pair() -> Tuple[str, str]:
    """(private PKCS8 DER base64, public SubjectPublicKeyInfo DER base64) -- the format the ONDC registry expects."""
    key = X25519PrivateKey.generate()
    private = key.private_bytes(serialization.Encoding.DER, serialization.PrivateFormat.PKCS8,
                                serialization.NoEncryption())
    public = key.public_key().public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
    return b64(private), b64(public)


def _signing_key(private_b64: str) -> Ed25519PrivateKey:
    raw = unb64(private_b64)
    if len(raw) == 64:  # libsodium secret key = seed + public
        raw = raw[:32]
    if len(raw) != 32:
        raise SignatureError("bad signing key")
    return Ed25519PrivateKey.from_private_bytes(raw)


def _public_key(public_b64: str) -> Ed25519PublicKey:
    raw = unb64(public_b64)
    if len(raw) != 32:  # some registries hand out DER
        try:
            key = serialization.load_der_public_key(raw)
            if isinstance(key, Ed25519PublicKey):
                return key
        except Exception:
            pass
        raise SignatureError("bad public key")
    return Ed25519PublicKey.from_public_bytes(raw)


def public_of(private_b64: str) -> str:
    key = _signing_key(private_b64)
    return b64(key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw))


# ----------------------------------------------------------------------------------------------- header ---
def sign_text(private_b64: str, text: str) -> str:
    return b64(_signing_key(private_b64).sign(text.encode()))


def auth_header(body: bytes, *, subscriber_id: str, ukid: str, private_b64: str,
                now: Optional[int] = None, ttl: int = 300) -> str:
    created = int(now if now is not None else time.time())
    expires = created + ttl
    signature = sign_text(private_b64, signing_string(created, expires, body))
    return (f'Signature keyId="{subscriber_id}|{ukid}|ed25519",algorithm="ed25519",created="{created}",'
            f'expires="{expires}",headers="(created) (expires) digest",signature="{signature}"')


def parse_header(header: str) -> Dict[str, str]:
    values = dict(_PAIR.findall(str(header or "")))
    if not all(values.get(field) for field in HEADER_FIELDS):
        raise SignatureError("header incomplete")
    parts = values["keyId"].split("|")
    if len(parts) != 3 or parts[2] != "ed25519" or values["algorithm"] != "ed25519":
        raise SignatureError("unsupported key")
    values["subscriber_id"], values["ukid"] = parts[0], parts[1]
    return values


def verify(header: str, body: bytes, public_b64: str, *, now: Optional[int] = None) -> Dict[str, str]:
    """The parsed header when ``body`` (exact bytes) is signed by ``public_b64`` inside its created / expires window."""
    values = parse_header(header)
    try:
        created, expires = int(values["created"]), int(values["expires"])
    except ValueError as error:
        raise SignatureError("bad times") from error
    clock = int(now if now is not None else time.time())
    if created > clock + SKEW_SECONDS or expires < clock - SKEW_SECONDS or expires <= created:
        raise SignatureError("expired")
    try:
        _public_key(public_b64).verify(unb64(values["signature"]), signing_string(created, expires, body).encode())
    except SignatureError:
        raise
    except Exception as error:
        raise SignatureError("bad signature") from error
    return values


# ------------------------------------------------------------------------------------------ subscribe ---
def decrypt_challenge(challenge_b64: str, *, our_private_b64: str, ondc_public_b64: str) -> str:
    """The registry encrypts a challenge with AES-256-ECB under the x25519 shared key; we answer with the plain text."""
    ours = serialization.load_der_private_key(unb64(our_private_b64), password=None)
    theirs = serialization.load_der_public_key(unb64(ondc_public_b64))
    if not isinstance(ours, X25519PrivateKey) or not isinstance(theirs, X25519PublicKey):
        raise SignatureError("bad encryption keys")
    shared = ours.exchange(theirs)
    decryptor = Cipher(algorithms.AES(shared), modes.ECB()).decryptor()  # noqa: S305 -- ONDC's registry uses ECB
    padded = decryptor.update(unb64(challenge_b64)) + decryptor.finalize()
    unpadder = padding.PKCS7(128).unpadder()
    return (unpadder.update(padded) + unpadder.finalize()).decode()


def encrypt_challenge(text: str, *, sender_private_b64: str, receiver_public_b64: str) -> str:
    """The registry's side (tests only)."""
    ours = serialization.load_der_private_key(unb64(sender_private_b64), password=None)
    theirs = serialization.load_der_public_key(unb64(receiver_public_b64))
    shared = ours.exchange(theirs)
    padder = padding.PKCS7(128).padder()
    padded = padder.update(text.encode()) + padder.finalize()
    encryptor = Cipher(algorithms.AES(shared), modes.ECB()).encryptor()  # noqa: S305
    return b64(encryptor.update(padded) + encryptor.finalize())


def site_verification_html(request_id: str, private_b64: str) -> str:
    """``/ondc-site-verification.html``: the request id signed (no hashing) with our signing key."""
    signed = sign_text(private_b64, str(request_id))
    return ("<html><head><meta name='ondc-site-verification' content='" + signed + "' /></head>"
            "<body>ONDC Site Verification Page</body></html>")
