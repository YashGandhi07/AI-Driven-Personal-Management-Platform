import hashlib
import secrets
from datetime import UTC, datetime, timedelta

import jwt
import pyotp
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa
from sqlalchemy import text

from app import services
from app.config import Settings, settings

from .conftest import PASSWORD, bearer, last_code, wrong

ME = "yash@example.com"


def login(client, address=ME, password=PASSWORD, name="Mac"):
    return client.post("/v1/auth/login", json={"address": address, "password": password, "device": {"name": name, "platform": "macos"}})


def test_a_code_creates_an_account_and_later_signs_in(client):
    first = client.post("/v1/auth/start", json={"address": " Yash@Example.com "})
    a = client.post("/v1/auth/verify", json={"address": ME, "code": last_code(ME)}).json()
    again = client.post("/v1/auth/start", json={"address": ME})
    b = client.post("/v1/auth/verify", json={"address": ME, "code": last_code(ME)}).json()
    me = client.get("/v1/me", headers=bearer(a)).json()
    assert me["address"] == ME and not me["has_password"] and me["id"] == client.get("/v1/me", headers=bearer(b)).json()["id"]
    assert (first.status_code, first.json()) == (again.status_code, again.json())           # says nothing about the account


@pytest.mark.parametrize("typed, stored", [("+1 (416) 555-0142", "+14165550142"), ("+44 20 7946 0958", "+442079460958")])
def test_phone_numbers_work_like_addresses(client, typed, stored):
    client.post("/v1/auth/start", json={"address": typed})
    r = client.post("/v1/auth/verify", json={"address": stored, "code": last_code(stored)})
    assert client.get("/v1/me", headers=bearer(r.json())).json()["address"] == stored


@pytest.mark.parametrize("bad", ["", "yash", "4165550142", "+123", "a@b", "+1416555014299999999", "yash@example.com\nBcc: x@y.com"])
def test_unusable_addresses_are_refused(client, bad):
    assert client.post("/v1/auth/start", json={"address": bad}).status_code == 422


def test_phone_is_refused_when_no_text_service_is_set_up(client, monkeypatch):
    monkeypatch.setattr(settings(), "sms_backend", "none")
    assert client.post("/v1/auth/start", json={"address": "+14165550142"}).status_code == 503


@pytest.mark.parametrize("password", ["short", "password123", "aaaaaaaaaaaaaa", "yashgandhi-secret", "x" * 129])
def test_weak_passwords_are_refused(client, password):
    assert client.post("/v1/auth/register", json={"address": "yashgandhi@example.com", "password": password}).status_code == 422


def test_password_sign_in(client, account):
    account()
    assert login(client).status_code == 200
    assert login(client, password="wrong password!").status_code == login(client, "nobody@example.com").status_code == 401
    assert login(client, password="wrong password!").json() == login(client, "nobody@example.com").json()


def test_a_password_sent_before_confirmation_never_works(client):
    """Someone registers an address they don't own; the owner then confirms it without a password."""
    client.post("/v1/auth/register", json={"address": ME, "password": "the strangers password"})
    client.post("/v1/auth/verify", json={"address": ME, "code": last_code(ME)})
    assert login(client, password="the strangers password").status_code == 401


def test_a_code_cannot_set_the_password_of_an_existing_account(client, account):
    account()
    client.post("/v1/auth/start", json={"address": ME})
    client.post("/v1/auth/verify", json={"address": ME, "code": last_code(ME), "password": "a different passphrase"})
    assert login(client, password="a different passphrase").status_code == 401 and login(client).status_code == 200


def test_a_code_works_once(client, account):
    account()
    assert client.post("/v1/auth/verify", json={"address": ME, "code": last_code(ME)}).status_code == 400


def test_a_new_code_replaces_the_old_one(client):
    client.post("/v1/auth/start", json={"address": ME})
    old = last_code(ME)
    client.post("/v1/auth/start", json={"address": ME})
    if old != last_code(ME):
        assert client.post("/v1/auth/verify", json={"address": ME, "code": old}).status_code == 400
    assert client.post("/v1/auth/verify", json={"address": ME, "code": last_code(ME)}).status_code == 200


