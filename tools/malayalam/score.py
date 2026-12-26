"""Compare the shipped reminder pipeline with an offline clock normalization probe."""

import csv
import json
import re
import sys
from collections import Counter
from pathlib import Path

WORK = Path("build/mlstudy")

# Require both a readable object and the right action. No scoring credit for
# just seeing e.g. a clock word, "do", or a mention of an unrelated meeting.
SEND = r"send|sent|അയക്ക|അയയ്ക്ക|ayakk"
CALL = r"call|കോൾ|കോള്|വിളിക്ക|vilikk"
BUY = r"വാങ്ങ|buy|vaang|vāng|vanga"
BOOK = r"ബുക്ക്|ബുക്കു|book"
JOIN = r"ജോയി[ൻന]|join"
PAY = r"പേ|pay"
TASK = {
    "report": ("റിപ്പോ[ർര]|report", SEND),
    "doctor": ("ഡോക്ട|doctor", CALL),
    "invoice": ("ഇൻവോയ്|ഇന്വോയ്|invoice", "മെയി|mail"),
    "ticket": (r"ടിക്ക[റ്]|tick?et", BOOK),
    "bill": ("ബിൽ|ബില്|bill", PAY),
    "medicine": ("മെഡിസ|മരുന്ന|medicine", BUY),
    "file": ("ഫയൽ|ഫയല്|file", "അപ്ലോഡ്|അപ്‌ലോഡ്|upload"),
    "meeting": ("മീറ്റിം|മീറ്റിങ്|meeting", JOIN),
    "milk": ("മിൽക്|മില്ക്|മില്ക്ക്|milk", BUY),
    "slides": ("സ്ലൈഡ്|slide", "ഷെയർ|ഷെയര്|share"),
    "client": ("ക്ലയന്റ|ക്ലൈന്റ|client", CALL),
    "parcel": ("പാർസൽ|പാഴ്സൽ|പാർസല്|parcel", "കളക്ട്|കളക്റ്റ്|collect"),
    "photo": ("ഫോട്ടോ|photo", SEND),
    "bank": ("ബാങ്ക|bank", CALL),
    "hotel": ("ഹോട്ടൽ|ഹോട്ടല|hotel", BOOK),
    "coffee": ("കോഫി|coffee", BUY),
    "class": ("ക്ലാസ|ക്ലാസ്|class", JOIN),
    "rent": ("റെന്റ്|വാടക|rent", PAY),
    "mail": ("ഇമെയി|ഇമെയ്|ഇമൈൽ|മെയിൽ|email", "ചെക്ക്|check"),
    "laptop": ("ലാപ്ടോ|ലാപ്‌ടോ|laptop", "കളക്ട്|കളക്റ്റ്|collect"),
    "pdf": (r"പി\s*ഡി\s*എഫ്|pdf", SEND),
    "cab": ("കാബ്|cab", BOOK),
}

# Probe only. Keep English task words and speaker text unchanged. Require a
# daypart, an hour and a clock marker together. Never restore a missing day.
HOURS = {
    "ഒരു": 1,
    "രണ്ട്": 2,
    "രണ്ടു": 2,
    "മൂന്ന്": 3,
    "മൂന്നു": 3,
    "നാല്": 4,
    "നാലു": 4,
    "അഞ്ച്?": 5,
    "അഞ്ചു": 5,
    "ആറ്?": 6,
    "ആറു": 6,
    "ഏഴ്": 7,
    "ഏഴു": 7,
    "എട്ട്": 8,
    "എട്ടു": 8,
    "ഒമ്പത്": 9,
    "ഒമ്പതു": 9,
    "ഒൻപത്": 9,
    "പത്ത്": 10,
    "പത്തു": 10,
    "പതിനൊന്ന്": 11,
    "പന്ത്രണ്ട്": 12,
}
PERIOD = r"രാവിലെ|വൈകുന്നേരം|വൈകിട്ട്|വൈകീട്ട്|ഉച്ചയ്ക്ക്|രാത്രി"
CLOCK = re.compile(
    r"(?<!\S)("
    + PERIOD
    + r")\s+("
    + "|".join(HOURS)
    + r"|[0-9]{1,2})\s*(?:മണിക്ക്|മണിക്കു|മണക്ക്|മണിയ്ക്ക്)(?=\s|[.,!?]|$)"
)
EN_HOURS = {
    "വൺ": 1,
    "ടൂ": 2,
    "ത്രീ": 3,
    "ഫോർ": 4,
    "ഫൈവ്": 5,
    "സിക്സ്": 6,
    "സെവൻ": 7,
    "എയ്റ്റ്": 8,
    "എയിറ്റ്": 8,
    "എയട്ട്": 8,
    "നയൻ": 9,
    "നൈൻ": 9,
    "ടെൻ": 10,
    "ഇലവൻ": 11,
    "ട്വൽവ്": 12,
}
EN_CLOCK = re.compile(
    r"(?<!\S)("
    + "|".join([*EN_HOURS, *HOURS])
    + r"|[1-9]|1[012])\s*(എ|പി)\s*എം(?=\s|[.,!?]|$)"
)


