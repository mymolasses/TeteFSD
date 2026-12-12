import Foundation

public enum FSDAnalyticsPeriod: String, CaseIterable, Identifiable, Sendable {
    case daily = "daily"
    case monthly = "monthly"
    case yearly = "yearly"
    case allTime = "allTime"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .daily: return "每日"
        case .monthly: return "每月"
        case .yearly: return "每年"
        case .allTime: return "全量"
        }
    }
}

public struct FSDPeriodBucket: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let shortLabel: String
    public let periodStart: Date
    public let totalDrives: Int
    public let trackedDrives: Int
    public let totalDistanceKm: Double
    public let trackedDistanceKm: Double
    public let fsdKm: Double
    public let durationMin: Int
    public let drives: [DriveRecord]

    public init(
        id: String,
        title: String,
        shortLabel: String,
        periodStart: Date,
        totalDrives: Int,
        trackedDrives: Int,
        totalDistanceKm: Double,
        trackedDistanceKm: Double,
        fsdKm: Double,
        durationMin: Int,
        drives: [DriveRecord] = []
    ) {
        self.id = id
        self.title = title
        self.shortLabel = shortLabel
        self.periodStart = periodStart
        self.totalDrives = totalDrives
        self.trackedDrives = trackedDrives
        self.totalDistanceKm = totalDistanceKm
        self.trackedDistanceKm = trackedDistanceKm
        self.fsdKm = fsdKm
        self.durationMin = durationMin
        self.drives = drives
    }

    public var manualKm: Double {
        max(0, trackedDistanceKm - fsdKm)
    }

    public var untrackedKm: Double {
        max(0, totalDistanceKm - trackedDistanceKm)
    }

    public var nonFsdKm: Double {
        max(0, totalDistanceKm - fsdKm)
    }

    public var fsdPercentage: Double? {
        guard trackedDistanceKm > 0 else { return nil }
        return min(100.0, max(0.0, fsdKm / trackedDistanceKm * 100.0))
    }

    public var overallFsdSharePercentage: Double {
        guard totalDistanceKm > 0 else { return 0 }
        return min(100.0, max(0.0, fsdKm / totalDistanceKm * 100.0))
    }
}

public enum FSDAnalyticsAggregator {
    public static func parseActivationDate(
        _ dateString: String?,
        timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
    ) -> Date? {
        guard let raw = dateString?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = timeZone
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt.date(from: raw)
    }

    public static func filterPostActivationDrives(
        _ drives: [DriveRecord],
        activatedAt: Date?
    ) -> (active: [DriveRecord], excludedCount: Int, excludedKm: Double) {
        guard let activatedAt else {
            return (drives, 0, 0)
        }
        var active: [DriveRecord] = []
        var excludedCount = 0
        var excludedKm = 0.0
        for drv in drives {
            if drv.fsdEra(activatedAt: activatedAt) == .preFSD {
                excludedCount += 1
                excludedKm += drv.distanceKm
            } else {
                active.append(drv)
            }
        }
        return (active, excludedCount, excludedKm)
    }

