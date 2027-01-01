# Avenure: AI-Driven Personal Management Platform

A private life manager for iPhone and Mac. Your day, focus, workouts, meals and spending are in one app, stored encrypted on
your device first. You can change your plans by talking to it, and it asks before it changes anything.

![Today, Focus, Talk, Health and Wallet](docs/images/tabs.jpg)
![A workout, nutrition, cooking, a recipe and the meal planner](docs/images/health.jpg)

Screenshots are from the iPhone simulator with sample entries. Photo credits are [in the app](Avenure/Legal/Credits.md).

> **Status, 28 December 2026:** in development. It builds and runs on iPhone and Mac. The server runs only on my own computer; it
> isn't hosted, so sync is not available to anyone else. Avenure is not in the App Store and has no users.

## The problem

Planning a day usually takes several apps that don't know about each other, and most of them keep your data on their servers.
Avenure is my attempt to put the parts together: a workout that overlaps dinner is noticed and a better time is suggested. It works without an
account and without a connection.

## What it does

| Part | What you can do |
|------|-----------------|
| Today | Plan events and tasks, see conflicts and accept or refuse a better time, connect Apple Calendar and Reminders, see the weather |
| Focus | Run focus sessions with breaks that survive closing the app, and see your history |
| Talk | Ask or change your plans by voice or text, also through Siri. Every change is shown first |
| Health | Follow a workout, log meals by photo, barcode, label or search, cook step by step, plan meals and get a grocery list |
| Wallet | Keep pictures of cards with a name and four digits, record spending and set budgets. It can't pay and isn't connected to a bank |
| Account | Optional: email and password, two-factor codes, recovery codes, devices, export and deletion |

## How it is built

```mermaid
flowchart LR
  subgraph Device["iPhone or Mac"]
    UI[SwiftUI screens] --> Kit[AvenureKit: rules, scheduling, sync]
    Talk[Speech and Apple's on-device model] --> Kit
    Kit --> DB[(SQLite, every record AES-GCM)]
    Key[Keychain] -.key.-> DB
  end
  Kit <-- "HTTPS, only if you turn on sync" --> API[FastAPI]
  API --> PG[(PostgreSQL with row-level security)]
```

`AvenureKit` holds everything that isn't a screen, so it can be tested without a simulator. The app has no third-party Swift packages.

### Talking to it

Rules read the request first. If they don't understand it, Apple's on-device model may say what kind of request it is and what it is
about. Dates, times and amounts always come from your own words, never from the model. The model has no tools, and nothing
happens until you confirm.

```mermaid
flowchart LR
  A[Your words] --> B{Rules understand?}
  B -- yes --> D[Proposed change]
  B -- no --> C[On-device model: kind and title] --> E[Dates and amounts read from your words] --> D
  D --> F{You confirm?}
  F -- yes --> G[Saved, with undo]
  F -- no --> H[Nothing happens]
```

### Sync

A change is saved on the device first and sent when there is a connection. The server answers only after the database has
committed. If two devices changed the same record, the fields are merged; if both changed the same field, the newer edit wins and the other
is kept, and you can go back to it.

```mermaid
sequenceDiagram
  participant P as iPhone
  participant S as Server
  participant M as Mac
  P->>P: save and queue
  P->>S: push (record, version it is based on, mutation id)
  S->>S: commit, then answer
  S-->>P: applied, new version
  M->>S: push an older version of the same record
  S-->>M: conflict, with the server's copy
  M->>M: merge field by field
  M->>S: push the merged record
```

### Signing in

```mermaid
sequenceDiagram
  participant A as App
  participant S as Server
  A->>S: address and password
  S-->>A: same answer whether or not the account exists
  A->>S: six-digit code, if two-factor is on
  S-->>A: short access token, one-use refresh token
  A->>A: refresh token into the Keychain
  A->>S: refresh token, when the access token expires
  S-->>A: a new pair; a copied token ends the session
```

### Database

The main tables:

```mermaid
erDiagram
  users ||--o{ sessions : has
  users ||--o{ passkeys : has
  users ||--o{ recovery_codes : has
  users ||--o{ auth_events : has
  users ||--o| sync_state : has
  users ||--o{ records : owns
```

`records` holds encrypted payloads. Every query runs in a transaction bound to one person, and row-level security refuses other
people's rows even if a query forgets to filter.

## Results

I measured these on a Mac, with the scripts in [`evaluation`](evaluation). [How, and what the numbers don't show](docs/EVALUATION.md).

| Measured | Result |
|----------|--------|
| Requests to add something, written by others (Amazon MASSIVE, test part) | 86.6 % right of 209 with the on-device model, 66.5 % with rules alone |
| Unrelated requests that wrongly led to a proposed change | 2.7 % of 219 with the model, 0.4 % of 2,174 with rules alone |
| Randomized workflows of the kinds Avenure is made for | 1,200 of 1,200 completed after fixes; 47.5 % on the first run |
| Dish in a photo named among up to four suggestions (Food-101) | 46.9 % of 505 |
| Sync requests at eight people without pauses, on one computer | 4,704, none failed; push P50 14.5, P95 17.0, P99 18.5 ms |

A photo recognises about half of the dishes, so it only suggests foods, and you check them.

## Run it

You need a Mac with Xcode 26 or newer. No account or key is needed for the app itself.

```sh
open Avenure.xcodeproj          # choose an iPhone simulator or My Mac, then press Run
cd AvenureKit && swift test     # rules, scheduling, sync, encryption
scripts/test-server.sh          # server, with a throwaway PostgreSQL
scripts/test-ui.sh              # the app in a booted simulator, with the real server
```

On your own iPhone, choose your team under Signing & Capabilities. With a free Apple account the app runs for seven days, then has
to be installed again.

To run the server with Docker: `scripts/new-secrets.sh > server/.env`, then `docker compose -f server/compose.yml up`.

## Built with

Swift 6, SwiftUI, Foundation Models, Vision, Speech, HealthKit, EventKit and App Intents. Python, FastAPI, SQLAlchemy, Alembic and
PostgreSQL 18. Weather comes from Open-Meteo, foods from USDA FoodData Central and Open Food Facts.

## Read more

[Learning guide](docs/LEARNING.md) · [Threat model](docs/SECURITY.md) · [Evaluation](docs/EVALUATION.md) · [Audit](docs/AUDIT.md) · [App Store preparation](docs/RELEASE.md)

## Known limits

- The operator of the server can read synced data, because the server holds the key. [The threat model](docs/SECURITY.md) explains why.
- Sign in with Apple, Google and passkeys are written, but untested with the real services. They need a paid developer team, a Google
  client and a hosted domain. Codes by text message need a paid provider.
- No independent security audit. No measurements on a physical iPhone yet.
- Two of the 18 recipes have no photo yet (handvo and moong chilla). English is the only language.
