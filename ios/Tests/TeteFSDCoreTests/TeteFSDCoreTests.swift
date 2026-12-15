import XCTest
@testable import TeteFSDCore

final class TeteFSDCoreTests: XCTestCase {
    func testGrafanaColumnarFrameDecodesDrivesWithFSDStats() throws {
        let json = """
        {
          "results": {
            "drives": {
              "status": 200,
              "frames": [{
                "schema": {
                  "fields": [
                    {"name": "id"},
                    {"name": "start_date"},
                    {"name": "end_date"},
                    {"name": "start_addr"},
                    {"name": "end_addr"},
                    {"name": "distance"},
                    {"name": "duration_min"},
                    {"name": "start_soc"},
                    {"name": "end_soc"},
                    {"name": "speed_max"},
                    {"name": "fsd_km"},
                    {"name": "fsd_percentage"},
                    {"name": "fsd_version"}
                  ]
                },
                "data": {
                  "values": [
                    [277, 272],
                    [1796800000000, 1796700000000],
                    [1796801980000, 1796705160000],
                    ["光谷软件园", "武汉站"],
                    ["创意天地", "天河机场"],
                    [8.91, 73.79],
                    [33, 86],
                    [65, 92],
                    [62, 74],
                    [78, 118],
                    [null, 64.20],
                    [null, 87.0],
                    [null, "14.2.1"]
                  ]
                }
              }]
            }
          }
        }
        """.data(using: .utf8)!

        let drives = try GrafanaDecoder.decodeDrives(from: json, refId: "drives")
        XCTAssertEqual(drives.count, 2)
        XCTAssertEqual(drives[0].id, 277)
        XCTAssertNil(drives[0].fsdPercentage)
        XCTAssertEqual(drives[1].id, 272)
        XCTAssertEqual(drives[1].startAddress, "武汉站")
        XCTAssertEqual(drives[1].endAddress, "天河机场")
        XCTAssertEqual(drives[1].distanceKm, 73.79, accuracy: 0.01)
        XCTAssertEqual(drives[1].fsdKm ?? 0, 64.20, accuracy: 0.01)
        XCTAssertEqual(drives[1].fsdPercentage ?? 0, 87.0, accuracy: 0.1)
        XCTAssertEqual(drives[1].fsdVersion, "14.2.1")
    }

    func testWGS84ToGCJ02ShiftsMainlandChinaCoordinatesAndPreservesOverseas() {
        // Wuhan (30.579902, 114.269986) must shift to GCJ-02 (~+0.002-0.006 deg)
        let wuhan = CoordinateTransform.wgs84ToGCJ02(latitude: 30.579902, longitude: 114.269986)
        XCTAssertNotEqual(wuhan.latitude, 30.579902, accuracy: 0.0005)
        XCTAssertNotEqual(wuhan.longitude, 114.269986, accuracy: 0.0005)
        XCTAssertLessThan(abs(wuhan.latitude - 30.5774), 0.01)

        // Los Angeles (34.0522, -118.2437) outside China must remain unchanged
        let la = CoordinateTransform.wgs84ToGCJ02(latitude: 34.0522, longitude: -118.2437)
        XCTAssertEqual(la.latitude, 34.0522, accuracy: 0.000001)
        XCTAssertEqual(la.longitude, -118.2437, accuracy: 0.000001)
    }

    func testNotificationDeduplicatorDeliversOnlyUnseenNotificationsInOrder() {
        var dedup = FSDNotificationDeduplicator(lastSeenID: 10)
        let batch = [
            DriveFSDNotification(
                id: 12, driveId: 279, title: "行程已完成 · FSD 智驾 91.2%",
                body: "总里程 18.2 km", totalKm: 18.2, fsdKm: 16.6, fsdPercentage: 91.2,
                fsdVersion: "14.2.1", createdAt: "2026-12-11T06:00:00Z"
            ),
            DriveFSDNotification(
                id: 10, driveId: 277, title: "旧通知",
                body: "旧", totalKm: 8.9, fsdKm: 7.0, fsdPercentage: 78.6,
                fsdVersion: "14.2.1", createdAt: "2026-12-10T06:00:00Z"
            ),
            DriveFSDNotification(
                id: 11, driveId: 278, title: "行程已完成 · FSD 智驾 80.0%",
                body: "总里程 10.0 km", totalKm: 10.0, fsdKm: 8.0, fsdPercentage: 80.0,
                fsdVersion: "14.2.1", createdAt: "2026-12-11T05:00:00Z"
            ),
        ]

        let toDeliver = dedup.filterNew(batch)
        XCTAssertEqual(toDeliver.map(\.id), [11, 12])
        XCTAssertEqual(dedup.lastSeenID, 12)
        // Second pass with same batch delivers nothing
        XCTAssertTrue(dedup.filterNew(batch).isEmpty)
    }

    func testFSDAnalyticsAggregatesDailyMonthlyYearlyAndAllTimeBuckets() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!