def number(raw):
    if raw.isdigit():
        return int(raw)
    if raw in EN_HOURS:
        return EN_HOURS[raw]
    return next(v for k, v in HOURS.items() if re.fullmatch(k, raw))


def normalize(text):
    def render(m):
        hour = number(m[2])
        return f"{m[1]} {hour} മണിക്ക്" if 1 <= hour <= 12 else m[0]

    def english(m):
        hour = number(m[1])
        return f"{hour} {'am' if m[2] == 'എ' else 'pm'}"

    return EN_CLOCK.sub(english, CLOCK.sub(render, text))


def observations():
    for group, models, count in [
        (
            "screen",
            ["tiny", "base", "small", "manglish", "mixed", "rmft", "indic", "indic1"],
            32,
        ),
        ("check", ["rmft", "indic", "indic1", "manglish"], 28),
        ("paired", ["rmft", "indic1", "manglish"], 24),
        ("holdout", ["rmft", "indic1", "manglish"], 16),
        ("spoken", ["rmft", "indic1", "manglish"], 12),
    ]:
        same_input = {}
        for model in models:
            path = WORK / group / f"{model}.jsonl"
            rows = [
                json.loads(line)
                for line in path.read_text(encoding="utf-8").splitlines()
            ]
            assert len(rows) == count, (model, len(rows))
            for row in rows:
                key = f"{group}.{row['voice']}.{row['id']}"
                assert same_input.setdefault(key, row["sha256"]) == row["sha256"]
                yield {**row, "group": group, "key": f"{key}.{model}"}


def prepare():
    with (WORK / "replay.jsonl").open("w", encoding="utf-8") as dest:
        for row in observations():
            for mode, text in [
                ("shipped", row["text"]),
                ("probe", normalize(row["text"])),
            ]:
                dest.write(
                    json.dumps(
                        dict(
                            key=row["key"] + "." + mode,
                            text=text,
                            language=row["language"],
                            confidence=row["confidence"],
                        ),
                        ensure_ascii=False,
                    )
                    + "\n"
                )


def has_task(case, text):
    return all(
        re.search(pattern, text, flags=re.I) for pattern in TASK[case.split("_")[0]]
    )


def score():
    replay = {
        r["key"]: r["items"]
        for r in map(
            json.loads,
            (WORK / "replayed.jsonl").read_text(encoding="utf-8").splitlines(),
        )
    }
    counts = {}
    output = []
    for row in observations():
        for mode in ("shipped", "probe"):
            items = replay.pop(row["key"] + "." + mode)
            c = counts.setdefault((row["group"], row["model"], mode), Counter())
            c["n"] += 1
            auto = any(i["status"] == "pending" for i in items)
            due = row["hour"]
            task = time = both = False
            if due is None:
                c["controls"] += 1
                c["control_auto"] += auto
                c["control_suggestions"] += bool(items)
            else:
                c["positive"] += 1
                task = has_task(row["id"], row["text"])
                c["task"] += task
                if len(items) == 1:
                    item = items[0]
                    # Tomorrow alone defaults to 9 AM. Never count that guess.
                    time = item["at"] == due * 60 and (
                        item["phrase"] or ""
                    ).lower().strip() not in {
                        "നാളെ",
                        "naale",
                        "nale",
                        "tomorrow",
                        "kal",
                        "कल",
                        "",
                    }
                    both = (
                        time and has_task(row["id"], item["task"]) and not item["alarm"]
                    )
                c["time"] += time
                c["both"] += both
                c["auto_correct"] += auto and both
                c["auto_mismatch"] += auto and not both
            output.append(
                dict(
                    suite=row["group"],
                    model=row["model"],
                    voice=row["voice"],
                    mode=mode,
                    case=row["id"],
                    task=row["task"],
                    tomorrow_hour=due,
                    input=row["input"],
                    transcript=row["text"],
                    parser_input=normalize(row["text"])
                    if mode == "probe"
                    else row["text"],
                    task_retained=int(task),
                    correct_time=int(time),
                    both=int(both),
                    automatic=int(auto),
                    items=json.dumps(items, ensure_ascii=False),
                )
            )
    assert not replay
    with (WORK / "audit.csv").open("w", encoding="utf-8-sig", newline="") as fp:
        writer = csv.DictWriter(fp, fieldnames=output[0].keys())
        writer.writeheader()
        writer.writerows(output)
    headers = "positive task time both auto_correct auto_mismatch controls control_auto control_suggestions".split()
    print("suite model mode", *headers)
    for key, counts_for_model in counts.items():
        print(*key, *(counts_for_model[h] for h in headers))


if __name__ == "__main__":
    {"prepare": prepare, "score": score}[sys.argv[1]]()
