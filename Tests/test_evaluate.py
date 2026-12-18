import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
from evaluate import IDS, compare, parse, summarise
from score import distance


class Metrics(unittest.TestCase):
    def setUp(self):
        self.lines = [json.dumps(dict(id=i, original="a", ranked="A b", rewrite="x")) for i in IDS]
        self.labels = {i: "a b" for i in IDS}

    def test_distances(self):
        self.assertEqual(distance([], []), 0)
        self.assertEqual(distance(["one", "two"], ["two"]), 1)
        self.assertEqual(distance([], ["one", "two"]), 2)
        self.assertEqual(distance(["one"], ["two"]), 1)

    def test_paired_corpus_weighting(self):
        self.labels[IDS[0]] = "a"
        rows = compare(parse(self.lines[::-1]), self.labels)
        scores = summarise(rows)
        self.assertAlmostEqual(scores["original"]["wer"], 1900/39)
        self.assertEqual(scores["ranked"]["better"], 19)
        self.assertEqual(scores["ranked"]["worse"], 1)
        self.assertEqual(scores["rewrite"]["edits"], 39)
        self.assertEqual(scores["ranked"]["exact"], 19)
        self.assertLess(scores["rewrite"]["gain_pp"], 0)

    def test_reject_partial_duplicate_extra_and_empty(self):
        for invalid in (self.lines[:-1], self.lines + self.lines[:1],
                        self.lines + ['{"id":"20"}'],
                        [self.lines[0].replace('"A b"', '""')] + self.lines[1:]):
            with self.assertRaises(ValueError):
                parse(invalid)


if __name__ == "__main__":
    unittest.main()
