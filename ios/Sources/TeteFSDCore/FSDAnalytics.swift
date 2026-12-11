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
