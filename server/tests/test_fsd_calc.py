import json
import unittest

from fsd_calc import (
    FsdTripTracker,
    build_fleet_telemetry_config,
    compute_drive_fsd_stats,
    extract_fsd_version_from_release_notes,
    format_drive_notification,
    infer_fsd_version_from_firmware,
    parse_mqtt_metric_value,
    resolve_effective_fsd_version,
    resolve_fsd_summary,
)


class FsdCalcTests(unittest.TestCase):
    def test_parse_mqtt_metric_handles_json_numbers_and_strings(self):
        self.assertAlmostEqual(parse_mqtt_metric_value(b"123.45"), 123.45)
        self.assertAlmostEqual(parse_mqtt_metric_value(b'"123.45"'), 123.45)
        self.assertEqual(parse_mqtt_metric_value(b'"14.2.1"'), "14.2.1")
        self.assertEqual(parse_mqtt_metric_value(b'"2026.26.200.11"'), "2026.26.200.11")
        self.assertIsNone(parse_mqtt_metric_value(b"null"))
        self.assertIsNone(parse_mqtt_metric_value(b'"<invalid>"'))
        self.assertIsNone(parse_mqtt_metric_value(b"<invalid>"))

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

    def test_compute_drive_fsd_stats_returns_both_paired_delta_and_raw_increment_methods(self):
        # Scenario A: 2.181 km drive where 1-mile packet arrived mid-drive (1.00488 mi = 1.617 km) and car parked in no-signal garage
        unflushed_samples = [
            {"miles": 1356.6927490234375, "fsd_miles": 549.1363525390625, "car_version": "2026.26.200.11"},
            {"miles": 1357.6976318359375, "fsd_miles": 550.1412353515625, "car_version": "2026.26.200.11"},
        ]
        res_unflushed = compute_drive_fsd_stats(total_km=2.181, samples=unflushed_samples)
        self.assertIsNotNone(res_unflushed)
        self.assertEqual(res_unflushed["calc_method"], "paired_delta")
        # Method 1 (Primary paired delta): 1.00488 / 1.00488 = 100.0% -> 2.18 km
        self.assertAlmostEqual(res_unflushed["fsd_percentage"], 100.0, places=1)
        self.assertAlmostEqual(res_unflushed["fsd_km"], 2.18, places=2)
        # Method 2 (Secondary raw 1-mile increment): 1.62 km / 2.181 km = 74.1%
        self.assertAlmostEqual(res_unflushed["raw_fsd_km"], 1.62, places=2)
        self.assertAlmostEqual(res_unflushed["raw_fsd_percentage"], 74.1, places=1)
        self.assertAlmostEqual(res_unflushed["sampled_total_km"], 1.62, places=2)
        self.assertEqual(res_unflushed["fsd_version"], "14.3.8")

        # Scenario B: Same 2.181 km drive after post-park flush emitted exact sub-mile counters (+1.35498 mi total, +1.32648 mi FSD)
        flushed_samples = unflushed_samples + [
            {"miles": 1358.0477294921875, "fsd_miles": 550.4628295898438, "car_version": "2026.26.200.11"},
        ]
        res_flushed = compute_drive_fsd_stats(total_km=2.181, samples=flushed_samples)
        self.assertIsNotNone(res_flushed)
        self.assertAlmostEqual(res_flushed["fsd_percentage"], 97.9, places=1)
        self.assertAlmostEqual(res_flushed["fsd_km"], 2.13, places=2)
        self.assertAlmostEqual(res_flushed["raw_fsd_percentage"], 97.9, places=1)
        self.assertAlmostEqual(res_flushed["raw_fsd_km"], 2.13, places=2)
        self.assertAlmostEqual(res_flushed["sampled_total_km"], 2.18, places=2)

    def test_compute_drive_fsd_stats_handles_pure_manual_and_sub_mile_micro_trips(self):
        # Pure manual 2.20 km drive: MilesSinceReset advanced +1.05 mi, FSD stayed flat -> 0.0%
        manual_samples = [
            {"miles": 100.0, "fsd_miles": 50.0},
            {"miles": 101.05, "fsd_miles": 50.0},
        ]
        manual_res = compute_drive_fsd_stats(total_km=2.20, samples=manual_samples)
        self.assertIsNotNone(manual_res)
        self.assertAlmostEqual(manual_res["fsd_percentage"], 0.0, places=1)
        self.assertAlmostEqual(manual_res["fsd_km"], 0.0, places=2)

        # Unflushed 1.10 km micro-trip (< 1.75 km) with zero 1-mile counter tick -> None (no false 0.0%)
        micro_samples = [{"miles": 101.05, "fsd_miles": 50.0}]
        self.assertIsNone(compute_drive_fsd_stats(total_km=1.10, samples=micro_samples))

    def test_transient_zero_glitch_immunity_in_tracker_and_calc(self):
        tracker = FsdTripTracker()
        tracker.ingest_metric("VIN1", "MilesSinceReset", 1356.6927, ts=100.0)
        tracker.ingest_metric("VIN1", "SelfDrivingMilesSinceReset", 549.1364, ts=100.0)
        # Asymmetric MCU sleep glitch (one field drops to 0 while other > 20) must be suppressed
        self.assertIsNone(tracker.ingest_metric("VIN1", "SelfDrivingMilesSinceReset", 0.0, ts=105.0))
        # Even if a symmetric (0, 0) glitch slipped into DB before rebounding to 1356.69 / 549.136:
        glitch_samples = [
            {"miles": 1356.692749, "fsd_miles": 549.136353},
            {"miles": 0.0, "fsd_miles": 0.0},
            {"miles": 1356.692749, "fsd_miles": 549.136353},
            {"miles": 1357.697632, "fsd_miles": 550.141235},
        ]
        res = compute_drive_fsd_stats(total_km=2.181, samples=glitch_samples)
        self.assertIsNotNone(res)
        self.assertAlmostEqual(res["raw_fsd_km"], 1.62, places=2)
        self.assertAlmostEqual(res["fsd_percentage"], 100.0, places=1)

    def test_three_tier_fsd_version_resolution_maps_2026_26_200_11_to_14_3_8(self):
        # Tier 1: direct FSD version wins
        self.assertEqual(
            resolve_effective_fsd_version(fsd_version="14.4.1", car_version="2026.26.200.11"),
            "14.4.1",
        )
        # Tier 2: release notes regex extraction for deployed branch
        rn = {
            "response": {
                "deployed_version": "2027.10.200.1",
                "release_notes": [
                    {
                        "customer_version": "2027.10.200.1",
                        "title": "FSD 智能辅助驾驶",
                        "description": "升级至 FSD (Supervised) v15.2.1，提升博弈流畅度。",
                    }
                ],
            }
        }
        self.assertEqual(extract_fsd_version_from_release_notes(rn), "15.2.1")
        self.assertEqual(
            resolve_effective_fsd_version(fsd_version=None, car_version="2027.10.200.1", release_notes_payload=rn),
            "15.2.1",
        )
        # Tier 3: China firmware 2026.26.200.11 -> 14.3.8
        self.assertEqual(infer_fsd_version_from_firmware("2026.26.200.11"), "14.3.8")
        self.assertEqual(
            resolve_effective_fsd_version(fsd_version=None, car_version="2026.26.200.11"),
            "14.3.8",
        )


if __name__ == "__main__":
    unittest.main()
