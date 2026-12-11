# 三阶段 FSD 统计口径与表显锚点校准 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Calibrate cumulative FSD percentage strictly from the owner's FSD activation date/odometer (excluding pre-FSD driving), preserve future per-trip FSD stats, and clearly label and explain all three eras (`未开通 FSD`, `未开遥测 · 计入总表`, `已开启遥测`) across the server, iOS 16+ app, and prototype.

**Architecture:** The Python companion server resolves the vehicle's odometer at `fsd_activated_date` (or explicit `fsd_activated_odometer_km`), tracks live `Odometer` alongside `SelfDrivingMilesSinceReset`, and returns rich three-era summary fields in `/api/fsd/summary` and `/api/fleet/status`. `TeteFSDCore` classifies each `DriveRecord` into `DriveFSDEra` (`.preFSD`, `.fsdBeforeTelemetry`, `.telemetryTracked`), filters pre-FSD trips out of `FSDAnalyticsAggregator`, and powers clear era badges and explanations in `OverviewTabView`, `DrivesTabView`, `DriveDetailView`, `FSDAnalyticsView`, and `SettingsTabView`.

**Tech Stack:** Python 3.12 (`aiohttp`, `asyncpg`, `unittest`), Swift 5.9+ / SwiftUI (`iOS 16.0+`, `XCTest`).

**Spec:** `docs/specs/2026-12-11-fsd-era-calibration-design.md`

## Global Constraints

- `IPHONEOS_DEPLOYMENT_TARGET = 16.0` (no iOS 17-only SwiftUI APIs).
- Zero personal IPs, domains, tokens, or VINs in git-tracked files; all git commits authored as `mymolasses <123858204+mymolasses@users.noreply.github.com>`.
- Existing installed iOS clients decoding older `FSDSummary` fields must remain backward-compatible (new JSON keys optional in Swift `Codable`).

## Review Focus

1. **Pre-FSD mileage exclusion:** When `activated_odometer_km` and `current_odometer_km` are set, `MilesSinceReset` miles accrued before `activated_odometer_km` must be excluded from `total_km` and reported in `pre_fsd_excluded_km`.
2. **Auto-lookup of `activated_odometer_km` from `fsd_activated_date`:** When a user sets `fsd_activated_date` (e.g. `"2026-11-21"` in `UTC+8`) without manually typing an odometer, the server must resolve the exact odometer boundary from `drives`/`positions`.
3. **Trip-meter reset resilience:** If the car's `SelfDrivingMilesSinceReset` ever resets to `0` after `telemetry_enabled_at`, `baseline_untracked_fsd_km + sum_tracked_fsd_km` must preserve historical FSD mileage without dropping back to `0`.
4. **Clamping minor odometer/GPS drift:** If `counter_fsd_km` slightly exceeds `current_odometer_km - activated_odometer_km` due to unit/tire rounding, `fsd_km` must clamp cleanly to `total_km` (`<= 100.0%`).
5. **Era classification & analytics filtering:** Drives before `fsdActivatedAt` must classify as `.preFSD`, show `未开通 FSD`, and be excluded from `FSDAnalyticsAggregator` buckets so historical pre-FSD drives never dilute FSD charts.

---

### Task 1: Server Three-Era Odometer Calibration & Live Hot-Deploy

**Files:**
- Modify: `server/fsd_calc.py`
- Modify: `server/app.py`
- Test: `server/tests/test_fsd_calc.py`

**Interfaces:**
- Produces:
  - `resolve_fsd_summary(sum_total_km, sum_fsd_km, counter_miles, counter_fsd_miles, activated_odometer_km=None, current_odometer_km=None, baseline_untracked_fsd_km=None)` returning `total_km`, `fsd_km`, `fsd_percentage`, `tracked_total_km`, `tracked_fsd_km`, `untracked_total_km`, `untracked_fsd_km`, `pre_fsd_excluded_km`, `calibration_mode`.
  - `/api/fsd/summary` & `/api/fleet/status` + `POST /api/fleet/config` supporting `fsd_activated_date`, `fsd_activated_odometer_km`, `telemetry_enabled_at`, `current_odometer_km`, and auto-resolved odometer from `public.drives`.

