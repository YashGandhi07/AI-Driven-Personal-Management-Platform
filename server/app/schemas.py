import re
import uuid
from typing import Annotated

from email_validator import EmailNotValidError, validate_email
from pydantic import AfterValidator, BaseModel, Field


def _address(v: str) -> str:
    """An email address, or a phone number with its country code."""
    v = v.strip().lower()
    if "@" in v:
        try:
            return validate_email(v, check_deliverability=False).normalized.lower()
        except EmailNotValidError:
            raise ValueError("That email address doesn't look right.") from None
    number = "+" + re.sub(r"\D", "", v) if v.startswith("+") else ""
    if not re.fullmatch(r"\+[1-9]\d{7,14}", number):
        raise ValueError("Enter an email address, or a phone number with its country code.")
    return number


def _email(v: str) -> str:
    v = _address(v)
    if "@" not in v:
        raise ValueError("Enter an email address.")
    return v


Address = Annotated[str, Field(max_length=320), AfterValidator(_address)]
Email = Annotated[str, Field(max_length=320), AfterValidator(_email)]
Password = Annotated[str, Field(max_length=256)]
SixDigits = Annotated[str, Field(pattern=r"^[0-9]{6}$")]


class Device(BaseModel):
    name: str = Field("iPhone", max_length=80)
    platform: str = Field("ios", max_length=20)


class Start(BaseModel):
    address: Address


class Verify(BaseModel):
    address: Address
    code: SixDigits
    password: Password | None = None                # kept only when it arrives together with the code
    device: Device = Device()


class Register(BaseModel):
    address: Email
    password: Password


class Login(BaseModel):
    address: Address
    password: Password
    device: Device = Device()


class MfaLogin(BaseModel):
    mfa_token: str = Field(max_length=2000)
    code: str = Field(max_length=20)


class Refresh(BaseModel):
    refresh_token: str = Field(max_length=200)
    next_token: str = Field(pattern=r"^[A-Za-z0-9_-]{43,100}$")     # 32 random bytes chosen and saved by the app beforehand


class Reset(BaseModel):
    address: Address
    code: SixDigits
    new_password: Password


class Identity(BaseModel):
    identity_token: str = Field(max_length=8000)
    nonce: str = Field(min_length=16, max_length=200)
    device: Device = Device()


class PasskeyAnswer(BaseModel):
    challenge_id: uuid.UUID
    credential: dict
    device: Device = Device()


class PasswordChange(BaseModel):
    current_password: Password | None = None
    new_password: Password


class Code(BaseModel):
    code: str = Field(max_length=20)


class Delete(BaseModel):
    confirm: str = Field(max_length=20)
    password: Password | None = None


class Change(BaseModel):
    kind: str = Field(pattern=r"^[a-z_]{1,24}$")
    id: uuid.UUID
    mutation: str = Field(min_length=8, max_length=64)
    baseVersion: int = Field(ge=0, le=2_000_000_000)
    payload: str | None = Field(None, max_length=65_536)


class SyncSwitch(BaseModel):
    on: bool


class PushBody(BaseModel):
    epoch: uuid.UUID | None = None
    changes: list[Change] = Field(max_length=100)
