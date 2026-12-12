import Foundation

// MARK: - 1. Historical Vehicle Firmware & FSD Version Watermark Resolver

public enum TeslaFirmwareFSDMapper {
    /// Cleanly strips any trailing build hash (e.g. "2026.26.200.11 8a2f1c" -> "2026.26.200.11").
    public static func cleanFirmwareToken(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let token = String(trimmed.split(whereSeparator: { $0.isWhitespace }).first ?? Substring(trimmed))
        return token.isEmpty ? nil : token
    }

    /// Maps China & Global Tesla firmware branches to their bundled FSD Supervised software version.
    public static func fsdVersion(forFirmware rawFirmware: String?) -> String? {
        guard let fw = cleanFirmwareToken(rawFirmware) else { return nil }

        let exactMap: [String: String] = [
            "2026.26.200.11": "14.3.8",
            "2026.26.200.10": "14.3.7",
            "2026.26.200.8": "14.3.5",
            "2026.26.100.1": "14.2.1",
            "2024.45.32.20": "13.2.8",
            "2024.45.32.15": "13.2.7",
            "2024.45.32.10": "13.2.6",
            "2024.45.32.5": "13.2.4",
            "2024.45.25.15": "13.2.2",
            "2024.45.25.10": "13.2.1",
            "2024.44.25.5": "12.5.6.4",
            "2024.33.40": "12.5.6.3"
        ]
        if let exact = exactMap[fw] { return exact }

        let prefixMap: [(prefix: String, fsd: String)] = [
            ("2026.26.200.", "14.3.8"),
            ("2026.26.100.", "14.2"),
            ("2026.20.200.", "14.1"),
            ("2026.12.200.", "13.3"),
            ("2025.44.", "14.1"),
            ("2025.38.", "14.0"),
            ("2025.26.", "13.3"),
            ("2025.14.", "13.2.9"),
            ("2025.8.", "13.2.8"),
            ("2025.2.", "13.2.8"),
            ("2024.45.32.", "13.2.7"),
            ("2024.45.25.", "13.2.2"),
            ("2024.44.25.", "12.5.6"),
            ("2024.38.", "12.5.4"),
            ("2024.33.", "12.5.6")
        ]
        for item in prefixMap where fw.hasPrefix(item.prefix) {
            return item.fsd
        }
        return nil
    }

    /// Parses recording Date from a TeslaCam clip ID or filename (e.g. "2026-12-06_12-59-32-front.mp4" or "2026-12-06_12-59-32").
    public static func parseDashcamTimestamp(_ text: String, timeZone: TimeZone = .current) -> Date? {
        let pattern = #"(\d{4}-\d{2}-\d{2})_(\d{2}-\d{2}-\d{2})"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges == 3,
              let r1 = Range(match.range(at: 1), in: text),
              let r2 = Range(match.range(at: 2), in: text) else {
            return nil
        }
        let stamp = "\(text[r1])_\(text[r2])"
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = timeZone
        df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return df.date(from: stamp)
    }

