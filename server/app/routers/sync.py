"""Synced records. The app merges; the server only keeps versions in order.

A change says which version it was based on. If that is no longer the current one, nothing is written and the current
record comes back, so no accepted change is ever overwritten unseen. Sending the same change again (same mutation id)
has no further effect."""
import json

from fastapi import APIRouter, HTTPException, Query
from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert

from .. import schemas as sc
from .. import security as sec
from .. import services as sv
from ..config import settings
from ..deps import Caller, SignedIn
from ..models import Stored, SyncState

router = APIRouter(prefix="/v1/sync", tags=["sync"])
PAGE, PAGE_BYTES = 200, 2_000_000


def _place(r) -> str:
    return f"{r.user_id}:{r.kind}:{r.id}"


def _shown(r: Stored) -> dict:
    return {"kind": r.kind, "id": r.id, "version": r.version, "updatedAt": r.updated_at.timestamp(),
            "payload": None if r.payload is None else sec.decrypt(r.payload, _place(r))}


def _locked(c: Caller) -> SyncState:
    c.db.execute(insert(SyncState).values(user_id=c.user.id, seq=0).on_conflict_do_nothing())
    return c.db.execute(select(SyncState).with_for_update()).scalar_one()


@router.post("/push")
def push(body: sc.PushBody, c: SignedIn):
    sv.limit(f"sync:{c.user.id}", 600, 300)
    for x in body.changes:
        try:
            if x.payload is not None and not isinstance(json.loads(x.payload), dict):
                raise ValueError
        except ValueError:
            raise HTTPException(422, "A record must be a JSON object.") from None
    state = _locked(c)
    count = c.db.execute(select(func.count()).select_from(Stored)).scalar_one()
    results = []
    for x in body.changes:
        row = c.db.get(Stored, (c.user.id, x.kind, x.id))
        if row is not None and row.mutation == x.mutation:
            results.append({"status": "applied", "record": _shown(row)})
            continue
        if (row.version if row else 0) != x.baseVersion:
            current = _shown(row) if row else {"kind": x.kind, "id": x.id, "version": 0, "payload": None, "updatedAt": sec.now().timestamp()}
            results.append({"status": "conflict", "record": current})
            continue
        if row is None:
            count += 1
            if count > settings().max_records:
                raise HTTPException(413, "This account has reached its limit of synced items.")
            row = Stored(user_id=c.user.id, kind=x.kind, id=x.id, version=0)
            c.db.add(row)
        state.seq += 1
        row.version, row.seq, row.mutation, row.updated_at = row.version + 1, state.seq, x.mutation, sec.now()
        row.payload = None if x.payload is None else sec.encrypt(x.payload, _place(row))
        results.append({"status": "applied", "record": _shown(row)})
    return {"results": results}


@router.get("/pull")
def pull(c: SignedIn, since: int = Query(0, ge=0, le=2**62)):
    sv.limit(f"sync:{c.user.id}", 600, 300)
    rows = c.db.execute(select(Stored).where(Stored.seq > since).order_by(Stored.seq).limit(PAGE + 1)).scalars().all()
    page, size = [], 0
    for r in rows[:PAGE]:
        size += len(r.payload or b"")
        if page and size > PAGE_BYTES:
            break
        page.append(r)
    return {"records": [_shown(r) for r in page], "cursor": page[-1].seq if page else since, "more": len(rows) > len(page)}
