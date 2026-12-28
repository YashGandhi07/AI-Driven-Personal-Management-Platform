"""Tests run against a real PostgreSQL. Migrations run as the owner; the API connects as avenure_app, an ordinary role, so
row-level security really applies. scripts/test-server.sh starts a throwaway database for them."""
import base64
import os
import secrets

OWNER = os.environ["AVENURE_TEST_OWNER_URL"]
APP = os.environ["AVENURE_TEST_APP_URL"]
os.environ.update({"AVENURE_ENV": "test", "AVENURE_DATABASE_URL": APP, "AVENURE_EMAIL_BACKEND": "memory", "AVENURE_SMS_BACKEND": "memory",
                   "AVENURE_JWT_SECRET": secrets.token_hex(32), "AVENURE_HMAC_KEY": secrets.token_hex(32), "AVENURE_APPLE_AUDIENCE": "app.avenure.life",
                   "AVENURE_GOOGLE_AUDIENCE": "google-client", "AVENURE_PASSKEY_DOMAIN": "avenure.test",
                   "AVENURE_DATA_KEY": base64.b64encode(secrets.token_bytes(32)).decode(), "AVENURE_MIGRATION_DATABASE_URL": OWNER})

import pytest  # noqa: E402
from alembic import command  # noqa: E402
from alembic.config import Config  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import create_engine, text  # noqa: E402

HERE = os.path.dirname(__file__)
PASSWORD = "correct horse battery"


@pytest.fixture(scope="session")
def database():
    engine = create_engine(OWNER, isolation_level="AUTOCOMMIT")
    with engine.connect() as c:
        c.execute(text("drop schema public cascade; create schema public; grant usage on schema public to avenure_app"))
    command.upgrade(Config(os.path.join(HERE, "..", "alembic.ini"), attributes={"configure_logger": False}), "head")
    yield engine
    engine.dispose()


@pytest.fixture(autouse=True)
def clean(database):
    from app import services
    with database.connect() as c:
        c.execute(text("truncate users, verification_codes, rate_limits, challenges, auth_events cascade"))
    services.SENT.clear()
    services.NOTICES.clear()


@pytest.fixture(scope="session")
def client(database):
    from app.main import app
    with TestClient(app, raise_server_exceptions=False) as c:
        yield c


def last_code(address: str, purpose: str = "sign_in") -> str:
    from app import services
    return next(code for a, p, code in reversed(services.SENT) if a == address and p == purpose)


@pytest.fixture
def account(client):
    def make(address="yash@example.com", password=PASSWORD, device="iPhone"):
        assert client.post("/v1/auth/start", json={"address": address}).status_code == 202
        r = client.post("/v1/auth/verify", json={"address": address, "code": last_code(address), "password": password, "device": {"name": device}})
        assert r.status_code == 200, r.text
        return bearer(r.json()) | {"X-Refresh": r.json()["refresh_token"], "X-Session": r.json()["session_id"]}
    return make


def bearer(tokens: dict) -> dict:
    return {"Authorization": f"Bearer {tokens['access_token']}"}


def wrong(code: str) -> str:
    return "000000" if code != "000000" else "111111"
