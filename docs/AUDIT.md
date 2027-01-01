# Engineering audit

28 December 2026, by the developer. Not an independent review. The iPhone part is still open.

## What was checked

| Area | Check | Result |
|------|-------|--------|
| Rules, storage, sync | `swift test` | 211 tests pass |
| Server | `scripts/test-server.sh`, real PostgreSQL | 116 tests pass |
| App | `scripts/test-ui.sh`, iPhone 18 Pro simulator with the real server | 10 tests pass |
| Server code and packages | ruff, bandit, pip-audit in CI | No finding |
| Builds | iPhone simulator, Mac, signed for a physical iPhone | Build |
| Understanding requests, food photos, speed of the server | [Evaluation](EVALUATION.md) | See there |

## Goals and where they stand

| Goal | Result | Met |
|------|--------|:---:|
| 96 % of workflows completed | 100 % of 1,200 made by my own generator; 86.6 % of 209 "add" requests written by others | Only on my own |
| Manual task time down by 35 % | Not measured | – |
| 250 meaningful tests | 337, counting each case of a server test once | Yes |
| 1,000 randomized workflows | 1,200 | Yes |
| No access to another person's data in tested cases | None found | Yes |
| No acknowledged change lost in tested cases | None found | Yes |
| Speed on a real iPhone | Not measured | – |

## Faults found by testing, and fixed

- A second device got stuck while signing in, because loading its plans waited for a closed sheet.
- Reading Apple Reminders crashed, because the system answered on another thread.
- Fewer than half of the first 1,200 workflows completed. Short day names were the largest cause.
- Times and dates in words, such as "five p. m." or "the twelfth", were read as part of the title.
- Text over photos was unreadable in light mode.
- A dates pattern compiled here but not in CI.

## Open

| Risk | Weight | Next step |
|------|--------|-----------|
| No measurement on an iPhone | High | Trust the developer profile on the phone, then measure |
| Sign in with Apple, Google and passkeys never met the real services | High | Needs a paid team, a client and a domain |
| Server isn't hosted; no backups or monitoring exist for it | High | Decide on a host first |
| 29.7 % of test photos put only wrong foods into a meal, for the person to correct | Medium | Offer every name instead of adding any, or wait for a better model |
| "Newer edit wins" trusts device clocks | Medium | The other version is kept and can be put back |
| Whoever runs the server can read synced data | Medium | Accepted; described in the privacy policy |
| Privacy policy and terms not read by a lawyer | Medium | Before a release |
| 2 recipes without a photo, English only | Low | |
