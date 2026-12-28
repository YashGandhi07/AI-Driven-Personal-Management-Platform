import uuid
from datetime import datetime

from sqlalchemy import BigInteger, DateTime, ForeignKey, LargeBinary, String, func
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column


class Base(DeclarativeBase):
    type_annotation_map = {datetime: DateTime(timezone=True), bytes: LargeBinary}


def _id():
    return mapped_column(primary_key=True, default=uuid.uuid4)


def _now():
    return mapped_column(server_default=func.now())


def _owner(**kw):
    return mapped_column(ForeignKey("users.id", ondelete="CASCADE"), **kw)


class User(Base):
    __tablename__ = "users"
    id: Mapped[uuid.UUID] = _id()
    address: Mapped[str | None] = mapped_column(String(320), unique=True)      # an email address or a phone number (+1…)
    verified_at: Mapped[datetime | None]
    password_hash: Mapped[str | None] = mapped_column(String(255))
    apple_sub: Mapped[str | None] = mapped_column(String(255), unique=True)
    google_sub: Mapped[str | None] = mapped_column(String(255), unique=True)
    mfa_secret: Mapped[bytes | None]
    mfa_pending_secret: Mapped[bytes | None]
    mfa_enabled: Mapped[bool] = mapped_column(default=False)
    mfa_last_step: Mapped[int | None] = mapped_column(BigInteger)
    created_at: Mapped[datetime] = _now()


class DeviceSession(Base):
    __tablename__ = "sessions"
    id: Mapped[uuid.UUID] = _id()
    user_id: Mapped[uuid.UUID] = _owner()
    device_name: Mapped[str] = mapped_column(String(80))
    platform: Mapped[str] = mapped_column(String(20))
    created_at: Mapped[datetime] = _now()
    last_seen_at: Mapped[datetime] = _now()
    authenticated_at: Mapped[datetime] = _now()
    revoked_at: Mapped[datetime | None]
    refresh_hash: Mapped[str] = mapped_column(String(64), unique=True)
    previous_refresh_hash: Mapped[str | None] = mapped_column(String(64))
    refresh_expires_at: Mapped[datetime]


class VerificationCode(Base):
    __tablename__ = "verification_codes"
    id: Mapped[uuid.UUID] = _id()
    address: Mapped[str] = mapped_column(String(320))
    purpose: Mapped[str] = mapped_column(String(20))
    code_hash: Mapped[str] = mapped_column(String(64))
    attempts: Mapped[int] = mapped_column(default=0)
    expires_at: Mapped[datetime]
    consumed_at: Mapped[datetime | None]
    created_at: Mapped[datetime] = _now()


class RecoveryCode(Base):
    __tablename__ = "recovery_codes"
    id: Mapped[uuid.UUID] = _id()
    user_id: Mapped[uuid.UUID] = _owner()
    code_hash: Mapped[str] = mapped_column(String(64))
    used_at: Mapped[datetime | None]


class Passkey(Base):
    __tablename__ = "passkeys"
    id: Mapped[bytes] = mapped_column(primary_key=True)                        # the credential id
    user_id: Mapped[uuid.UUID] = _owner()
    public_key: Mapped[bytes]
    sign_count: Mapped[int] = mapped_column(BigInteger)
    name: Mapped[str] = mapped_column(String(80))
    created_at: Mapped[datetime] = _now()


class Challenge(Base):
    """A passkey challenge. Deleted when used, so an answer can't be sent twice."""
    __tablename__ = "challenges"
    id: Mapped[uuid.UUID] = _id()
    value: Mapped[bytes]
    user_id: Mapped[uuid.UUID | None] = _owner()
    expires_at: Mapped[datetime]


class AuthEvent(Base):
    """What happened and when, with a keyed hash of the IP address: never the address, a code or a password."""
    __tablename__ = "auth_events"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    user_id: Mapped[uuid.UUID | None] = _owner()
    kind: Mapped[str] = mapped_column(String(40))
    ip_hmac: Mapped[str | None] = mapped_column(String(64))
    created_at: Mapped[datetime] = _now()


class SyncState(Base):
    """One row per account. Locking it puts that account's writes in one order, so a reader never skips one."""
    __tablename__ = "sync_state"
    user_id: Mapped[uuid.UUID] = _owner(primary_key=True)
    seq: Mapped[int] = mapped_column(BigInteger)
    epoch: Mapped[uuid.UUID]                                                    # changes when the server's copy starts over
    enabled: Mapped[bool]


class Stored(Base):
    __tablename__ = "records"
    user_id: Mapped[uuid.UUID] = _owner(primary_key=True)
    kind: Mapped[str] = mapped_column(String(24), primary_key=True)
    id: Mapped[uuid.UUID] = mapped_column(primary_key=True)
    version: Mapped[int]
    seq: Mapped[int] = mapped_column(BigInteger)
    mutation: Mapped[str] = mapped_column(String(64))
    payload: Mapped[bytes | None]                                              # encrypted; null = deleted
    updated_at: Mapped[datetime]