    /// Ultra-fast allocation-light formatter producing "YYYY-MM-DD HH:mm:ss" for frame-by-frame live video HUD & export rendering.
    public static func formatRecordingTimestamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d-%02d-%02d %02d:%02d:%02d",
            c.year ?? 2026,
            c.month ?? 1,
            c.day ?? 1,
            c.hour ?? 0,
            c.minute ?? 0,
            c.second ?? 0
        )
    }

    public static func formatFSDBadge(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if trimmed.hasPrefix("202") {
            if let mapped = fsdVersion(forFirmware: trimmed) {
                return "FSD v\(mapped)"
            }
            return nil
        }
        if trimmed.lowercased().hasPrefix("fsd") { return trimmed }
        if trimmed.lowercased().hasPrefix("v") { return "FSD \(trimmed)" }
        return "FSD v\(trimmed)"
    }

    /// Resolves the exact vehicle firmware & FSD version active at `clipDate` for video watermark rendering, supporting custom field combinations.
    public static func resolveVideoWatermark(
        clipDate: Date?,
        mp4SoftwareTag: String? = nil,
        updates: [FirmwareUpdateRecord],
        drives: [DriveRecord],
        fallbackFirmware: String?,
        fallbackFSD: String?,
        fsdActivatedAt: Date?,
        carName: String? = nil,
        includeCarName: Bool = true,
        includeFirmware: Bool = true,
        includeFSD: Bool = true
    ) -> String {
        let sortedUpdates = updates.sorted { $0.startDate > $1.startDate }

        // 1. Resolve vehicle firmware active at clipDate
        var resolvedFirmware: String? = cleanFirmwareToken(mp4SoftwareTag)
        if resolvedFirmware == nil, let dt = clipDate {
            // Allow 12-hour grace window in case update finished same day
            if let matchedUpdate = sortedUpdates.first(where: { $0.startDate <= dt.addingTimeInterval(300) }) {
                resolvedFirmware = cleanFirmwareToken(matchedUpdate.version)
            }
        }
        if resolvedFirmware == nil {
            resolvedFirmware = cleanFirmwareToken(sortedUpdates.first?.version) ?? cleanFirmwareToken(fallbackFirmware)
        }

        // 2. Check if clip was recorded before FSD activation date
        let isBeforeFSDActivation: Bool = {
            if let dt = clipDate, let act = fsdActivatedAt {
                return dt < act
            }
            return false
        }()

        // 3. Resolve FSD version active at clipDate
        var resolvedFSDBadge: String?
        if !isBeforeFSDActivation {
            if let dt = clipDate {
                // Match drive overlapping clipDate (±15 min window for dashcam ring buffer)
                if let matchedDrive = drives.first(where: { d in
                    let start = d.startDate.addingTimeInterval(-900)
                    let end = (d.endDate ?? d.startDate.addingTimeInterval(Double(max(1, d.durationMin)) * 60.0)).addingTimeInterval(900)
                    return dt >= start && dt <= end && (d.fsdVersion?.isEmpty == false)
                }) {
                    resolvedFSDBadge = formatFSDBadge(matchedDrive.fsdVersion)
                }
            }
            if resolvedFSDBadge == nil, let fw = resolvedFirmware, let mapped = fsdVersion(forFirmware: fw) {
                resolvedFSDBadge = "FSD v\(mapped)"
            }
            if resolvedFSDBadge == nil && clipDate == nil {
                resolvedFSDBadge = formatFSDBadge(fallbackFSD)
            }
            if resolvedFSDBadge == nil, let dt = clipDate, let latestUpd = sortedUpdates.first, dt >= latestUpd.startDate {
                resolvedFSDBadge = formatFSDBadge(fallbackFSD)
            }
        }

        var parts: [String] = []
        if includeCarName, let name = carName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            parts.append(name)
        }
        if includeFirmware, let fw = resolvedFirmware {
            parts.append("车机 \(fw)")
        }
        if includeFSD, let fsd = resolvedFSDBadge {
            parts.append(fsd)
        }

        if parts.isEmpty {
            if let name = carName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, includeCarName {
                return name
            }
            if let fw = resolvedFirmware {
                return "车机 \(fw)"
            }
            if let fb = formatFSDBadge(fallbackFSD) {
                return fb
            }
            return "Tesla Dashcam SEI"
        }
        return parts.joined(separator: "  ·  ")
    }
}

// MARK: - 2. Rich 18-Metric Drive Telemetry Statistics Engine

public struct DriveDeepStats: Equatable, Sendable {
    public let avgSpeedKmh: Double
    public let maxSpeedKmh: Int
    public let maxSpeedPoint: DriveTrackPoint?
    public let energyConsumedKwh: Double
    public let energyRegenKwh: Double
    public let netWhPerKm: Double
    public let maxPowerKw: Int
    public let minPowerKw: Int
    public let hardAccelCount: Int
    public let hardBrakeCount: Int
    public let drivingScore: Int
    public let ascentMeters: Int
    public let descentMeters: Int
    public let startRatedRangeKm: Double?
    public let endRatedRangeKm: Double?
    public let consumedRangeKm: Double?
    public let rangeAchievementPct: Double?
    public let outsideTempC: Double?
    public let insideTempC: Double?
}

