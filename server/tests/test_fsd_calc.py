import json
import unittest

from fsd_calc import (
    FsdTripTracker,
    build_fleet_telemetry_config,
    compute_drive_fsd_stats,
    format_drive_notification,
    parse_mqtt_metric_value,
    resolve_fsd_summary,
)


class FsdCalcTests(unittest.TestCase):
    def test_parse_mqtt_metric_handles_json_numbers_and_strings(self):
        self.assertAlmostEqual(parse_mqtt_metric_value(b"123.45"), 123.45)
        self.assertAlmostEqual(parse_mqtt_metric_value(b'"123.45"'), 123.45)
        self.assertEqual(parse_mqtt_metric_value(b'"14.2.1"'), "14.2.1")
        self.assertIsNone(parse_mqtt_metric_value(b"null"))

    def test_compute_drive_fsd_stats_converts_miles_to_km_and_percentage(self):
        samples = [
            {"miles": 1000.0, "fsd_miles": 400.0, "fsd_version": "14.2.1"},
            {"miles": 1006.0, "fsd_miles": 405.0, "fsd_version": "14.2.1"},
            {"miles": 1015.0, "fsd_miles": 412.0, "fsd_version": "14.2.1"},
        ]
        # 12.0 FSD miles = 19.312128 km; drive total_km = 24.14016 km -> 80.0%
        stats = compute_drive_fsd_stats(total_km=24.14016, samples=samples)
        self.assertIsNotNone(stats)
        self.assertAlmostEqual(stats["fsd_km"], 19.31, places=2)
        self.assertAlmostEqual(stats["fsd_percentage"], 80.0, places=1)
        self.assertEqual(stats["fsd_version"], "14.2.1")
        self.assertEqual(stats["sample_count"], 3)

    def test_compute_drive_fsd_stats_handles_counter_reset_without_negative_delta(self):
        samples = [
            {"miles": 500.0, "fsd_miles": 200.0, "fsd_version": "14.2.0"},
            {"miles": 503.0, "fsd_miles": 203.0, "fsd_version": "14.2.0"},
            # Counter reset mid-trip to 0, then +2 miles FSD
            {"miles": 0.0, "fsd_miles": 0.0, "fsd_version": "14.2.1"},
            {"miles": 2.0, "fsd_miles": 2.0, "fsd_version": "14.2.1"},
        ]
        # Total positive FSD delta = 3 + 2 = 5 miles = 8.04672 km
        stats = compute_drive_fsd_stats(total_km=10.0, samples=samples)
        self.assertAlmostEqual(stats["fsd_km"], 8.05, places=2)
        self.assertAlmostEqual(stats["fsd_percentage"], 80.5, places=1)
        self.assertEqual(stats["fsd_version"], "14.2.1")

    def test_compute_drive_fsd_stats_clamps_quantized_step_to_total_km(self):
        # 1-mile step boundary crossed twice during a 2.8 km drive -> clamp to 2.8 km / 100%
        samples = [
            {"miles": 10.0, "fsd_miles": 5.0},
            {"miles": 12.0, "fsd_miles": 7.0},
        ]
        stats = compute_drive_fsd_stats(total_km=2.80, samples=samples)
        self.assertAlmostEqual(stats["fsd_km"], 2.80, places=2)
        self.assertAlmostEqual(stats["fsd_percentage"], 100.0, places=1)

    def test_compute_drive_fsd_stats_returns_none_when_no_telemetry_samples(self):
        self.assertIsNone(compute_drive_fsd_stats(total_km=8.9, samples=[]))

    def test_tracker_carries_last_known_counters_into_new_drive_baseline(self):
        tracker = FsdTripTracker()
        tracker.ingest_metric("LRW123", "MilesSinceReset", 500.0, ts=1000.0)
        tracker.ingest_metric("LRW123", "SelfDrivingMilesSinceReset", 250.0, ts=1000.0)
        tracker.ingest_metric("LRW123", "SelfDrivingSoftwareVersion", "14.2.1", ts=1000.0)

        # Drive starts at ts=1010, then car pushes +4 FSD miles at ts=1200 before parking at ts=1300
        tracker.ingest_metric("LRW123", "MilesSinceReset", 505.0, ts=1200.0)
        tracker.ingest_metric("LRW123", "SelfDrivingMilesSinceReset", 254.0, ts=1200.0)

        window = tracker.extract_window("LRW123", start_ts=1010.0, end_ts=1300.0)
        stats = compute_drive_fsd_stats(total_km=8.05, samples=window)
        self.assertIsNotNone(stats)
        self.assertAlmostEqual(stats["fsd_km"], 6.44, places=2)
        self.assertAlmostEqual(stats["fsd_percentage"], 80.0, places=1)

    def test_format_drive_notification_renders_chinese_summary(self):
        msg = format_drive_notification(
            drive_id=278,
            total_km=24.14,
            fsd_km=19.31,
            fsd_percentage=80.0,
            duration_min=32,
            end_address="创意天地",
        )
        self.assertEqual(msg["title"], "行程已完成 · FSD 智驾 80.0%")
        self.assertIn("24.1 km", msg["body"])
        self.assertIn("19.3 km", msg["body"])
        self.assertIn("创意天地", msg["body"])

    def test_build_fleet_telemetry_config_enforces_tesla_v1_3_mutual_include_rules(self):
        payload = build_fleet_telemetry_config(
            vin="5YJYGDEE0MF000001",
            hostname="telemetry.example.com",
            port=18443,
            ca_pem="-----BEGIN CERTIFICATE-----\nTEST\n-----END CERTIFICATE-----",
        )
        self.assertEqual(payload["vins"], ["5YJYGDEE0MF000001"])
        fields = payload["config"]["fields"]
        self.assertGreaterEqual(fields["SelfDrivingMilesSinceReset"]["minimum_delta"], 1)
        self.assertGreaterEqual(fields["MilesSinceReset"]["minimum_delta"], 1)
        self.assertEqual(
            fields["SelfDrivingMilesSinceReset"].get("include_fields"),
            ["MilesSinceReset"],
        )
        for name, cfg in fields.items():
            if name not in ("SelfDrivingMilesSinceReset", "MilesSinceReset"):
                inc = cfg.get("include_fields", [])
                self.assertNotIn("SelfDrivingMilesSinceReset", inc)
                self.assertNotIn("MilesSinceReset", inc)

    def test_resolve_fsd_summary_uses_vehicle_cumulative_counter_and_preserves_drive_history_on_reset(self):
        # Without activation odometer anchor, falls back to vehicle cumulative counter
        res = resolve_fsd_summary(
            sum_total_km=0.0,
            sum_fsd_km=0.0,
            counter_miles=1356.6927490234375,
            counter_fsd_miles=549.1363525390625,
        )
        self.assertAlmostEqual(res["fsd_km"], 883.75, places=2)
        self.assertAlmostEqual(res["total_km"], 2183.39, places=2)
        self.assertAlmostEqual(res["fsd_percentage"], 40.5, places=1)

        # With activation odometer anchor (e.g. 10241.08 -> 11192.93 = 951.85 km), excludes 1231.54 km of pre-FSD driving!
        anchored = resolve_fsd_summary(
            sum_total_km=0.0,
            sum_fsd_km=0.0,
            counter_miles=1356.6927490234375,
            counter_fsd_miles=549.1363525390625,
            activated_odometer_km=10241.08,
            current_odometer_km=11192.93,
            baseline_untracked_fsd_km=883.75,
        )
        self.assertEqual(anchored["calibration_mode"], "odometer_anchor")
        self.assertAlmostEqual(anchored["total_km"], 951.85, places=2)
        self.assertAlmostEqual(anchored["fsd_km"], 883.75, places=2)
        self.assertAlmostEqual(anchored["fsd_percentage"], 92.8, places=1)
        self.assertAlmostEqual(anchored["pre_fsd_excluded_km"], 1231.54, places=2)
        self.assertAlmostEqual(anchored["untracked_total_km"], 951.85, places=2)
        self.assertAlmostEqual(anchored["untracked_fsd_km"], 883.75, places=2)
        self.assertAlmostEqual(anchored["tracked_total_km"], 0.0, places=2)
        self.assertAlmostEqual(anchored["tracked_fsd_km"], 0.0, places=2)

        # Future tracked trip (+20.0 km total, +18.0 km FSD) seamlessly adds to both total and tracked while keeping untracked constant
        after_trip = resolve_fsd_summary(
            sum_total_km=20.0,
            sum_fsd_km=18.0,
            counter_miles=1356.6927490234375 + (20.0 / 1.609344),
            counter_fsd_miles=549.1363525390625 + (18.0 / 1.609344),
            activated_odometer_km=10241.08,
            current_odometer_km=11212.93,
            baseline_untracked_fsd_km=883.75,
        )
        self.assertAlmostEqual(after_trip["total_km"], 971.85, places=2)
        self.assertAlmostEqual(after_trip["fsd_km"], 901.75, places=2)
        self.assertAlmostEqual(after_trip["tracked_total_km"], 20.0, places=2)
        self.assertAlmostEqual(after_trip["tracked_fsd_km"], 18.0, places=2)
        self.assertAlmostEqual(after_trip["untracked_total_km"], 951.85, places=2)
        self.assertAlmostEqual(after_trip["untracked_fsd_km"], 883.75, places=2)

        # If owner manually resets trip meter on car screen, baseline_untracked_fsd_km + sum_fsd_km preserves total FSD km
        res_after_reset = resolve_fsd_summary(
            sum_total_km=20.0,
            sum_fsd_km=18.0,
            counter_miles=5.0,
            counter_fsd_miles=2.0,
            activated_odometer_km=10241.08,
            current_odometer_km=11212.93,
            baseline_untracked_fsd_km=883.75,
        )
        self.assertAlmostEqual(res_after_reset["fsd_km"], 901.75, places=2)
        self.assertAlmostEqual(res_after_reset["total_km"], 971.85, places=2)

    def test_tracker_ingests_live_odometer_miles_to_km(self):
        tracker = FsdTripTracker()
        tracker.ingest_metric("5YJYGDEE0MF000001", "Odometer", 6954.965831814542, ts=100.0)
        state = tracker.latest_state("5YJYGDEE0MF000001")
        self.assertAlmostEqual(state["odometer_km"], 11192.93, places=2)


if __name__ == "__main__":
    unittest.main()
