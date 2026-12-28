"""The signed-in person's account. Every query here runs under row-level security for this person only."""
import json
import uuid
from datetime import timedelta

import pyotp
import webauthn
from fastapi import APIRouter, HTTPException, Request
from sqlalchemy import delete, select, update
from webauthn.helpers.exceptions import WebAuthnException
from webauthn.helpers.structs import AuthenticatorSelectionCriteria, PublicKeyCredentialDescriptor, ResidentKeyRequirement, UserVerificationRequirement

from .. import schemas as sc
from .. import security as sec
from .. import services as sv
from ..config import settings
from ..deps import Caller, SignedIn
from ..models import AuthEvent, Challenge, DeviceSession, Passkey, RecoveryCode, Stored

router = APIRouter(prefix="/v1/me", tags=["account"])


def _recent(c: Caller) -> bool:
    return sec.now() - c.session.authenticated_at < timedelta(minutes=settings().reauth_minutes)


def _require_recent(c: Caller) -> None:
    """A stolen session alone must not be able to change how the account is protected."""
    if not _recent(c):
        raise HTTPException(403, "confirm_identity")


def _require_totp(c: Caller, code: str) -> None:
    if not c.user.mfa_enabled:
        raise HTTPException(400, "Two-factor authentication is off.")
    sv.limit(f"mfa:{c.user.id}", 5, 300)
    step = sec.totp_step(sec.decrypt(c.user.mfa_secret, f"mfa:{c.user.id}"), code.strip(), c.user.mfa_last_step)
    if step is None:
        raise HTTPException(400, "That code isn't right.")
    c.user.mfa_last_step = step


def _new_recovery(c: Caller) -> list[str]:
    c.db.execute(delete(RecoveryCode).where(RecoveryCode.user_id == c.user.id))
    codes = sec.new_recovery_codes()
    c.db.add_all(RecoveryCode(user_id=c.user.id, code_hash=sec.keyed(f"recovery:{c.user.id}:{x}")) for x in codes)
    return codes


@router.get("")
def me(c: SignedIn):
    u = c.user
    return {"id": u.id, "address": u.address, "has_password": u.password_hash is not None, "apple": u.apple_sub is not None,
            "google": u.google_sub is not None, "two_factor": u.mfa_enabled, "created_at": u.created_at, "confirmed_recently": _recent(c)}


@router.post("/confirm/code", status_code=202)
def confirm_code(c: SignedIn):
    if not c.user.address:
        raise HTTPException(400, "Sign out and in again to confirm it's you.")
    sv.limit(f"code:{c.user.address}", 5, 3600)
    from ..db import scoped
    with scoped(auth=True) as s:
        sv.issue_code(s, c.user.address, "confirm")
    return {"detail": "A code is on its way."}


@router.post("/confirm")
def confirm(body: sc.Delete, c: SignedIn):
    """Confirms the person is present, by password or by the code from /confirm/code."""
    sv.limit(f"confirm:{c.user.id}", 5, 900)
    ok = sec.verify_password(c.user.password_hash, body.password) if body.password else sv.check_code(c.user.address or "", "confirm", body.confirm)
    if not ok:
        raise HTTPException(400, "That isn't right.")
    c.session.authenticated_at = sec.now()
    return {"detail": "Confirmed."}


@router.post("/password")
def change_password(body: sc.PasswordChange, request: Request, c: SignedIn):
    sv.limit(f"password:{c.user.id}", 5, 900)
    if c.user.password_hash:
        if not sec.verify_password(c.user.password_hash, body.current_password or ""):
            raise HTTPException(400, "Your current password isn't right.")
    else:
        _require_recent(c)
    if problem := sec.password_problem(body.new_password, c.user.address):
        raise HTTPException(422, problem)
    c.user.password_hash = sec.hash_password(body.new_password)
    c.db.execute(update(DeviceSession).where(DeviceSession.user_id == c.user.id, DeviceSession.id != c.session.id,
                                             DeviceSession.revoked_at.is_(None)).values(revoked_at=sec.now()))
    sv.event("password_changed", c.user.id, request, c.db)
    sv.notify(c.user, "password_changed")
    return {"detail": "Password changed. Other devices have been signed out."}