    public static func buckets(
        for drives: [DriveRecord],
        period: FSDAnalyticsPeriod,
        calendar: Calendar = .current
    ) -> [FSDPeriodBucket] {
        guard !drives.isEmpty else { return [] }
        if period == .allTime {
            return [allTimeBucket(for: drives, fallbackSummary: nil)]
        }

        struct GroupKey: Hashable {
            let year: Int
            let month: Int
            let day: Int
        }

        var grouped: [GroupKey: [DriveRecord]] = [:]
        for drv in drives {
            let comps = calendar.dateComponents([.year, .month, .day], from: drv.startDate)
            let y = comps.year ?? 1970
            let m = comps.month ?? 1
            let d = comps.day ?? 1
            let key: GroupKey
            switch period {
            case .daily:
                key = GroupKey(year: y, month: m, day: d)
            case .monthly:
                key = GroupKey(year: y, month: m, day: 1)
            case .yearly, .allTime:
                key = GroupKey(year: y, month: 1, day: 1)
            }
            grouped[key, default: []].append(drv)
        }

        let result: [FSDPeriodBucket] = grouped.map { key, items in
            let sortedDrives = items.sorted { $0.startDate > $1.startDate }
            let start = calendar.date(from: DateComponents(year: key.year, month: key.month, day: key.day)) ?? sortedDrives[0].startDate

            let id: String
            let title: String
            let shortLabel: String
            switch period {
            case .daily:
                id = String(format: "%04d-%02d-%02d", key.year, key.month, key.day)
                title = String(format: "%d年%d月%d日", key.year, key.month, key.day)
                shortLabel = String(format: "%02d/%02d", key.month, key.day)
            case .monthly:
                id = String(format: "%04d-%02d", key.year, key.month)
                title = String(format: "%d年%d月", key.year, key.month)
                shortLabel = String(format: "%02d/%02d", key.year % 100, key.month)
            case .yearly, .allTime:
                id = String(format: "%04d", key.year)
                title = String(format: "%d年", key.year)
                shortLabel = String(format: "%d", key.year)
            }

            return summarize(
                id: id,
                title: title,
                shortLabel: shortLabel,
                periodStart: start,
                drives: sortedDrives
            )
        }

        return result.sorted { $0.periodStart > $1.periodStart }
    }

    public static func allTimeBucket(
        for drives: [DriveRecord],
        fallbackSummary: FSDSummary? = nil
    ) -> FSDPeriodBucket {
        let sortedDrives = drives.sorted { $0.startDate > $1.startDate }
        let earliest = sortedDrives.last?.startDate ?? Date()
        let base = summarize(
            id: "all",
            title: "全量累计",
            shortLabel: "全量",
            periodStart: earliest,
            drives: sortedDrives
        )

        guard let sum = fallbackSummary,
              (sum.trackedDrives > base.trackedDrives || sum.fsdKm > base.fsdKm + 0.01) else {
            return base
        }

        let mergedTrackedDrives = max(base.trackedDrives, sum.trackedDrives)
        let mergedTrackedKm = max(base.trackedDistanceKm, sum.totalKm)
        let mergedFsdKm = max(base.fsdKm, sum.fsdKm)
        let mergedTotalKm = max(base.totalDistanceKm, mergedTrackedKm)
        let mergedTotalDrives = max(base.totalDrives, mergedTrackedDrives)

        return FSDPeriodBucket(
            id: "all",
            title: "全量累计",
            shortLabel: "全量",
            periodStart: earliest,
            totalDrives: mergedTotalDrives,
            trackedDrives: mergedTrackedDrives,
            totalDistanceKm: mergedTotalKm,
            trackedDistanceKm: mergedTrackedKm,
            fsdKm: mergedFsdKm,
            durationMin: base.durationMin,
            drives: sortedDrives
        )
    }

    public static func chartItems(
        from newestFirstBuckets: [FSDPeriodBucket],
        period: FSDAnalyticsPeriod,
        maxCount: Int = 30,
        calendar: Calendar = .current
    ) -> [FSDChartItem] {
        let chronological = Array(newestFirstBuckets.prefix(maxCount).reversed())
        guard !chronological.isEmpty else { return [] }

        let years = Set(chronological.map { calendar.component(.year, from: $0.periodStart) })
        let spansMultipleYears = years.count > 1

        var previousYear: Int?
        var items: [FSDChartItem] = []
        items.reserveCapacity(chronological.count)

        for bucket in chronological {
            let comps = calendar.dateComponents([.year, .month, .day], from: bucket.periodStart)
            let y = comps.year ?? 1970
            let m = comps.month ?? 1
            let d = comps.day ?? 1

            let primary: String
            let secondary: String?

            switch period {
            case .daily:
                primary = String(format: "%02d/%02d", m, d)
                if spansMultipleYears && previousYear != y {
                    secondary = "\(y)"
                } else {
                    secondary = nil
                }
            case .monthly, .allTime:
                primary = "\(m)月"
                if previousYear != y {
                    secondary = "\(y)"
                } else {
                    secondary = nil
                }
            case .yearly:
                primary = "\(y)"
                secondary = nil
            }

            previousYear = y
            items.append(
                FSDChartItem(
                    id: bucket.id,
                    primaryLabel: primary,
                    secondaryLabel: secondary,
                    fsdKm: bucket.fsdKm,
                    otherKm: bucket.nonFsdKm,
                    totalKm: bucket.totalDistanceKm,
                    fsdPercentage: bucket.fsdPercentage
                )
            )
        }

        return items
    }