def test_a_code_dies_after_five_wrong_guesses(client):
    client.post("/v1/auth/start", json={"address": ME})
    good = last_code(ME)
    for _ in range(5):
        assert client.post("/v1/auth/verify", json={"address": ME, "code": wrong(good)}).status_code == 400
    assert client.post("/v1/auth/verify", json={"address": ME, "code": good}).status_code == 400


def test_an_expired_code_is_refused(client, database):
    client.post("/v1/auth/start", json={"address": ME})
    with database.connect() as c:
        c.execute(text("update verification_codes set expires_at = now() - interval '1 second'"))
    assert client.post("/v1/auth/verify", json={"address": ME, "code": last_code(ME)}).status_code == 400


def test_a_code_for_one_purpose_or_person_is_useless_for_another(client, account):
    account()
    account("other@example.com")
    client.post("/v1/auth/forgot", json={"address": ME})
    code = last_code(ME, "reset_password")
    assert client.post("/v1/auth/verify", json={"address": ME, "code": code}).status_code == 400
    assert client.post("/v1/auth/reset-password", json={"address": "other@example.com", "code": code, "new_password": "taken over passphrase"}).status_code == 400


def refresh(client, old, new):
    return client.post("/v1/auth/refresh", json={"refresh_token": old, "next_token": new})


def test_refresh_rotates_and_a_copied_token_ends_the_session(client, account):
    h, second = account(), secrets.token_urlsafe(32)
    fresh = refresh(client, h["X-Refresh"], second)
    assert client.get("/v1/me", headers=bearer(fresh.json())).status_code == 200
    assert refresh(client, h["X-Refresh"], secrets.token_urlsafe(32)).status_code == 401          # a thief with the old one
    assert refresh(client, second, secrets.token_urlsafe(32)).status_code == 401
    assert client.get("/v1/me", headers=bearer(fresh.json())).status_code == 401


def test_a_lost_refresh_answer_can_be_asked_for_again(client, account):
    old, new = account()["X-Refresh"], secrets.token_urlsafe(32)
    assert [refresh(client, old, new).status_code for _ in range(3)] == [200] * 3
    assert refresh(client, new, secrets.token_urlsafe(32)).status_code == 200


@pytest.mark.parametrize("new", ["", "short", "x" * 42, "y" * 101])
def test_a_weak_next_token_is_refused(client, account, new):
    assert refresh(client, account()["X-Refresh"], new).status_code == 422


def test_sign_out_takes_effect_immediately(client, account):
    h = account()
    assert client.post("/v1/auth/logout", headers=h).status_code == 204
    assert client.get("/v1/me", headers=h).status_code == 401
    assert refresh(client, h["X-Refresh"], secrets.token_urlsafe(32)).status_code == 401


def test_devices_can_be_seen_and_signed_out(client, account):
    phone, mac = account(), bearer(login(client).json())
    found = client.get("/v1/me/devices", headers=phone).json()
    assert {(d["name"], d["current"]) for d in found} == {("iPhone", True), ("Mac", False)}
    assert client.delete(f"/v1/me/devices/{next(d['id'] for d in found if not d['current'])}", headers=phone).status_code == 204
    assert client.get("/v1/me", headers=mac).status_code == 401 and client.get("/v1/me", headers=phone).status_code == 200


def test_sign_out_others_keeps_this_device(client, account):
    phone, macs = account(), [bearer(login(client).json()) for _ in range(2)]
    assert client.post("/v1/me/devices/sign-out-others", headers=phone).json() == {"signed_out": 2}
    assert [client.get("/v1/me", headers=h).status_code for h in [phone, *macs]] == [200, 401, 401]