public enum DriveDeepStatsCalculator {
    public static func compute(
        drive: DriveRecord,
        track: [DriveTrackPoint],
        baselineEfficiencyWhPerKm: Double? = nil
    ) -> DriveDeepStats {
        let elapsedHours: Double = {
            if let end = drive.endDate {
                let sec = end.timeIntervalSince(drive.startDate)
                if sec > 20 { return sec / 3600.0 }
            }
            return max(1.0 / 60.0, Double(max(1, drive.durationMin)) / 60.0)
        }()
        let avgSpeed = drive.distanceKm > 0 ? (drive.distanceKm / elapsedHours) : 0.0

        let peakPoint = track.max(by: { $0.speedKmh < $1.speedKmh })
        let maxSpd = max(drive.speedMaxKmh ?? 0, peakPoint?.speedKmh ?? 0)

        let trackMaxP = track.map(\.powerKw).max() ?? 0
        let trackMinP = track.map(\.powerKw).min() ?? 0
        let maxPower = max(drive.powerMaxKw ?? 0, trackMaxP)
        let minPower = min(drive.powerMinKw ?? 0, trackMinP)

        // Integrate positive output energy & negative regenerative energy across track samples
        var driveEnergyKwh = 0.0
        var regenEnergyKwh = 0.0
        var hardAccels = 0
        var hardBrakes = 0
        var lastAccelEventTime: TimeInterval = -999
        var lastBrakeEventTime: TimeInterval = -999
        var trackAscent = 0.0
        var trackDescent = 0.0
        var prevSmoothedElev: Double?

        if track.count >= 2 {
            for i in 1..<track.count {
                let p0 = track[i - 1]
                let p1 = track[i]
                let dt = p1.date.timeIntervalSince(p0.date)
                if dt > 0.2 && dt <= 45.0 {
                    let avgP = 0.5 * Double(p0.powerKw + p1.powerKw)
                    if avgP >= 0 {
                        driveEnergyKwh += (avgP * dt) / 3600.0
                    } else {
                        regenEnergyKwh += (-avgP * dt) / 3600.0
                    }

                    // Acceleration in m/s^2
                    if dt <= 8.0 {
                        let dvMps = Double(p1.speedKmh - p0.speedKmh) / 3.6
                        let accelMps2 = dvMps / dt
                        let tNow = p1.date.timeIntervalSince1970
                        if accelMps2 >= 2.45 && (tNow - lastAccelEventTime) >= 4.0 {
                            hardAccels += 1
                            lastAccelEventTime = tNow
                        } else if accelMps2 <= -2.65 && (tNow - lastBrakeEventTime) >= 4.0 {
                            hardBrakes += 1
                            lastBrakeEventTime = tNow
                        }
                    }
                }

                if let elev = p1.elevationMeters {
                    let e = Double(elev)
                    if let prev = prevSmoothedElev {
                        let diff = e - prev
                        // 1.5m deadband filters GPS altitude jitter
                        if abs(diff) >= 1.5 {
                            if diff > 0 { trackAscent += diff } else { trackDescent += (-diff) }
                            prevSmoothedElev = e
                        }
                    } else {
                        prevSmoothedElev = e
                    }
                }
            }
        }

        let startRange = drive.startRatedRangeKm ?? track.first?.ratedRangeKm
        let endRange = drive.endRatedRangeKm ?? track.last?.ratedRangeKm
        let consumedRange: Double? = {
            if let s = startRange, let e = endRange {
                return max(0.0, s - e)
            }
            return nil
        }()

        let effBase = baselineEfficiencyWhPerKm ?? 148.0
        let netConsumedKwh: Double = {
            let integratedNet = max(0.0, driveEnergyKwh - regenEnergyKwh)
            if integratedNet > 0.03 {
                return integratedNet
            }
            if let cr = consumedRange, cr > 0.05 {
                return (cr * effBase) / 1000.0
            }
            return (drive.distanceKm * effBase) / 1000.0
        }()

        let whPerKm = drive.distanceKm > 0.05 ? (netConsumedKwh * 1000.0 / drive.distanceKm) : 0.0
        let rangeAchievement: Double? = {
            guard let cr = consumedRange, cr >= 0.4, drive.distanceKm >= 0.3 else { return nil }
            return min(199.0, max(10.0, (drive.distanceKm / cr) * 100.0))
        }()

        let ascent = drive.ascentMeters ?? Int(trackAscent.rounded())
        let descent = drive.descentMeters ?? Int(trackDescent.rounded())

        let trackTemps = track.compactMap(\.outsideTemp)
        let avgTrackTemp = trackTemps.isEmpty ? nil : (trackTemps.reduce(0, +) / Double(trackTemps.count))
        let outTemp = drive.outsideTempAvg ?? avgTrackTemp

        // Driving Smoothness & Efficiency Score (0 .. 100)
        let kmNorm = max(2.0, drive.distanceKm)
        let eventRatePer10Km = Double(hardAccels + hardBrakes * 2) / (kmNorm / 10.0)
        let energyPenalty = max(0.0, (whPerKm - 155.0) * 0.08)
        let rawScore = 96.0 - min(28.0, eventRatePer10Km * 3.5) - min(14.0, energyPenalty)
        let score = min(100, max(52, Int(rawScore.rounded())))

        return DriveDeepStats(
            avgSpeedKmh: avgSpeed,
            maxSpeedKmh: maxSpd,
            maxSpeedPoint: (maxSpd > 0) ? peakPoint : nil,
            energyConsumedKwh: netConsumedKwh,
            energyRegenKwh: regenEnergyKwh,
            netWhPerKm: whPerKm,
            maxPowerKw: maxPower,
            minPowerKw: minPower,
            hardAccelCount: hardAccels,
            hardBrakeCount: hardBrakes,
            drivingScore: score,
            ascentMeters: ascent,
            descentMeters: descent,
            startRatedRangeKm: startRange,
            endRatedRangeKm: endRange,
            consumedRangeKm: consumedRange,
            rangeAchievementPct: rangeAchievement,
            outsideTempC: outTemp,
            insideTempC: drive.insideTempAvg
        )
    }
}