    private static func summarize(
        id: String,
        title: String,
        shortLabel: String,
        periodStart: Date,
        drives: [DriveRecord]
    ) -> FSDPeriodBucket {
        var totalKm = 0.0
        var trackedKm = 0.0
        var fsdKm = 0.0
        var trackedCount = 0
        var totalDuration = 0

        for drv in drives {
            totalKm += drv.distanceKm
            totalDuration += drv.durationMin
            if let fKm = drv.fsdKm {
                trackedCount += 1
                trackedKm += drv.distanceKm
                fsdKm += min(drv.distanceKm, max(0, fKm))
            }
        }

        return FSDPeriodBucket(
            id: id,
            title: title,
            shortLabel: shortLabel,
            periodStart: periodStart,
            totalDrives: drives.count,
            trackedDrives: trackedCount,
            totalDistanceKm: totalKm,
            trackedDistanceKm: trackedKm,
            fsdKm: fsdKm,
            durationMin: totalDuration,
            drives: drives
        )
    }
}

public struct FSDChartItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let primaryLabel: String
    public let secondaryLabel: String?
    public let fsdKm: Double
    public let otherKm: Double
    public let totalKm: Double
    public let fsdPercentage: Double?

    public init(
        id: String,
        primaryLabel: String,
        secondaryLabel: String?,
        fsdKm: Double,
        otherKm: Double,
        totalKm: Double,
        fsdPercentage: Double?
    ) {
        self.id = id
        self.primaryLabel = primaryLabel
        self.secondaryLabel = secondaryLabel
        self.fsdKm = fsdKm
        self.otherKm = otherKm
        self.totalKm = totalKm
        self.fsdPercentage = fsdPercentage
    }
}

// MARK: - Multi-Trip Date/Time Window & Aggregated FSD Collection Engine

public enum MultiDriveQuickRange: String, CaseIterable, Identifiable, Sendable {
    case daily = "daily"
    case last7Days = "last7Days"
    case last30Days = "last30Days"
    case thisMonth = "thisMonth"
    case custom = "custom"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .daily: return "每日"
        case .last7Days: return "近七天"
        case .last30Days: return "近一月"
        case .thisMonth: return "当月"
        case .custom: return "自定义"
        }
    }

    public static var quickPresetCases: [MultiDriveQuickRange] {
        [.daily, .last7Days, .last30Days, .thisMonth]
    }

    /// Resolves exact inclusive `[startDate, endDate]` bounds for a quick preset.
    public func resolveWindow(
        referenceNow: Date = Date(),
        dailyAnchor: Date? = nil,
        calendar: Calendar = .current
    ) -> (start: Date, end: Date) {
        let nowDayStart = calendar.startOfDay(for: referenceNow)
        let nowDayEnd = calendar.date(byAdding: DateComponents(day: 1, second: -1), to: nowDayStart) ?? referenceNow

        switch self {
        case .daily:
            let anchor = dailyAnchor ?? referenceNow
            let dayStart = calendar.startOfDay(for: anchor)
            let dayEnd = calendar.date(byAdding: DateComponents(day: 1, second: -1), to: dayStart) ?? anchor
            return (dayStart, dayEnd)
        case .last7Days:
            let start = calendar.date(byAdding: .day, value: -6, to: nowDayStart) ?? nowDayStart
            return (start, nowDayEnd)
        case .last30Days:
            let start = calendar.date(byAdding: .day, value: -29, to: nowDayStart) ?? nowDayStart
            return (start, nowDayEnd)
        case .thisMonth:
            let comps = calendar.dateComponents([.year, .month], from: referenceNow)
            let monthStart = calendar.date(from: DateComponents(year: comps.year, month: comps.month, day: 1, hour: 0, minute: 0, second: 0)) ?? nowDayStart
            return (monthStart, nowDayEnd)
        case .custom:
            return (nowDayStart, nowDayEnd)
        }
    }
}

