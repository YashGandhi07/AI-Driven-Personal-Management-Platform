"""Every transaction says whose data it may touch, and PostgreSQL's row-level security enforces it: work for a person
sets app.user_id; the sign-in flows, which must look accounts up by address, set app.auth."""
from collections.abc import Iterator
from contextlib import contextmanager
from functools import lru_cache

from sqlalchemy import create_engine, text
from sqlalchemy.orm import Session, sessionmaker

from .config import settings


@lru_cache
def factory() -> sessionmaker:
    engine = create_engine(settings().database_url, pool_pre_ping=True, pool_size=10, max_overflow=10)
    return sessionmaker(engine, expire_on_commit=False)


@contextmanager
def scoped(user_id: str | None = None, auth: bool = False) -> Iterator[Session]:
    """One transaction: committed on success, rolled back on any exception."""
    with factory().begin() as s:
        if auth:
            s.execute(text("select set_config('app.auth', 'on', true)"))
        if user_id:
            s.execute(text("select set_config('app.user_id', :u, true)"), {"u": str(user_id)})
        yield s