// MARK: - 3. Traffic Efficiency & Red-Light / Congestion Stop Analysis Engine (通行效率)

public enum TrafficStopSeverity: String, CaseIterable, Codable, Equatable, Sendable {
    case smooth = "smooth"       // <= 30s (顺畅)
    case normal = "normal"       // 31 ~ 60s (普通)
    case congested = "congested" // 61 ~ 90s (拥堵)
    case severe = "severe"       // > 90s (严重拥堵)

    public var badgeTitle: String {
        switch self {
        case .smooth: return "顺畅"
        case .normal: return "普通"
        case .congested: return "拥堵"
        case .severe: return "严重拥堵"
        }
    }

    public var shortTitle: String {
        switch self {
        case .smooth: return "顺畅"
        case .normal: return "普通"
        case .congested: return "拥堵"
        case .severe: return "严重"
        }
    }

    public var rangeLegend: String {
        switch self {
        case .smooth: return "5~30秒"
        case .normal: return "31~60秒"
        case .congested: return "61~90秒"
        case .severe: return "91秒+"
        }
    }

    public static func classify(waitSeconds: Double) -> TrafficStopSeverity {
        if waitSeconds <= 30.5 { return .smooth }
        if waitSeconds <= 60.5 { return .normal }
        if waitSeconds <= 90.5 { return .congested }
        return .severe
    }
}