def otp(secret, step=0):
    return pyotp.TOTP(secret).generate_otp(int(datetime.now(UTC).timestamp()) // 30 + step)


def two_factor(client, h):
    secret = client.post("/v1/me/two-factor/setup", headers=h).json()["secret"]
    return secret, client.post("/v1/me/two-factor/confirm", headers=h, json={"code": otp(secret, -1)}).json()["recovery_codes"]


def test_two_factor_guards_every_way_in(client, account):
    secret, codes = two_factor(client, account())
    assert len(set(codes)) == 10
    step = login(client).json()
    assert list(step) == ["mfa_token"]
    assert client.post("/v1/auth/mfa", json={"mfa_token": step["mfa_token"], "code": otp(secret, -1)}).status_code == 401     # already used
    assert client.post("/v1/auth/mfa", json={"mfa_token": step["mfa_token"], "code": otp(secret)}).status_code == 200
    client.post("/v1/auth/start", json={"address": ME})
    assert list(client.post("/v1/auth/verify", json={"address": ME, "code": last_code(ME)}).json()) == ["mfa_token"]
    client.post("/v1/auth/forgot", json={"address": ME})
    client.post("/v1/auth/reset-password", json={"address": ME, "code": last_code(ME, "reset_password"), "new_password": "a brand new passphrase"})
    assert list(login(client, password="a brand new passphrase").json()) == ["mfa_token"]


def test_a_recovery_code_works_once_and_only_for_its_owner(client, account):
    _, mine = two_factor(client, account())
    two_factor(client, account("other@example.com"))
    other = login(client, "other@example.com").json()["mfa_token"]
    assert client.post("/v1/auth/mfa", json={"mfa_token": other, "code": mine[0]}).status_code == 401
    assert [client.post("/v1/auth/mfa", json={"mfa_token": login(client).json()["mfa_token"], "code": mine[0].upper()}).status_code for _ in range(2)] == [200, 401]


def test_the_two_factor_ticket_is_not_a_session(client, account):
    two_factor(client, account())
    ticket = login(client).json()["mfa_token"]
    assert client.get("/v1/me", headers={"Authorization": f"Bearer {ticket}"}).status_code == 401


def test_two_factor_off_needs_a_code(client, account):
    h = account()
    secret, _ = two_factor(client, h)
    assert client.post("/v1/me/two-factor/disable", headers=h, json={"code": wrong(otp(secret))}).status_code == 400
    assert client.post("/v1/me/two-factor/disable", headers=h, json={"code": otp(secret)}).status_code == 200
    assert "access_token" in login(client).json()


def test_new_recovery_codes_replace_the_old(client, account):
    h = account()
    secret, old = two_factor(client, h)
    new = client.post("/v1/me/two-factor/recovery-codes", headers=h, json={"code": otp(secret)}).json()["recovery_codes"]
    assert not set(old) & set(new)
    assert client.post("/v1/auth/mfa", json={"mfa_token": login(client).json()["mfa_token"], "code": old[0]}).status_code == 401


def age(database, minutes=30):
    with database.connect() as c:
        c.execute(text("update sessions set authenticated_at = now() - make_interval(mins => :m)"), {"m": minutes})


@pytest.mark.parametrize("method, path, body", [("POST", "/v1/me/two-factor/setup", None), ("POST", "/v1/me/passkeys/options", None), ("DELETE", "/v1/me", {"confirm": "DELETE"})])
def test_an_old_session_must_confirm_before_sensitive_changes(client, account, database, method, path, body):
    h = account()
    age(database)
    r = client.request(method, path, headers=h, json=body)
    assert (r.status_code, r.json()["detail"]) == (403, "confirm_identity")
    assert client.post("/v1/me/confirm", headers=h, json={"confirm": "", "password": "not my password"}).status_code == 400
    assert client.post("/v1/me/confirm", headers=h, json={"confirm": "", "password": PASSWORD}).status_code == 200
    assert client.request(method, path, headers=h, json=body).status_code < 300


def test_confirming_by_code(client, account, database):
    h = account()
    age(database)
    client.post("/v1/me/confirm/code", headers=h)
    assert client.post("/v1/me/confirm", headers=h, json={"confirm": wrong(last_code(ME, "confirm"))}).status_code == 400
    assert client.post("/v1/me/confirm", headers=h, json={"confirm": last_code(ME, "confirm")}).status_code == 200
    assert client.get("/v1/me", headers=h).json()["confirmed_recently"]


def test_reset_signs_out_everywhere(client, account):
    h = account()
    client.post("/v1/auth/forgot", json={"address": ME})
    assert client.post("/v1/auth/reset-password", json={"address": ME, "code": last_code(ME, "reset_password"), "new_password": "a brand new passphrase"}).status_code == 200
    assert client.get("/v1/me", headers=h).status_code == 401 and login(client).status_code == 401
    assert login(client, password="a brand new passphrase").status_code == 200


def test_forgot_password_does_not_say_who_has_an_account(client, account):
    account()
    a, b = (client.post("/v1/auth/forgot", json={"address": x}) for x in (ME, "nobody@example.com"))
    assert (a.status_code, a.json()) == (b.status_code, b.json()) and not any(s[0] == "nobody@example.com" for s in services.SENT)


def test_changing_the_password_signs_out_other_devices(client, account):
    phone, mac = account(), bearer(login(client).json())
    assert client.post("/v1/me/password", headers=phone, json={"current_password": "nope nope nope", "new_password": "another passphrase"}).status_code == 400
    assert client.post("/v1/me/password", headers=phone, json={"current_password": PASSWORD, "new_password": "another passphrase"}).status_code == 200
    assert [client.get("/v1/me", headers=h).status_code for h in (phone, mac)] == [200, 401]


def test_guessing_is_slowed_down(client, account):
    account()
    assert [login(client, password="wrong password!").status_code for _ in range(11)] == [401] * 10 + [429]


def test_codes_are_not_sent_without_limit(client):
    assert [client.post("/v1/auth/start", json={"address": ME}).status_code for _ in range(6)] == [202] * 5 + [429]


@pytest.mark.parametrize("token", ["", "nonsense", "a.b.c"])
def test_malformed_tokens_are_refused(client, token):
    assert client.get("/v1/me", headers={"Authorization": f"Bearer {token}"}).status_code == 401


def test_forged_and_expired_tokens_are_refused(client, account):
    claims = jwt.decode(account()["Authorization"][7:], options={"verify_signature": False})
    for t in (jwt.encode(claims, "not-the-secret-not-the-secret-123456", algorithm="HS256"), jwt.encode(claims, None, algorithm="none"),
              jwt.encode(claims | {"exp": 1}, settings().jwt_secret, algorithm="HS256"), jwt.encode(claims | {"typ": "mfa"}, settings().jwt_secret, algorithm="HS256")):
        assert client.get("/v1/me", headers={"Authorization": f"Bearer {t}"}).status_code == 401


# Apple and Google

KEY = rsa.generate_private_key(public_exponent=65537, key_size=2048)
NONCE = "a-long-random-nonce-value"


@pytest.fixture
def provider(monkeypatch):
    monkeypatch.setattr(services, "provider_key", lambda name, token: KEY.public_key())


def identity(name, key=KEY, **over):
    now = datetime.now(UTC)
    claims = {"iss": services.PROVIDERS[name][1][0], "aud": getattr(settings(), f"{name}_audience"), "sub": "001234.abc", "iat": now, "exp": now + timedelta(minutes=5),
              "email": ME, "email_verified": True, "nonce": hashlib.sha256(NONCE.encode()).hexdigest()} | over
    return {"identity_token": jwt.encode({k: v for k, v in claims.items() if v is not None}, key, algorithm="RS256"), "nonce": NONCE}


@pytest.mark.parametrize("name", ["apple", "google"])
def test_provider_sign_in(client, provider, name):
    ids = {client.get("/v1/me", headers=bearer(client.post(f"/v1/auth/{name}", json=identity(name)).json())).json()["id"] for _ in range(2)}
    assert len(ids) == 1


@pytest.mark.parametrize("name", ["apple", "google"])
@pytest.mark.parametrize("change", [{"aud": "someone.else"}, {"iss": "https://evil.example"}, {"exp": 1}, {"nonce": "x"}, {"nonce": None}, {"sub": None}])
def test_provider_tokens_for_someone_else_are_refused(client, provider, name, change):
    assert client.post(f"/v1/auth/{name}", json=identity(name, **change)).status_code == 401


def test_a_token_signed_by_another_key_is_refused(client, provider):
    assert client.post("/v1/auth/apple", json=identity("apple", key=rsa.generate_private_key(public_exponent=65537, key_size=2048))).status_code == 401


def test_a_provider_does_not_take_over_an_existing_address(client, account, provider):
    mine = client.get("/v1/me", headers=account()).json()["id"]
    theirs = client.get("/v1/me", headers=bearer(client.post("/v1/auth/google", json=identity("google")).json())).json()
    assert theirs["id"] != mine and theirs["address"] is None


def test_a_provider_that_is_not_set_up_says_so(client, monkeypatch):
    monkeypatch.setattr(settings(), "google_audience", "")
    assert client.post("/v1/auth/google", json=identity("google", aud="x")).status_code == 503


# Deletion, configuration, transport

def test_delete_account_removes_every_row(client, account, database):
    h = account()
    two_factor(client, h)
    epoch = client.put("/v1/sync", headers=h, json={"on": True}).json()["epoch"]
    client.post("/v1/sync/push", headers=h, json={"epoch": epoch, "changes": [{"kind": "task", "id": "00000000-0000-4000-8000-000000000001", "mutation": "mutation-1", "baseVersion": 0, "payload": "{}"}]})
    with database.connect() as c:
        assert c.execute(text("select count(*) from records")).scalar() == 1
    assert client.request("DELETE", "/v1/me", headers=h, json={"confirm": "yes", "password": PASSWORD}).status_code == 400
    assert client.request("DELETE", "/v1/me", headers=h, json={"confirm": "DELETE", "password": "wrong one!"}).status_code == 400
    assert client.request("DELETE", "/v1/me", headers=h, json={"confirm": "DELETE", "password": PASSWORD}).status_code == 204
    assert client.get("/v1/me", headers=h).status_code == login(client).status_code == 401
    with database.connect() as c:
        left = {t: c.execute(text(f"select count(*) from {t} where true")).scalar() for t in ("users", "sessions", "recovery_codes", "records", "sync_state")}  # noqa: S608
        assert not any(left.values()) and not c.execute(text("select count(*) from auth_events where user_id is not null")).scalar()


@pytest.mark.parametrize("over", [{"email_backend": "console"}, {"email_backend": "smtp"}, {"email_backend": "smtp", "smtp_host": "h", "smtp_from": "a@b.c", "sms_backend": "console"}])
def test_production_refuses_development_settings(over):
    with pytest.raises(ValueError):
        Settings(_env_file=None, **({"env": "production", "sms_backend": "none"} | over))


def test_a_large_body_is_refused_even_without_a_length(client):
    assert client.post("/v1/auth/login", content=b"x" * 70_000).status_code == 413
    assert client.post("/v1/auth/login", content=(b"x" * 10_000 for _ in range(7))).status_code == 413


def test_answers_are_not_cached_or_framed(client):
    h = client.get("/healthz").headers
    assert h["cache-control"] == "no-store" and h["x-frame-options"] == "DENY" and h["x-content-type-options"] == "nosniff"


def test_a_forwarded_address_cannot_be_chosen_by_the_caller(monkeypatch):
    from starlette.requests import Request
    monkeypatch.setattr(settings(), "trust_proxy_headers", True)
    request = Request({"type": "http", "headers": [(b"x-forwarded-for", b"1.2.3.4, 203.0.113.9")], "client": ("10.0.0.1", 1)})
    assert services.client_ip(request) == "203.0.113.9"
