"""Accounts, sessions, codes, passkeys, security log, rate limits and synced records, all behind row-level security."""
from alembic import op

revision = "0001"
down_revision = None

SCHEMA = """
create table users (
    id uuid primary key,
    address varchar(320) unique check (address = lower(address)),
    verified_at timestamptz,
    password_hash varchar(255),
    apple_sub varchar(255) unique,
    google_sub varchar(255) unique,
    mfa_secret bytea,
    mfa_pending_secret bytea,
    mfa_enabled boolean not null default false,
    mfa_last_step bigint,
    created_at timestamptz not null default now(),
    check (address is not null or apple_sub is not null or google_sub is not null),
    check (not mfa_enabled or mfa_secret is not null)
);
create table sessions (
    id uuid primary key,
    user_id uuid not null references users(id) on delete cascade,
    device_name varchar(80) not null,
    platform varchar(20) not null,
    created_at timestamptz not null default now(),
    last_seen_at timestamptz not null default now(),
    authenticated_at timestamptz not null default now(),
    revoked_at timestamptz,
    refresh_hash varchar(64) not null unique,
    previous_refresh_hash varchar(64),
    refresh_expires_at timestamptz not null
);
create index sessions_user on sessions(user_id);
create index sessions_previous on sessions(previous_refresh_hash);
create table verification_codes (
    id uuid primary key,
    address varchar(320) not null,
    purpose varchar(20) not null check (purpose in ('sign_in', 'reset_password', 'confirm')),
    code_hash varchar(64) not null,
    attempts integer not null default 0,
    expires_at timestamptz not null,
    consumed_at timestamptz,
    created_at timestamptz not null default now()
);
create index verification_codes_address on verification_codes(address, purpose);
create table recovery_codes (
    id uuid primary key,
    user_id uuid not null references users(id) on delete cascade,
    code_hash varchar(64) not null,
    used_at timestamptz
);
create index recovery_codes_user on recovery_codes(user_id);
create table passkeys (
    id bytea primary key,
    user_id uuid not null references users(id) on delete cascade,
    public_key bytea not null,
    sign_count bigint not null,
    name varchar(80) not null,
    created_at timestamptz not null default now()
);
create index passkeys_user on passkeys(user_id);
create table challenges (
    id uuid primary key,
    value bytea not null,
    user_id uuid references users(id) on delete cascade,
    expires_at timestamptz not null
);
create table auth_events (
    id bigserial primary key,
    user_id uuid references users(id) on delete cascade,
    kind varchar(40) not null,
    ip_hmac varchar(64),
    created_at timestamptz not null default now()
);
create index auth_events_user on auth_events(user_id);
create table rate_limits (
    key varchar(128) primary key,
    window_start timestamptz not null,
    count integer not null
);
create table sync_state (
    user_id uuid primary key references users(id) on delete cascade,
    seq bigint not null default 0,
    epoch uuid not null default gen_random_uuid(),
    enabled boolean not null default false
);
create table records (
    user_id uuid not null references users(id) on delete cascade,
    kind varchar(24) not null check (kind ~ '^[a-z_]+$'),
    id uuid not null,
    version integer not null check (version > 0),
    seq bigint not null,
    mutation varchar(64) not null,
    payload bytea,
    updated_at timestamptz not null,
    primary key (user_id, kind, id),
    unique (user_id, seq)
);
"""


def upgrade():
    op.execute(SCHEMA)
    # A person's rows are visible only to a transaction acting for them, or to the sign-in flows. Forced, so not even
    # the table owner gets around it by accident.
    mine, auth = "= current_setting('app.user_id', true)", "current_setting('app.auth', true) = 'on'"
    rules = {t: f"user_id::text {mine} or {auth}" for t in ("sessions", "recovery_codes", "passkeys", "challenges", "auth_events")}
    rules |= {"users": f"id::text {mine} or {auth}", "verification_codes": auth, "rate_limits": auth}
    # Synced data is never open to the sign-in flows.
    rules |= {t: f"user_id::text {mine}" for t in ("records", "sync_state")}
    for table, rule in rules.items():
        op.execute(f"alter table {table} enable row level security; alter table {table} force row level security; "
                   f"create policy {table}_owner on {table} using ({rule}) with check ({rule})")
    op.execute(f"""
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'avenure_app') then
    grant select, insert, update, delete on {", ".join(rules)} to avenure_app;
    grant usage, select on sequence auth_events_id_seq to avenure_app;
  end if;
end $$""")


def downgrade():
    op.execute("drop table records, sync_state, rate_limits, auth_events, challenges, passkeys, recovery_codes, verification_codes, sessions, users cascade")