- [ ] **Step 1: Add failing unit tests in `server/tests/test_fsd_calc.py`** covering odometer-anchored calibration (excluding pre-FSD miles), future post-telemetry trip addition invariance, trip-meter reset protection, and `Odometer` MQTT ingestion.
- [ ] **Step 2: Run `python3 -m unittest discover -s tests -v` and verify RED failure.**
- [ ] **Step 3: Implement `resolve_fsd_summary` & `Odometer` tracking in `server/fsd_calc.py` and wire `fsd_activated_date` / auto-odometer lookup / three-era summary fields in `server/app.py`.**
- [ ] **Step 4: Run `python3 -m unittest discover -s tests -v` and verify GREEN pass, then hot-deploy to server and verify live `/api/fsd/summary` with `2026-11-21` baseline.**

---

### Task 2: `TeteFSDCore` Models, Three-Era Classifier & Pre-FSD Analytics Filtering

**Files:**
- Modify: `ios/Sources/TeteFSDCore/Models.swift`
- Modify: `ios/Sources/TeteFSDCore/APIClients.swift`
- Modify: `ios/Sources/TeteFSDCore/FSDAnalytics.swift`
- Test: `ios/Tests/TeteFSDCoreTests/TeteFSDCoreTests.swift`

**Interfaces:**
- Produces:
  - `DriveFSDEra` (`.preFSD`, `.fsdBeforeTelemetry`, `.telemetryTracked`) & `DriveRecord.fsdEra(activatedAt: Date?, telemetryEnabledAt: Date?) -> DriveFSDEra`
  - Extended backward-compatible `FSDSummary` & `FleetSetupStatus` (`fsdActivatedDate`, `fsdActivatedOdometerKm`, `telemetryEnabledAt`, `currentOdometerKm`, `trackedTotalKm`, `trackedFsdKm`, `untrackedTotalKm`, `untrackedFsdKm`, `preFsdExcludedKm`)
  - `FSDAnalyticsAggregator.filterPostActivationDrives(_ drives: [DriveRecord], activatedAt: Date?) -> (active: [DriveRecord], excludedCount: Int, excludedKm: Double)`

- [ ] **Step 1: Add failing Swift unit tests in `ios/Tests/TeteFSDCoreTests/TeteFSDCoreTests.swift`** for 3-era classification, pre-FSD analytics exclusion, and extended `FSDSummary` JSON decoding.
- [ ] **Step 2: Run `cd ios && swift test` and verify RED failure.**
- [ ] **Step 3: Implement `DriveFSDEra`, extended `FSDSummary`/`FleetSetupStatus`, `saveFleetConfig` parameters, and `filterPostActivationDrives` in `TeteFSDCore`.**
- [ ] **Step 4: Run `cd ios && swift test` and verify GREEN pass.**

---

### Task 3: iOS Three-Era UI Explanations, HTML Prototype, v1.5.0 IPA & GitHub CI Sync

**Files:**
- Modify: `ios/App/AppStore.swift`
- Modify: `ios/App/OverviewTabView.swift`
- Modify: `ios/App/DrivesTabView.swift`
- Modify: `ios/App/DriveDetailView.swift`
- Modify: `ios/App/FSDAnalyticsView.swift`
- Modify: `ios/App/SettingsTabView.swift`
- Modify: `ios/App/Info.plist` & `ios/TeteFSD.xcodeproj/project.pbxproj` (version `1.5.0`, build `7`)
- Modify: `tetefsd_prototype.html` & `design-prototype.html`

- [ ] **Step 1: Update `OverviewTabView`, `DrivesTabView`, `DriveDetailView`, `FSDAnalyticsView`, and `SettingsTabView` with the 3-era badges, calibration breakdown card, and editable FSD activation date/odometer.**
- [ ] **Step 2: Update `tetefsd_prototype.html` and mirror to `design-prototype.html`.**
- [ ] **Step 3: Bump to `v1.5.0` (`Build 7`), run `swift test` + `./ios/scripts/release_ipa.sh` to archive `TeteFSD-v1.5.0-b7.ipa` to iCloud Drive, verify zero personal leaks, and push via `./scripts/sync_cloud.sh` as `mymolasses`.**
