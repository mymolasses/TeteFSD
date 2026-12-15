from __future__ import annotations

import json
import re
import time
from typing import Any

MILE_TO_KM = 1.609344

# Prefix-ordered (most specific first) Tesla firmware branch -> FSD (Supervised) version mapping for AI4/HW4
FIRMWARE_TO_FSD_VERSION_PREFIXES: tuple[tuple[str, str], ...] = (
    ("2026.44.", "14.3.13"),
    ("2026.38.6.13", "15.0.3"),
    ("2026.38.6.12", "15.0.2"),
    ("2026.38.6.11", "15.0.1"),
    ("2026.38.6.", "15.0"),
    ("2026.38.", "14.3.12"),
    ("2026.26.200.", "14.3.8"),
    ("2026.26.6.5", "14.3.8"),
    ("2026.26.", "14.3.8"),
    ("2026.20.10", "14.3.6"),
    ("2026.20.", "14.3.5"),
    ("2026.14.6.10", "14.3.4"),
    ("2026.14.6.", "14.3.3"),
    ("2026.14.", "14.2.2.5"),
    ("2026.8.", "14.2.1"),
    ("2026.4.", "14.1.4"),
    ("2025.44.", "13.2.9"),
    ("2025.38.", "13.2.8"),
)

_RELEASE_NOTE_FSD_RE = re.compile(
    r"(?:FSD|Full Self-Driving|自动驾驶|智能辅助驾驶)[^\d\n]{0,30}v?(1[2-9]\.\d+(?:\.\d+){0,2})",
    re.IGNORECASE,
)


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
        if not s or s.lower() in ("<invalid>", "invalid", "nan", "null", "none"):
            return None
        try:
            # Keep version strings like "14.2.1" or "2026.26.200.11" (2+ dots) as strings, parse pure floats
            if s.count(".") <= 1:
                return float(s)
        except ValueError:
            pass
        return s
    return val


def _sanitize_counter_series(values: list[float]) -> list[float]:
    """Strip transient 0.0 MCU sleep/wake glitches that immediately rebound to >= 80% of prior counter."""
    if len(values) < 2:
        return list(values)
    cleaned: list[float] = []
    n = len(values)
    for idx, v in enumerate(values):
        if v <= 0.001:
            last_high = cleaned[-1] if cleaned else 0.0
            if last_high > 20.0:
                rebounds = any(later >= last_high * 0.8 for later in values[idx + 1 : n])
                if rebounds:
                    continue
            elif not cleaned:
                # Leading 0.0 right before an already-accrued counter > 20 miles is an uninitialized glitch
                if any(later > 20.0 for later in values[idx + 1 : min(n, idx + 3)]):
                    continue
        cleaned.append(v)
    return cleaned


def _accumulate_positive_deltas(values: list[float]) -> float:
    series = _sanitize_counter_series(values)
    if len(series) < 2:
        return 0.0
    total = 0.0
    prev = series[0]
    for curr in series[1:]:
        if curr >= prev:
            if prev <= 0.001 and curr > 20.0:
                # Uninitialized zero recovering to cumulative counter: do not count cumulative value as trip delta
                pass
            else:
                total += curr - prev
        elif 0.0 < curr <= 10.0 and prev > 20.0:
            # Genuine mid-trip counter reset to 0: count miles accrued since reset
            total += curr
        prev = curr
    return total


def normalize_software_version(raw_ver: Any) -> str | None:
    if raw_ver is None:
        return None
    s = str(raw_ver).strip()
    if not s or s.lower() in ("<invalid>", "null", "none"):
        return None
    # Strip trailing git hash if present, e.g. "2026.26.200.11 9e8a1b2" -> "2026.26.200.11"
    return s.split()[0].lstrip("vV")