public struct TrafficStopEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: Int
    public let startTime: Date
    public let endTime: Date
    public let waitSeconds: Double
    public let distanceFromStartKm: Double
    public let latitude: Double
    public let longitude: Double
    public let severity: TrafficStopSeverity

    public init(
        id: Int,
        startTime: Date,
        endTime: Date,
        waitSeconds: Double,
        distanceFromStartKm: Double,
        latitude: Double,
        longitude: Double
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.waitSeconds = waitSeconds
        self.distanceFromStartKm = distanceFromStartKm
        self.latitude = latitude
        self.longitude = longitude
        self.severity = TrafficStopSeverity.classify(waitSeconds: waitSeconds)
    }
}

public struct TrafficEfficiencyReport: Equatable, Sendable {
    public let score: Int
    public let ratingLabel: String
    public let totalWaitSeconds: Double
    public let avgWaitSeconds: Double
    public let maxWaitSeconds: Double
    public let stops: [TrafficStopEvent]
    public let movingRatioPct: Double
    public let speedScorePart: Int
    public let waitScorePart: Int
    public let flowScorePart: Int

    public var stopCount: Int { stops.count }
    public var smoothCount: Int { stops.filter { $0.severity == .smooth }.count }
    public var normalCount: Int { stops.filter { $0.severity == .normal }.count }
    public var congestedCount: Int { stops.filter { $0.severity == .congested }.count }
    public var severeCount: Int { stops.filter { $0.severity == .severe }.count }
}

public enum TrafficEfficiencyAnalyzer {
    public static func analyze(drive: DriveRecord, track: [DriveTrackPoint]) -> TrafficEfficiencyReport {
        guard track.count >= 4 else {
            return makeReport(drive: drive, stops: [])
        }

        // Compute cumulative distance along track (using odometerKm when present, else Haversine)
        let startOdo = track.first?.odometerKm
        var cumDistKm: [Double] = Array(repeating: 0.0, count: track.count)
        for i in 1..<track.count {
            if let o0 = startOdo, let oi = track[i].odometerKm, oi >= o0 {
                cumDistKm[i] = oi - o0
            } else {
                cumDistKm[i] = cumDistKm[i - 1] + haversineKm(
                    lat1: track[i - 1].latitude, lon1: track[i - 1].longitude,
                    lat2: track[i].latitude, lon2: track[i].longitude
                )
            }
        }
        let totalTrackKm = max(drive.distanceKm, cumDistKm.last ?? 0.0)

        // Identify candidate stationary intervals (speed <= 2 km/h), excluding departure/parking maneuvers within 45m of trip ends
        struct RawStop {
            var startIdx: Int
            var endIdx: Int
        }

        var rawStops: [RawStop] = []
        var currentStart: Int?

        for i in 0..<track.count {
            let isStopped = track[i].speedKmh <= 2
            if isStopped {
                if currentStart == nil { currentStart = i }
            } else if let sIdx = currentStart {
                rawStops.append(RawStop(startIdx: sIdx, endIdx: max(sIdx, i - 1)))
                currentStart = nil
            }
        }
        if let sIdx = currentStart {
            rawStops.append(RawStop(startIdx: sIdx, endIdx: track.count - 1))
        }

        // Merge micro-creeps (< 5s gap & < 18m creep at red light queue) into a single stop event
        var merged: [RawStop] = []
        for item in rawStops {
            if let last = merged.last {
                let gapSec = track[item.startIdx].date.timeIntervalSince(track[last.endIdx].date)
                let creepMeters = (cumDistKm[item.startIdx] - cumDistKm[last.endIdx]) * 1000.0
                if gapSec <= 5.0 && creepMeters <= 18.0 {
                    merged[merged.count - 1].endIdx = item.endIdx
                    continue
                }
            }
            merged.append(item)
        }

        var events: [TrafficStopEvent] = []
        var nextID = 1
        let tripStart = track.first!.date
        let tripEnd = track.last!.date

        for stop in merged {
            let sPt = track[stop.startIdx]
            let ePt = track[min(track.count - 1, stop.endIdx + 1)]
            let distFromStart = cumDistKm[stop.startIdx]
            let distToEnd = max(0.0, totalTrackKm - cumDistKm[stop.endIdx])

            // Exclude initial departure gear-shift (< 40m & < 25s) and final parking maneuver (< 40m & < 30s)
            if totalTrackKm > 0.25 {
                if distFromStart < 0.04 && sPt.date.timeIntervalSince(tripStart) < 25.0 { continue }
                if distToEnd < 0.04 && tripEnd.timeIntervalSince(track[stop.endIdx].date) < 30.0 { continue }
            }

            let waitSec = ePt.date.timeIntervalSince(sPt.date)
            guard waitSec >= 5.0 else { continue }

            let midIdx = (stop.startIdx + stop.endIdx) / 2
            let midPt = track[midIdx]
            events.append(
                TrafficStopEvent(
                    id: nextID,
                    startTime: sPt.date,
                    endTime: ePt.date,
                    waitSeconds: waitSec,
                    distanceFromStartKm: distFromStart,
                    latitude: midPt.latitude,
                    longitude: midPt.longitude
                )
            )
            nextID += 1
        }

        return makeReport(drive: drive, stops: events)
    }