public enum MultiDriveScopeFilter: String, CaseIterable, Identifiable, Sendable {
    case postActivation = "postActivation"
    case fsdTrackedOnly = "fsdTrackedOnly"
    case allInRange = "allInRange"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .postActivation: return "开通FSD后"
        case .fsdTrackedOnly: return "仅含FSD遥测"
        case .allInRange: return "区间全部"
        }
    }
}

public struct MultiDriveCollectionSummary: Equatable, Sendable {
    public let startDate: Date
    public let endDate: Date
    public let matchedDrives: [DriveRecord]
    public let totalDrives: Int
    public let trackedDrives: Int
    public let highFsdDrivesCount: Int
    public let totalDistanceKm: Double
    public let trackedDistanceKm: Double
    public let fsdKm: Double
    public let manualKm: Double
    public let untrackedKm: Double
    public let fsdPercentage: Double?
    public let overallFsdSharePercentage: Double
    public let totalDurationMin: Int
    public let avgSpeedKmh: Double
    public let maxSpeedKmh: Int
    public let estimatedEnergyKwh: Double
    public let avgWhPerKm: Double
    public let totalSocConsumed: Int
    public let totalConsumedRatedRangeKm: Double
    public let rangeAchievementPct: Double?
    public let totalAscentMeters: Int
    public let totalDescentMeters: Int
    public let avgOutsideTempC: Double?
    public let longestDriveKm: Double
    public let highestSingleFsdKm: Double
    public let activeDaysCount: Int
    public let avgDailyKm: Double
    public let fsdVersions: [String]
}

