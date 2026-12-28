import json
import random
import threading
import uuid

import pytest
from sqlalchemy import create_engine, text

from app import db
from app.config import settings
from app.security import encrypt

from .conftest import APP


@pytest.fixture
def account(account, client):
    """An account that turned sync on. The epoch travels with its headers."""
    def make(*a, **kw):
        h = account(*a, **kw)
        return h | {"X-Epoch": client.put("/v1/sync", headers=h, json={"on": True}).json()["epoch"]}
    return make


def post(client, h, changes):
    return client.post("/v1/sync/push", headers=h, json={"epoch": h["X-Epoch"], "changes": list(changes)})


def fetch(client, h, since=0):
    return client.get(f"/v1/sync/pull?since={since}&epoch={h['X-Epoch']}", headers=h)


def change(id_=None, base=0, data=None, kind="task", mutation=None, **over):
    return {"kind": kind, "id": str(id_ or uuid.uuid4()), "mutation": mutation or str(uuid.uuid4()), "baseVersion": base,
            "payload": json.dumps(data if data is not None else {"title": "x"})} | over


def push(client, h, *changes):
    r = post(client, h, changes)
    assert r.status_code == 200, r.text
    return r.json()["results"]


def pull(client, h, since=0):
    out = []
    while True:
        page = fetch(client, h, since).json()
        out += page["records"]
        since = page["cursor"]
        if not page["more"]:
            return out, since


def test_a_change_comes_back(client, account):
    h, c = account(), change(data={"title": "Réviser", "done": False})
    assert push(client, h, c)[0]["status"] == "applied"
    records, cursor = pull(client, h)
    assert [(r["id"], r["version"], json.loads(r["payload"])) for r in records] == [(c["id"], 1, {"title": "Réviser", "done": False})]
    assert pull(client, h, cursor) == ([], cursor)


def test_a_retry_has_no_second_effect(client, account):
    h, c = account(), change()
    a, b = push(client, h, c)[0], push(client, h, c)[0]
    assert a == b and len(pull(client, h)[0]) == 1


def test_a_stale_change_is_refused_and_shows_the_current_record(client, account):
    h, i = account(), uuid.uuid4()
    push(client, h, change(i, data={"title": "one"}))
    push(client, h, change(i, 1, {"title": "two"}))
    r = push(client, h, change(i, 1, {"title": "stale"}))[0]
    assert r["status"] == "conflict" and r["record"]["version"] == 2 and json.loads(r["record"]["payload"])["title"] == "two"


def test_a_change_to_a_record_the_server_never_had_is_a_conflict(client, account):
    r = push(client, account(), change(base=4))[0]
    assert r["status"] == "conflict" and r["record"]["version"] == 0 and r["record"]["payload"] is None


def test_a_delete_travels_and_can_be_undone(client, account):
    h, i = account(), uuid.uuid4()
    push(client, h, change(i), change(i, 1, payload=None))
    assert [(r["version"], r["payload"]) for r in pull(client, h)[0]] == [(2, None)]
    assert push(client, h, change(i, 2, {"title": "back"}))[0]["status"] == "applied"


def test_pages_are_complete_and_in_order(client, account):
    h, ids = account(), [uuid.uuid4() for _ in range(450)]
    for n in range(0, 450, 100):
        push(client, h, *[change(i) for i in ids[n:n + 100]])
    assert [r["id"] for r in pull(client, h)[0]] == [str(i) for i in ids]


def test_big_records_are_split_over_pages(client, account):
    h = account()
    for _ in range(4):
        push(client, h, *[change(data={"note": "n" * 60_000}) for _ in range(20)])
    first = fetch(client, h).json()
    assert first["more"] and len(first["records"]) < 80 and len(pull(client, h)[0]) == 80


@pytest.mark.parametrize("bad", [{"payload": "not json"}, {"payload": "[1]"}, {"payload": "x" * 70_000}, {"kind": "Task; drop"}, {"kind": ""}, {"id": "1"}, {"baseVersion": -1}, {"mutation": "x"}])
def test_malformed_changes_are_refused_whole(client, account, bad):
    h = account()
    assert post(client, h, [change(), change() | bad]).status_code == 422
    assert pull(client, h)[0] == []


def test_limits(client, account, monkeypatch):
    h = account()
    assert post(client, h, [change() for _ in range(101)]).status_code == 422
    monkeypatch.setattr(settings(), "max_records", 2)
    assert post(client, h, [change() for _ in range(3)]).status_code == 413
    assert pull(client, h)[0] == []


# Keeping people apart

def test_one_person_never_sees_or_changes_anothers_records(client, account):
    a, b, c = account("a@example.com"), account("b@example.com"), change(data={"title": "private"})
    push(client, a, c)
    assert pull(client, b)[0] == []
    # The same id in another account is a different record.
    assert push(client, b, change(c["id"], data={"title": "mine"}))[0]["record"]["version"] == 1
    assert push(client, b, change(c["id"], 1, payload=None))[0]["status"] == "applied"
    assert json.loads(pull(client, a)[0][0]["payload"])["title"] == "private"
    assert "private" not in client.get("/v1/me/export", headers=b).text and "private" in client.get("/v1/me/export", headers=a).text


@pytest.mark.parametrize("path", ["/v1/sync/pull", "/v1/me", "/v1/me/export", "/v1/me/devices", "/v1/me/events", "/v1/me/passkeys"])
def test_nothing_is_open_without_signing_in(client, path):
    assert client.get(path).status_code == 401


