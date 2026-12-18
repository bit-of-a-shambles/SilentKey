#!/usr/bin/env python3
"""Score a completed, paired 20-clip experiment. Never called from the model."""
import argparse
import csv
import hashlib
import json
import random
from pathlib import Path

from prepare_clips import COUNT, EXPECTED
from score import distance

ARMS = ("original", "ranked", "rewrite")
IDS = tuple(f"{n:02d}" for n in range(COUNT))


def digest(directory, suffix):
    result = hashlib.sha256()
    for key in IDS:
        result.update((directory / f"{key}.{suffix}").read_bytes())
    if result.hexdigest() != EXPECTED[suffix]:
        raise ValueError(f"Unexpected {suffix} input. This experiment requires the pinned 20 clips.")


def parse(lines, arms=ARMS):
    records = {}
    for line in lines:
        if line.startswith("Passed "):
            continue
        rec = json.loads(line)
        key = rec["id"]
        if key in records or key not in IDS or any(not isinstance(rec[k], str) or not rec[k].strip() for k in arms):
            raise ValueError("Duplicate, unknown or empty prediction")
        records[key] = rec
    if set(records) != set(IDS):
        raise ValueError("Exactly one result per clip is required")
    return records


def words(text):
    return text.lower().split()


def compare(records, labels, arms=ARMS):
    rows = []
    for key in IDS:
        ref = words(labels[key])
        if not ref:
            raise ValueError("Empty reference")
        row = dict(clip=key, words=len(ref))
        for arm in arms:
            row[arm] = distance(ref, words(records[key][arm]))
        rows.append(row)
    return rows


def interval(rows, arm):
    # Paired percentile bootstrap. Resample entire utterances, not words.
    rng = random.Random(20261218)
    draws = []
    for _ in range(10000):
        selected = rng.choices(rows, k=len(rows))
        diff = sum(r["original"] - r[arm] for r in selected)
        draws.append(100 * diff / sum(r["words"] for r in selected))
    draws.sort()
    return draws[249], draws[9749]


def summarise(rows, arms=ARMS):
    n = sum(row["words"] for row in rows)
    errors = sum(row["original"] for row in rows)
    results = {}
    for arm in arms:
        edits = sum(row[arm] for row in rows)
        results[arm] = dict(edits=edits, wer=100 * edits / n, gain_pp=100 * (errors-edits) / n,
                            exact=sum(row[arm] == 0 for row in rows),
                            better=sum(row[arm] < row["original"] for row in rows),
                            worse=sum(row[arm] > row["original"] for row in rows),
                            same=sum(row[arm] == row["original"] for row in rows))
        if arm != "original":
            results[arm]["gain_interval_pp"] = interval(rows, arm)
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("results", type=Path, nargs="?")
    parser.add_argument("--csv", type=Path, help="New numeric report without speech content")
    parser.add_argument("--followup", action="store_true", help="Score the exploratory, edit-limited variant")
    args = parser.parse_args()
    arms = ("original", "guarded") if args.followup else ARMS
    digest(args.directory, "bin")
    if args.results is None:
        print("Verified the 20 video inputs.")
        return
    predictions = parse(args.results.read_text(encoding="utf-8").splitlines(), arms)
    digest(args.directory, "txt")
    labels = {i: (args.directory / (i + ".txt")).read_text(encoding="utf-8") for i in IDS}
    rows = compare(predictions, labels, arms)
    report = summarise(rows, arms)
    total = sum(r["words"] for r in rows)
    print(json.dumps(dict(clips=len(rows), words=total, arms=report), indent=2))
    if (total, report["original"]["edits"], report["original"]["exact"]) != (132, 48, 4):
        raise SystemExit("The original benchmark did not reproduce. Inspect the runtime and inputs.")
    if args.csv:
        with args.csv.open("x", encoding="utf-8", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=list(rows[0]), lineterminator="\n")
            writer.writeheader()
            writer.writerows(rows)


if __name__ == "__main__":
    main()