def extract_fsd_version_from_release_notes(
    release_notes_payload: dict[str, Any] | None,
    target_car_version: str | None = None,
) -> str | None:
    """Extract FSD Supervised version (e.g. '14.3.8') from Fleet API /release_notes if present."""
    if not isinstance(release_notes_payload, dict):
        return None
    resp = release_notes_payload.get("response")
    if isinstance(resp, dict):
        notes = resp.get("release_notes") or []
        deployed = normalize_software_version(target_car_version or resp.get("deployed_version"))
    else:
        notes = release_notes_payload.get("release_notes") or []
        deployed = normalize_software_version(target_car_version)
    if not isinstance(notes, list):
        return None
    deployed_major = ".".join(deployed.split(".")[:2]) if deployed else None
    for item in notes:
        if not isinstance(item, dict):
            continue
        cver = normalize_software_version(item.get("customer_version"))
        if deployed_major and cver and not cver.startswith(deployed_major):
            continue
        blob = f"{item.get('title', '')} {item.get('subtitle', '')} {item.get('description', '')}"
        m = _RELEASE_NOTE_FSD_RE.search(blob)
        if m:
            return m.group(1)
    return None


def infer_fsd_version_from_firmware(car_version: Any) -> str | None:
    """Map vehicle firmware build (e.g. '2026.26.200.11') to its bundled FSD Supervised version ('14.3.8')."""
    clean = normalize_software_version(car_version)
    if not clean:
        return None
    # If already an FSD stack version (e.g. "14.3.8", not a 202x.xx car firmware), return directly
    if not clean.startswith("202"):
        return clean
    for prefix, fsd_ver in FIRMWARE_TO_FSD_VERSION_PREFIXES:
        if clean.startswith(prefix) or clean == prefix.rstrip("."):
            return fsd_ver
    return None


def resolve_effective_fsd_version(
    fsd_version: Any = None,
    car_version: Any = None,
    release_notes_payload: dict[str, Any] | None = None,
) -> str | None:
    """3-tier FSD version resolution:
    1. Direct telemetry `SelfDrivingSoftwareVersion` (if non-firmware FSD version)
    2. Fleet API `/release_notes` regex match for deployed firmware branch
    3. Firmware branch -> FSD Supervised version table (`2026.26.200.11` -> `14.3.8`), falling back to car_version
    """
    direct = normalize_software_version(fsd_version)
    if direct and not direct.startswith("202"):
        return direct
    cver = normalize_software_version(car_version) or direct
    from_notes = extract_fsd_version_from_release_notes(release_notes_payload, target_car_version=cver)
    if from_notes:
        return from_notes
    mapped = infer_fsd_version_from_firmware(cver)
    if mapped:
        return mapped
    return cver


