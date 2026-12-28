"""Messages, rate limits, one-time codes, the security log, Apple and Google identity tokens, passkeys and sessions."""
import hashlib
import hmac
import logging
import smtplib
import threading
import uuid
from datetime import timedelta
from email.message import EmailMessage
from functools import lru_cache

import jwt
from fastapi import HTTPException, Request
from sqlalchemy import delete, select, text, update
from sqlalchemy.orm import Session

from . import security as sec
from .config import settings
from .db import scoped
from .models import AuthEvent, Challenge, DeviceSession, User, VerificationCode

log = logging.getLogger("avenure")
SENT: list[tuple[str, str, str]] = []           # memory backend, tests only: (address, purpose, code)
NOTICES: list[tuple[str, str]] = []             # memory backend, tests only: (address, subject)

CODE_TEXT = {"sign_in": "sign in to Avenure", "reset_password": "choose a new password", "confirm": "confirm it's you"}
ALERTS = {
    "new_sign_in": ("New sign-in to Avenure", "Your account was just used on {what}."),
    "password_changed": ("Your Avenure password was changed", "Your password was just changed."),
    "mfa_enabled": ("Two-factor authentication is on", "Signing in now needs a second code."),
    "mfa_disabled": ("Two-factor authentication is off", "Signing in no longer needs a second code."),
    "passkey_added": ("A passkey was added", "The passkey {what} can now sign in to your account."),
    "account_deleted": ("Your Avenure account was deleted", "Your account and the synced copy of your data are gone from our server."),
}


def _mail(to: str, subject: str, body: str) -> None:
    cfg = settings()
    msg = EmailMessage()
    msg["From"], msg["To"], msg["Subject"], msg["Auto-Submitted"] = cfg.smtp_from, to, subject, "auto-generated"
    msg.set_content(body)
    with smtplib.SMTP(cfg.smtp_host, cfg.smtp_port, timeout=15) as s:
        s.starttls()
        if cfg.smtp_user:
            s.login(cfg.smtp_user, cfg.smtp_password)
        s.send_message(msg)


def can_reach(address: str) -> bool:
    return "@" in address or settings().sms_backend != "none"


def send_code(address: str, purpose: str, code: str) -> None:
    cfg = settings()
    backend = cfg.email_backend if "@" in address else cfg.sms_backend
    if backend == "memory":
        SENT.append((address, purpose, code))
    elif backend == "console":
        log.warning("development message to %s***: code %s", address[:2], code)          # refused in production by config
    else:
        _mail(address, f"{code} is your Avenure code",
              f"Use {code} to {CODE_TEXT[purpose]}. It works for {cfg.code_minutes} minutes.\n\nIf you didn't ask for it, ignore this email. Never share this code.")


def notify(user: User, kind: str, what: str = "") -> None:
    """A security notice by email. Sent in the background, so a slow mail server never holds up or breaks the request."""
    if not user.address or "@" not in user.address:
        return
    to, (subject, body) = user.address, ALERTS[kind]
    if settings().email_backend != "smtp":
        NOTICES.append((to, subject))
        del NOTICES[:-50]
        return

    def run():
        try:
            _mail(to, subject, body.format(what=what) + "\n\nIf this wasn't you, reset your password and check your devices in Settings, Security & privacy.")
        except (OSError, smtplib.SMTPException) as e:
            log.warning("notice not sent: %s", type(e).__name__)
    threading.Thread(target=run, daemon=True).start()


def client_ip(request: Request) -> str:
    if settings().trust_proxy_headers and (fwd := request.headers.get("x-forwarded-for")):
        return fwd.split(",")[-1].strip()        # our proxy appends the real address; anything before it is the caller's text
    return request.client.host if request.client else "unknown"


def limit(key: str, max_hits: int, window_s: int) -> None:
    """A fixed-window counter in PostgreSQL, shared by every API process. Its own transaction, so a failed request counts."""
    with scoped(auth=True) as s:
        count = s.execute(text("""
            insert into rate_limits(key, window_start, count) values (:k, now(), 1)
            on conflict (key) do update set
              count = case when rate_limits.window_start < now() - make_interval(secs => :w) then 1 else rate_limits.count + 1 end,
              window_start = case when rate_limits.window_start < now() - make_interval(secs => :w) then now() else rate_limits.window_start end
            returning count"""), {"k": sec.keyed(key), "w": window_s}).scalar_one()
    if count > max_hits:
        raise HTTPException(429, "Too many attempts. Please wait a few minutes and try again.", headers={"Retry-After": str(window_s)})


def event(kind: str, user_id: uuid.UUID | None, request: Request, s: Session | None = None) -> None:
    """Pass the open session when the request holds locks on the user: a second transaction would wait on them."""
    row = AuthEvent(kind=kind, user_id=user_id, ip_hmac=sec.keyed(client_ip(request)))
    if s is not None:
        s.add(row)
        return
    with scoped(auth=True) as own:
        own.add(row)


