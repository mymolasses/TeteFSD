from __future__ import annotations

import json
import time
from typing import Any

MILE_TO_KM = 1.609344


def parse_mqtt_metric_value(payload: bytes | str) -> Any:
    raw = payload.decode("utf-8", errors="replace").strip() if isinstance(payload, bytes) else payload.strip()
    if not raw:
        return None
    try:
        val = json.loads(raw)
    except json.JSONDecodeError:
        val = raw
    if val is None:
        return None
    if isinstance(val, (int, float)):
        return float(val)
    if isinstance(val, str):
        s = val.strip()
        try:
            # Keep version strings like "14.2.1" (2+ dots) as strings, parse pure floats
            if s.count(".") <= 1:
                return float(s)
        except ValueError:
            pass
        return s
    return val


def _accumulate_positive_deltas(values: list[float]) -> float:
    if len(values) < 2:
        return 0.0
    total = 0.0
    prev = values[0]
    for curr in values[1:]:
        if curr >= prev:
            total += curr - prev
        elif 0.0 <= curr <= 10.0 and prev > 20.0:
            # Counter reset to 0 mid-trip: count miles accrued since reset
            total += curr
        prev = curr
    return total


def compute_drive_fsd_stats(total_km: float, samples: list[dict[str, Any]]) -> dict[str, Any] | None:
    if not samples:
        return None

    fsd_series: list[float] = []
    miles_series: list[float] = []
    fsd_version: str | None = None

    for s in samples:
        fm = s.get("fsd_miles")
        if fm is not None:
            fsd_series.append(float(fm))
        tm = s.get("miles")
        if tm is not None:
            miles_series.append(float(tm))
        ver = s.get("fsd_version")
        if ver:
            fsd_version = str(ver)

    if not fsd_series:
        return None

    delta_fsd_miles = _accumulate_positive_deltas(fsd_series)
    raw_fsd_km = delta_fsd_miles * MILE_TO_KM
    safe_total_km = max(0.0, float(total_km))
    clamped_fsd_km = min(raw_fsd_km, safe_total_km) if safe_total_km > 0 else 0.0
    pct = (clamped_fsd_km / safe_total_km * 100.0) if safe_total_km > 0 else 0.0
    pct = min(100.0, max(0.0, pct))

    return {
        "total_km": round(safe_total_km, 2),
        "fsd_km": round(clamped_fsd_km, 2),
        "fsd_percentage": round(pct, 1),
        "fsd_version": fsd_version,
        "start_miles_since_reset": miles_series[0] if miles_series else None,
        "end_miles_since_reset": miles_series[-1] if miles_series else None,
        "start_fsd_miles_since_reset": fsd_series[0],
        "end_fsd_miles_since_reset": fsd_series[-1],
        "sample_count": len(samples),
    }


def format_drive_notification(
    drive_id: int,
    total_km: float,
    fsd_km: float,
    fsd_percentage: float,
    duration_min: int | None = None,
    end_address: str | None = None,
    fsd_version: str | None = None,
) -> dict[str, Any]:
    title = f"行程已完成 · FSD 智驾 {fsd_percentage:.1f}%"
    extras: list[str] = []
    if end_address:
        extras.append(end_address)
    if duration_min is not None:
        extras.append(f"{duration_min} 分钟")
    if fsd_version:
        extras.append(f"FSD {fsd_version}")
    suffix = f"（{' · '.join(extras)}）" if extras else ""
    body = f"总里程 {total_km:.1f} km，其中 FSD 辅助驾驶 {fsd_km:.1f} km{suffix}"
    return {
        "drive_id": drive_id,
        "title": title,
        "body": body,
        "total_km": round(total_km, 2),
        "fsd_km": round(fsd_km, 2),
        "fsd_percentage": round(fsd_percentage, 1),
        "fsd_version": fsd_version,
    }


def build_fleet_telemetry_config(
    vin: str,
    hostname: str,
    port: int,
    ca_pem: str,
    exp_seconds: int | None = None,
) -> dict[str, Any]:
    cfg: dict[str, Any] = {
        "hostname": hostname,
        "port": int(port),
        "ca": ca_pem,
        "prefer_typed": True,
        "alert_types": ["service"],
        "fields": {
            "SelfDrivingMilesSinceReset": {
                "interval_seconds": 10,
                "minimum_delta": 1,
                "include_fields": ["MilesSinceReset"],
            },
            "MilesSinceReset": {
                "interval_seconds": 10,
                "minimum_delta": 1,
            },
            "SelfDrivingSoftwareVersion": {
                "interval_seconds": 60,
            },
            "Gear": {
                "interval_seconds": 5,
            },
            "VehicleSpeed": {
                "interval_seconds": 5,
                "minimum_delta": 1,
            },
            "Odometer": {
                "interval_seconds": 30,
                "minimum_delta": 0.05,
            },
            "Location": {
                "interval_seconds": 5,
            },
            "Soc": {
                "interval_seconds": 30,
                "minimum_delta": 1,
            },
            "CruiseSetSpeed": {
                "interval_seconds": 5,
            },
            "BrakePedal": {
                "interval_seconds": 5,
            },
        },
    }
    if exp_seconds:
        cfg["exp"] = int(time.time()) + int(exp_seconds)
    return {
        "vins": [vin],
        "config": cfg,
    }


