"""Tests for home/dot_claude/executable_statusline. Run: python3 -m unittest discover tests"""
import importlib.machinery
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "home/dot_claude/executable_statusline"
loader = importlib.machinery.SourceFileLoader("statusline", str(SCRIPT))
spec = importlib.util.spec_from_loader("statusline", loader)
sl = importlib.util.module_from_spec(spec)
loader.exec_module(sl)

STATUS = {
    "model": {"display_name": "Opus"},
    "workspace": {"current_dir": "/home/u/code/acme/shop"},
    "rate_limits": {
        "five_hour": {"used_percentage": 23.5, "resets_at": 1738425600},
        "seven_day": {"used_percentage": 41.2, "resets_at": 1738857600},
    },
}


class LimitsOf(unittest.TestCase):
    def test_both_windows(self):
        self.assertEqual(sl.limits_of(STATUS), {
            "five_hour": {"used_percentage": 23.5, "resets_at": 1738425600},
            "seven_day": {"used_percentage": 41.2, "resets_at": 1738857600},
        })

    def test_none_sent(self):
        self.assertIsNone(sl.limits_of({"model": {}}))
        self.assertIsNone(sl.limits_of({"rate_limits": {}}))

    def test_one_window_left_out(self):
        status = {"rate_limits": {"seven_day": {"used_percentage": 90, "resets_at": 5}}}
        self.assertEqual(sl.limits_of(status), {"seven_day": {"used_percentage": 90, "resets_at": 5}})

    def test_spend_limit_and_junk_ignored(self):
        status = {"rate_limits": {"spend_limit": {"used_percentage": 10}, "five_hour": {"resets_at": 1}}}
        self.assertIsNone(sl.limits_of(status))


class Save(unittest.TestCase):
    def test_writes_seen_at_and_windows(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "sub/limits.json"
            sl.save(sl.limits_of(STATUS), 1000.7, path)
            data = json.loads(path.read_text())
            self.assertEqual(data["seen_at"], 1000)
            self.assertEqual(data["five_hour"]["used_percentage"], 23.5)
            self.assertEqual([p.name for p in path.parent.iterdir()], ["limits.json"])


class Line(unittest.TestCase):
    def test_with_limits(self):
        self.assertEqual(sl.line(STATUS, sl.limits_of(STATUS)), "Opus · shop · 5h 24% · 7d 41%")

    def test_without(self):
        self.assertEqual(sl.line({"model": {"display_name": "Opus"}}, None), "Opus")


if __name__ == "__main__":
    unittest.main()