extension FSDAnalyticsAggregator {
    /// Filters and aggregates all drives inside `[startDate ... endDate]` into a unified FSD, energy, speed, elevation, and route summary collection.
    public static func summarizeMultiDriveRange(
        drives: [DriveRecord],
        startDate rawStart: Date,
        endDate rawEnd: Date,
        scope: MultiDriveScopeFilter = .postActivation,
        activatedAt: Date? = nil,
        baselineEfficiencyWhPerKm: Double? = nil,
        calendar: Calendar = .current
    ) -> MultiDriveCollectionSummary {
        let lower = min(rawStart, rawEnd)
        let upper = max(rawStart, rawEnd)
        let effBase = (baselineEfficiencyWhPerKm ?? 148.0) > 50 ? (baselineEfficiencyWhPerKm ?? 148.0) : 148.0

        let matched = drives.filter { drv in
            guard drv.startDate >= lower && drv.startDate <= upper else { return false }
            switch scope {
            case .postActivation:
                if let activatedAt, drv.fsdEra(activatedAt: activatedAt) == .preFSD {
                    return false
                }
                return true
            case .fsdTrackedOnly:
                return drv.fsdPercentage != nil
            case .allInRange:
                return true
            }
        }
        .sorted { $0.startDate > $1.startDate }

        var totalKm = 0.0
        var trackedKm = 0.0
        var fsdKm = 0.0
        var trackedCount = 0
        var highFsdCount = 0
        var totalDurMin = 0
        var totalElapsedHours = 0.0
        var maxSpd = 0
        var totalEnergyKwh = 0.0
        var totalSocDelta = 0
        var consumedRangeSum = 0.0
        var rangeValidDistanceSum = 0.0
        var ascentSum = 0
        var descentSum = 0
        var tempWeightedSum = 0.0
        var tempWeightTotal = 0.0
        var longestKm = 0.0
        var maxSingleFsdKm = 0.0
        var activeDayKeys = Set<String>()
        var versionSet = Set<String>()
        var orderedVersions: [String] = []

        for d in matched {
            totalKm += d.distanceKm
            totalDurMin += d.durationMin
            longestKm = max(longestKm, d.distanceKm)
            maxSpd = max(maxSpd, d.speedMaxKmh ?? 0)

            let drvHours: Double = {
                if let end = d.endDate {
                    let sec = end.timeIntervalSince(d.startDate)
                    if sec > 20 { return sec / 3600.0 }
                }
                return Double(max(0, d.durationMin)) / 60.0
            }()
            totalElapsedHours += drvHours

            if let fKm = d.fsdKm {
                let clampedFsd = min(d.distanceKm, max(0, fKm))
                trackedCount += 1
                trackedKm += d.distanceKm
                fsdKm += clampedFsd
                maxSingleFsdKm = max(maxSingleFsdKm, clampedFsd)
            }
            if let pct = d.fsdPercentage, pct >= 90.0 {
                highFsdCount += 1
            }

            if let s = d.startSoc, let e = d.endSoc, s > e {
                totalSocDelta += (s - e)
            }

            if let sr = d.startRatedRangeKm, let er = d.endRatedRangeKm, sr > er + 0.05 {
                let cr = sr - er
                consumedRangeSum += cr
                rangeValidDistanceSum += d.distanceKm
                totalEnergyKwh += (cr * effBase) / 1000.0
            } else {
                totalEnergyKwh += (d.distanceKm * effBase) / 1000.0
            }

            ascentSum += max(0, d.ascentMeters ?? 0)
            descentSum += max(0, d.descentMeters ?? 0)

            if let t = d.outsideTempAvg {
                let w = max(0.5, d.distanceKm)
                tempWeightedSum += t * w
                tempWeightTotal += w
            }

            let c = calendar.dateComponents([.year, .month, .day], from: d.startDate)
            activeDayKeys.insert("\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)")

            if let badge = d.formattedFSDVersionBadge, !versionSet.contains(badge) {
                versionSet.insert(badge)
                orderedVersions.append(badge)
            }
        }

        let manualKm = max(0, trackedKm - fsdKm)
        let untrackedKm = max(0, totalKm - trackedKm)
        let fsdPct: Double? = trackedKm > 0.01 ? min(100.0, max(0.0, (fsdKm / trackedKm) * 100.0)) : nil
        let overallShare = totalKm > 0.01 ? min(100.0, max(0.0, (fsdKm / totalKm) * 100.0)) : 0.0
        let avgSpeed = totalElapsedHours > 0.02 ? (totalKm / totalElapsedHours) : 0.0
        let avgWhPerKm = totalKm > 0.05 ? (totalEnergyKwh * 1000.0 / totalKm) : 0.0
        let rangeAch: Double? = (consumedRangeSum >= 0.8 && rangeValidDistanceSum >= 0.5)
            ? min(199.0, max(10.0, (rangeValidDistanceSum / consumedRangeSum) * 100.0))
            : nil
        let avgTemp: Double? = tempWeightTotal > 0 ? (tempWeightedSum / tempWeightTotal) : nil
        let activeDays = activeDayKeys.count
        let avgDaily = activeDays > 0 ? (totalKm / Double(activeDays)) : 0.0

        return MultiDriveCollectionSummary(
            startDate: lower,
            endDate: upper,
            matchedDrives: matched,
            totalDrives: matched.count,
            trackedDrives: trackedCount,
            highFsdDrivesCount: highFsdCount,
            totalDistanceKm: totalKm,
            trackedDistanceKm: trackedKm,
            fsdKm: fsdKm,
            manualKm: manualKm,
            untrackedKm: untrackedKm,
            fsdPercentage: fsdPct,
            overallFsdSharePercentage: overallShare,
            totalDurationMin: totalDurMin,
            avgSpeedKmh: avgSpeed,
            maxSpeedKmh: maxSpd,
            estimatedEnergyKwh: totalEnergyKwh,
            avgWhPerKm: avgWhPerKm,
            totalSocConsumed: totalSocDelta,
            totalConsumedRatedRangeKm: consumedRangeSum,
            rangeAchievementPct: rangeAch,
            totalAscentMeters: ascentSum,
            totalDescentMeters: descentSum,
            avgOutsideTempC: avgTemp,
            longestDriveKm: longestKm,
            highestSingleFsdKm: maxSingleFsdKm,
            activeDaysCount: activeDays,
            avgDailyKm: avgDaily,
            fsdVersions: orderedVersions
        )
    }
}
