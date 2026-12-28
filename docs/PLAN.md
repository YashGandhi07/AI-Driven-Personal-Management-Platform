# Development plan

The approved design is a 13-page PDF holding 55 screens. It is the visual specification; it stays out of the repository because
it is a private design file. Numbers below are page.position, left to right.

## Screens

| Area | Screens |
|------|---------|
| Tabs | 1.1 Today, 1.2 Focus session, 1.3 Talk, 1.4 Health, 1.5 Wallet |
| Sign-up and sign-in | 2.1 Create your account, 2.2 Email or phone, 2.3 Check your messages, 2.4 Welcome back, 13.4 Welcome |
| Onboarding | 3.1 About you, 3.2 Your goals, 3.3 Your routine, 3.4 Your training, 4.1 Your food, 4.2 Your first day |
| Account safety | 4.3 Security & privacy, 4.4 Delete account?, 12.2 Code expired, 12.3 Recover account |
| Day | 5.1 Today schedule, 5.2 Notifications, 5.3 Weather, 5.4 Focus history, 5.5 Review changes |
| Workout | 6.1 Workout, 6.2 Exercise, 6.3 Workout complete, 6.4 Progress |
| Nutrition | 7.1 Nutrition, 7.2 Scan, 7.3 Review meal, 7.4 Meal planner |
| Cooking | 8.1 Cook, 8.2 Collection, 8.3 Recipe, 8.4 Cooking step |
| Wallet | 9.1 Wallet, 9.2 Wallet Studio, 9.3 Manage cards, 9.4 Add card, 9.5 Spending |
| Settings | 10.1 Settings, 10.2 Notifications, 10.3 Accessibility, 10.4 Security & privacy |
| Onboarding settings | 11.1 Accessibility, 11.2 Notifications, 11.3 AI & privacy, 11.4 Subscription |
| States | 12.1 You're offline, 12.4 Camera access is off, 13.1 Loading, 13.2 Your day is open, 13.3 Couldn't save changes |

Some pages draw the same screen twice (security, notifications and accessibility appear on pages 4, 10 and 11). The app has one
screen for each, laid out as in the later page, with every row from both.

## Where the design disagrees with itself

- The mark is drawn four ways. The three-piece one is used, because most pages use it.
- The lime ranges from `#B1F14E` to `#E0FF1F`. One value is used everywhere: `#DBFA2B`, from the main Today screen.
- Pages show example data (12h 45m of focus, $184.50). The app shows only the person's own data and an empty state without it.

## Reused from earlier work

Parts of an earlier app of mine, trimmed to what the design needs.

| Reused | Not reused, and why |
|--------|---------------------|
| Account server: Argon2id, rotating refresh tokens, TOTP, recovery codes, row-level security | Admin dashboard: not in the design |
| Nutrition rules, label reader, barcode lookup, photo labels | Phone line, SIP, SRTP: not in the design |
| Weather from Open-Meteo | Job-message monitoring (Sentinel): not in the design |
| On-device speech input and end-of-speech detection | 82M-parameter voices: large downloads; Apple's voices are used |

## Milestones

Each is a branch, tested, then merged when CI passes.

1. Core: encrypted store, sync engine, scheduling, focus timer, wallet rules
2. Health core: nutrition, recipes, workouts
3. App shell, design system, onboarding
4. Today and Focus
5. Health
6. Wallet
7. Talk and Siri
8. Server: accounts, sync, PostgreSQL
9. Account screens, sync in the app, recovery states
10. Security review and threat model
11. Evaluation: workflows, food recognition, speed, API latency
12. Documentation, screenshots, App Store preparation, audit
