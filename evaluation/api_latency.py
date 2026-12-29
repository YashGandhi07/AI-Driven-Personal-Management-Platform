"""Measures the API over HTTP: python evaluation/api_latency.py http://127.0.0.1:8791 <server log> [people] [seconds]

Each simulated person signs in with a code, turns sync on, uploads 200 records and then works at full speed: pulls new
changes, pushes one edit, and now and then reads the account. Prints a JSON summary with P50, P95 and P99 per call."""
import json
import re
import sys
import threading
import time
import uuid

import httpx

BASE, LOG = sys.argv[1], sys.argv[2]
PEOPLE, SECONDS = (int(x) for x in (sys.argv[3:5] + ["8", "30"][len(sys.argv[3:5]):]))
times: dict[str, list[float]] = {}
failures: list[str] = []
lock = threading.Lock()


def sign_in(c: httpx.Client) -> dict:
    who = f"b{uuid.uuid4().hex[:10]}@example.com"
    with lock:                                          # one at a time, so the last code in the log is this person's
        assert c.post("/v1/auth/start", json={"address": who}).status_code == 202
        time.sleep(0.1)
        code = re.findall(r"code (\d{6})", open(LOG).read())[-1]
        r = c.post("/v1/auth/verify", json={"address": who, "code": code}).json()
    return {"Authorization": f"Bearer {r['access_token']}"}


def change(i: str, version: int) -> dict:
    return {"kind": "task", "id": i, "mutation": str(uuid.uuid4()), "baseVersion": version, "payload": json.dumps({"id": i, "title": "Prepare the interview notes", "notes": "n" * 300, "at": time.time()})}


def person(c: httpx.Client, h: dict, stop: float) -> None:
    mine: dict[str, list[float]] = {"push": [], "pull": [], "account": []}

    def call(name, method, path, **kw):
        t = time.perf_counter()
        r = c.request(method, path, headers=h, **kw)
        mine[name].append((time.perf_counter() - t) * 1000)
        if r.status_code != 200:
            failures.append(f"{name} {r.status_code}")
        return r.json()

    epoch = c.put("/v1/sync", headers=h, json={"on": True}).json()["epoch"]
    ids, versions, cursor, n = [str(uuid.uuid4()) for _ in range(200)], {}, 0, 0
    for k in (0, 100):
        for r in c.post("/v1/sync/push", headers=h, json={"epoch": epoch, "changes": [change(i, 0) for i in ids[k:k + 100]]}).json()["results"]:
            versions[r["record"]["id"]] = 1
    while time.time() < stop and n < 280:                # stays under the server's own limit of 600 sync calls in 5 minutes
        i = ids[n % 200]
        r = call("push", "POST", "/v1/sync/push", json={"epoch": epoch, "changes": [change(i, versions[i])]})
        versions[i] = r["results"][0]["record"]["version"]
        cursor = call("pull", "GET", f"/v1/sync/pull?since={cursor}&epoch={epoch}")["cursor"]
        if n % 10 == 0:
            call("account", "GET", "/v1/me")
        n += 1
    with lock:
        for k, v in mine.items():
            times.setdefault(k, []).extend(v)


def main() -> None:
    clients = [httpx.Client(base_url=BASE, timeout=30) for _ in range(PEOPLE)]
    headers = [sign_in(c) for c in clients]
    began = time.time()
    threads = [threading.Thread(target=person, args=(c, h, began + SECONDS)) for c, h in zip(clients, headers, strict=True)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    took = time.time() - began

    def at(v, q):
        return round(sorted(v)[min(len(v) - 1, int(q * len(v)))], 2)
    total = sum(len(v) for v in times.values())
    print(json.dumps({"people": PEOPLE, "seconds": round(took, 1), "requests": total, "requests_per_second": round(total / took), "failures": len(failures),
                      "ms": {k: {"n": len(v), "p50": at(v, .5), "p95": at(v, .95), "p99": at(v, .99)} for k, v in sorted(times.items())}}, indent=2))


main()
