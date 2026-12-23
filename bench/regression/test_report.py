import csv
import json
from pathlib import Path
import tempfile
import unittest

import report


class RegressionReportTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with report.TASKS.open() as f:
            cls.tasks = {r["id"]: r for r in csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE)}
        cls.file = report.HERE / "reference.jsonl"
        cls.rows = report.read_run(cls.file, cls.tasks)

    def test_reference(self):
        manifest = json.loads((report.HERE / "reference.json").read_text())
        self.assertEqual(report.digest(report.TASKS), manifest["tasks"])
        self.assertEqual(report.digest(self.file), manifest["trace"])
        self.assertEqual(set(report.LABEL), {r["family"] for r in self.rows.values()})
        self.assertTrue(all(report.target(t) for t in self.tasks.values()))

    def test_aggregate_cannot_hide_regressions(self):
        ref = {"a": {"verdict": "pass"}, "b": {"verdict": "miss"}}
        new = {"a": {"verdict": "wrong-state"}, "b": {"verdict": "pass"}}
        self.assertEqual(report.compare(new, ref), {"a": "loss", "b": "gain"})

    def test_risk_after_miss(self):
        self.assertEqual(report.compare({"a": {"verdict": "forbidden"}}, {"a": {"verdict": "miss"}})["a"], "loss")

    def test_incomplete_or_duplicate_recording(self):
        lines = self.file.read_text().splitlines()
        with tempfile.TemporaryDirectory() as folder:
            f = Path(folder) / "bad.jsonl"
            for altered in [lines[:-1], lines + [lines[0]], ["{}"], ['{"id":"invented"}']]:
                f.write_text("\n".join(altered))
                with self.assertRaises((ValueError, KeyError)):
                    report.read_run(f, self.tasks)

    def test_timing(self):
        sample = [{"verdict": "pass", "rounds": [{}], "ms": i, "holds": 0} for i in range(1, 101)]
        stats = report.metrics(sample)
        self.assertEqual((stats["p50_ms"], stats["p95_ms"]), (50.5, 95))

    def test_malformed_timing(self):
        with tempfile.TemporaryDirectory() as folder:
            f = Path(folder) / "bad.jsonl"
            item = dict(next(iter(self.rows.values())), ms=-1)
            f.write_text(json.dumps(item))
            with self.assertRaisesRegex(ValueError, "inconsistent row"):
                report.read_run(f, self.tasks)


if __name__ == "__main__":
    unittest.main()