@router.get("/devices")
def devices(c: SignedIn):
    rows = c.db.execute(select(DeviceSession).where(DeviceSession.revoked_at.is_(None), DeviceSession.refresh_expires_at > sec.now())
                        .order_by(DeviceSession.last_seen_at.desc())).scalars()
    return [{"id": s.id, "name": s.device_name, "platform": s.platform, "created_at": s.created_at, "last_seen_at": s.last_seen_at,
             "current": s.id == c.session.id} for s in rows]


@router.delete("/devices/{device_id}", status_code=204)
def revoke(device_id: uuid.UUID, request: Request, c: SignedIn):
    sess = c.db.get(DeviceSession, device_id)              # row-level security hides other people's devices
    if sess is None or sess.revoked_at:
        raise HTTPException(404, "That device isn't signed in.")
    sess.revoked_at = sec.now()
    sv.event("device_signed_out", c.user.id, request, c.db)


@router.post("/devices/sign-out-others")
def revoke_others(request: Request, c: SignedIn):
    n = c.db.execute(update(DeviceSession).where(DeviceSession.id != c.session.id, DeviceSession.revoked_at.is_(None)).values(revoked_at=sec.now())).rowcount
    sv.event("devices_signed_out", c.user.id, request, c.db)
    return {"signed_out": n}


@router.post("/two-factor/setup")
def mfa_setup(c: SignedIn):
    if c.user.mfa_enabled:
        raise HTTPException(409, "Two-factor authentication is already on.")
    _require_recent(c)
    secret = pyotp.random_base32()
    c.user.mfa_pending_secret = sec.encrypt(secret, f"mfa:{c.user.id}")
    return {"secret": secret, "uri": pyotp.TOTP(secret).provisioning_uri(name=c.user.address or "account", issuer_name="Avenure")}


@router.post("/two-factor/confirm")
def mfa_confirm(body: sc.Code, request: Request, c: SignedIn):
    if not c.user.mfa_pending_secret:
        raise HTTPException(400, "Start two-factor setup first.")
    sv.limit(f"mfa:{c.user.id}", 5, 300)
    step = sec.totp_step(sec.decrypt(c.user.mfa_pending_secret, f"mfa:{c.user.id}"), body.code.strip(), None)
    if step is None:
        raise HTTPException(400, "That code isn't right. Check the time on your device and try again.")
    c.user.mfa_secret, c.user.mfa_pending_secret, c.user.mfa_enabled, c.user.mfa_last_step = c.user.mfa_pending_secret, None, True, step
    codes = _new_recovery(c)
    sv.event("two_factor_on", c.user.id, request, c.db)
    sv.notify(c.user, "mfa_enabled")
    return {"recovery_codes": codes}


@router.post("/two-factor/disable")
def mfa_disable(body: sc.Code, request: Request, c: SignedIn):
    _require_totp(c, body.code)
    c.user.mfa_secret, c.user.mfa_enabled, c.user.mfa_last_step = None, False, None
    c.db.execute(delete(RecoveryCode).where(RecoveryCode.user_id == c.user.id))
    sv.event("two_factor_off", c.user.id, request, c.db)
    sv.notify(c.user, "mfa_disabled")
    return {"detail": "Two-factor authentication is off."}


@router.post("/two-factor/recovery-codes")
def mfa_recovery_codes(body: sc.Code, request: Request, c: SignedIn):
    _require_totp(c, body.code)
    codes = _new_recovery(c)
    sv.event("recovery_codes_replaced", c.user.id, request, c.db)
    return {"recovery_codes": codes}


@router.get("/passkeys")
def passkeys(c: SignedIn):
    return [{"id": webauthn.helpers.bytes_to_base64url(k.id), "name": k.name, "created_at": k.created_at}
            for k in c.db.execute(select(Passkey).order_by(Passkey.created_at)).scalars()]


