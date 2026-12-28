# Security and threat model

Written by the developer. Avenure has had no independent security audit.

## What is worth protecting

| Asset | Where it lives |
|-------|----------------|
| Plans, tasks, meals, workouts, spending, card names with four digits | Encrypted SQLite on the device; an encrypted copy on the server if sync is on |
| Chats, food photos, profile photo | Device only |
| Database key, refresh token | Keychain, this device only, after first unlock |
| Password, two-factor secret, recovery codes | Server: Argon2id hash, AES-GCM, keyed hash |
| Server keys (`JWT_SECRET`, `HMAC_KEY`, `DATA_KEY`) | Environment of the server, never in the repository or the app |

## Who might attack, and what stops them

| Threat | What Avenure does | Evidence |
|--------|-------------------|----------|
| Someone picks up an unlocked phone | Optional Face ID, Touch ID or passcode lock on every return to the app; app switcher shows only the logo; Siri answers need an unlocked device | `Root`, `LockScreen`, `Talk/Siri.swift` |
| Someone copies the app's files | AES-256-GCM on every record, key in the Keychain | `survivesReopeningAndIsUnreadableWithoutTheKey` |
| Password guessing | Argon2id; limits per address and per network; the same answer whether or not an account exists | `test_guessing_is_slowed_down`, `test_password_sign_in` |
| Code guessing or replay | Six digits, ten minutes, five tries, one use, bound to purpose and address | `test_a_code_dies_after_five_wrong_guesses` and the tests after it |
| Registering someone else's address in advance | A password is kept only when it arrives together with the code | `test_a_password_sent_before_confirmation_never_works` |
| A stolen refresh token | One use each; a second use ends the session. A lost answer can be repeated without being mistaken for theft | `test_refresh_rotates_and_a_copied_token_ends_the_session`, `test_a_lost_refresh_answer_can_be_asked_for_again` |
| A stolen session | Changing two-factor, adding a passkey or deleting the account needs a password or code from the last ten minutes; every device can be signed out at once | `test_an_old_session_must_confirm_before_sensitive_changes` |
| Forged Apple or Google sign-in | Signature, issuer, audience, expiry and nonce are checked; an existing address is never linked by itself | `test_provider_tokens_for_someone_else_are_refused` |
| One person reading another's data | Every query runs in a transaction bound to one person, and PostgreSQL's row-level security enforces it even for a query without a filter | `test_the_database_itself_keeps_people_apart` |
| Swapped or edited records in the database | Encryption is bound to person, kind and record id | `test_records_are_encrypted_and_bound_to_their_place` |
| Oversized or malformed input | Body size counted as it arrives, strict schemas, limits per account | `test_a_large_body_is_refused_even_without_a_length`, `test_malformed_changes_are_refused_whole` |
| Lost data after "saved" | The answer is sent only after the commit; versions and mutation ids; a losing edit is kept | `test_a_failed_commit_is_never_acknowledged`, `randomizedHistoriesConverge` |
| Instructions hidden in a calendar event or product name | The language model has no tools. It returns an action name and a title; dates and amounts are read from the person's own words, and nothing happens before the person confirms it | `ModelHintTests`, `Conversation.swift` |
| Card numbers or passwords typed into a chat | Removed before anything is stored or read by a model | `SensitiveText` tests |

## Accepted limits

- The server holds the key to synced data. Whoever runs it could read that data. End-to-end encryption would prevent this but would make account recovery impossible without a saved key; the app and the privacy policy say so plainly.
- Deleting an account can't erase the copy on another device that is offline or signed out. The app says this before deletion.
- Limits are fixed windows, so a burst at the edge of two windows can reach twice the limit.
- A denial-of-service attack from many networks has to be stopped in front of the server.
- Sign in with Apple, Google and passkeys are implemented and their server checks are tested with generated keys, but they have not been used with the real providers: that needs a paid Apple developer team, a Google client and a hosted domain.

## Running the server safely

- Terminate TLS in front of it, set `AVENURE_ENV=production`, and set `AVENURE_TRUST_PROXY_HEADERS=true` only behind your own proxy.
- Keep `AVENURE_DATA_KEY` apart from the database backups. Backups expire after at most 30 days, as the privacy policy promises.
- After restoring a backup, run `update sync_state set epoch = gen_random_uuid();` so devices send their newer data again.

## Reporting a problem

Open a private security advisory on the repository. Please don't include personal data.