class FsdTripTracker:
    """In-memory + DB-backed ring buffer of recent FSD telemetry counters per VIN."""

    def __init__(self, max_history: int = 5000) -> None:
        self.max_history = max_history
        self._latest: dict[str, dict[str, Any]] = {}
        self._history: dict[str, list[dict[str, Any]]] = {}

    def ingest_metric(self, vin: str, field_name: str, value: Any, ts: float | None = None) -> dict[str, Any] | None:
        if value is None:
            return None
        now = ts if ts is not None else time.time()
        state = self._latest.setdefault(
            vin,
            {
                "miles": None,
                "fsd_miles": None,
                "fsd_version": None,
                "gear": None,
                "cruise_speed": None,
                "odometer_km": None,
            },
        )
        recorded = False
        if field_name == "MilesSinceReset":
            state["miles"] = float(value)
            recorded = True
        elif field_name == "SelfDrivingMilesSinceReset":
            state["fsd_miles"] = float(value)
            recorded = True
        elif field_name == "SelfDrivingSoftwareVersion":
            state["fsd_version"] = str(value)
            recorded = True
        elif field_name == "Odometer":
            state["odometer_km"] = float(value) * MILE_TO_KM
        elif field_name == "Gear":
            state["gear"] = str(value)
        elif field_name == "CruiseSetSpeed":
            state["cruise_speed"] = value

        if not recorded or state["fsd_miles"] is None:
            return None

        snap = {
            "ts": now,
            "miles": state["miles"],
            "fsd_miles": state["fsd_miles"],
            "fsd_version": state["fsd_version"],
        }
        hist = self._history.setdefault(vin, [])
        hist.append(snap)
        if len(hist) > self.max_history:
            del hist[: len(hist) - self.max_history]
        return snap

    def latest_state(self, vin: str) -> dict[str, Any]:
        return dict(self._latest.get(vin, {}))

    def extract_window(self, vin: str, start_ts: float, end_ts: float) -> list[dict[str, Any]]:
        hist = self._history.get(vin, [])
        if not hist:
            return []
        # Include the latest baseline sample at or before start_ts so delta since start of drive is accurate!
        baseline: dict[str, Any] | None = None
        in_window: list[dict[str, Any]] = []
        for s in hist:
            t = s["ts"]
            if t <= start_ts:
                baseline = s
            elif start_ts < t <= end_ts + 120.0:
                in_window.append(s)
        result: list[dict[str, Any]] = []
        if baseline is not None:
            result.append(baseline)
        result.extend(in_window)
        return result


def resolve_fsd_summary(
    sum_total_km: float,
    sum_fsd_km: float,
    counter_miles: float | None,
    counter_fsd_miles: float | None,
    activated_odometer_km: float | None = None,
    current_odometer_km: float | None = None,
    baseline_untracked_fsd_km: float | None = None,
) -> dict[str, Any]:
    tracked_total = max(0.0, float(sum_total_km or 0.0))
    tracked_fsd = min(tracked_total, max(0.0, float(sum_fsd_km or 0.0)))

    counter_fsd_km = (
        float(counter_fsd_miles) * MILE_TO_KM
        if counter_fsd_miles is not None and counter_fsd_miles >= 0
        else None
    )
    counter_total_km = (
        float(counter_miles) * MILE_TO_KM
        if counter_miles is not None and counter_miles >= 0
        else None
    )

    preserved_fsd_floor = (
        max(0.0, float(baseline_untracked_fsd_km)) + tracked_fsd
        if baseline_untracked_fsd_km is not None and baseline_untracked_fsd_km >= 0
        else tracked_fsd
    )

    raw_fsd_km = max(
        preserved_fsd_floor,
        counter_fsd_km if counter_fsd_km is not None else 0.0,
    )

    pre_fsd_excluded = 0.0
    if (
        activated_odometer_km is not None
        and current_odometer_km is not None
        and activated_odometer_km > 0
        and current_odometer_km >= activated_odometer_km
    ):
        calibration_mode = "odometer_anchor"
        odo_delta = current_odometer_km - activated_odometer_km
        effective_total_km = max(tracked_total, odo_delta)
        effective_fsd_km = min(effective_total_km, raw_fsd_km)
        if counter_total_km is not None and counter_total_km > effective_total_km:
            pre_fsd_excluded = counter_total_km - effective_total_km
    elif counter_fsd_km is not None and raw_fsd_km > tracked_fsd:
        calibration_mode = "vehicle_counter"
        effective_fsd_km = raw_fsd_km
        base_total = (
            counter_total_km
            if (counter_total_km is not None and counter_total_km >= effective_fsd_km)
            else effective_fsd_km
        )
        effective_total_km = max(tracked_total, base_total)
    else:
        calibration_mode = "drives_only"
        effective_total_km = tracked_total
        effective_fsd_km = min(effective_total_km, raw_fsd_km)

    untracked_total = max(0.0, effective_total_km - tracked_total)
    untracked_fsd = min(untracked_total, max(0.0, effective_fsd_km - tracked_fsd))
    pct = (
        round(min(100.0, effective_fsd_km / effective_total_km * 100.0), 1)
        if effective_total_km > 0
        else 0.0
    )

    return {
        "calibration_mode": calibration_mode,
        "total_km": round(effective_total_km, 2),
        "fsd_km": round(effective_fsd_km, 2),
        "fsd_percentage": pct,
        "tracked_total_km": round(tracked_total, 2),
        "tracked_fsd_km": round(tracked_fsd, 2),
        "untracked_total_km": round(untracked_total, 2),
        "untracked_fsd_km": round(untracked_fsd, 2),
        "pre_fsd_excluded_km": round(pre_fsd_excluded, 2),
    }