def issue_code(s: Session, address: str, purpose: str) -> None:
    s.execute(update(VerificationCode).where(VerificationCode.address == address, VerificationCode.purpose == purpose,
                                             VerificationCode.consumed_at.is_(None)).values(consumed_at=sec.now()))
    code = sec.new_code()
    s.add(VerificationCode(address=address, purpose=purpose, code_hash=sec.code_hash(address, purpose, code),
                           expires_at=sec.now() + timedelta(minutes=settings().code_minutes)))
    send_code(address, purpose, code)


def check_code(address: str, purpose: str, code: str) -> bool:
    """True once per code. Wrong guesses are counted in their own transaction; after five the code is dead."""
    with scoped(auth=True) as s:
        row = s.execute(select(VerificationCode).where(
            VerificationCode.address == address, VerificationCode.purpose == purpose, VerificationCode.consumed_at.is_(None),
            VerificationCode.expires_at > sec.now()).order_by(VerificationCode.created_at.desc()).limit(1).with_for_update()).scalar()
        if row is None:
            return False
        if row.attempts >= settings().code_attempts:
            row.consumed_at = sec.now()
            return False
        ok = hmac.compare_digest(row.code_hash, sec.code_hash(address, purpose, code))
        if ok:
            row.consumed_at = sec.now()
        else:
            row.attempts += 1
        return ok


def start_session(s: Session, user: User, device: dict) -> dict:
    refresh = sec.new_refresh_token()
    sess = DeviceSession(user_id=user.id, device_name=device["name"], platform=device["platform"], refresh_hash=sec.token_hash(refresh),
                         refresh_expires_at=sec.now() + timedelta(days=settings().refresh_days))
    s.add(sess)
    s.flush()
    return tokens(user.id, sess.id, refresh)


def tokens(user_id: uuid.UUID, session_id: uuid.UUID, refresh: str) -> dict:
    return {"access_token": sec.access_token(user_id, session_id), "refresh_token": refresh,
            "expires_in": settings().access_minutes * 60, "session_id": str(session_id)}


PROVIDERS = {
    "apple": ("https://appleid.apple.com/auth/keys", ["https://appleid.apple.com"]),
    "google": ("https://www.googleapis.com/oauth2/v3/certs", ["https://accounts.google.com", "accounts.google.com"]),
}


@lru_cache
def _keys(url: str) -> jwt.PyJWKClient:
    return jwt.PyJWKClient(url, cache_keys=True, timeout=10)


# Tests replace this with their own key.
def provider_key(provider: str, token: str):
    return _keys(PROVIDERS[provider][0]).get_signing_key_from_jwt(token).key


def verify_identity(provider: str, token: str, nonce: str) -> dict:
    audience = getattr(settings(), f"{provider}_audience")
    if not audience:
        raise HTTPException(503, f"Signing in with {provider.capitalize()} isn't set up on this server.")
    try:
        claims = jwt.decode(token, provider_key(provider, token), algorithms=["RS256"], audience=audience, issuer=PROVIDERS[provider][1],
                            options={"require": ["exp", "sub", "aud", "iss", "nonce"]})
    except (jwt.PyJWTError, OSError) as e:
        raise HTTPException(401, f"{provider.capitalize()} couldn't confirm this sign-in. Please try again.") from e
    # Apple receives the hash of the nonce; both providers put what they received in the token.
    if not hmac.compare_digest(claims["nonce"], hashlib.sha256(nonce.encode()).hexdigest()):
        raise HTTPException(401, "This sign-in belongs to another attempt. Please try again.")
    return claims


def passkey_domain() -> str:
    if not settings().passkey_domain:
        raise HTTPException(503, "Passkeys aren't set up on this server.")
    return settings().passkey_domain


def take_challenge(s: Session, challenge_id: uuid.UUID, user_id: uuid.UUID | None) -> bytes:
    row = s.execute(delete(Challenge).where(Challenge.id == challenge_id, Challenge.expires_at > sec.now(), Challenge.user_id.is_not_distinct_from(user_id))
                    .returning(Challenge.value)).scalar()
    if row is None:
        raise HTTPException(400, "That took too long. Please try again.")
    return row


def clean_up() -> None:
    """Runs at start-up: things nobody can use any more."""
    old = sec.now() - timedelta(days=7)
    with scoped(auth=True) as s:
        s.execute(delete(VerificationCode).where(VerificationCode.expires_at < old))
        s.execute(delete(Challenge).where(Challenge.expires_at < sec.now()))
        s.execute(delete(User).where(User.verified_at.is_(None), User.apple_sub.is_(None), User.google_sub.is_(None), User.created_at < old))
        s.execute(delete(DeviceSession).where(DeviceSession.refresh_expires_at < old))
        s.execute(delete(AuthEvent).where(AuthEvent.created_at < sec.now() - timedelta(days=180)))