        func makeDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 10) -> Date {
            cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: 0))!
        }

        let drives: [DriveRecord] = [
            // 2026-12-11: two FSD-tracked drives (20 km @ 18 km FSD, 10 km @ 6 km FSD => 30 km total, 24 km FSD = 80%)
            DriveRecord(
                id: 281, startDate: makeDate(2026, 12, 11, 18), endDate: makeDate(2026, 12, 11, 19),
                startAddress: "公司", endAddress: "家", distanceKm: 20.0, durationMin: 35,
                startSoc: 80, endSoc: 74, speedMaxKmh: 95, fsdKm: 18.0, fsdPercentage: 90.0, fsdVersion: "14.2.1"
            ),
            DriveRecord(
                id: 280, startDate: makeDate(2026, 12, 11, 9), endDate: makeDate(2026, 12, 11, 10),
                startAddress: "家", endAddress: "公司", distanceKm: 10.0, durationMin: 22,
                startSoc: 84, endSoc: 80, speedMaxKmh: 82, fsdKm: 6.0, fsdPercentage: 60.0, fsdVersion: "14.2.1"
            ),
            // 2026-12-10: one untracked historical drive (15 km) + one FSD drive (25 km @ 20 km FSD)
            DriveRecord(
                id: 279, startDate: makeDate(2026, 12, 10, 15), endDate: makeDate(2026, 12, 10, 16),
                startAddress: "光谷", endAddress: "汉口", distanceKm: 25.0, durationMin: 40,
                startSoc: 75, endSoc: 68, speedMaxKmh: 100, fsdKm: 20.0, fsdPercentage: 80.0, fsdVersion: "14.2.1"
            ),
            DriveRecord(
                id: 278, startDate: makeDate(2026, 12, 10, 8), endDate: makeDate(2026, 12, 10, 9),
                startAddress: "家", endAddress: "光谷", distanceKm: 15.0, durationMin: 28,
                startSoc: 80, endSoc: 75, speedMaxKmh: 76, fsdKm: nil, fsdPercentage: nil, fsdVersion: nil
            ),
            // 2026-11-20: pre-telemetry drive only (50 km)
            DriveRecord(
                id: 250, startDate: makeDate(2026, 11, 20, 14), endDate: makeDate(2026, 11, 20, 15),
                startAddress: "武汉", endAddress: "鄂州", distanceKm: 50.0, durationMin: 55,
                startSoc: 90, endSoc: 76, speedMaxKmh: 112, fsdKm: nil, fsdPercentage: nil, fsdVersion: nil
            ),
            // 2025-12-05: previous year FSD drive (40 km @ 30 km FSD = 75%)
            DriveRecord(
                id: 120, startDate: makeDate(2025, 12, 5, 11), endDate: makeDate(2025, 12, 5, 12),
                startAddress: "武昌", endAddress: "机场", distanceKm: 40.0, durationMin: 48,
                startSoc: 88, endSoc: 75, speedMaxKmh: 115, fsdKm: 30.0, fsdPercentage: 75.0, fsdVersion: "13.2"
            )
        ]

        // 1. Daily buckets (newest first: 2026-12-11, 2026-12-10, 2026-11-20, 2025-12-05)
        let daily = FSDAnalyticsAggregator.buckets(for: drives, period: .daily, calendar: cal)
        XCTAssertEqual(daily.map(\.id), ["2026-12-11", "2026-12-10", "2026-11-20", "2025-12-05"])
        XCTAssertEqual(daily[0].totalDrives, 2)
        XCTAssertEqual(daily[0].trackedDrives, 2)
        XCTAssertEqual(daily[0].totalDistanceKm, 30.0, accuracy: 0.01)
        XCTAssertEqual(daily[0].fsdKm, 24.0, accuracy: 0.01)
        XCTAssertEqual(daily[0].manualKm, 6.0, accuracy: 0.01)
        XCTAssertEqual(daily[0].fsdPercentage ?? 0, 80.0, accuracy: 0.01)

        // Mixed day (2026-12-10): 40 km total, 25 km tracked, 20 km FSD => tracked FSD% = 80%, untracked = 15 km
        XCTAssertEqual(daily[1].totalDistanceKm, 40.0, accuracy: 0.01)
        XCTAssertEqual(daily[1].trackedDistanceKm, 25.0, accuracy: 0.01)
        XCTAssertEqual(daily[1].untrackedKm, 15.0, accuracy: 0.01)
        XCTAssertEqual(daily[1].fsdPercentage ?? 0, 80.0, accuracy: 0.01)
        XCTAssertEqual(daily[1].overallFsdSharePercentage, 50.0, accuracy: 0.01)

        // Pre-telemetry day (2026-11-20): trackedDrives == 0 => fsdPercentage is nil
        XCTAssertEqual(daily[2].trackedDrives, 0)
        XCTAssertNil(daily[2].fsdPercentage)
        XCTAssertEqual(daily[2].totalDistanceKm, 50.0, accuracy: 0.01)

        // 2. Monthly buckets (newest first: 2026-12, 2026-11, 2025-12)
        let monthly = FSDAnalyticsAggregator.buckets(for: drives, period: .monthly, calendar: cal)
        XCTAssertEqual(monthly.map(\.id), ["2026-12", "2026-11", "2025-12"])
        XCTAssertEqual(monthly[0].totalDistanceKm, 70.0, accuracy: 0.01)
        XCTAssertEqual(monthly[0].trackedDistanceKm, 55.0, accuracy: 0.01)
        XCTAssertEqual(monthly[0].fsdKm, 44.0, accuracy: 0.01)
        XCTAssertEqual(monthly[0].fsdPercentage ?? 0, 80.0, accuracy: 0.01)

        // 3. Yearly buckets (newest first: 2026, 2025)
        let yearly = FSDAnalyticsAggregator.buckets(for: drives, period: .yearly, calendar: cal)
        XCTAssertEqual(yearly.map(\.id), ["2026", "2025"])
        XCTAssertEqual(yearly[0].totalDistanceKm, 120.0, accuracy: 0.01)
        XCTAssertEqual(yearly[0].trackedDistanceKm, 55.0, accuracy: 0.01)
        XCTAssertEqual(yearly[0].fsdKm, 44.0, accuracy: 0.01)
        XCTAssertEqual(yearly[1].totalDistanceKm, 40.0, accuracy: 0.01)
        XCTAssertEqual(yearly[1].fsdKm, 30.0, accuracy: 0.01)

        // 4. All-time bucket
        let allTime = FSDAnalyticsAggregator.allTimeBucket(for: drives, fallbackSummary: nil)
        XCTAssertEqual(allTime.totalDrives, 6)
        XCTAssertEqual(allTime.trackedDrives, 4)
        XCTAssertEqual(allTime.totalDistanceKm, 160.0, accuracy: 0.01)
        XCTAssertEqual(allTime.trackedDistanceKm, 95.0, accuracy: 0.01)
        XCTAssertEqual(allTime.fsdKm, 74.0, accuracy: 0.01)
        XCTAssertEqual(allTime.durationMin, 228)
        XCTAssertEqual(allTime.fsdPercentage ?? 0, 74.0 / 95.0 * 100.0, accuracy: 0.01)
    }

    func testChartItemsFormatCompactLabelsAndYearBoundariesChronologically() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!

        func makeDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
            cal.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
        }

        let drives: [DriveRecord] = [
            DriveRecord(
                id: 3, startDate: makeDate(2026, 12, 11), endDate: makeDate(2026, 12, 11),
                startAddress: "A", endAddress: "B", distanceKm: 30, durationMin: 40,
                startSoc: 80, endSoc: 72, speedMaxKmh: 90, fsdKm: 24, fsdPercentage: 80, fsdVersion: "14.2.1"
            ),
            DriveRecord(
                id: 2, startDate: makeDate(2026, 11, 20), endDate: makeDate(2026, 11, 20),
                startAddress: "A", endAddress: "B", distanceKm: 50, durationMin: 55,
                startSoc: 90, endSoc: 75, speedMaxKmh: 105, fsdKm: nil, fsdPercentage: nil, fsdVersion: nil
            ),
            DriveRecord(
                id: 1, startDate: makeDate(2025, 12, 5), endDate: makeDate(2025, 12, 5),
                startAddress: "A", endAddress: "B", distanceKm: 40, durationMin: 48,
                startSoc: 88, endSoc: 74, speedMaxKmh: 110, fsdKm: 30, fsdPercentage: 75, fsdVersion: "13.2"
            )
        ]

        // Monthly chart items: chronological (oldest left -> newest right), "12月" primary + year boundary secondary
        let monthlyBuckets = FSDAnalyticsAggregator.buckets(for: drives, period: .monthly, calendar: cal)
        let monthlyItems = FSDAnalyticsAggregator.chartItems(from: monthlyBuckets, period: .monthly, maxCount: 12, calendar: cal)
        XCTAssertEqual(monthlyItems.map(\.id), ["2025-12", "2026-11", "2026-12"])
        XCTAssertEqual(monthlyItems.map(\.primaryLabel), ["12月", "11月", "12月"])
        XCTAssertEqual(monthlyItems.map(\.secondaryLabel), ["2025", "2026", nil])

        // Daily chart items within same year: no redundant year secondary label
        let sameYearDrives = Array(drives.prefix(2))
        let dailySameYear = FSDAnalyticsAggregator.buckets(for: sameYearDrives, period: .daily, calendar: cal)
        let dailySameYearItems = FSDAnalyticsAggregator.chartItems(from: dailySameYear, period: .daily, maxCount: 30, calendar: cal)
        XCTAssertEqual(dailySameYearItems.map(\.primaryLabel), ["11/20", "12/11"])
        XCTAssertEqual(dailySameYearItems.map(\.secondaryLabel), [nil, nil])

        // Daily chart items crossing years: emits year secondary label on boundary
        let dailyCrossYear = FSDAnalyticsAggregator.buckets(for: drives, period: .daily, calendar: cal)
        let dailyCrossYearItems = FSDAnalyticsAggregator.chartItems(from: dailyCrossYear, period: .daily, maxCount: 30, calendar: cal)
        XCTAssertEqual(dailyCrossYearItems.map(\.primaryLabel), ["12/05", "11/20", "12/11"])
        XCTAssertEqual(dailyCrossYearItems.map(\.secondaryLabel), ["2025", "2026", nil])
    }

    func testThreeEraDriveClassificationAndPreFSDAnalyticsExclusion() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func makeDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
            cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }

        let activatedAt = FSDAnalyticsAggregator.parseActivationDate("2026-11-21", timeZone: cal.timeZone)
        XCTAssertNotNil(activatedAt)

        let preFSDDrive = DriveRecord(
            id: 230, startDate: makeDate(2026, 11, 20, 18), endDate: makeDate(2026, 11, 20, 19),
            startAddress: "A", endAddress: "B", distanceKm: 18.0, durationMin: 25,
            startSoc: 80, endSoc: 76, speedMaxKmh: 80, fsdKm: nil, fsdPercentage: nil, fsdVersion: nil
        )
        let preTelemetryFSDDrive = DriveRecord(
            id: 260, startDate: makeDate(2026, 11, 25, 9), endDate: makeDate(2026, 11, 25, 10),
            startAddress: "B", endAddress: "C", distanceKm: 32.0, durationMin: 40,
            startSoc: 76, endSoc: 68, speedMaxKmh: 95, fsdKm: nil, fsdPercentage: nil, fsdVersion: nil
        )
        let trackedFSDDrive = DriveRecord(
            id: 281, startDate: makeDate(2026, 12, 11, 21), endDate: makeDate(2026, 12, 11, 22),
            startAddress: "C", endAddress: "D", distanceKm: 20.0, durationMin: 28,
            startSoc: 70, endSoc: 65, speedMaxKmh: 92, fsdKm: 18.6, fsdPercentage: 93.0, fsdVersion: "14.2"
        )

        XCTAssertEqual(preFSDDrive.fsdEra(activatedAt: activatedAt), .preFSD)
        XCTAssertEqual(preTelemetryFSDDrive.fsdEra(activatedAt: activatedAt), .fsdBeforeTelemetry)
        XCTAssertEqual(trackedFSDDrive.fsdEra(activatedAt: activatedAt), .telemetryTracked)

        let filtered = FSDAnalyticsAggregator.filterPostActivationDrives(
            [trackedFSDDrive, preTelemetryFSDDrive, preFSDDrive],
            activatedAt: activatedAt
        )
        XCTAssertEqual(filtered.active.map(\.id), [281, 260])
        XCTAssertEqual(filtered.excludedCount, 1)
        XCTAssertEqual(filtered.excludedKm, 18.0, accuracy: 0.01)

        let summaryJSON = """
        {
          "vin": "5YJYGDEE0MF000001",
          "tracked_drives": 0,
          "total_km": 951.85,
          "fsd_km": 883.75,
          "fsd_percentage": 92.8,
          "fsd_version": null,
          "telemetry_configured": true,
          "calibration_mode": "odometer_anchor",
          "fsd_activated_date": "2026-11-21",
          "fsd_activated_at": "2026-11-20T16:00:00+00:00",
          "fsd_activated_odometer_km": 10241.08,
          "current_odometer_km": 11192.93,
          "telemetry_enabled_at": "2026-12-11T11:48:49+00:00",
          "tracked_total_km": 0.0,
          "tracked_fsd_km": 0.0,
          "untracked_total_km": 951.85,
          "untracked_fsd_km": 883.75,
          "pre_fsd_excluded_km": 1231.54
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(FSDSummary.self, from: summaryJSON)
        XCTAssertEqual(decoded.fsdPercentage, 92.8, accuracy: 0.01)
        XCTAssertEqual(decoded.fsdActivatedDate, "2026-11-21")
        XCTAssertEqual(decoded.fsdActivatedOdometerKm ?? 0, 10241.08, accuracy: 0.01)
        XCTAssertEqual(decoded.untrackedFsdKm ?? 0, 883.75, accuracy: 0.01)
        XCTAssertEqual(decoded.preFsdExcludedKm ?? 0, 1231.54, accuracy: 0.01)
    }

    func testTelemetryTrackedVersionBadgeAndPostTelemetryMicroTripEra() {
        let telemetryAt = Date(timeIntervalSince1970: 1796989729)
        let activatedAt = Date(timeIntervalSince1970: 1795190400)

        let trackedNoVer = DriveRecord(
            id: 281, startDate: telemetryAt.addingTimeInterval(2000), endDate: telemetryAt.addingTimeInterval(2400),
            startAddress: "A", endAddress: "B", distanceKm: 2.18, durationMin: 6,
            startSoc: 68, endSoc: 67, speedMaxKmh: 55,
            fsdKm: 2.13, fsdPercentage: 97.9, fsdVersion: nil,
            rawFsdKm: 1.62, rawFsdPercentage: 74.1, sampledTotalKm: 1.62
        )
        XCTAssertEqual(trackedNoVer.fsdEra(activatedAt: activatedAt, telemetryEnabledAt: telemetryAt), .telemetryTracked)
        XCTAssertNil(trackedNoVer.formattedFSDVersionBadge)
        XCTAssertEqual(trackedNoVer.rawFsdPercentage ?? 0, 74.1, accuracy: 0.1)

        var trackedWithFSDVer = trackedNoVer
        trackedWithFSDVer.fsdVersion = "14.3.8"
        XCTAssertEqual(trackedWithFSDVer.formattedFSDVersionBadge, "FSD v14.3.8")

        var trackedWithFirmware = trackedNoVer
        trackedWithFirmware.fsdVersion = "2026.26.200.11"
        XCTAssertEqual(trackedWithFirmware.formattedFSDVersionBadge, "固件 2026.26.200.11")

        let microTrip = DriveRecord(
            id: 282, startDate: telemetryAt.addingTimeInterval(3600), endDate: telemetryAt.addingTimeInterval(3780),
            startAddress: "B", endAddress: "C", distanceKm: 0.85, durationMin: 3,
            startSoc: 67, endSoc: 67, speedMaxKmh: 35
        )
        XCTAssertEqual(microTrip.fsdEra(activatedAt: activatedAt, telemetryEnabledAt: telemetryAt), .postTelemetryPendingThreshold)
    }

    func testDashboardCacheSnapshotRoundTripsCleanly() throws {
        let now = Date(timeIntervalSince1970: 1797000000)
        let ov = VehicleOverview(
            carName: "Model Y",
            vin: "5YJYGDEE0MF000001",
            model: "Y",
            state: "online",
            stateSince: now,
            batteryLevel: 76,
            ratedRangeKm: 342.5,
            odometerKm: 11205.8,
            insideTemp: 21.5,
            outsideTemp: 11.0,
            tpmsFL: 2.91,
            tpmsFR: 2.92,
            tpmsRL: 2.89,
            tpmsRR: 2.90,
            latitude: 30.57,
            longitude: 114.27,
            updatedAt: now,
            efficiencyWhPerKm: 145.0
        )
        let drv = DriveRecord(
            id: 285,
            startDate: now.addingTimeInterval(-900),
            endDate: now,
            startAddress: "起点",
            endAddress: "终点",
            distanceKm: 12.6,
            durationMin: 18,
            startSoc: 79,
            endSoc: 76,
            speedMaxKmh: 82,
            fsdKm: 12.2,
            fsdPercentage: 96.8,
            fsdVersion: "14.3.8"
        )
        let chg = ChargeRecord(
            id: 41,
            startDate: now.addingTimeInterval(-7200),
            endDate: now.addingTimeInterval(-3600),
            address: "超充站",
            energyAddedKwh: 35.4,
            startSoc: 28,
            endSoc: 80,
            durationMin: 42
        )
        let snap = DashboardCacheSnapshot(
            overview: ov,
            drives: [drv],
            charges: [chg],
            fsdSummary: nil,
            fleetStatus: nil,
            cachedAt: now
        )
        let encoded = try JSONEncoder().encode(snap)
        let decoded = try JSONDecoder().decode(DashboardCacheSnapshot.self, from: encoded)
        XCTAssertEqual(decoded.overview?.batteryLevel, 76)
        XCTAssertEqual(decoded.overview?.carName, "Model Y")
        XCTAssertEqual(decoded.drives.first?.fsdVersion, "14.3.8")
        XCTAssertEqual(decoded.charges.first?.energyAddedKwh ?? 0, 35.4, accuracy: 0.01)
    }

    func testFirmwareMapperDeepStatsAndTrafficEfficiencyAnalyzer() {
        // 1. Firmware -> FSD Version & Timestamp Watermark Resolution
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func dt(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0, _ s: Int = 0) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
        }

        let updates = [
            FirmwareUpdateRecord(id: 2, startDate: dt(2026, 11, 20, 18), version: "2026.26.200.11 8a2f1c"),
            FirmwareUpdateRecord(id: 1, startDate: dt(2026, 9, 10, 10), version: "2026.8.3.6")
        ]
        let actAt = dt(2026, 11, 21, 0)
        let clipDate = TeslaFirmwareFSDMapper.parseDashcamTimestamp("2026-12-06_12-59-32-front.mp4", timeZone: cal.timeZone)
        XCTAssertNotNil(clipDate)

        let postFSDWatermark = TeslaFirmwareFSDMapper.resolveVideoWatermark(
            clipDate: clipDate,
            updates: updates,
            drives: [],
            fallbackFirmware: nil,
            fallbackFSD: nil,
            fsdActivatedAt: actAt,
            carName: "Model Y"
        )
        XCTAssertEqual(postFSDWatermark, "Model Y  ·  车机 2026.26.200.11  ·  FSD v14.3.8")

        let customComboWatermark = TeslaFirmwareFSDMapper.resolveVideoWatermark(
            clipDate: clipDate,
            updates: updates,
            drives: [],
            fallbackFirmware: nil,
            fallbackFSD: nil,
            fsdActivatedAt: actAt,
            carName: "大白 Model Y",
            includeCarName: true,
            includeFirmware: false,
            includeFSD: true
        )
        XCTAssertEqual(customComboWatermark, "大白 Model Y  ·  FSD v14.3.8")

        let preFSDClipDate = TeslaFirmwareFSDMapper.parseDashcamTimestamp("2026-10-05_09-10-00-front.mp4", timeZone: cal.timeZone)
        let preFSDWatermark = TeslaFirmwareFSDMapper.resolveVideoWatermark(
            clipDate: preFSDClipDate,
            updates: updates,
            drives: [],
            fallbackFirmware: nil,
            fallbackFSD: "14.3.8",
            fsdActivatedAt: actAt,
            carName: "Model Y"
        )
        XCTAssertEqual(preFSDWatermark, "Model Y  ·  车机 2026.8.3.6")

        // 2. DriveDeepStats & TrafficEfficiencyAnalyzer (red-light stop detection & creep merging)
        let base = dt(2026, 12, 11, 19, 20, 0)
        let drive = DriveRecord(
            id: 300,
            startDate: base,
            endDate: base.addingTimeInterval(1500),
            startAddress: "江汉区",
            endAddress: "汉阳区",
            distanceKm: 8.9,
            durationMin: 25,
            startSoc: 71,
            endSoc: 69,
            speedMaxKmh: 61,
            fsdKm: 8.5,
            fsdPercentage: 95.5,
            fsdVersion: "14.3.8",
            outsideTempAvg: 14.0,
            powerMaxKw: 44,
            powerMinKw: -25,
            startRatedRangeKm: 305.0,
            endRatedRangeKm: 294.9,
            ascentMeters: 275,
            descentMeters: 273
        )

        var track: [DriveTrackPoint] = []
        // Cruise 0..120s (0 -> 1.3 km), Red light #1 120..155s (35s = 普通), Cruise 155..300s (1.3 -> 3.8 km), Red light #2 300..398s (98s = 严重拥堵), Cruise 398..600s
        let samples: [(t: Int, spd: Int, pwr: Int, odo: Double)] = [
            (0, 15, 18, 1000.0),
            (30, 48, 22, 1000.4),
            (90, 61, 44, 1001.1),
            (120, 0, 1, 1001.3),
            (135, 0, 1, 1001.3),
            (138, 3, 2, 1001.305), // 3s micro-creep < 18m => must merge into same stop!
            (140, 0, 1, 1001.306),
            (155, 25, 20, 1001.32),
            (240, 52, -18, 1002.8),
            (300, 0, 1, 1003.8),
            (350, 0, 1, 1003.8),
            (398, 32, 26, 1003.82),
            (500, 45, 14, 1008.9)
        ]
        for (idx, s) in samples.enumerated() {
            track.append(
                DriveTrackPoint(
                    id: idx,
                    date: base.addingTimeInterval(Double(s.t)),
                    latitude: 30.58 + Double(idx) * 0.002,
                    longitude: 114.27 + Double(idx) * 0.002,
                    speedKmh: s.spd,
                    powerKw: s.pwr,
                    batteryLevel: 71 - (idx / 6),
                    odometerKm: s.odo
                )
            )
        }

        let deep = DriveDeepStatsCalculator.compute(drive: drive, track: track, baselineEfficiencyWhPerKm: 148.0)
        XCTAssertEqual(deep.maxSpeedKmh, 61)
        XCTAssertEqual(deep.maxSpeedPoint?.speedKmh, 61)
        XCTAssertEqual(deep.ascentMeters, 275)
        XCTAssertEqual(deep.descentMeters, 273)
        XCTAssertEqual(deep.consumedRangeKm ?? 0, 10.1, accuracy: 0.05)
        XCTAssertEqual(deep.rangeAchievementPct ?? 0, 88.1, accuracy: 0.5)

        let report = TrafficEfficiencyAnalyzer.analyze(drive: drive, track: track)
        XCTAssertEqual(report.stopCount, 2)
        XCTAssertEqual(report.normalCount, 1) // 35s stop (with merged micro-creep)
        XCTAssertEqual(report.severeCount, 1) // 98s stop
        XCTAssertEqual(report.maxWaitSeconds, 98.0, accuracy: 0.5)
    }

    func testMultiDriveQuickPresetsCustomDateTimeFilteringAndMultiTrackDecoding() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func dt(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: dayOr1(d), hour: h, minute: min))!
        }
        func dayOr1(_ d: Int) -> Int { max(1, d) }

        let refNow = dt(2026, 12, 12, 23, 30)

        // 1. Verify 4 quick range presets: 每日 / 近七天 / 近一月 / 当月
        let dailyWin = MultiDriveQuickRange.daily.resolveWindow(referenceNow: refNow, calendar: cal)
        XCTAssertEqual(cal.component(.day, from: dailyWin.start), 12)
        XCTAssertEqual(cal.component(.hour, from: dailyWin.start), 0)
        XCTAssertEqual(cal.component(.hour, from: dailyWin.end), 23)

        let weekWin = MultiDriveQuickRange.last7Days.resolveWindow(referenceNow: refNow, calendar: cal)
        XCTAssertEqual(cal.component(.day, from: weekWin.start), 6) // Dec 6 .. Dec 12 (7 days)

        let month30Win = MultiDriveQuickRange.last30Days.resolveWindow(referenceNow: refNow, calendar: cal)
        XCTAssertEqual(cal.component(.month, from: month30Win.start), 11)
        XCTAssertEqual(cal.component(.day, from: month30Win.start), 13) // Nov 13 .. Dec 12 (30 days)

        let thisMonthWin = MultiDriveQuickRange.thisMonth.resolveWindow(referenceNow: refNow, calendar: cal)
        XCTAssertEqual(cal.component(.month, from: thisMonthWin.start), 12)
        XCTAssertEqual(cal.component(.day, from: thisMonthWin.start), 1) // Dec 1 00:00 .. Dec 12 23:59

        // 2. Verify custom exact start/end date+time filtering & FSD/Energy/Elevation aggregation
        let activatedAt = dt(2026, 11, 21, 0, 0)
        let drives: [DriveRecord] = [
            DriveRecord(
                id: 310, startDate: dt(2026, 12, 12, 20, 35), endDate: dt(2026, 12, 12, 21, 5),
                startAddress: "光谷", endAddress: "汉口", distanceKm: 24.0, durationMin: 30,
                startSoc: 80, endSoc: 74, speedMaxKmh: 88, fsdKm: 22.8, fsdPercentage: 95.0, fsdVersion: "14.3.8",
                outsideTempAvg: 12.0, startRatedRangeKm: 360.0, endRatedRangeKm: 334.0, ascentMeters: 120, descentMeters: 115
            ),
            DriveRecord(
                id: 309, startDate: dt(2026, 12, 12, 9, 10), endDate: dt(2026, 12, 12, 9, 30),
                startAddress: "汉口", endAddress: "光谷", distanceKm: 16.0, durationMin: 20,
                startSoc: 85, endSoc: 80, speedMaxKmh: 76, fsdKm: 11.2, fsdPercentage: 70.0, fsdVersion: "14.3.8",
                outsideTempAvg: 10.0, startRatedRangeKm: 380.0, endRatedRangeKm: 363.0, ascentMeters: 80, descentMeters: 85
            ),
            // Outside evening time window (09:10 vs custom 18:00..23:59) or pre-FSD
            DriveRecord(
                id: 210, startDate: dt(2026, 11, 15, 14, 0), endDate: dt(2026, 11, 15, 15, 0),
                startAddress: "旧起点", endAddress: "旧终点", distanceKm: 50.0, durationMin: 60,
                startSoc: 90, endSoc: 78, speedMaxKmh: 100
            )
        ]

        // Full day Dec 12: matches both 310 & 309 => 40.0 km total, 34.0 km FSD = 85.0%
        let fullDaySummary = FSDAnalyticsAggregator.summarizeMultiDriveRange(
            drives: drives,
            startDate: dailyWin.start,
            endDate: dailyWin.end,
            scope: .postActivation,
            activatedAt: activatedAt,
            baselineEfficiencyWhPerKm: 150.0,
            calendar: cal
        )
        XCTAssertEqual(fullDaySummary.totalDrives, 2)
        XCTAssertEqual(fullDaySummary.trackedDrives, 2)
        XCTAssertEqual(fullDaySummary.highFsdDrivesCount, 1)
        XCTAssertEqual(fullDaySummary.totalDistanceKm, 40.0, accuracy: 0.01)
        XCTAssertEqual(fullDaySummary.fsdKm, 34.0, accuracy: 0.01)
        XCTAssertEqual(fullDaySummary.manualKm, 6.0, accuracy: 0.01)
        XCTAssertEqual(fullDaySummary.fsdPercentage ?? 0, 85.0, accuracy: 0.01)
        XCTAssertEqual(fullDaySummary.maxSpeedKmh, 88)
        XCTAssertEqual(fullDaySummary.totalSocConsumed, 11)
        XCTAssertEqual(fullDaySummary.totalAscentMeters, 200)
        XCTAssertEqual(fullDaySummary.fsdVersions, ["FSD v14.3.8"])

        // Custom exact hour/minute window Dec 12 18:00 .. Dec 12 22:00 => matches ONLY evening drive #310!
        let eveningSummary = FSDAnalyticsAggregator.summarizeMultiDriveRange(
            drives: drives,
            startDate: dt(2026, 12, 12, 18, 0),
            endDate: dt(2026, 12, 12, 22, 0),
            scope: .postActivation,
            activatedAt: activatedAt,
            calendar: cal
        )
        XCTAssertEqual(eveningSummary.totalDrives, 1)
        XCTAssertEqual(eveningSummary.matchedDrives.first?.id, 310)
        XCTAssertEqual(eveningSummary.fsdPercentage ?? 0, 95.0, accuracy: 0.01)

        // 3. Batch multi-drive track decoder groups separately by drive_id
        let multiTrackJSON = """
        {
          "results": {
            "multitrack": {
              "status": 200,
              "frames": [{
                "schema": {
                  "fields": [
                    {"name": "drive_id"}, {"name": "id"}, {"name": "date"},
                    {"name": "latitude"}, {"name": "longitude"}, {"name": "speed"},
                    {"name": "power"}, {"name": "battery_level"}
                  ]
                },
                "data": {
                  "values": [
                    [309, 309, 310, 310],
                    [1, 2, 3, 4],
                    [1797000000000, 1797000600000, 1797040000000, 1797040600000],
                    [30.50, 30.55, 30.55, 30.62],
                    [114.20, 114.28, 114.28, 114.35],
                    [45, 76, 52, 88],
                    [18, 30, 22, 40],
                    [85, 80, 80, 74]
                  ]
                }
              }]
            }
          }
        }
        """.data(using: .utf8)!
        let groupedTracks = try GrafanaDecoder.decodeMultiDriveTracks(from: multiTrackJSON)
        XCTAssertEqual(groupedTracks.keys.count, 2)
        XCTAssertEqual(groupedTracks[309]?.count, 2)
        XCTAssertEqual(groupedTracks[310]?.last?.speedKmh, 88)
    }

    func testChargePricingDefaultUnitPriceCustomOverrideAndTwoWayAutoCalculation() {
        let charge = ChargeRecord(
            id: 42,
            startDate: Date(),
            endDate: Date().addingTimeInterval(3600),
            address: "家庭充电桩",
            energyAddedKwh: 30.0,
            startSoc: 30,
            endSoc: 80,
            durationMin: 240,
            energyUsedKwh: 32.0,
            cost: nil
        )

        // 1. Unconfigured default price & nil DB cost -> nil ("--")
        XCTAssertNil(ChargePricingResolver.resolve(for: charge, overrides: [:], defaultUnitPrice: nil))

        // 2. Default unit price 0.56 RMB/kWh on energyAdded (30.0 kWh) -> ¥16.80; on energyUsed (32.0 kWh) -> ¥17.92
        let defAdded = ChargePricingResolver.resolve(
            for: charge,
            overrides: [:],
            defaultUnitPrice: 0.56,
            billingBasis: .energyAdded
        )
        XCTAssertEqual(defAdded?.source, .defaultPrice)
        XCTAssertEqual(defAdded?.totalCost ?? 0, 16.80, accuracy: 0.001)
        XCTAssertEqual(defAdded?.unitPricePerKwh ?? 0, 0.56, accuracy: 0.0001)

        let defUsed = ChargePricingResolver.resolve(
            for: charge,
            overrides: [:],
            defaultUnitPrice: 0.56,
            billingBasis: .energyUsed
        )
        XCTAssertEqual(defUsed?.totalCost ?? 0, 17.92, accuracy: 0.001)

        // 3. Two-way calculation: edit totalCost -> auto-computes unitPrice; edit unitPrice -> auto-computes totalCost
        let autoUnit = ChargePricingResolver.computeUnitPrice(totalCost: 24.0, energyKwh: 30.0)
        XCTAssertEqual(autoUnit, 0.80, accuracy: 0.0001)
        XCTAssertEqual(ChargePricingResolver.computeTotalCost(unitPrice: autoUnit, energyKwh: 30.0), 24.0, accuracy: 0.001)

        // 4. Per-record custom override takes priority over default unit price and DB cost
        let overrides = [42: ChargeCostOverride(totalCost: 24.0, unitPricePerKwh: autoUnit)]
        let resolvedCustom = ChargePricingResolver.resolve(
            for: charge,
            overrides: overrides,
            defaultUnitPrice: 0.56,
            billingBasis: .energyAdded
        )
        XCTAssertEqual(resolvedCustom?.source, .customOverride)
        XCTAssertEqual(resolvedCustom?.totalCost ?? 0, 24.0, accuracy: 0.001)
        XCTAssertEqual(resolvedCustom?.unitPricePerKwh ?? 0, 0.80, accuracy: 0.0001)
    }

    func testHubeiTimeOfUseHomePricingFastSuperchargerClassificationAndDetailedAddresses() {
        let tz = TimeZone(identifier: "Asia/Shanghai")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        func dt(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
        }

        let schedule = ChargeTariffSchedule.hubeiStateGridDefault
        XCTAssertTrue(schedule.isEnabled)
        XCTAssertEqual(schedule.valleyPrice, 0.43, accuracy: 0.0001)
        XCTAssertEqual(schedule.flatPrice, 0.58, accuracy: 0.0001)
        XCTAssertEqual(schedule.peakPrice, 0.68, accuracy: 0.0001)
        XCTAssertEqual(schedule.sharpPeakPrice, 0.78, accuracy: 0.0001)
        XCTAssertEqual(schedule.fastDCPrice, 1.00, accuracy: 0.0001)
        XCTAssertEqual(schedule.superchargerPrice, 1.50, accuracy: 0.0001)

        // 1. Tesla Home Wall Connector (11 kW, fast_charger_present=false, fast_charger_brand="Tesla", fast_charger_type="ACSingleWireCAN")
        //    must classify as .homeAC (NOT .supercharger!) and bill 23:01 -> 03:29 at 100% Valley 0.43 RMB/kWh
        let nightHomeCharge = ChargeRecord(
            id: 101,
            startDate: dt(2026, 12, 11, 23, 1),
            endDate: dt(2026, 12, 12, 3, 29),
            address: "武汉市汉阳区洲头街道两湖路·龙湖春江彼岸",
            energyAddedKwh: 40.0,
            startSoc: 25,
            endSoc: 85,
            durationMin: 268,
            maxPowerKw: 11.0,
            isFastCharger: false,
            fastChargerBrand: "Tesla",
            fastChargerType: "ACSingleWireCAN"
        )
        XCTAssertEqual(nightHomeCharge.detectedChargerTier, .homeAC)
        let nightResolved = ChargePricingResolver.resolve(
            for: nightHomeCharge,
            overrides: [:],
            defaultUnitPrice: nil,
            tariffSchedule: schedule,
            timeZone: tz
        )
        XCTAssertEqual(nightResolved?.source, .homeTimeOfUse)
        XCTAssertEqual(nightResolved?.chargerTier, .homeAC)
        XCTAssertEqual(nightResolved?.unitPricePerKwh ?? 0, 0.43, accuracy: 0.0001)
        XCTAssertEqual(nightResolved?.totalCost ?? 0, 17.20, accuracy: 0.001)
        XCTAssertEqual(nightResolved?.rateDetailLabel, "家充·谷段")

        // 2. Cross-period Home AC Charge: 21:00 -> 01:00 (4 hours total):
        //    - 21:00-22:00 (1h Sharp Peak @ 0.78)
        //    - 22:00-23:00 (1h Peak @ 0.68)
        //    - 23:00-01:00 (2h Valley @ 0.43)
        //    Weighted unit price = (1*0.78 + 1*0.68 + 2*0.43) / 4 = 2.32 / 4 = 0.5800 RMB/kWh
        let crossBandHomeCharge = ChargeRecord(
            id: 102,
            startDate: dt(2026, 12, 11, 21, 0),
            endDate: dt(2026, 12, 12, 1, 0),
            address: "武汉市汉阳区洲头街道两湖路",
            energyAddedKwh: 28.0,
            startSoc: 40,
            endSoc: 80,
            durationMin: 240,
            maxPowerKw: 7.0,
            isFastCharger: false
        )
        let crossResolved = ChargePricingResolver.resolve(
            for: crossBandHomeCharge,
            overrides: [:],
            defaultUnitPrice: nil,
            tariffSchedule: schedule,
            timeZone: tz
        )
        XCTAssertEqual(crossResolved?.unitPricePerKwh ?? 0, 0.58, accuracy: 0.0001)
        XCTAssertEqual(crossResolved?.totalCost ?? 0, 28.0 * 0.58, accuracy: 0.001)
        XCTAssertEqual(crossResolved?.touBreakdown?.sharpPeakFraction ?? 0, 0.25, accuracy: 0.001)
        XCTAssertEqual(crossResolved?.touBreakdown?.peakFraction ?? 0, 0.25, accuracy: 0.001)
        XCTAssertEqual(crossResolved?.touBreakdown?.valleyFraction ?? 0, 0.50, accuracy: 0.001)

        // 3. Daytime Flat (10:00 -> 12:00 => 0.58) & Evening Peak (17:30 -> 19:30 => 0.68)
        let flatHome = ChargeRecord(
            id: 103, startDate: dt(2026, 12, 12, 10, 0), endDate: dt(2026, 12, 12, 12, 0),
            address: "家", energyAddedKwh: 10.0, startSoc: 50, endSoc: 65, durationMin: 120, maxPowerKw: 7.0, isFastCharger: false
        )
        let peakHome = ChargeRecord(
            id: 104, startDate: dt(2026, 12, 12, 17, 30), endDate: dt(2026, 12, 12, 19, 30),
            address: "家", energyAddedKwh: 10.0, startSoc: 50, endSoc: 65, durationMin: 120, maxPowerKw: 7.0, isFastCharger: false
        )
        XCTAssertEqual(
            ChargePricingResolver.resolve(for: flatHome, overrides: [:], defaultUnitPrice: nil, tariffSchedule: schedule, timeZone: tz)?.unitPricePerKwh ?? 0,
            0.58, accuracy: 0.0001
        )
        XCTAssertEqual(
            ChargePricingResolver.resolve(for: peakHome, overrides: [:], defaultUnitPrice: nil, tariffSchedule: schedule, timeZone: tz)?.unitPricePerKwh ?? 0,
            0.68, accuracy: 0.0001
        )

        // 4. Third-Party GB/T DC Fast Charger (40 kW, fast_charger_present=true, fast_charger_type="Gb") => 1.00 RMB/kWh
        let fastCharge = ChargeRecord(
            id: 105,
            startDate: dt(2026, 10, 5, 14, 20),
            endDate: dt(2026, 10, 5, 14, 38),
            address: "孝感市孝南区新华街道长征南路",
            energyAddedKwh: 10.9,
            startSoc: 45,
            endSoc: 61,
            durationMin: 18,
            maxPowerKw: 40.0,
            isFastCharger: true,
            fastChargerBrand: "<invalid>",
            fastChargerType: "Gb"
        )
        XCTAssertEqual(fastCharge.detectedChargerTier, .fastDC)
        let fastResolved = ChargePricingResolver.resolve(for: fastCharge, overrides: [:], defaultUnitPrice: nil, tariffSchedule: schedule, timeZone: tz)
        XCTAssertEqual(fastResolved?.unitPricePerKwh ?? 0, 1.00, accuracy: 0.0001)
        XCTAssertEqual(fastResolved?.totalCost ?? 0, 10.90, accuracy: 0.001)

        // 5. Tesla Supercharger (180 kW DC, fast_charger_present=true, fast_charger_brand="Tesla") => 1.50 RMB/kWh
        let superCharge = ChargeRecord(
            id: 106,
            startDate: dt(2026, 12, 12, 15, 0),
            endDate: dt(2026, 12, 12, 15, 25),
            address: "武汉恒隆广场超级充电站",
            energyAddedKwh: 42.0,
            startSoc: 18,
            endSoc: 80,
            durationMin: 25,
            maxPowerKw: 180.0,
            isFastCharger: true,
            fastChargerBrand: "Tesla",
            fastChargerType: "MCSingleWireCAN"
        )
        XCTAssertEqual(superCharge.detectedChargerTier, .supercharger)
        let superResolved = ChargePricingResolver.resolve(for: superCharge, overrides: [:], defaultUnitPrice: nil, tariffSchedule: schedule, timeZone: tz)
        XCTAssertEqual(superResolved?.unitPricePerKwh ?? 0, 1.50, accuracy: 0.0001)
        XCTAssertEqual(superResolved?.totalCost ?? 0, 63.00, accuracy: 0.001)

        // 6. Detailed Nominatim Chinese Address Assembly & Deduplication
        let mallAddr = TeslaMateAddressFormatter.format(
            displayName: "游艺路, 武汉恒隆广场, 游艺社区, 六角亭街道, 硚口区, 武汉市, 湖北省, 430022, 中国",
            state: "湖北省",
            city: "硚口区",
            neighbourhood: "游艺社区",
            road: "游艺路",
            poiName: "游艺路",
            fallback: "游艺路"
        )
        XCTAssertEqual(mallAddr, "武汉市硚口区六角亭街道游艺路·武汉恒隆广场")

        let homeEstateAddr = TeslaMateAddressFormatter.format(
            displayName: "两湖路, 龙湖春江彼岸, 洲头街道, 汉阳区, 武汉市, 湖北省, 430052, 中国",
            state: "湖北省",
            city: "汉阳区",
            neighbourhood: "洲头街道",
            road: "两湖路",
            poiName: "两湖路",
            fallback: "两湖路"
        )
        XCTAssertEqual(homeEstateAddr, "武汉市汉阳区洲头街道两湖路·龙湖春江彼岸")

        let roadOnlyAddr = TeslaMateAddressFormatter.format(
            displayName: "才汇巷, 梨园街道, 洪山区, 武汉市, 湖北省, 430077, 中国",
            state: "湖北省",
            city: "洪山区",
            neighbourhood: "梨园街道",
            road: "才汇巷",
            houseNumber: "18",
            poiName: "才汇巷",
            fallback: "才汇巷"
        )
        XCTAssertEqual(roadOnlyAddr, "武汉市洪山区梨园街道才汇巷18号")
    }

    func testTodayBoardAggregatorComputesDailyEnergyAnd24HourVehicleStateTimeline() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func dt(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
        }

        let now = dt(2026, 12, 13, 12, 42)
        let ov = VehicleOverview(
            carName: "Model Y SR",
            vin: "TEST123456",
            model: "Model Y",
            state: "online",
            stateSince: dt(2026, 12, 13, 0, 10),
            batteryLevel: 62,
            ratedRangeKm: 260,
            odometerKm: 11280,
            insideTemp: 18,
            outsideTemp: 11,
            tpmsFL: 2.8, tpmsFR: 2.8, tpmsRL: 2.8, tpmsRR: 2.9,
            latitude: 30.58, longitude: 114.27,
            updatedAt: now,
            efficiencyWhPerKm: 140.0
        )

        // Yesterday had 2 drives (24.3 km + 36.8 km = 61.1 km, 118 min), Today has 0 drives yet at 12:42
        let yDrive1 = DriveRecord(
            id: 1,
            startDate: dt(2026, 12, 12, 17, 43),
            endDate: dt(2026, 12, 12, 18, 23),
            startAddress: "两湖路",
            endAddress: "才汇巷",
            distanceKm: 24.3,
            durationMin: 40,
            startSoc: 62,
            endSoc: 55,
            speedMaxKmh: 76,
            fsdKm: 24.2,
            fsdPercentage: 99.6,
            startRatedRangeKm: 270.0,
            endRatedRangeKm: 242.0 // 28.0 km * 0.140 = 3.92 kWh
        )
        let yDrive2 = DriveRecord(
            id: 2,
            startDate: dt(2026, 12, 12, 20, 35),
            endDate: dt(2026, 12, 12, 21, 53),
            startAddress: "才汇巷",
            endAddress: "两湖路",
            distanceKm: 36.8,
            durationMin: 78,
            startSoc: 53,
            endSoc: 41,
            speedMaxKmh: 82,
            fsdKm: 36.8,
            fsdPercentage: 100.0,
            startRatedRangeKm: 235.0,
            endRatedRangeKm: 185.0 // 50.0 km * 0.140 = 7.00 kWh
        )

        // Base 24h states: online 12-12 12:00..22:30 -> asleep 22:30..22:41 (11 min!) -> online 22:41..12-13 12:42
        let rawStates: [RawVehicleStateInterval] = [
            RawVehicleStateInterval(state: "online", startDate: dt(2026, 12, 12, 12, 0), endDate: dt(2026, 12, 12, 22, 30)),
            RawVehicleStateInterval(state: "asleep", startDate: dt(2026, 12, 12, 22, 30), endDate: dt(2026, 12, 12, 22, 41)),
            RawVehicleStateInterval(state: "online", startDate: dt(2026, 12, 12, 22, 41), endDate: now)
        ]

        // 1. Today Board (dayOffset = 0): 0 drives, 0.0 km, 0 分, 0.0 Wh/km, 0.0 kWh, yet 24h timeline shows 118m driving + 11m asleep + 1311m online!
        let todayBoard = TodayBoardAggregator.compute(
            dayOffset: 0,
            referenceNow: now,
            calendar: cal,
            overview: ov,
            drives: [yDrive2, yDrive1],
            charges: [],
            recentStates: rawStates
        )
        XCTAssertEqual(todayBoard.driveCount, 0)
        XCTAssertEqual(todayBoard.totalDistanceKm, 0.0, accuracy: 0.001)
        XCTAssertEqual(todayBoard.totalDurationMin, 0)
        XCTAssertEqual(todayBoard.totalEnergyUsedKwh, 0.0, accuracy: 0.001)
        XCTAssertEqual(todayBoard.avgConsumptionWhPerKm, 0.0, accuracy: 0.001)

        // 24h timeline sum == 86,400s (118 min driving = 7080s, 11 min asleep = 660s, remaining 78660s online)
        XCTAssertEqual(todayBoard.drivingSec24h, 118.0 * 60.0, accuracy: 1.0)
        XCTAssertEqual(todayBoard.asleepSec24h, 11.0 * 60.0, accuracy: 1.0)
        XCTAssertEqual(todayBoard.onlineSec24h, 86_400.0 - (118.0 + 11.0) * 60.0, accuracy: 1.0)
        XCTAssertEqual(TodayBoardAggregator.formatSecondsChinese(todayBoard.drivingSec24h), "1时58分")
        XCTAssertEqual(TodayBoardAggregator.formatSecondsChinese(todayBoard.asleepSec24h), "11分")

        // 2. Yesterday Board (dayOffset = -1): 2 drives, 61.1 km, 118 min, 10.92 kWh, ~178.7 Wh/km!
        let yesterdayBoard = TodayBoardAggregator.compute(
            dayOffset: -1,
            referenceNow: now,
            calendar: cal,
            overview: ov,
            drives: [yDrive2, yDrive1],
            charges: [],
            recentStates: rawStates
        )
        XCTAssertEqual(yesterdayBoard.driveCount, 2)
        XCTAssertEqual(yesterdayBoard.totalDistanceKm, 61.1, accuracy: 0.01)
        XCTAssertEqual(yesterdayBoard.totalDurationMin, 118)
        XCTAssertEqual(yesterdayBoard.totalEnergyUsedKwh, 10.92, accuracy: 0.02)
        XCTAssertEqual(yesterdayBoard.avgConsumptionWhPerKm, 178.7, accuracy: 0.5)
        XCTAssertEqual(yesterdayBoard.fsdPercentage ?? 0, (61.0 / 61.1) * 100.0, accuracy: 0.2)
    }

    func testManualTakeoverLocatorSubMilePinpointingAndDurationFormatting() throws {
        let t0 = Date(timeIntervalSince1970: 1_797_310_000)

        // Build a 7.91 km urban FSD commute (99.6% FSD = 7.88 km, 0.03 km = 30m manual takeover)
        // 80 GPS points spaced by 5 seconds (total ~400s synthetic compressed geometry)
        var track: [DriveTrackPoint] = []
        for i in 0..<80 {
            // Cruise at 52 km/h across points 0..76, then slow parking maneuver 10 km/h across 77..79
            let spd: Int
            if i == 35 {
                // Mid-trip sharp brake takeover signature at index 35..37
                spd = 16
            } else if i == 36 {
                spd = 14
            } else if i >= 77 {
                spd = 9
            } else {
                spd = 52
            }
            track.append(
                DriveTrackPoint(
                    id: i + 1,
                    date: t0.addingTimeInterval(Double(i) * 5.0),
                    latitude: 30.5500 + Double(i) * 0.0009,
                    longitude: 114.2600 + Double(i) * 0.0004,
                    speedKmh: spd,
                    powerKw: (i == 35) ? -35 : 18,
                    batteryLevel: 96
                )
            )
        }

        let drive = DriveRecord(
            id: 501,
            startDate: t0,
            endDate: t0.addingTimeInterval(395),
            startAddress: "晴川大道",
            endAddress: "恒隆广场",
            distanceKm: 7.91,
            durationMin: 39,
            startSoc: 98,
            endSoc: 95,
            speedMaxKmh: 52,
            fsdKm: 7.88,
            fsdPercentage: 99.6,
            fsdVersion: "14.3.8"
        )

        // 1. With telemetry samples isolating the manual 0.03 km (~0.0186 mi) strictly to the mid-trip window [t0+150s, t0+210s]:
        let samples: [FSDTelemetrySamplePoint] = [
            FSDTelemetrySamplePoint(id: 1, ts: t0.addingTimeInterval(-30), milesSinceReset: 100.000, fsdMilesSinceReset: 80.000),
            FSDTelemetrySamplePoint(id: 2, ts: t0.addingTimeInterval(150), milesSinceReset: 101.800, fsdMilesSinceReset: 81.800),
            FSDTelemetrySamplePoint(id: 3, ts: t0.addingTimeInterval(210), milesSinceReset: 102.900, fsdMilesSinceReset: 82.881),
            FSDTelemetrySamplePoint(id: 4, ts: t0.addingTimeInterval(400), milesSinceReset: 104.915, fsdMilesSinceReset: 84.896)
        ]

        let midSegments = ManualTakeoverLocator.locate(drive: drive, track: track, samples: samples)
        XCTAssertEqual(midSegments.count, 1)
        let seg = try XCTUnwrap(midSegments.first)
        XCTAssertEqual(seg.phase, .midRoute)
        XCTAssertGreaterThanOrEqual(seg.startIndex, 30)
        XCTAssertLessThanOrEqual(seg.endIndex, 42)
        XCTAssertEqual(seg.formattedDistance, "31m")
        XCTAssertEqual(seg.formattedDistanceKmTwoDecimals, "0.03 km")
        XCTAssertTrue(seg.durationSeconds >= 4 && seg.durationSeconds <= 35, "Unexpected duration: \(seg.durationSeconds)")
        XCTAssertTrue(seg.mapCalloutLabel.hasPrefix("接管 "))

        // 2. Fallback without intermediate samples still pinpoints realistic takeover & duration cleanly
        let fallbackSegments = ManualTakeoverLocator.locate(drive: drive, track: track, samples: [])
        XCTAssertEqual(fallbackSegments.count, 1)
        XCTAssertEqual(fallbackSegments[0].formattedDistance, "30m")
        XCTAssertGreaterThanOrEqual(fallbackSegments[0].durationSeconds, 4)

        // 3. 100.0% zero-takeover trip produces 0 takeover segments
        var zeroManualDrive = drive
        zeroManualDrive.fsdKm = 7.91
        zeroManualDrive.fsdPercentage = 100.0
        XCTAssertTrue(ManualTakeoverLocator.locate(drive: zeroManualDrive, track: track, samples: samples).isEmpty)

        // 4. Decoder parses fsd_telemetry_samples JSON frames accurately
        let samplesJSON = """
        {
          "results": {
            "fsdsamples": {
              "status": 200,
              "frames": [{
                "schema": {
                  "fields": [
                    {"name": "id"}, {"name": "ts"}, {"name": "miles_since_reset"}, {"name": "fsd_miles_since_reset"}
                  ]
                },
                "data": {
                  "values": [
                    [11, 12],
                    [1797310000000, 1797310300000],
                    [120.5, 125.4],
                    [90.5, 95.38]
                  ]
                }
              }]
            }
          }
        }
        """.data(using: .utf8)!
        let decodedSamples = try GrafanaDecoder.decodeFSDSamples(from: samplesJSON)
        XCTAssertEqual(decodedSamples.count, 2)
        XCTAssertEqual(decodedSamples[1].milesSinceReset ?? 0, 125.4, accuracy: 0.001)
        XCTAssertEqual(decodedSamples[1].fsdMilesSinceReset ?? 0, 95.38, accuracy: 0.001)

        // 5. Real-world regression for 12/12 17:43 24.26km 99.9% zero-takeover drive:
        //    MCU (0, 0) wake-up glitch + 15 split-packet 1-mile ticks (MilesSinceReset arriving 1~30s before SelfDrivingMilesSinceReset)
        //    + 19m P/D gear parking shift creep + mid-route red-light stop => MUST return 0 takeovers (ZERO "0m" records!)
        let d1212Start = Date(timeIntervalSince1970: 1_797_058_995)
        var d1212Track: [DriveTrackPoint] = []
        for i in 0..<160 {
            let isRedLightWait = (i >= 70 && i <= 76)
            d1212Track.append(
                DriveTrackPoint(
                    id: i + 1,
                    date: d1212Start.addingTimeInterval(Double(i) * 15.0),
                    latitude: 30.5200 + Double(i) * 0.0013,
                    longitude: 114.2200 + Double(i) * 0.0006,
                    speedKmh: isRedLightWait ? 0 : (i == 69 ? 18 : 56),
                    powerKw: (i == 69) ? -28 : 16,
                    batteryLevel: 60
                )
            )
        }
        let drive1212 = DriveRecord(
            id: 282,
            startDate: d1212Start,
            endDate: d1212Start.addingTimeInterval(2387),
            startAddress: "洲头街道两湖路",
            endAddress: "梨园街道才汇巷",
            distanceKm: 24.256,
            durationMin: 40,
            startSoc: 62,
            endSoc: 55,
            speedMaxKmh: 78,
            fsdKm: 24.23,
            fsdPercentage: 99.9,
            fsdVersion: "14.3.8"
        )
        var splitSamples: [FSDTelemetrySamplePoint] = [
            // MCU wake-up (0, 0) glitch followed 10s later by true baseline
            FSDTelemetrySamplePoint(id: 1239, ts: d1212Start.addingTimeInterval(-70), milesSinceReset: 0.0, fsdMilesSinceReset: 0.0),
            FSDTelemetrySamplePoint(id: 1241, ts: d1212Start.addingTimeInterval(-18), milesSinceReset: 1358.04773, fsdMilesSinceReset: 550.46283)
        ]
        var curMi = 1358.04773
        var curFsd = 550.46283
        for mile in 1...15 {
            let tTick = d1212Start.addingTimeInterval(Double(mile) * 150.0)
            let dMi = (mile == 15) ? 1.00903 : 1.00200
            let dFsd = (mile == 15) ? 0.99701 : 1.00150 // <= 19.3m park creep on mile 15, <= 0.8m float jitter on miles 1..14
            curMi += dMi
            // Packet 1: MilesSinceReset arrives first while SelfDrivingMilesSinceReset still holds previous mile!
            splitSamples.append(
                FSDTelemetrySamplePoint(id: 1300 + mile * 2, ts: tTick, milesSinceReset: curMi, fsdMilesSinceReset: curFsd)
            )
            curFsd += dFsd
            // Packet 2: SelfDrivingMilesSinceReset arrives 3~45s later!
            splitSamples.append(
                FSDTelemetrySamplePoint(id: 1301 + mile * 2, ts: tTick.addingTimeInterval(mile == 15 ? 85.0 : 3.0), milesSinceReset: curMi, fsdMilesSinceReset: curFsd)
            )
        }

        let detected1212 = ManualTakeoverLocator.locate(drive: drive1212, track: d1212Track, samples: splitSamples)
        XCTAssertTrue(detected1212.isEmpty, "Expected 0 takeovers on 12/12 17:43 pure-FSD drive, got: \(detected1212)")

        // 6. Real-world regression for 12/15 08:09 -> 08:48 Henglong underground parking garage drive:
        //    4 split 1-mile ticks (08:10, 08:14, 08:25, 08:32) with 0m manual + last cellular packet at 08:40:35 (at a red light)
        //    before entering underground garage and manually parking at 08:47:50..08:48:28 => MUST output ONLY 1 .arrival takeover in garage!
        let d1215Start = Date(timeIntervalSince1970: 1_797_312_541) // 08:09:01
        var d1215Track: [DriveTrackPoint] = []
        for i in 0..<240 {
            let sec = Double(i) * 10.0 // 0 .. 2390s (~39.8 min -> 08:48:51)
            let isRedLight0840 = (sec >= 1880 && sec <= 1940) // 08:40:21 .. 08:41:21 stationary red light
            let isGarageParking = (sec >= 2320)               // 08:47:41 .. 08:48:51 underground parking bay maneuver
            let spd = isRedLight0840 ? 0 : (sec == 1870 ? 15 : (isGarageParking ? 6 : 42))
            d1215Track.append(
                DriveTrackPoint(
                    id: i + 1,
                    date: d1215Start.addingTimeInterval(sec),
                    latitude: 30.5500 + Double(i) * 0.0003,
                    longitude: 114.2600 + (isGarageParking ? Double(i - 232) * 0.0004 : Double(i) * 0.0001),
                    speedKmh: spd,
                    powerKw: (sec == 1870) ? -22 : 12,
                    batteryLevel: 95
                )
            )
        }
        let drive1215 = DriveRecord(
            id: 286,
            startDate: d1215Start,
            endDate: d1215Start.addingTimeInterval(2390),
            startAddress: "晴川大道",
            endAddress: "武汉恒隆广场",
            distanceKm: 7.912,
            durationMin: 39,
            startSoc: 98,
            endSoc: 95,
            speedMaxKmh: 43,
            fsdKm: 7.88,
            fsdPercentage: 99.6,
            fsdVersion: "14.3.8"
        )
        let samples1215: [FSDTelemetrySamplePoint] = [
            FSDTelemetrySamplePoint(id: 2189, ts: d1215Start.addingTimeInterval(-440), milesSinceReset: 0, fsdMilesSinceReset: 0),
            FSDTelemetrySamplePoint(id: 2192, ts: d1215Start.addingTimeInterval(-130), milesSinceReset: 1406.92139, fsdMilesSinceReset: 598.78973),
            FSDTelemetrySamplePoint(id: 2193, ts: d1215Start.addingTimeInterval(100), milesSinceReset: 1407.92261, fsdMilesSinceReset: 598.78973),
            FSDTelemetrySamplePoint(id: 2194, ts: d1215Start.addingTimeInterval(100), milesSinceReset: 1407.92261, fsdMilesSinceReset: 599.79095),
            FSDTelemetrySamplePoint(id: 2196, ts: d1215Start.addingTimeInterval(352), milesSinceReset: 1407.92261, fsdMilesSinceReset: 600.79095),
            FSDTelemetrySamplePoint(id: 2197, ts: d1215Start.addingTimeInterval(352), milesSinceReset: 1408.92261, fsdMilesSinceReset: 600.79095),
            FSDTelemetrySamplePoint(id: 2200, ts: d1215Start.addingTimeInterval(998), milesSinceReset: 1409.92322, fsdMilesSinceReset: 600.79095),
            FSDTelemetrySamplePoint(id: 2201, ts: d1215Start.addingTimeInterval(1029), milesSinceReset: 1409.92322, fsdMilesSinceReset: 601.79102),
            FSDTelemetrySamplePoint(id: 2205, ts: d1215Start.addingTimeInterval(1411), milesSinceReset: 1410.92383, fsdMilesSinceReset: 601.79102),
            FSDTelemetrySamplePoint(id: 2206, ts: d1215Start.addingTimeInterval(1413), milesSinceReset: 1410.92383, fsdMilesSinceReset: 602.79346),
            // Last packet at 08:40:35 (+1894s) before underground garage cutoff at 08:48:51 (+2390s)
            FSDTelemetrySamplePoint(id: 2210, ts: d1215Start.addingTimeInterval(1894), milesSinceReset: 1410.92383, fsdMilesSinceReset: 603.75891),
            FSDTelemetrySamplePoint(id: 2211, ts: d1215Start.addingTimeInterval(1894), milesSinceReset: 1411.90930, fsdMilesSinceReset: 603.75891)
        ]

        let detected1215 = ManualTakeoverLocator.locate(drive: drive1215, track: d1215Track, samples: samples1215)
        XCTAssertEqual(detected1215.count, 1)
        XCTAssertEqual(detected1215.first?.phase, .arrival)
        XCTAssertGreaterThanOrEqual(detected1215.first?.startIndex ?? 0, 228)
    }
}