def compute_drive_fsd_stats(total_km: float, samples: list[dict[str, Any]]) -> dict[str, Any] | None:
    """Compute both FSD mileage methods for a drive:
    1. Primary (`paired_delta` -> `fsd_km`, `fsd_percentage`):
       Uses paired `ΔSelfDrivingMilesSinceReset / ΔMilesSinceReset` ratio when 1-mile quantization leaves
       a trailing `< 1.75 km` unsampled tail, eliminating false under-counting on short/medium trips.
    2. Secondary (`raw_increment` -> `raw_fsd_km`, `raw_fsd_percentage`):
       Direct `min(total_km, ΔSelfDrivingMilesSinceReset * 1.609344) / total_km` from already-emitted packets.
    When post-park counter flush succeeds (`sampled_total_km` covers full `total_km`), both methods converge!
    """
    if not samples:
        return None

    fsd_series: list[float] = []
    miles_series: list[float] = []
    fsd_version: str | None = None
    car_version: str | None = None

    for s in samples:
        fm = s.get("fsd_miles")
        if fm is not None:
            fsd_series.append(float(fm))
        tm = s.get("miles")
        if tm is not None:
            miles_series.append(float(tm))
        ver = normalize_software_version(s.get("fsd_version"))
        if ver:
            fsd_version = ver
        cver = normalize_software_version(s.get("car_version"))
        if cver:
            car_version = cver

    clean_fsd = _sanitize_counter_series(fsd_series)
    clean_miles = _sanitize_counter_series(miles_series)
    if not clean_fsd:
        return None

    safe_total_km = max(0.0, float(total_km))
    delta_fsd_miles = _accumulate_positive_deltas(clean_fsd)
    delta_miles = _accumulate_positive_deltas(clean_miles) if len(clean_miles) >= 2 else 0.0

    # Micro-trip (< 1.75 km) where neither 1-mile counter ticked and post-park flush hasn't arrived:
    # avoid fabricating a false 0.0% FSD record; mileage still rolls into the cumulative summary counter.
    if delta_miles < 0.01 and delta_fsd_miles < 0.01 and safe_total_km <= 1.75:
        return None

    raw_fsd_km_unclamped = delta_fsd_miles * MILE_TO_KM
    sampled_total_km = delta_miles * MILE_TO_KM
    clamped_raw_fsd_km = min(raw_fsd_km_unclamped, safe_total_km) if safe_total_km > 0 else 0.0
    raw_pct = (clamped_raw_fsd_km / safe_total_km * 100.0) if safe_total_km > 0 else 0.0
    raw_pct = min(100.0, max(0.0, raw_pct))

    unaccounted_km = safe_total_km - sampled_total_km
    if delta_miles >= 0.05 and unaccounted_km <= 1.75 and safe_total_km > 0:
        paired_ratio = min(1.0, max(0.0, delta_fsd_miles / delta_miles))
        if abs(unaccounted_km) <= 0.05:
            # Full trip sub-mile counters were flushed: align exact km with hardware delta
            primary_fsd_km = clamped_raw_fsd_km
        else:
            primary_fsd_km = min(safe_total_km, safe_total_km * paired_ratio)
        primary_pct = paired_ratio * 100.0
        calc_method = "paired_delta"
    else:
        primary_fsd_km = clamped_raw_fsd_km
        primary_pct = raw_pct
        calc_method = "raw_increment"

    resolved_version = resolve_effective_fsd_version(fsd_version=fsd_version, car_version=car_version)

    return {
        "total_km": round(safe_total_km, 2),
        "fsd_km": round(primary_fsd_km, 2),
        "fsd_percentage": round(min(100.0, max(0.0, primary_pct)), 1),
        "raw_fsd_km": round(clamped_raw_fsd_km, 2),
        "raw_fsd_percentage": round(raw_pct, 1),
        "sampled_total_km": round(sampled_total_km, 2),
        "calc_method": calc_method,
        "fsd_version": resolved_version,
        "start_miles_since_reset": clean_miles[0] if clean_miles else None,
        "end_miles_since_reset": clean_miles[-1] if clean_miles else None,
        "start_fsd_miles_since_reset": clean_fsd[0],
        "end_fsd_miles_since_reset": clean_fsd[-1],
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
                "resend_interval_seconds": 300,
            },
            "Version": {
                "interval_seconds": 60,
                "resend_interval_seconds": 300,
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
                "car_version": None,
                "gear": None,
                "cruise_speed": None,
                "odometer_km": None,
            },
        )
        prev_m = state.get("miles")
        prev_f = state.get("fsd_miles")
        recorded = False
        if field_name == "MilesSinceReset":
            v = float(value)
            if v == 0.0 and ((prev_m or 0.0) > 20.0 or (prev_f or 0.0) > 20.0):
                return None
            state["miles"] = v
            recorded = True
        elif field_name == "SelfDrivingMilesSinceReset":
            v = float(value)
            if v == 0.0 and ((prev_m or 0.0) > 20.0 or (prev_f or 0.0) > 20.0):
                return None
            state["fsd_miles"] = v
            recorded = True
        elif field_name == "SelfDrivingSoftwareVersion":
            ver = normalize_software_version(value)
            if ver:
                state["fsd_version"] = ver
                recorded = True
        elif field_name == "Version":
            cver = normalize_software_version(value)
            if cver:
                state["car_version"] = cver
                recorded = True
        elif field_name == "Odometer":
            state["odometer_km"] = float(value) * MILE_TO_KM
        elif field_name == "Gear":
            state["gear"] = str(value)
        elif field_name == "CruiseSetSpeed":
            state["cruise_speed"] = value

        if not recorded or state["fsd_miles"] is None:
            return None

        # Suppress asymmetric single-field 0.0 MCU sleep/wake glitches where one counter drops to 0 while the other stays > 20
        m_val = state["miles"]
        f_val = state["fsd_miles"]
        if m_val is not None and (
            (m_val == 0.0 and f_val > 20.0) or (f_val == 0.0 and m_val > 20.0)
        ):
            return None

        effective_ver = resolve_effective_fsd_version(
            fsd_version=state["fsd_version"],
            car_version=state.get("car_version"),
        )
        snap = {
            "ts": now,
            "miles": m_val,
            "fsd_miles": f_val,
            "fsd_version": effective_ver,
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

