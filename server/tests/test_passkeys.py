"""A software authenticator, so the real WebAuthn checks run."""
import hashlib
import json
import secrets

import cbor2
import pytest
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from webauthn.helpers import bytes_to_base64url as b64

from .conftest import bearer


class Authenticator:
    def __init__(self, domain="avenure.test"):
        self.key, self.id, self.count, self.domain = ec.generate_private_key(ec.SECP256R1()), secrets.token_bytes(20), 0, domain

    def _client(self, kind, challenge):
        return json.dumps({"type": kind, "challenge": challenge, "origin": f"https://{self.domain}"}).encode()

    def _data(self, flags):
        self.count += 1
        return hashlib.sha256(self.domain.encode()).digest() + bytes([flags]) + self.count.to_bytes(4, "big")

    def create(self, options):
        p = self.key.public_key().public_numbers()
        cose = cbor2.dumps({1: 2, 3: -7, -1: 1, -2: p.x.to_bytes(32, "big"), -3: p.y.to_bytes(32, "big")})
        data = self._data(0x45) + bytes(16) + len(self.id).to_bytes(2, "big") + self.id + cose
        return {"id": b64(self.id), "rawId": b64(self.id), "type": "public-key", "response": {
            "clientDataJSON": b64(self._client("webauthn.create", options["challenge"])), "attestationObject": b64(cbor2.dumps({"fmt": "none", "attStmt": {}, "authData": data}))}}

    def get(self, options, flags=0x05):
        client, data = self._client("webauthn.get", options["challenge"]), self._data(flags)
        return {"id": b64(self.id), "rawId": b64(self.id), "type": "public-key", "response": {
            "clientDataJSON": b64(client), "authenticatorData": b64(data), "signature": b64(self.key.sign(data + hashlib.sha256(client).digest(), ec.ECDSA(hashes.SHA256())))}}


@pytest.fixture
def saved(client, account):
    h, a = account(), Authenticator()
    o = client.post("/v1/me/passkeys/options", headers=h).json()
    r = client.post("/v1/me/passkeys", headers=h, json={"challenge_id": o["challenge_id"], "credential": a.create(o["options"]), "device": {"name": "iPhone"}})
    assert r.status_code == 201, r.text
    return h, a


def answer(client, a, **kw):
    o = client.post("/v1/auth/passkey/options").json()
    return {"challenge_id": o["challenge_id"], "credential": a.get(o["options"], **kw)}


def test_a_passkey_signs_in(client, saved):
    h, a = saved
    r = client.post("/v1/auth/passkey", json=answer(client, a))
    assert r.status_code == 200 and client.get("/v1/me", headers=bearer(r.json())).json()["id"] == client.get("/v1/me", headers=h).json()["id"]


def test_an_answer_cannot_be_sent_twice(client, saved):
    body = answer(client, saved[1])
    assert [client.post("/v1/auth/passkey", json=body).status_code for _ in range(2)] == [200, 400]


def test_a_passkey_without_a_face_or_passcode_check_is_refused(client, saved):
    assert client.post("/v1/auth/passkey", json=answer(client, saved[1], flags=0x01)).status_code == 401


def test_a_passkey_from_another_site_or_key_is_refused(client, saved):
    a = saved[1]
    fake = Authenticator()
    fake.id, fake.count = a.id, 50
    assert client.post("/v1/auth/passkey", json=answer(client, fake)).status_code == 401
    a.domain = "evil.test"
    assert client.post("/v1/auth/passkey", json=answer(client, a)).status_code == 401


@pytest.mark.parametrize("credential", [{}, {"rawId": 5}, {"rawId": "!!!"}, {"rawId": "AAAA", "id": "AAAA", "type": "public-key", "response": {}}])
def test_malformed_passkeys_are_refused(client, credential):
    o = client.post("/v1/auth/passkey/options").json()
    assert client.post("/v1/auth/passkey", json={"challenge_id": o["challenge_id"], "credential": credential}).status_code == 401


def test_removing_a_passkey_stops_it_and_nobody_else_can(client, saved, account):
    h, a = saved
    key = client.get("/v1/me/passkeys", headers=h).json()[0]["id"]
    assert client.delete(f"/v1/me/passkeys/{key}", headers=account("other@example.com")).status_code == 404
    assert client.delete(f"/v1/me/passkeys/{key}", headers=h).status_code == 204
    assert client.post("/v1/auth/passkey", json=answer(client, a)).status_code == 401


def test_a_challenge_belongs_to_one_person(client, account):
    mine, theirs, a = account(), account("other@example.com"), Authenticator()
    o = client.post("/v1/me/passkeys/options", headers=mine).json()
    assert client.post("/v1/me/passkeys", headers=theirs, json={"challenge_id": o["challenge_id"], "credential": a.create(o["options"])}).status_code == 400