def test_the_database_itself_keeps_people_apart(client, account):
    """Straight SQL as the API's own role: even a query that forgets its filter sees one person's rows only."""
    a, b = account("a@example.com"), account("b@example.com")
    push(client, a, change())
    push(client, b, change(), change())
    uid, other = (client.get("/v1/me", headers=h).json()["id"] for h in (a, b))
    with create_engine(APP).connect() as c:
        tables = ("users", "sessions", "records", "sync_state", "auth_events", "verification_codes", "rate_limits")
        assert {t: c.execute(text(f"select count(*) from {t}")).scalar() for t in tables} == dict.fromkeys(tables, 0)      # noqa: S608
        c.execute(text("select set_config('app.auth', 'on', false)"))
        assert c.execute(text("select count(*) from users")).scalar() == 2 and c.execute(text("select count(*) from records")).scalar() == 0
        c.execute(text("select set_config('app.auth', '', false), set_config('app.user_id', :u, false)"), {"u": uid})
        assert c.execute(text("select count(*) from users")).scalar() == 1 and c.execute(text("select count(*) from records")).scalar() == 1
        assert c.execute(text("update records set version = 9 where user_id = :o"), {"o": other}).rowcount == 0
        with pytest.raises(Exception, match="row-level security"):
            c.execute(text("insert into records values (:o, 'task', gen_random_uuid(), 1, 99, 'mutation', null, now())"), {"o": other})


def test_records_are_encrypted_and_bound_to_their_place(client, account, database):
    h, c = account(), change(data={"title": "a very private plan"})
    push(client, h, c)
    uid = client.get("/v1/me", headers=h).json()["id"]
    with database.connect() as d:
        assert b"private" not in bytes(d.execute(text("select payload from records")).scalar())
        d.execute(text("update records set payload = :p"), {"p": encrypt("{}", f"{uuid.uuid4()}:task:{c['id']}")})
    assert fetch(client, h).status_code == 500                 # a swapped blob is refused, not shown
    assert client.get("/v1/me", headers=h).json()["id"] == uid


# Not losing anything

def test_a_failed_commit_is_never_acknowledged(client, account, monkeypatch):
    """The answer may only go out after the data is safe."""
    h = account()
    from sqlalchemy import event

    def fail(session):
        raise RuntimeError("disk full")
    event.listen(db.factory().class_, "before_commit", fail)
    try:
        r = post(client, h, [change()])
    finally:
        event.remove(db.factory().class_, "before_commit", fail)
    assert r.status_code == 500
    assert pull(client, h)[0] == []


def test_many_devices_at_once_lose_nothing(client, account):
    """Eight writers and one reader on one account. Every accepted change must reach the reader, each exactly once."""
    h, accepted, errors, seen, done = account(), [], [], [], threading.Event()

    def writer(n):
        rng = random.Random(n)
        try:
            for k in range(12):
                items = [change(data={"n": n, "k": k}) for _ in range(rng.randint(1, 4))]
                accepted.extend(r["record"]["id"] for r in push(client, h, *items))
        except Exception as e:                                                        # noqa: BLE001
            errors.append(e)

    def reader():
        cursor = 0
        while True:
            last = done.is_set()
            records, cursor = pull(client, h, cursor)
            seen.extend(r["id"] for r in records)
            if last:
                return
    threads = [threading.Thread(target=writer, args=(n,)) for n in range(8)]
    watch = threading.Thread(target=reader)
    for t in [*threads, watch]:
        t.start()
    for t in threads:
        t.join()
    done.set()
    watch.join()
    assert not errors and sorted(seen) == sorted(accepted)


def test_racing_edits_of_one_record_accept_exactly_one(client, account):
    h, i = account(), uuid.uuid4()
    push(client, h, change(i))
    results = []
    threads = [threading.Thread(target=lambda n=n: results.append(push(client, h, change(i, 1, {"n": n}))[0]["status"])) for n in range(8)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert sorted(results) == ["applied"] + ["conflict"] * 7


def test_nothing_is_kept_before_sync_is_turned_on(client, account, database):
    h = account()
    client.put("/v1/sync", headers=h, json={"on": False})
    assert (post(client, h, [change()]).status_code, fetch(client, h).json()["detail"]) == (403, "sync_off")


def test_turning_sync_off_removes_the_copy_and_other_devices_start_over(client, account, database):
    h = account()
    push(client, h, change(), change())
    client.put("/v1/sync", headers=h, json={"on": False})
    with database.connect() as c:
        assert c.execute(text("select count(*) from records")).scalar() == 0
    epoch = client.put("/v1/sync", headers=h, json={"on": True}).json()["epoch"]
    old = fetch(client, h, 2)                                                       # another device, still on the old copy
    assert old.status_code == 409 and old.json()["detail"] == {"reason": "sync_reset", "epoch": epoch} and epoch != h["X-Epoch"]
    assert post(client, h, [change()]).status_code == 409
    assert push(client, h | {"X-Epoch": epoch}, change())[0]["status"] == "applied"


def test_turning_sync_on_twice_changes_nothing(client, account):
    h = account()
    push(client, h, change())
    assert client.put("/v1/sync", headers=h, json={"on": True}).json()["epoch"] == h["X-Epoch"] and len(pull(client, h)[0]) == 1
