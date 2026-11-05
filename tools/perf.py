#!/usr/bin/env python3
"""Integrator tick: turn new open perf reports into T2 fix bites. Never runs CI."""
import argparse
import datetime
import json
import math
from pathlib import Path
import re
import subprocess

PROOF = "the nightly after the fix is back within 20% of last week"
METRICS = ("launchMs", "journalScroll.hitchMsPerS", "journalScroll.durationMs",
           "drawerScroll.hitchMsPerS", "drawerScroll.durationMs",
           "libraryScroll.hitchMsPerS", "libraryScroll.durationMs", "tapToPlayingMs")


def read(path, default):
    return json.loads(path.read_text()) if path.exists() else default


def write(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + ".new")
    temporary.write_text(json.dumps(value, indent=2) + "\n")
    temporary.replace(path)


def process(root, issues):
    marks_path = root / "state/perf-marks.json"
    marks = read(marks_path, {})
    bites_path = root / "bites.json"
    document = read(bites_path, {"bites": []})
    bites = document if isinstance(document, list) else document["bites"]
    ledger_path = root / "perf/app-nightly.md"
    ledger = ledger_path.read_text() if ledger_path.exists() else ""
    changed = 0
    for issue in issues:
        if issue.get("state") != "OPEN" or "perf" not in [label["name"] for label in issue.get("labels", [])]:
            continue
        match = re.fullmatch(r"perf: ([A-Za-z0-9.]+) \+(?:\d+|infinity)% vs last week \(nightly (\d{4}-\d{2}-\d{2})\)", issue.get("title", ""))
        payload = re.search(r"<!-- perf (\{[^\n]+\}) -->", issue.get("body", ""))
        if not match or not payload or match[1] not in METRICS:
            continue
        report = json.loads(payload[1])
        date = datetime.date.fromisoformat(report["date"]).isoformat()
        if date != match[2] or not re.fullmatch(r"[0-9a-f]{6,40}", report["sha"]):
            continue
        if not any(alarm["metric"] == match[1] for alarm in report["alarms"]):
            continue
        for metric in METRICS:
            value = report["metrics"]
            for component in metric.split("."):
                value = value[component]
            if not isinstance(value, (float, int)) or isinstance(value, bool) or not math.isfinite(value) or value < 0:
                raise ValueError("invalid performance number")
        bite_id = "PERF." + match[1] + "-" + date
        mark = str(issue["number"]) + ":" + bite_id
        if mark in marks:
            continue
        if not any(bite.get("id") == bite_id for bite in bites):
            bites.append({"id": bite_id, "tier": "T2", "lane": "app", "status": "queued",
                          "title": issue["title"], "proof": PROOF, "issue": issue["number"]})
        # Recover safely if the tick stopped between the bites, ledger and marks writes.
        ledger_mark = "<!-- " + bite_id + " -->"
        if ledger_mark not in ledger:
            ledger += f"{date} | {report['sha']} | {json.dumps(report['metrics'], sort_keys=True)} | {match[1]} {ledger_mark}\n"
        marks[mark] = {"date": date, "bite": bite_id}
        changed += 1
    if changed:
        write(bites_path, document)
        ledger_path.parent.mkdir(parents=True, exist_ok=True)
        temporary = ledger_path.with_suffix(".md.new")
        temporary.write_text(ledger)
        temporary.replace(ledger_path)
        write(marks_path, marks)
    return changed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1], help="pipeline root containing bites.json")
    args = parser.parse_args()
    issues = json.loads(subprocess.check_output([
        "gh", "issue", "list", "--state", "open", "--label", "perf", "--limit", "1000",
        "--json", "number,state,title,body,labels",
    ], text=True))
    changed = process(args.root, issues)
    print(f"PERF {changed}" if changed else "NOCHANGE")


if __name__ == "__main__":
    main()
