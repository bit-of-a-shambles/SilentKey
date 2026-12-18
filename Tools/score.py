#!/usr/bin/env python3
"""Compute first-choice word error rate from test.sh output and local .txt references."""
import sys
from pathlib import Path


def distance(reference, hypothesis):
    last = list(range(len(hypothesis) + 1))
    for i, left in enumerate(reference, 1):
        current = [i]
        for j, right in enumerate(hypothesis, 1):
            current.append(min(last[j] + 1, current[-1] + 1, last[j - 1] + (left != right)))
        last = current
    return last[-1]


if __name__ == "__main__":
    seen = set()
    words = errors = exact = 0
    for row in sys.stdin:
        if ".bin: " not in row:
            continue
        path, readings = row.rstrip().split(".bin: ", 1)
        if path in seen:
            raise SystemExit("Duplicate input file")
        seen.add(path)
        ref = Path(path + ".txt").read_text(encoding="utf-8").lower().split()
        pred = readings.split(" | ")[0].lower().split()
        delta = distance(ref, pred)
        words += len(ref)
        errors += delta
        exact += int(delta == 0)
    if not words:
        raise SystemExit("No .bin inputs with references were found")
    print(f"{len(seen)} clips, {exact} exact, {errors} word edits over {words} words, "
          f"{100*errors/words:.1f}% WER")
