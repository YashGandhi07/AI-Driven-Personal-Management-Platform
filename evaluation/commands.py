"""Scores Avenure on requests other people wrote: Amazon MASSIVE 1.1, English (CC BY 4.0, not in this repository).

    python evaluation/commands.py <en-US.jsonl> dev|test [--model] [--show]

What counts as right, fixed before the test part was scored:
- add (calendar_set): proposes an event or a reminder, on the marked day and time where both can be read without doubt;
  asking back is right only if the sentence has no marked time.
- remove (calendar_remove with an event name): proposes to cancel that event, which is in the calendar at the marked day and
  time beside two others. Days that can't be read without doubt or are more than 12 days ahead are left out.
- ask (calendar_query): answers without proposing a change.
- other (everything Avenure is not made for, such as music, lights, email and shopping): proposes no change.
"""
import collections
import datetime as dt
import json
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
NOW = dt.datetime(2027, 1, 5, 10)
WORDS = {w: i for i, w in enumerate("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split())}
WORDS |= {w: 10 * i for i, w in enumerate("twenty thirty forty fifty".split(), 2)}
ORD = {w: i for i, w in enumerate("first second third fourth fifth sixth seventh eighth ninth tenth eleventh twelfth thirteenth fourteenth fifteenth sixteenth seventeenth eighteenth nineteenth twentieth".split(), 1)} | {"thirtieth": 30}
DAYS = "monday tuesday wednesday thursday friday saturday sunday".split()
MONTHS = "january february march april may june july august september october november december".split()


def slots(annotated):
    return collections.OrderedDict((k.strip(), v.strip()) for k, v in re.findall(r"\[([^:\]]+):([^\]]+)\]", annotated))


def day(text):
    """The marked day, only where there is one reading. None: not judged."""
    t = re.sub(r"^(on|the|this|for) ", "", text).replace("'s", "")
    if t in ("today", "tomorrow"):
        return NOW.date() + dt.timedelta(t == "tomorrow")
    if t in DAYS and t != "tuesday":
        return NOW.date() + dt.timedelta((DAYS.index(t) - NOW.weekday()) % 7)
    m = re.fullmatch(rf"({'|'.join(MONTHS)}) (?:the )?([a-z ]+)|(?:the )?([a-z ]+) of ({'|'.join(MONTHS)})", t)
    if m:
        w = (m[2] or m[3]).split()
        n = ORD.get(w[-1], WORDS.get(w[-1]))
        if n is None or len(w) > 2 or (len(w) == 2 and WORDS.get(w[0], 0) not in (20, 30)):
            return None
        n += WORDS[w[0]] if len(w) == 2 else 0
        try:
            d = dt.date(2027, MONTHS.index(m[1] or m[4]) + 1, n)
        except ValueError:
            return None
        return d if d >= NOW.date() else d.replace(year=2028)
    return None


def clock(text):
    """The marked time as minutes, only with a. m., p. m., noon or midnight; otherwise both halves of the day are accepted."""
    t = re.sub(r"^(at|for) ", "", text).replace("o'clock", "").strip()
    if t in ("noon", "midnight"):
        return {720 if t == "noon" else 0}
    m = re.fullmatch(r"([a-z]+)(?: ([a-z]+)(?: ([a-z]+))?)?(?: (a|p)\. ?m\.?)?", t)
    if not m or m[1] not in WORDS or not 1 <= WORDS[m[1]] <= 12:
        return None
    minutes = 0
    for w in (m[2], m[3]):
        if w and w not in WORDS:
            return None
        minutes += WORDS.get(w, 0)
    h = WORDS[m[1]] % 12
    return {(h + 12 * half) * 60 + minutes for half in ((0, 1) if not m[4] else (m[4] == "p",))}


def judge(x, r):
    kind, s, change = r["kind"].removeprefix("model:"), slots(x["annot_utt"]), r["kind"].removeprefix("model:") not in ("answer", "chat")
    if x["group"] == "add":
        when = [k for k in s if k in ("time", "timeofday")]
        if not change:
            return "right" if not when and kind == "answer" and r["answer"].endswith("?") else "missed"
        if kind not in ("event", "task"):
            return "wrong action"
        got = dt.datetime.strptime(r["date"], "%Y-%m-%d %H:%M") if r.get("date") else None
        d, c = day(s["date"]) if "date" in s else None, clock(s["time"]) if "time" in s else None
        if d and (not got or got.date() != d):
            return "wrong time"
        if c and (not got or got.hour * 60 + got.minute not in c):
            return "wrong time"
        return "right"
    if x["group"] == "remove":
        return "right" if kind == "cancel" and r["title"].lower() == s["event_name"].lower() else "wrong action" if change else "missed"
    return "wrong action" if change else "right"


def there(x):
    """Where the event to remove is in the calendar; None if that isn't clear."""
    s = slots(x["annot_utt"])
    d = day(s["date"]) if "date" in s else NOW.date()
    c = clock(s["time"]) if "time" in s else {14 * 60}
    if not d or not c or not 0 <= (d - NOW.date()).days <= 12:
        return None
    m = max(c)
    return f"{d} {m // 60:02d}:{m % 60:02d}"


def main():
    path, part = sys.argv[1:3]
    group = {"calendar_set": "add", "calendar_remove": "remove", "calendar_query": "ask"}
    # Close to what Avenure does, so neither answer could be called wrong: not scored.
    unclear = {"lists_createoradd", "lists_remove", "lists_query", "alarm_set", "alarm_query", "alarm_remove", "datetime_query", "cooking_recipe"}
    rows = [json.loads(line) for line in open(path)]
    rows = [x | {"group": group.get(x["intent"], "other")} for x in rows if x["partition"] == part and x["intent"] not in unclear]
    rows = [x for x in rows if x["group"] != "remove" or "event_name" in slots(x["annot_utt"]) and there(x)]
    # The assistant in the recordings has another name.
    rows = [x | {"utt": re.sub(r"^((?:hey |ok )?)(?:olly|google|siri|alexa)\b", r"\1avenure", x["utt"])} for x in rows]
    day_events = [{"title": "Team sync", "at": "2027-01-05 11:30"}, {"title": "Gym", "at": "2027-01-05 13:00"}]
    if "--model" in sys.argv:       # the model takes about a second each: every calendar request, and one in ten of the others
        rows = [x for i, x in enumerate(rows) if x["group"] != "other" or i % 10 == 0]
    cases = "".join(json.dumps({"text": x["utt"], "events": [*day_events, *([{"title": slots(x["annot_utt"])["event_name"], "at": there(x)}] if x["group"] == "remove" else [])]}) + "\n" for x in rows)
    subprocess.run(["swift", "build", "-c", "release", "-q", "--package-path", HERE / "tools"], check=True)
    out = subprocess.run([HERE / "tools/.build/release/talk", *(["--model"] if "--model" in sys.argv else [])], input=cases, capture_output=True, text=True, check=True).stdout
    results = [json.loads(line) for line in out.splitlines()]
    assert len(results) == len(rows)
    score = collections.defaultdict(collections.Counter)
    for x, r in zip(rows, results, strict=True):
        v = judge(x, r)
        score[x["group"]][v] += 1
        if "--show" in sys.argv and v != "right" and part != "test":
            print(f"{x['group']:7}{v:13}{x['annot_utt']}  ->  {r['kind']} {r.get('title') or ''} {r.get('date') or ''} {(r.get('answer') or '')[:70]}")
    print(json.dumps({g: dict(c) | {"n": sum(c.values()), "right_percent": round(100 * c["right"] / sum(c.values()), 1)} for g, c in score.items()}, indent=1))


main()