    private static func makeReport(drive: DriveRecord, stops: [TrafficStopEvent]) -> TrafficEfficiencyReport {
        let totalTripSec: Double = {
            if let end = drive.endDate {
                let s = end.timeIntervalSince(drive.startDate)
                if s > 20 { return s }
            }
            return Double(max(1, drive.durationMin)) * 60.0
        }()

        let totalWait = stops.map(\.waitSeconds).reduce(0.0, +)
        let avgWait = stops.isEmpty ? 0.0 : (totalWait / Double(stops.count))
        let maxWait = stops.map(\.waitSeconds).max() ?? 0.0
        let waitRatio = min(0.85, max(0.0, totalWait / max(1.0, totalTripSec)))
        let movingRatioPct = (1.0 - waitRatio) * 100.0
        let avgSpeed = drive.distanceKm > 0 ? (drive.distanceKm / (totalTripSec / 3600.0)) : 30.0

        // 3-component transparent 100-point Traffic Efficiency Score:
        // 1. Speed efficiency (0..40 pts): 45+ km/h => 40 pts; 15 km/h => 14 pts
        let speedNorm = min(1.0, max(0.0, (avgSpeed - 8.0) / 42.0))
        let speedPart = Int((10.0 + 30.0 * speedNorm).rounded())

        // 2. Non-waiting moving ratio (0..38 pts)
        let waitPart = Int((38.0 * max(0.0, 1.0 - waitRatio * 1.45)).rounded())

        // 3. Stop congestion smoothness (0..22 pts)
        let weightedStops = stops.reduce(0.0) { acc, st in
            switch st.severity {
            case .smooth: return acc + 0.5
            case .normal: return acc + 1.3
            case .congested: return acc + 2.4
            case .severe: return acc + 3.8
            }
        }
        let stopsPer5Km = weightedStops / max(1.0, drive.distanceKm / 5.0)
        let flowPart = max(0, Int((22.0 - min(22.0, stopsPer5Km * 2.3)).rounded()))

        let finalScore = min(100, max(18, speedPart + waitPart + flowPart))
        let rating: String
        if finalScore >= 85 {
            rating = "极佳"
        } else if finalScore >= 72 {
            rating = "良好"
        } else if finalScore >= 60 {
            rating = "一般"
        } else {
            rating = "较差"
        }

        return TrafficEfficiencyReport(
            score: finalScore,
            ratingLabel: rating,
            totalWaitSeconds: totalWait,
            avgWaitSeconds: avgWait,
            maxWaitSeconds: maxWait,
            stops: stops,
            movingRatioPct: movingRatioPct,
            speedScorePart: speedPart,
            waitScorePart: waitPart,
            flowScorePart: flowPart
        )
    }

    private static func haversineKm(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6371.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180.0) * cos(lat2 * .pi / 180.0) * sin(dLon / 2) * sin(dLon / 2)
        return 2.0 * r * asin(min(1.0, sqrt(a)))
    }
}
