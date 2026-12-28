"""Settings, from AVENURE_* environment variables or server/.env, which is never committed."""
from functools import lru_cache

from pydantic import Field, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="AVENURE_", env_file=".env", extra="ignore")

    env: str = Field("development", pattern="^(development|test|production)$")
    # The API connects as a role that is neither owner nor superuser, so row-level security applies to it.
    database_url: str = "postgresql+psycopg://avenure_app@localhost:5432/avenure"
    jwt_secret: str = Field(min_length=32)
    data_key: str = Field(min_length=44)           # base64 of 32 random bytes: encrypts records and two-factor secrets
    hmac_key: str = Field(min_length=32)           # keys the hashes of codes, rate-limit keys and IP addresses
    access_minutes: int = 15
    refresh_days: int = 60
    code_minutes: int = 10
    code_attempts: int = 5
    reauth_minutes: int = 10
    registration_open: bool = True
    email_backend: str = Field("console", pattern="^(console|smtp|memory)$")
    sms_backend: str = Field("none", pattern="^(none|console|memory)$")   # text messages cost money, so no provider is built in
    smtp_host: str = ""
    smtp_port: int = 587
    smtp_user: str = ""
    smtp_password: str = ""
    smtp_from: str = ""
    apple_audience: str = ""                       # the app's bundle identifier; empty = Sign in with Apple is off
    google_audience: str = ""                      # the iOS OAuth client id; empty = off
    passkey_domain: str = ""                       # the associated domain; empty = off
    trust_proxy_headers: bool = False
    max_records: int = 50_000                      # per account

    @model_validator(mode="after")
    def rules(self):
        if self.env == "production":
            if self.email_backend != "smtp" or not (self.smtp_host and self.smtp_from):
                raise ValueError("production needs AVENURE_EMAIL_BACKEND=smtp with a host and a sender")
            if self.sms_backend != "none":
                raise ValueError("the console and memory SMS backends are not for production")
        if "memory" in (self.email_backend, self.sms_backend) and self.env != "test":
            raise ValueError("the memory backends are for tests only")
        return self


@lru_cache
def settings() -> Settings:
    return Settings()
