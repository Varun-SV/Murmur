"""Summarize the replay and simulate a bounded retry using paired outputs."""

import csv
import json
import re
from statistics import mean
from score import WORK


def rows():
    with (WORK / "audit.csv").open(encoding="utf-8-sig") as source:
        return list(csv.DictReader(source))


def profile(model):
    path = WORK / "solo" / f"{model}.jsonl"
    records = [json.loads(r) for r in path.read_text(encoding="utf-8").splitlines()]
    assert len(records) == 5
    duration = sum(r["seconds"] for r in records)
    return dict(
        cpu=sum(r["cpu_s"] for r in records) / duration,
        latency=mean(r["ms"] for r in records) / 1000,
        realtime=sum(r["ms"] for r in records) / 1000 / duration,
        clips=[r["sha256"] for r in records],
    )


def complete(row):
    items = json.loads(row["items"])
    if len(items) != 1:
        return False
    item = items[0]
    phrase = (item["phrase"] or "").lower().strip()
    # Do not replace a full time even when the ASR dropped the clock suffix.
    return item["at"] is not None and phrase not in {
        "",
        "നാളെ",
        "naale",
        "nale",
        "tomorrow",
        "kal",
        "कल",
    }


def retry(row):
    # No access to the expected time, action, test ID or second transcript.
    text = row["transcript"]
    if complete(row) or re.search(r"ഇന്നലെ|വേണ്ട|േണ്ട|എങ്കിൽ|അവ[ൻൾ]|[?]", text):
        return False
    return bool(re.search(r"നാളെ|രാവിലെ|വൈകി|വൈകീ|മണിക്ക്|മണക്ക്|ഉച്ചയ്ക്ക്|രാത്രി", text))


def hybrid(rows):
    # Never splice two hypotheses together. Unresolved items need review.
    second = {
        (r["suite"], r["case"], r["voice"]): r
        for r in rows
        if r["model"] == "rmft" and r["mode"] == "probe"
    }
    decisions = []
    for row in rows:
        if row["model"] != "indic1" or row["mode"] != "probe":
            continue
        fallback = retry(row)
        choice = row
        if fallback:
            other = second[row["suite"], row["case"], row["voice"]]
            if complete(other):
                choice = other
        items = json.loads(choice["items"])
        for item in items:
            item["status"] = "review"
        decisions.append(
            {
                **choice,
                "items": json.dumps(items, ensure_ascii=False),
                "retry": fallback,
                "automatic": "0",
            }
        )
    return decisions


def count(selected):
    targets = [r for r in selected if r["task"]]
    return dict(
        n=len(targets),
        task=sum(int(r["task_retained"]) for r in targets),
        time=sum(int(r["correct_time"]) for r in targets),
        both=sum(int(r["both"]) for r in targets),
        auto_ok=sum(int(r["automatic"]) * int(r["both"]) for r in targets),
        auto_other=sum(int(r["automatic"]) * (1 - int(r["both"])) for r in targets),
        control_auto=sum(int(r["automatic"]) for r in selected if not r["task"]),
        retries=sum(bool(r.get("retry")) for r in selected),
    )


if __name__ == "__main__":
    all_rows = rows()
    # Keep the post-study pronunciation test separate from the original 100.
    data = [r for r in all_rows if r["suite"] != "spoken"]
    stats = {}
    for model in (
        "tiny",
        "base",
        "small",
        "mixed",
        "manglish",
        "rmft",
        "indic",
        "indic1",
    ):
        stats[model] = profile(model)
        assert stats[model]["clips"] == stats["tiny"]["clips"]
        print(model, {k: round(v, 3) for k, v in stats[model].items() if k != "clips"})
    for model in ("manglish", "rmft", "indic1"):
        for mode in ("shipped", "probe"):
            part = [r for r in data if r["model"] == model and r["mode"] == mode]
            print(
                model,
                mode,
                count(part),
                [
                    count([r for r in part if r["case"].endswith(x)])["both"]
                    for x in ("_ml", "_en")
                ],
            )
    route = hybrid(data)
    print("retry", len(route), count(route))
    print(
        "extra hits from retry",
        [
            (r["voice"], r["case"])
            for r in route
            if r["model"] == "rmft" and int(r["both"])
        ],
    )
    for model in ("manglish", "indic1", "rmft", "retry"):
        sample = (
            hybrid(all_rows)
            if model == "retry"
            else [r for r in all_rows if r["mode"] == "probe" and r["model"] == model]
        )
        print(
            model,
            "English phonemes in main set",
            count([r for r in sample if r["suite"] != "spoken" and "[" in r["input"]]),
        )
        print(
            model,
            "matched clocks (Malayalam, English loan, English phonemes)",
            [
                count([r for r in sample if r["case"].endswith(s)])["both"]
                for s in ("_ml", "_en", "_spoken")
            ],
        )
