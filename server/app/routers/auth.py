"""Registration, sign-in (code, password, Apple, Google, passkey), two-factor, refresh, recovery and sign-out.
Answers never reveal whether an address has an account."""
import json
import uuid
from datetime import timedelta

import webauthn
from fastapi import APIRouter, BackgroundTasks, HTTPException, Request
from sqlalchemy import select, update
from webauthn.helpers.exceptions import WebAuthnException
from webauthn.helpers.structs import UserVerificationRequirement

from .. import schemas as sc
from .. import security as sec
from .. import services as sv
from ..config import settings
from ..db import scoped
from ..deps import UNAUTHORIZED, SignedIn
from ..models import Challenge, DeviceSession, Passkey, RecoveryCode, User

router = APIRouter(prefix="/v1/auth", tags=["auth"])
ACCEPTED = {"status": "accepted", "detail": "If that address can be used, a code is on its way."}
BAD_CREDENTIALS = HTTPException(401, "That address and password don't match.")
BAD_CODE = HTTPException(400, "That code is wrong or has expired. Request a new one.")


def _per_ip(request: Request, name: str, n: int = 20, window: int = 600) -> None:
    sv.limit(f"{name}:ip:{sv.client_ip(request)}", n, window)


def _by_address(s, address: str) -> User | None:
    return s.execute(select(User).where(User.address == address)).scalar()


def _signed_in(s, user: User, device: sc.Device, request: Request, kind: str) -> dict:
    """A session, or a short-lived challenge when the account has two-factor on."""
    if user.mfa_enabled:
        return {"mfa_token": sec.mfa_token(user.id, device.model_dump())}
    out = sv.start_session(s, user, device.model_dump())
    sv.event(kind, user.id, request, s)
    sv.notify(user, "new_sign_in", device.name)
    return out


@router.post("/start", status_code=202)
def start(body: sc.Start, request: Request):
    """Sends a code that signs in, or creates the account if there is none. The answer is the same either way."""
    _per_ip(request, "code")
    if not sv.can_reach(body.address):
        raise HTTPException(503, "Phone sign-in isn't available. Use your email address.")
    sv.limit(f"code:{body.address}", 5, 3600)
    with scoped(auth=True) as s:
        if _by_address(s, body.address) is None:
            if not settings().registration_open:
                return ACCEPTED
            s.add(User(address=body.address))
        sv.issue_code(s, body.address, "sign_in")
    return ACCEPTED


@router.post("/register", status_code=202)
def register(body: sc.Register, request: Request):
    """Checks the password, then sends the same code as /start. The password itself is sent again with the code."""
    if problem := sec.password_problem(body.password, body.address):
        raise HTTPException(422, problem)
    return start(sc.Start(address=body.address), request)


@router.post("/verify")
def verify(body: sc.Verify, request: Request):
    _per_ip(request, "verify")
    if body.password and (problem := sec.password_problem(body.password, body.address)):
        raise HTTPException(422, problem)
    if not sv.check_code(body.address, "sign_in", body.code):
        raise BAD_CODE
    with scoped(auth=True) as s:
        user = _by_address(s, body.address)
        if user is None:
            raise BAD_CODE
        if user.verified_at is None:
            user.verified_at = sec.now()
            # The code proves who owns the address, so only a password that came with it is trusted.
            user.password_hash = sec.hash_password(body.password) if body.password else None
        return _signed_in(s, user, body.device, request, "sign_in_code")


@router.post("/login")
def login(body: sc.Login, request: Request):
    _per_ip(request, "login", 30)
    sv.limit(f"login:{body.address}", 10, 900)
    with scoped(auth=True) as s:
        user = _by_address(s, body.address)
        failed = user.id if user else None
        if sec.verify_password(user.password_hash if user else None, body.password):
            if sec.needs_rehash(user.password_hash):
                user.password_hash = sec.hash_password(body.password)
            return _signed_in(s, user, body.device, request, "sign_in_password")
    sv.event("sign_in_failed", failed, request)            # after the transaction, so the failure stays logged
    raise BAD_CREDENTIALS


@router.post("/mfa")
def mfa(body: sc.MfaLogin, request: Request):
    _per_ip(request, "mfa", 30)
    claims = sec.decode(body.mfa_token, "mfa")
    if not claims:
        raise HTTPException(401, "That sign-in took too long. Please start again.")
    uid = uuid.UUID(claims["sub"])
    sv.limit(f"mfa-login:{uid}", 10, 300)
    code = body.code.strip().lower()
    with scoped(auth=True) as s:
        user = s.get(User, uid, with_for_update=True)
        if user is None or not user.mfa_enabled:
            raise UNAUTHORIZED
        kind = None
        if (step := sec.totp_step(sec.decrypt(user.mfa_secret, f"mfa:{uid}"), code, user.mfa_last_step)) is not None:
            user.mfa_last_step, kind = step, "sign_in_two_factor"
        elif s.execute(update(RecoveryCode).where(RecoveryCode.user_id == uid, RecoveryCode.used_at.is_(None),
                                                  RecoveryCode.code_hash == sec.keyed(f"recovery:{uid}:{code}")).values(used_at=sec.now())).rowcount:
            kind = "sign_in_recovery_code"
        if kind:
            out = sv.start_session(s, user, claims["dev"])
            sv.event(kind, uid, request, s)
            sv.notify(user, "new_sign_in", claims["dev"]["name"])
            return out
    sv.event("two_factor_failed", uid, request)
    raise HTTPException(401, "That code isn't right.")


