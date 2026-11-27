from datetime import date, datetime, time
import json
from pathlib import Path
import unittest

from backend.forecast import SHANGHAI, StationForecast
from backend.ocr import ScreenshotReader, candidates_from_text

FIXTURE = json.loads(
    (Path(__file__).resolve().parents[1] / "backend" / "data" / "demo.json").read_text(encoding="utf-8")
)


class DemoDataTests(unittest.TestCase):
    def test_has_enough_picked_up_and_waiting_parcels(self):
        picked = [item for item in FIXTURE["parcels"] if item["status"] == "picked_up"]
        waiting = [item for item in FIXTURE["parcels"] if item["status"] == "waiting_for_pickup"]
        self.assertGreaterEqual(len(picked), 200)
        self.assertGreaterEqual(len(waiting), 40)
        # 闸机刷卡记录：每次进站 -> 出站就是一条，取件的那几次还要有 picked 件数
        visits = FIXTURE["visits"]
        self.assertGreaterEqual(len(visits), len(picked))
        for record in visits:
            enter = datetime.fromisoformat(record["enter_at"])
            exit_at = datetime.fromisoformat(record["exit_at"])
            self.assertLess(enter, exit_at)
            self.assertIn(record["picked"], (0, 1, 2))
        self.assertGreaterEqual(sum(1 for record in visits if record["picked"]), 200)


class ForecastTests(unittest.TestCase):
    def setUp(self):
        self.rows = [(row["enter_at"], row["exit_at"], row["picked"]) for row in FIXTURE["visits"]]
        self.forecast = StationForecast(FIXTURE["station"], self.rows)

    def test_respects_opening_and_orders_candidates_by_wait(self):
        day = date(2026, 12, 3)
        now = datetime.combine(day, time(8), SHANGHAI)
        result = self.forecast.recommendations(day, time(9), time(21), now=now)
        options = result["candidates"]
        self.assertEqual(len(options), 20)
        self.assertEqual(min(item["time"] for item in options), "10:00")
        self.assertEqual(max(item["time"] for item in options), "19:30")
        waits = [item["wait_minutes"] for item in options]
        self.assertEqual(waits, sorted(waits))
        self.assertTrue(all(item["service_minutes"] > 0 for item in options))
        self.assertEqual(result["latest_sample"], max(row["enter_at"][:10] for row in FIXTURE["visits"]))

    def test_closing_window_and_chronological_holdout(self):
        day = date(2026, 12, 3)
        now = datetime.combine(day, time(20), SHANGHAI)
        result = self.forecast.recommendations(day, time(18), time(22), now=now)
        self.assertEqual(result["candidates"], [])
        split = date(2026, 11, 18)
        metrics = self.forecast.backtest(split)
        expected_train = sum(1 for row in self.rows if row[0][:10] < split.isoformat())
        self.assertEqual(metrics["train_count"], expected_train)
        self.assertGreater(metrics["test_count"], 0)
        self.assertIsNotNone(metrics["mae_minutes"])


class ScreenshotCandidateTests(unittest.TestCase):
    def test_keeps_leading_zero_and_requires_shelf_for_pickup_code(self):
        parsed = candidates_from_text([
            ("自取货号 C2－01－0356", .98),
            ("取件码：D803", .97),
            ("取件码：C2-01-0356", .97),
        ], {"C2"})
        self.assertEqual(parsed[0]["suffix"], "0356")
        self.assertEqual(parsed[0]["shelf"], "C2")
        self.assertFalse(parsed[0]["needs_shelf"])
        self.assertEqual(parsed[1]["code"], "D803")
        self.assertTrue(parsed[1]["needs_shelf"])

    def test_recognizes_actual_synthetic_notification_image(self):
        image = Path(__file__).with_name("fixtures") / "notice-demo.png"
        parsed = candidates_from_text(ScreenshotReader().read(image.read_bytes()), {"C2"})
        self.assertEqual([(row["code"], row["shelf"]) for row in parsed], [
            ("C2-01-6721", "C2"), ("D803", ""),
        ])


if __name__ == "__main__":
    unittest.main()
