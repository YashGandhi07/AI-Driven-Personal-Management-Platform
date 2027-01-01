# Learning guide

How Avenure works, in the order that makes it easiest to follow. Open the named file next to each part. The questions at the end of a
part are ones an interviewer could ask.

## 1. The shape

- `AvenureKit` is a Swift package with every rule: dates, planning, sync, encryption, nutrition. It has no screens, so its tests run in seconds.
- `Avenure` is the app: SwiftUI screens and the parts that talk to the system (Calendar, Health, camera, speech).
- `server` is a small Python service for accounts and sync.

`AvenureApp.swift` opens the store, builds `Services` and shows `Root`. `Nav` holds the selected tab, the path of each tab and the open sheet.

*Why split the package from the app?* Rules can be tested without a simulator, and the compiler stops a rule from reaching into a screen.

## 2. Storing data

`Store/Record.swift`, `Store/Database.swift`, `Data/Store.swift`

Anything saved is a `Record`: it has an `id` and a `kind`. One SQLite table holds all kinds. The content is JSON, encrypted with AES-256-GCM.
The key is in the Keychain. A new feature needs a new type, not a new table.

Each row also remembers `base` (the last version agreed with the server), `version`, and `mutation` (set while a change waits to be sent).

`Data/Store.swift` keeps the decoded records in memory for the screens. A save writes to the database first and changes the screen only if that worked.

*Why GCM?* It hides the content and also detects a changed one. *What isn't hidden?* The kind, the id and the times.

## 3. Planning a day

`Plan/Plan.swift`, `Plan/Planner.swift`

A `PlanItem` is a rule ("gym, every Monday at 6"). An `Occurrence` is one of its days. `Planner.occurrences` turns rules into days, so a
weekly event is stored once.

`Planner.proposal` finds overlaps and looks for the next free quarter of an hour. It returns `Change` values. Nothing moves until the
person accepts.

*What about clock changes?* Dates are made with `Calendar` and a time zone, not by adding 86,400 seconds.

## 4. Focus

`Focus/Focus.swift`

A running session stores when it started and how much had passed before. The remaining time is calculated from the clock. That is why
it's still right after the app was closed.

## 5. Sync

`Store/SyncEngine.swift`, `server/app/routers/sync.py`

1. **Push.** Send waiting changes. Each says which version it is based on and carries a `mutation` id.
2. The server compares versions. If they match, it writes and commits, then answers "applied". If not, it answers "conflict" with its copy.
3. **Merge.** `Merge.merge` compares base, mine and theirs, field by field. One side changed: take it. Both changed: the newer edit wins and the
   other is stored for *Changed in two places*.
4. **Pull.** Fetch everything after the last cursor. The page and the cursor are saved in one transaction.

*The answer to a push gets lost. What happens?* The device sends it again with the same `mutation` id, and the server answers without writing twice.
*Why a base version?* Without it you can't tell "they changed it" from "I changed it".
*What is the epoch?* A name for one continuous server copy. After a restore it changes, and devices send their data again.
*What is weak here?* "Newer" depends on the clocks of the devices.

## 6. Talking

`Talk/When.swift`, `Talk/Command.swift`, `Talk/Assistant.swift`, `Avenure/Talk/Conversation.swift`

- `When.read` cuts days, times and lengths out of a sentence and returns the rest as a possible title.
- `Interpreter.read` turns the sentence into a `Command`, a question, or "chat".
- `Assistant.reply` words the proposal and understands "yes", "no" and "make it 7 instead".
- If the rules give up, `Conversation.hear` asks Apple's on-device model for the kind of request and its title. `Interpreter.build` reads
  dates and amounts from the person's own words.

*Why not let the model do everything?* It can invent a time. Here it can't, because its times are never used.
*What about text that tries to give the model orders?* The model has no tools, and every change needs a yes.

## 7. Food

`Health/Nutrition.swift`, `Health/PhotoFood.swift`, `Health/FoodTable.swift`

Values come from public tables. Each number knows its source, and an unknown value stays unknown instead of becoming zero. Apple's Vision names
what is in a photo. Names it is surer of are added for you to check; the others are offered.

*How good is it?* 46.9 % of 505 test photos had a right name among up to four. Say this number, not "accurate".

## 8. Accounts

`server/app/routers/auth.py`, `server/app/security.py`, `server/app/db.py`

- Passwords are hashed with Argon2id, which is slow and needs memory on purpose.
- The access token is short. The refresh token works once; if a copy is used later, the session ends.
- `scoped` opens a transaction for one person. PostgreSQL's row-level security hides everyone else's rows, even from a query with a mistake.

*Why the same answer for a wrong address and a wrong password?* Otherwise anyone could find out who has an account.
*Is it end-to-end encrypted?* No. The server holds the key. `docs/SECURITY.md` explains the choice.

## 9. Testing

| Kind | Where | Shows |
|------|-------|-------|
| Rules | `AvenureKit/Tests` | Dates, merging, encryption, nutrition |
| Random histories | `StoreTests`, `WorkflowTests` | Devices agree after losses and conflicts; workflows end as asked |
| Server | `server/tests` | Real PostgreSQL, attacks included |
| Whole app | `AvenureUITests` | Sign-in, sync, offline, settings, Talk |
| Independent data | `evaluation/` | How well it understands strangers |

*Why two kinds of evaluation?* Tests I write show that the app does what I expected. Data others wrote shows what I didn't expect.

## 10. Try it yourself

1. Add a recipe in `Health/Recipes.swift`. A test tells you if the allergens don't match the ingredients.
2. Write a failing test for a sentence Talk doesn't understand, then make it pass.
3. Turn on aeroplane mode, change an event on two devices, go online and watch the merge.
4. Remove the `user_id` rule from a query on the server and see what row-level security does.
