# Evaluation

All of this was run by the developer on one Mac. The data sets stay out of the repository; the scores are in
[`evaluation/results`](../evaluation/results).

## Understanding requests

**Data.** [MASSIVE 1.1](https://github.com/alexa/massive), English: requests written by crowd workers for a different assistant,
with days and times marked. `evaluation/commands.py` states what counts as right.

**Method.** Phrasings were improved on the development part only. The scoring rules were changed twice while looking at the
development part, before the test part was scored: asking "What time?" counts as right if no time was given, and an event to be
cancelled is placed on the day the request names. The test part was scored once with rules and once with the model. Its sentences were not read.

| Test part | Rules alone | With the on-device model |
|-----------|------------:|-------------------------:|
| Add an event or reminder | 66.5 % of 209 | 86.6 % of 209 |
| Cancel an event | 57.9 % of 19 | 63.2 % of 19 |
| Ask about the calendar: no change proposed | 100 % of 126 | 97.6 % of 126 |
| Everything else: no change proposed | 99.6 % of 2,174 | 97.3 % of 219 |

A wrongly proposed change is still only a question on the screen; nothing is saved without a tap.

**Limits.** Written sentences, not speech. 19 cancellations are too few for a firm number. Requests for lists, alarms, the time and
recipes were left out, because either answer could be called right. "Everything else" with the model is a sample of one in ten.

## Workflows

`WorkflowTests` makes 1,200 requests from random names, days, times and phrasings, carries them out in the real store and checks
what was saved. The first run completed 47.5 %. After fixes 1,200 of 1,200 complete.

**Limits.** I wrote the phrasings and fixed the code against them, so this shows that the workflows don't break, not how often a
stranger is understood. The table above answers that better.

## Food in photos

**Data.** Food-101 (ETH Zurich, for research), validation part: ten photos of each of 101 dishes. The lowest confidence at which a
food is offered was chosen on half of them. The score is from the other half, 505 photos. The table of accepted names was written
before the first run: "pie" is right for apple pie.

| | Share of 505 photos |
|-|----:|
| A right name among up to four | 46.9 % |
| The first name is right | 33.5 % |
| Only wrong names | 40.2 % |
| No name | 12.9 % |
| Only wrong names put into the meal without asking | 29.7 % |

For 13 of the 101 dishes, Apple's classifier has no fitting name. Where one exists, 53.9 % are right. It takes 4.7 ms per photo
(P95 5.9 ms) on this Mac.

**What it means.** A photo is a shortcut for typing, not a measurement. Portions are always marked as estimates, and every meal is
shown for correction before it is saved.

## Server

`evaluation/api_latency.py` on one Mac, with PostgreSQL writing every commit to disk, no network in between and no pauses.

| | Requests | Failed | Push P50 / P95 / P99 | Pull P50 / P95 / P99 |
|-|---:|---:|---|---|
| 1 person | 588 | 0 | 2.6 / 2.8 / 3.0 ms | 2.1 / 2.2 / 2.6 ms |
| 8 people at once | 4,704 | 0 | 14.5 / 17.0 / 18.5 ms | 11.7 / 13.9 / 15.3 ms |

**Limits.** Seconds long, on one computer. It says nothing about a hosted server or a mobile network.

## Not measured yet

Launch time, memory, battery and model speed on an iPhone, and time saved compared with doing the same by hand.