@router.post("/refresh")
def refresh(body: sc.Refresh, request: Request):
    """Each refresh token works once. An already used one means it was copied, so that session ends.

    The app chooses the next token and saves it before asking. If the answer gets lost, it asks again with the same pair
    and gets the same result, so a dropped connection is never mistaken for a copied token."""
    _per_ip(request, "refresh", 120)
    h, new = sec.token_hash(body.refresh_token), sec.token_hash(body.next_token)
    if h == new:
        raise HTTPException(422, "The next token must be a new one.")
    with scoped(auth=True) as s:                         # commits the revocation below before answering 401
        sess = s.execute(select(DeviceSession).where(DeviceSession.refresh_hash == h).with_for_update()).scalar()
        if sess is None:
            reused = s.execute(select(DeviceSession).where(DeviceSession.previous_refresh_hash == h).with_for_update()).scalar()
            if reused and reused.revoked_at is None:
                if reused.refresh_hash == new and reused.refresh_expires_at > sec.now():
                    return sv.tokens(reused.user_id, reused.id)
                reused.revoked_at = sec.now()
                sv.event("refresh_reuse_revoked", reused.user_id, request, s)
        elif not sess.revoked_at and sess.refresh_expires_at > sec.now():
            sess.previous_refresh_hash, sess.refresh_hash, sess.last_seen_at = h, new, sec.now()
            return sv.tokens(sess.user_id, sess.id)
    raise UNAUTHORIZED


@router.post("/forgot", status_code=202)
def forgot(body: sc.Start, request: Request, later: BackgroundTasks):
    _per_ip(request, "code")
    sv.limit(f"code:{body.address}", 5, 3600)

    def send():
        with scoped(auth=True) as s:
            user = _by_address(s, body.address)
            if user is not None and user.verified_at is not None:
                sv.issue_code(s, body.address, "reset_password")
    later.add_task(send)                                   # after the answer, so its timing doesn't say if the account exists
    return ACCEPTED


@router.post("/reset-password")
def reset_password(body: sc.Reset, request: Request):
    _per_ip(request, "reset")
    if problem := sec.password_problem(body.new_password, body.address):
        raise HTTPException(422, problem)
    if not sv.check_code(body.address, "reset_password", body.code):
        raise BAD_CODE
    with scoped(auth=True) as s:
        user = _by_address(s, body.address)
        user.password_hash = sec.hash_password(body.new_password)
        s.execute(update(DeviceSession).where(DeviceSession.user_id == user.id, DeviceSession.revoked_at.is_(None)).values(revoked_at=sec.now()))
        sv.event("password_reset", user.id, request, s)
        sv.notify(user, "password_changed")
    return {"detail": "Password changed. You've been signed out everywhere."}


def _identity(provider: str, body: sc.Identity, request: Request) -> dict:
    _per_ip(request, provider, 30)
    claims = sv.verify_identity(provider, body.identity_token, body.nonce)
    column = getattr(User, f"{provider}_sub")
    proven = claims.get("email") if str(claims.get("email_verified")).lower() == "true" else None
    with scoped(auth=True) as s:
        user = s.execute(select(User).where(column == claims["sub"])).scalar()
        if user is None:
            if not settings().registration_open:
                raise HTTPException(403, "Avenure isn't accepting new accounts right now.")
            # An address that already has an account isn't linked by itself: its owner must sign in there.
            free = proven and _by_address(s, proven.lower()) is None
            user = User(address=proven.lower() if free else None, verified_at=sec.now() if free else None, **{f"{provider}_sub": claims["sub"]})
            s.add(user)
            s.flush()
        return _signed_in(s, user, body.device, request, f"sign_in_{provider}")


@router.post("/apple")
def apple(body: sc.Identity, request: Request):
    return _identity("apple", body, request)


@router.post("/google")
def google(body: sc.Identity, request: Request):
    return _identity("google", body, request)


@router.post("/passkey/options")
def passkey_options(request: Request):
    _per_ip(request, "passkey", 60)
    options = webauthn.generate_authentication_options(rp_id=sv.passkey_domain(), user_verification=UserVerificationRequirement.REQUIRED)
    with scoped(auth=True) as s:
        row = Challenge(value=options.challenge, expires_at=sec.now() + timedelta(minutes=5))
        s.add(row)
        s.flush()
        return {"challenge_id": row.id, "options": json.loads(webauthn.options_to_json(options))}


@router.post("/passkey")
def passkey(body: sc.PasskeyAnswer, request: Request):
    _per_ip(request, "passkey", 60)
    domain = sv.passkey_domain()
    with scoped(auth=True) as s:
        challenge = sv.take_challenge(s, body.challenge_id, None)
    refused = HTTPException(401, "That passkey wasn't accepted.")
    with scoped(auth=True) as s:
        try:
            key = s.get(Passkey, webauthn.base64url_to_bytes(str(body.credential.get("rawId", ""))), with_for_update=True)
            if key is None:
                raise refused
            ok = webauthn.verify_authentication_response(credential=body.credential, expected_challenge=challenge, expected_rp_id=domain,
                                                         expected_origin=f"https://{domain}", credential_public_key=key.public_key,
                                                         credential_current_sign_count=key.sign_count, require_user_verification=True)
        except (WebAuthnException, ValueError, KeyError, TypeError) as e:
            raise refused from e
        key.sign_count = ok.new_sign_count
        user = s.get(User, key.user_id)
        # The device checked a face, finger or passcode, so a passkey already is two factors.
        out = sv.start_session(s, user, body.device.model_dump())
        sv.event("sign_in_passkey", user.id, request, s)
        sv.notify(user, "new_sign_in", body.device.name)
        return out


@router.post("/logout", status_code=204)
def logout(c: SignedIn):
    c.session.revoked_at = sec.now()