@router.post("/passkeys/options")
def passkey_options(c: SignedIn):
    domain = sv.passkey_domain()
    _require_recent(c)
    options = webauthn.generate_registration_options(
        rp_id=domain, rp_name="Avenure", user_id=c.user.id.bytes, user_name=c.user.address or "Avenure account",
        authenticator_selection=AuthenticatorSelectionCriteria(resident_key=ResidentKeyRequirement.REQUIRED, user_verification=UserVerificationRequirement.REQUIRED),
        exclude_credentials=[PublicKeyCredentialDescriptor(id=k) for k in c.db.execute(select(Passkey.id)).scalars()])
    row = Challenge(value=options.challenge, user_id=c.user.id, expires_at=sec.now() + timedelta(minutes=5))
    c.db.add(row)
    c.db.flush()
    return {"challenge_id": row.id, "options": json.loads(webauthn.options_to_json(options))}


@router.post("/passkeys", status_code=201)
def add_passkey(body: sc.PasskeyAnswer, request: Request, c: SignedIn):
    domain = sv.passkey_domain()
    challenge = sv.take_challenge(c.db, body.challenge_id, c.user.id)
    try:
        ok = webauthn.verify_registration_response(credential=body.credential, expected_challenge=challenge, expected_rp_id=domain,
                                                   expected_origin=f"https://{domain}", require_user_verification=True)
    except (WebAuthnException, ValueError, KeyError, TypeError) as e:
        raise HTTPException(400, "That passkey couldn't be saved.") from e
    c.db.add(Passkey(id=ok.credential_id, user_id=c.user.id, public_key=ok.credential_public_key, sign_count=ok.sign_count, name=body.device.name))
    sv.event("passkey_added", c.user.id, request, c.db)
    sv.notify(c.user, "passkey_added", body.device.name)
    return {"detail": "Passkey saved."}


@router.delete("/passkeys/{passkey_id}", status_code=204)
def remove_passkey(passkey_id: str, request: Request, c: SignedIn):
    try:
        raw = webauthn.base64url_to_bytes(passkey_id)
    except ValueError:
        raw = b""
    if not c.db.execute(delete(Passkey).where(Passkey.id == raw)).rowcount:
        raise HTTPException(404, "That passkey doesn't exist.")
    sv.event("passkey_removed", c.user.id, request, c.db)


@router.get("/events")
def events(c: SignedIn):
    rows = c.db.execute(select(AuthEvent).order_by(AuthEvent.id.desc()).limit(50)).scalars()
    return [{"kind": e.kind, "at": e.created_at} for e in rows]


@router.get("/export")
def export(c: SignedIn):
    """Everything the server holds about this person, without secrets and hashes."""
    sv.limit(f"export:{c.user.id}", 10, 3600)
    rows = c.db.execute(select(Stored).where(Stored.payload.is_not(None)).order_by(Stored.kind, Stored.updated_at)).scalars()
    return {"account": me(c), "devices": devices(c), "passkeys": passkeys(c), "security_log": events(c),
            "records": [{"kind": r.kind, "id": r.id, "updated_at": r.updated_at, "data": json.loads(sec.decrypt(r.payload, f"{r.user_id}:{r.kind}:{r.id}"))} for r in rows]}


@router.delete("/synced-data", status_code=204)
def delete_synced(c: SignedIn):
    """Turning sync off with "remove the copy on the server". The account stays."""
    from ..models import SyncState
    c.db.execute(delete(Stored))
    c.db.execute(delete(SyncState))


@router.delete("", status_code=204)
def delete_account(body: sc.Delete, c: SignedIn):
    if body.confirm != "DELETE":
        raise HTTPException(400, "Type DELETE to confirm.")
    sv.limit(f"delete:{c.user.id}", 5, 900)
    if body.password is not None and c.user.password_hash:
        if not sec.verify_password(c.user.password_hash, body.password):
            raise HTTPException(400, "Your password isn't right.")
    else:
        _require_recent(c)
    sv.notify(c.user, "account_deleted")
    c.db.delete(c.user)                                     # everything else goes with it (on delete cascade)
