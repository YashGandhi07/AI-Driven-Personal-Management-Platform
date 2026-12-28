"""Avenure's account and sync server. It holds sign-in identities, devices and, for people who turn sync on, an
encrypted copy of their records. Chats, photos, Apple Health and Apple Calendar data never reach it."""
import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
from sqlalchemy import text

from . import services
from .config import settings
from .db import scoped
from .routers import account, auth, sync

logging.basicConfig(level=logging.INFO)
cfg = settings()
production = cfg.env == "production"


@asynccontextmanager
async def lifespan(_: FastAPI):
    services.clean_up()
    yield


app = FastAPI(title="Avenure API", version="1.0.0", lifespan=lifespan, docs_url=None if production else "/docs", redoc_url=None,
              openapi_url=None if production else "/openapi.json")
HEADERS = {"Cache-Control": "no-store", "X-Content-Type-Options": "nosniff", "X-Frame-Options": "DENY", "Referrer-Policy": "no-referrer",
           "Content-Security-Policy": "default-src 'none'; frame-ancestors 'none'"}
if production:
    HEADERS["Strict-Transport-Security"] = "max-age=63072000; includeSubDomains"


class TooLarge(Exception):
    pass


class BodyLimit:
    """Counts the bytes that arrive, because a Content-Length header can be missing or wrong."""

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        limit = 8_000_000 if scope["path"].startswith("/v1/sync/") else 64_000
        size, more = 0, True
        parts = []
        while more:
            message = await receive()
            if message["type"] == "http.disconnect":
                return None
            chunk = message.get("body", b"")
            size, more = size + len(chunk), message.get("more_body", False)
            if size > limit:
                return await JSONResponse({"detail": "That request is too large."}, status_code=413)(scope, receive, send)
            parts.append(chunk)
        body, given = b"".join(parts), False

        async def replay():
            nonlocal given
            if given:
                return await receive()
            given = True
            return {"type": "http.request", "body": body, "more_body": False}
        await self.app(scope, replay, send)


@app.middleware("http")
async def headers(request: Request, call_next):
    response = await call_next(request)
    response.headers.update(HEADERS)
    return response


app.add_middleware(BodyLimit)


@app.exception_handler(Exception)
async def unexpected(request: Request, exc: Exception):
    logging.getLogger("avenure").error("unhandled %s on %s", type(exc).__name__, request.url.path, exc_info=exc if not production else None)
    return JSONResponse({"detail": "Something went wrong on our side. Please try again."}, status_code=500)


@app.get("/healthz", tags=["health"])
def health():
    with scoped() as s:
        s.execute(text("select 1"))
    return {"status": "ok"}


@app.get("/v1/status", tags=["health"])
def status():
    """What the app may offer before sign-in."""
    return {"registration": cfg.registration_open, "email": True, "phone": cfg.sms_backend != "none", "apple": cfg.apple_audience,
            "google": cfg.google_audience, "passkey": cfg.passkey_domain}


app.include_router(auth.router)
app.include_router(account.router)
app.include_router(sync.router)
