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

// MARK: - 4. Manual Driving / Takeover Segment & Duration Locator (手动接管路段与时长定位引擎)

public struct FSDTelemetrySamplePoint: Identifiable, Codable, Equatable, Sendable {
    public let id: Int
    public let ts: Date
    public let milesSinceReset: Double?
    public let fsdMilesSinceReset: Double?

    public init(id: Int, ts: Date, milesSinceReset: Double?, fsdMilesSinceReset: Double?) {
        self.id = id
        self.ts = ts
        self.milesSinceReset = milesSinceReset
        self.fsdMilesSinceReset = fsdMilesSinceReset
    }
}

public enum ManualTakeoverPhase: String, Codable, Equatable, Sendable {
    case departure = "departure"
    case midRoute = "midRoute"
    case arrival = "arrival"
    case fullManual = "fullManual"

    public var title: String {
        switch self {
        case .departure: return "起点手动驶出"
        case .midRoute: return "途中手动接管"
        case .arrival: return "终点手动泊入"
        case .fullManual: return "全程手动驾驶"
        }
    }

    public var shortTitle: String {
        switch self {
        case .departure: return "起点驶出"
        case .midRoute: return "途中接管"
        case .arrival: return "终点泊入"
        case .fullManual: return "全程手动"
        }
    }
}

public struct ManualTakeoverSegment: Identifiable, Codable, Equatable, Sendable {
    public let id: Int
    public let driveID: Int
    public let startIndex: Int
    public let endIndex: Int
    public let startTime: Date
    public let endTime: Date
    public let durationSeconds: Int
    public let distanceKm: Double
    public let anchorLatitude: Double
    public let anchorLongitude: Double
    public let phase: ManualTakeoverPhase

    public init(
        id: Int,
        driveID: Int,
        startIndex: Int,
        endIndex: Int,
        startTime: Date,
        endTime: Date,
        durationSeconds: Int,
        distanceKm: Double,
        anchorLatitude: Double,
        anchorLongitude: Double,
        phase: ManualTakeoverPhase
    ) {
        self.id = id
        self.driveID = driveID
        self.startIndex = startIndex
        self.endIndex = endIndex
        self.startTime = startTime
        self.endTime = endTime
        self.durationSeconds = durationSeconds
        self.distanceKm = distanceKm
        self.anchorLatitude = anchorLatitude
        self.anchorLongitude = anchorLongitude
        self.phase = phase
    }

    public static func formatDuration(seconds: Int) -> String {
        let s = max(1, seconds)
        if s < 60 {
            return "\(s)秒"
        } else if s < 3600 {
            let m = s / 60
            let rem = s % 60
            return rem > 0 ? "\(m)分\(rem)秒" : "\(m)分钟"
        } else {
            let h = s / 3600
            let m = (s % 3600) / 60
            return m > 0 ? "\(h)小时\(m)分" : "\(h)小时"
        }
    }

    public static func formatDistance(km: Double) -> String {
        let val = max(0.0, km)
        if val < 0.004 {
            return "0m"
        } else if val < 0.995 {
            return "\(max(1, Int((val * 1000.0).rounded())))m"
        } else if val < 10.0 {
            return String(format: "%.2fkm", val)
        } else {
            return String(format: "%.1fkm", val)
        }
    }

    public static func formatKmTwoDecimals(_ km: Double) -> String {
        String(format: "%.2f km", max(0.0, km))
    }

    public var formattedDuration: String {
        Self.formatDuration(seconds: durationSeconds)
    }

    public var formattedDistance: String {
        Self.formatDistance(km: distanceKm)
    }

    public var formattedDistanceKmTwoDecimals: String {
        Self.formatKmTwoDecimals(distanceKm)
    }

    public var mapCalloutLabel: String {
        if phase == .fullManual {
            return "手动 \(formattedDuration)"
        }
        return "接管 \(formattedDuration)"
    }

    public var detailedMapCalloutLabel: String {
        if phase == .fullManual {
            return "手动驾驶 \(formattedDuration)"
        }
        return "手动接管 \(formattedDuration)"
    }

    public func formattedClockTime(timeZone: TimeZone = .current) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = timeZone
        df.dateFormat = "HH:mm"
        return df.string(from: startTime)
    }

    public var calloutBubbleTitle: String {
        if phase == .fullManual {
            return "⚠ 全程手动驾驶 · \(formattedDuration)"
        }
        return "⚠ \(phase.title) · 接管 \(formattedDuration)"
    }

    public func calloutBubbleSubtitle(timeZone: TimeZone = .current) -> String {
        let clock = formattedClockTime(timeZone: timeZone)
        return "\(clock) 介入 · 手动 \(formattedDistanceKmTwoDecimals) (\(formattedDistance))"
    }

    public var detailHeadline: String {
        if phase == .fullManual {
            return "全程手动驾驶 · 用时 \(formattedDuration)"
        }
        return "\(phase.title) · 接管 \(formattedDuration)"
    }

    public func detailSubline(timeZone: TimeZone = .current) -> String {
        let clock = formattedClockTime(timeZone: timeZone)
        if phase == .fullManual {
            return "\(clock) 出发 · 手动行驶 \(formattedDistanceKmTwoDecimals)"
        }
        return "\(clock) 人工介入 · 手动行驶 \(formattedDistanceKmTwoDecimals)"
    }
}

public enum ManualTakeoverLocator {
    private static let kmPerMile = 1.609344
    /// Minimum genuine manual takeover distance (25 meters = 0.025 km).
    /// Sub-25m residuals come from 5-decimal float quantization (±5m/mile) or P/D/R parking-bay shift creep,
    /// NEVER a road takeover — eliminating phantom "0m" records completely.
    public static let minimumTakeoverKm: Double = 0.025

    /// Pinpoints manual driving / takeover segments along `track` and computes their elapsed control duration in seconds,
    /// pairing split-packet `MilesSinceReset` / `SelfDrivingMilesSinceReset` 1-mile checkpoints, filtering MCU `(0,0)` wake glitches,
    /// and excluding routine stationary red-light stops.
    public static func locate(
        drive: DriveRecord,
        track: [DriveTrackPoint],
        samples: [FSDTelemetrySamplePoint] = []
    ) -> [ManualTakeoverSegment] {
        guard track.count >= 2, let fsdKm = drive.fsdKm else { return [] }
        let totalManualKm = max(0.0, drive.distanceKm - fsdKm)
        guard totalManualKm >= minimumTakeoverKm else { return [] }

        let cumKm = buildCalibratedCumulativeKm(drive: drive, track: track)
        let totalTrackKm = max(0.001, cumKm.last ?? drive.distanceKm)

        // Case 1: Full (or >=97%) manual driving trip
        if fsdKm < 0.03 || (drive.fsdPercentage ?? 100.0) <= 3.0 || totalManualKm >= totalTrackKm * 0.96 {
            let dur = computeActiveControlSeconds(
                track: track,
                startIndex: 0,
                endIndex: track.count - 1,
                distanceKm: totalManualKm,
                fallbackMinutes: drive.durationMin
            )
            let anchor = midpointCoordinate(track: track, cumKm: cumKm, startIndex: 0, endIndex: track.count - 1)
            return [
                ManualTakeoverSegment(
                    id: 1,
                    driveID: drive.id,
                    startIndex: 0,
                    endIndex: track.count - 1,
                    startTime: track.first!.date,
                    endTime: track.last!.date,
                    durationSeconds: dur,
                    distanceKm: totalManualKm,
                    anchorLatitude: anchor.lat,
                    anchorLongitude: anchor.lon,
                    phase: .fullManual
                )
            ]
        }

        // Case 2: Extract settled paired telemetry windows (returns [] when full-trip settled telemetry proves 0 real >=25m takeovers!)
        let windows = extractManualWindows(
            drive: drive,
            track: track,
            samples: samples,
            totalManualKm: totalManualKm
        )
        guard !windows.isEmpty else { return [] }

        // Case 3: Inside each confirmed window, locate the exact contiguous track slice while excluding routine red-light stops
        let redLightMask = buildRoutineRedLightStopMask(track: track, cumKm: cumKm, totalKm: totalTrackKm)
        let affinities = computePointManualAffinities(track: track, redLightMask: redLightMask)
        struct RawSlice {
            var startIdx: Int
            var endIdx: Int
            var manualKm: Double
        }

        var rawSlices: [RawSlice] = []
        for win in windows where win.manualKm >= minimumTakeoverKm {
            let slice = selectBestManualSubsegment(
                track: track,
                cumKm: cumKm,
                affinities: affinities,
                redLightMask: redLightMask,
                wStart: win.startIdx,
                wEnd: win.endIdx,
                targetKm: win.manualKm
            )
            rawSlices.append(RawSlice(startIdx: slice.start, endIdx: slice.end, manualKm: win.manualKm))
        }

        // Sort & merge overlapping or back-to-back slices
        rawSlices.sort { $0.startIdx < $1.startIdx }
        var merged: [RawSlice] = []
        for item in rawSlices {
            if var last = merged.last, item.startIdx <= last.endIdx + 1 {
                last.endIdx = max(last.endIdx, item.endIdx)
                last.manualKm += item.manualKm
                merged[merged.count - 1] = last
            } else {
                merged.append(item)
            }
        }

        var results: [ManualTakeoverSegment] = []
        var nextID = 1
        for item in merged where item.manualKm >= minimumTakeoverKm {
            let sIdx = max(0, min(track.count - 2, item.startIdx))
            let eIdx = max(sIdx + 1, min(track.count - 1, item.endIdx))
            let dur = computeActiveControlSeconds(
                track: track,
                startIndex: sIdx,
                endIndex: eIdx,
                distanceKm: item.manualKm,
                fallbackMinutes: nil
            )
            let anchor = midpointCoordinate(track: track, cumKm: cumKm, startIndex: sIdx, endIndex: eIdx)
            let phase = classifyPhase(
                startIndex: sIdx,
                endIndex: eIdx,
                trackCount: track.count,
                cumKm: cumKm,
                totalKm: totalTrackKm
            )
            results.append(
                ManualTakeoverSegment(
                    id: nextID,
                    driveID: drive.id,
                    startIndex: sIdx,
                    endIndex: eIdx,
                    startTime: track[sIdx].date,
                    endTime: track[eIdx].date,
                    durationSeconds: dur,
                    distanceKm: item.manualKm,
                    anchorLatitude: anchor.lat,
                    anchorLongitude: anchor.lon,
                    phase: phase
                )
            )
            nextID += 1
        }
        return results
    }

    private struct TelemetryWindow {
        var startIdx: Int
        var endIdx: Int
        var manualKm: Double
    }

    private struct SettledSample {
        var ts: Date
        var mi: Double
        var fsd: Double
    }

    private static func extractManualWindows(
        drive: DriveRecord,
        track: [DriveTrackPoint],
        samples: [FSDTelemetrySamplePoint],
        totalManualKm: Double
    ) -> [TelemetryWindow] {
        // 1. Strip nil rows and MCU sleep/wake (0, 0) transient glitch packets
        let nonNil = samples.compactMap { s -> (id: Int, ts: Date, mi: Double, fsd: Double)? in
            guard let m = s.milesSinceReset, let f = s.fsdMilesSinceReset else { return nil }
            return (s.id, s.ts, m, f)
        }
        let maxMi = nonNil.map(\.mi).max() ?? 0.0
        let maxFsd = nonNil.map(\.fsd).max() ?? 0.0
        let clean = nonNil
            .filter { row in
                if maxMi > 5.0 && row.mi <= 0.001 { return false }
                if maxFsd > 5.0 && row.fsd <= 0.001 { return false }
                return true
            }
            .sorted { lhs, rhs in
                if lhs.ts != rhs.ts { return lhs.ts < rhs.ts }
                return lhs.id < rhs.id
            }

        guard clean.count >= 2 else {
            // Offline / no sample history fallback: suppress <= 30m rounding residual on >=99.85% FSD long trips
            if (drive.fsdPercentage ?? 0) >= 99.85 && totalManualKm < 0.030 {
                return []
            }
            return [TelemetryWindow(startIdx: 0, endIdx: track.count - 1, manualKm: totalManualKm)]
        }

        let tripStart = min(drive.startDate, track.first!.date)
        let tripEnd = max(drive.endDate ?? track.last!.date, track.last!.date)

        let baseline = clean.last {
            $0.ts <= tripStart.addingTimeInterval(20) && $0.ts >= tripStart.addingTimeInterval(-43200)
        }
        let inDrive = clean.filter {
            $0.ts > tripStart.addingTimeInterval(20) && $0.ts <= tripEnd.addingTimeInterval(240)
        }

        var rawChain: [SettledSample] = []
        if let b = baseline {
            rawChain.append(SettledSample(ts: b.ts, mi: b.mi, fsd: b.fsd))
        }
        for r in inDrive {
            rawChain.append(SettledSample(ts: r.ts, mi: r.mi, fsd: r.fsd))
        }

        // Include delayed underground-garage post-park flush (up to +30 min) if no subsequent drive has begun
        if let first = rawChain.first, let last = rawChain.last {
            let coveredKm = (last.mi - first.mi) * kmPerMile
            if coveredKm < drive.distanceKm * 0.88 {
                let lateFlush = clean.filter {
                    $0.ts > tripEnd.addingTimeInterval(240) && $0.ts <= tripEnd.addingTimeInterval(1800)
                }
                for lf in lateFlush {
                    let candKm = (lf.mi - first.mi) * kmPerMile
                    if candKm >= -0.01 && candKm <= drive.distanceKm + 0.25 {
                        rawChain.append(SettledSample(ts: tripEnd, mi: lf.mi, fsd: lf.fsd))
                    } else {
                        break
                    }
                }
            }
        }

        guard rawChain.count >= 2 else {
            if (drive.fsdPercentage ?? 0) >= 99.85 && totalManualKm < 0.030 {
                return []
            }
            return [TelemetryWindow(startIdx: 0, endIdx: track.count - 1, manualKm: totalManualKm)]
        }

        // 2. Deduplicate heartbeat repeats & merge sub-second dual-topic updates
        var transitions: [SettledSample] = []
        for s in rawChain {
            if transitions.isEmpty {
                transitions.append(s)
            } else {
                var prev = transitions[transitions.count - 1]
                if abs(s.mi - prev.mi) > 1e-5 || abs(s.fsd - prev.fsd) > 1e-5 {
                    if abs(s.ts.timeIntervalSince(prev.ts)) < 1.0 {
                        prev.mi = max(prev.mi, s.mi)
                        prev.fsd = max(prev.fsd, s.fsd)
                        prev.ts = max(prev.ts, s.ts)
                        transitions[transitions.count - 1] = prev
                    } else {
                        transitions.append(s)
                    }
                }
            }
        }

        // 3. Pair split-packet 1-mile MQTT arrivals (where MilesSinceReset ticks 1~150s before SelfDrivingMilesSinceReset or vice versa)
        var settled: [SettledSample] = []
        var idx = 0
        while idx < transitions.count {
            if idx == 0 {
                settled.append(transitions[0])
                idx += 1
                continue
            }
            let prev = settled[settled.count - 1]
            let cur = transitions[idx]
            let dMi = cur.mi - prev.mi
            let dFsd = cur.fsd - prev.fsd
            let onlyMi = (dMi > 1e-5 && dFsd <= 1e-5)
            let onlyFsd = (dFsd > 1e-5 && dMi <= 1e-5)

            if (onlyMi || onlyFsd), idx + 1 < transitions.count {
                let nxt = transitions[idx + 1]
                let dtPair = nxt.ts.timeIntervalSince(cur.ts)
                let nxtDMi = nxt.mi - cur.mi
                let nxtDFsd = nxt.fsd - cur.fsd
                let isComplementaryPair = (onlyMi && nxtDFsd > 1e-5 && nxtDMi <= 0.05)
                    || (onlyFsd && nxtDMi > 1e-5 && nxtDFsd <= 0.05)
                if dtPair <= 150.0 && isComplementaryPair {
                    settled.append(
                        SettledSample(
                            ts: nxt.ts,
                            mi: max(cur.mi, nxt.mi),
                            fsd: max(cur.fsd, nxt.fsd)
                        )
                    )
                    idx += 2
                    continue
                }
            }
            settled.append(cur)
            idx += 1
        }

        guard settled.count >= 2 else {
            if (drive.fsdPercentage ?? 0) >= 99.85 && totalManualKm < 0.030 {
                return []
            }
            return [TelemetryWindow(startIdx: 0, endIdx: track.count - 1, manualKm: totalManualKm)]
        }

        // 4. Collect ONLY confirmed manual intervals (>= 25m = 0.025 km), eliminating float/gear-shift noise completely
        var confirmed: [TelemetryWindow] = []
        var sampledTotalKm = 0.0
        for k in 0..<(settled.count - 1) {
            let a = settled[k]
            let b = settled[k + 1]
            let dTotalMi = b.mi - a.mi
            let dFsdMi = b.fsd - a.fsd
            guard dTotalMi >= -0.005, dFsdMi >= -0.005 else { continue }

            let wTotKm = max(0.0, dTotalMi * kmPerMile)
            let wFsdKm = max(0.0, dFsdMi * kmPerMile)
            sampledTotalKm += wTotKm
            let rawManKm = wTotKm - wFsdKm
            guard rawManKm >= minimumTakeoverKm else { continue }

            let isFinalSettledInterval = (k == settled.count - 2)
            let clampedStart = max(track.first!.date, a.ts)
            // If the vehicle entered an underground parking garage near destination (losing cellular telemetry before Park),
            // extend the final settled interval through track.last!.date so underground garage manual parking is not cut off!
            let clampedEnd = isFinalSettledInterval
                ? track.last!.date
                : min(track.last!.date, b.ts)
            let wStart = firstTrackIndex(in: track, onOrAfter: clampedStart)
            let wEnd = max(min(track.count - 1, wStart + 1), lastTrackIndex(in: track, onOrBefore: clampedEnd))
            guard wEnd > wStart else { continue }

            if let last = confirmed.last, last.startIdx == wStart && last.endIdx == wEnd {
                confirmed[confirmed.count - 1].manualKm += rawManKm
            } else {
                confirmed.append(TelemetryWindow(startIdx: wStart, endIdx: wEnd, manualKm: rawManKm))
            }
        }

        // If settled counters left an unsampled parking tail (e.g. parked deep underground without cellular signal)
        // and that unsampled tail still carries >= 25m of unaccounted manual distance, assign it strictly to the tail!
        let confirmedSumKm = confirmed.reduce(0.0) { $0 + $1.manualKm }
        let unsampledDriveTailKm = drive.distanceKm - sampledTotalKm
        let unaccountedManualKm = totalManualKm - confirmedSumKm
        if unsampledDriveTailKm >= 0.08 && unaccountedManualKm >= minimumTakeoverKm {
            let tailStartTs = max(track.first!.date, settled.last!.ts)
            let tStartIdx = firstTrackIndex(in: track, onOrAfter: tailStartTs)
            let tEndIdx = track.count - 1
            if tEndIdx > tStartIdx {
                confirmed.append(
                    TelemetryWindow(
                        startIdx: tStartIdx,
                        endIdx: tEndIdx,
                        manualKm: min(unsampledDriveTailKm, unaccountedManualKm)
                    )
                )
            }
        }

        // CRITICAL: When settled telemetry already covered >= 88% of the drive and ZERO intervals had >= 25m manual delta
        // (such as 12/12 17:43 24.26km 99.9% pure-FSD drive), return [] — NEVER fabricate phantom 0m takeovers!
        if confirmed.isEmpty {
            if sampledTotalKm >= drive.distanceKm * 0.88 {
                return []
            }
            if (drive.fsdPercentage ?? 0) >= 99.85 && totalManualKm < 0.030 {
                return []
            }
            return [TelemetryWindow(startIdx: 0, endIdx: track.count - 1, manualKm: totalManualKm)]
        }

        return confirmed
    }

    private static func selectBestManualSubsegment(
        track: [DriveTrackPoint],
        cumKm: [Double],
        affinities: [Double],
        redLightMask: [Bool],
        wStart: Int,
        wEnd: Int,
        targetKm: Double
    ) -> (start: Int, end: Int) {
        let safeStart = max(0, min(track.count - 2, wStart))
        let safeEnd = max(safeStart + 1, min(track.count - 1, wEnd))
        let winKm = max(0.001, cumKm[safeEnd] - cumKm[safeStart])

        if targetKm >= winKm * 0.88 || safeEnd == safeStart + 1 {
            return trimIdleEdges(track: track, cumKm: cumKm, start: safeStart, end: safeEnd, targetKm: targetKm)
        }

        var bestStart = safeStart
        var bestEnd = min(safeEnd, safeStart + 1)
        var bestScore = -Double.greatestFiniteMagnitude

        for i in safeStart..<safeEnd {
            let remainingKm = cumKm[safeEnd] - cumKm[i]
            if i > safeStart && remainingKm < targetKm * 0.68 {
                break
            }
            var j = i + 1
            while j < safeEnd && (cumKm[j] - cumKm[i]) < targetKm * 0.96 {
                j += 1
            }

            var sumAff = 0.0
            var sumSpd = 0.0
            let count = Double(j - i + 1)
            for idx in i...j {
                sumAff += affinities[idx]
                sumSpd += Double(track[idx].speedKmh)
            }
            var score = sumAff / max(1.0, count)
            let meanSpd = sumSpd / max(1.0, count)

            // Strong departure / arrival low-speed parking hand-off preference when window touches trip endpoints
            if i == 0 && meanSpd <= 25.0 {
                score += 2.65
            }
            if j == track.count - 1 && meanSpd <= 25.0 {
                score += 2.95
            }

            // Mid-route human brake disengagement trigger ONLY when NOT approaching a routine stationary red-light stop!
            if i > 0 && !redLightMask[i] {
                let dt = track[i].date.timeIntervalSince(track[i - 1].date)
                if dt > 0.2 && dt <= 10.0 {
                    let accel = (Double(track[i].speedKmh - track[i - 1].speedKmh) / 3.6) / dt
                    if track[i - 1].speedKmh >= 22 && accel <= -2.35 {
                        score += 2.40
                    }
                }
            }

            if score > bestScore {
                bestScore = score
                bestStart = i
                bestEnd = j
            }
        }

        return trimIdleEdges(track: track, cumKm: cumKm, start: bestStart, end: bestEnd, targetKm: targetKm)
    }

    /// Identifies routine red-light / traffic-queue stops (stationary >= 6s away from trip start/end)
    /// including their normal braking approach so FSD stopping at red lights is not mistaken for human takeover.
    private static func buildRoutineRedLightStopMask(
        track: [DriveTrackPoint],
        cumKm: [Double],
        totalKm: Double
    ) -> [Bool] {
        var mask = Array(repeating: false, count: track.count)
        guard track.count >= 6, totalKm > 0.25 else { return mask }

        var stopStart: Int? = nil
        for i in 0..<track.count {
            if track[i].speedKmh <= 2 {
                if stopStart == nil { stopStart = i }
            } else if let sIdx = stopStart {
                let eIdx = max(sIdx, i - 1)
                let waitSec = track[min(track.count - 1, eIdx + 1)].date.timeIntervalSince(track[sIdx].date)
                if waitSec >= 6.0 && cumKm[sIdx] > 0.05 && (totalKm - cumKm[eIdx]) > 0.05 {
                    let leadIn = max(0, sIdx - 4)
                    let leadOut = min(track.count - 1, eIdx + 2)
                    for k in leadIn...leadOut {
                        mask[k] = true
                    }
                }
                stopStart = nil
            }
        }
        return mask
    }

    /// Trims leading/trailing stationary 0-1 km/h idle tails (such as sitting in Park or waiting at a red light)
    /// so reported takeover duration reflects active human driving control rather than stationary dwell.
    private static func trimIdleEdges(
        track: [DriveTrackPoint],
        cumKm: [Double],
        start: Int,
        end: Int,
        targetKm: Double
    ) -> (start: Int, end: Int) {
        var s = start
        var e = end
        let minPreservedKm = min(targetKm * 0.82, max(0.0, (cumKm[e] - cumKm[s]) * 0.85))

        while s + 1 < e && track[s].speedKmh <= 1 && track[s + 1].speedKmh <= 1 {
            if (cumKm[e] - cumKm[s + 1]) >= minPreservedKm {
                s += 1
            } else {
                break
            }
        }
        while e - 1 > s && track[e].speedKmh <= 1 && track[e - 1].speedKmh <= 1 {
            if (cumKm[e - 1] - cumKm[s]) >= minPreservedKm {
                e -= 1
            } else {
                break
            }
        }
        return (s, max(s + 1, e))
    }

    private static func computeActiveControlSeconds(
        track: [DriveTrackPoint],
        startIndex: Int,
        endIndex: Int,
        distanceKm: Double,
        fallbackMinutes: Int?
    ) -> Int {
        let sIdx = max(0, min(track.count - 1, startIndex))
        let eIdx = max(sIdx, min(track.count - 1, endIndex))

        var activeSec = 0.0
        var maxSpd = 0
        var sumSpd = 0.0
        var spdCount = 0.0

        if eIdx > sIdx {
            for idx in sIdx..<eIdx {
                let p0 = track[idx]
                let p1 = track[idx + 1]
                maxSpd = max(maxSpd, p0.speedKmh, p1.speedKmh)
                if p0.speedKmh > 1 { sumSpd += Double(p0.speedKmh); spdCount += 1 }
                let dt = p1.date.timeIntervalSince(p0.date)
                guard dt > 0 else { continue }

                if max(p0.speedKmh, p1.speedKmh) >= 2 {
                    // Cap single strided GPS sample gap to physical travel time at crawl speed so sleep/strided gaps don't over-report
                    let segMeters = max(4.0, haversineKm(lat1: p0.latitude, lon1: p0.longitude, lat2: p1.latitude, lon2: p1.longitude) * 1000.0)
                    let maxReasonableStep = max(18.0, segMeters / 0.85)
                    activeSec += min(dt, maxReasonableStep)
                } else {
                    // Brief gear-shift / brake transition buffer (at most 3s per stationary tick)
                    activeSec += min(dt, 3.0)
                }
            }
        }

        let avgMovingKmh = spdCount > 0 ? (sumSpd / spdCount) : Double(max(10, maxSpd))
        let avgMps = max(1.8, min(28.0, avgMovingKmh / 3.6))
        let kinematicEstimate = (distanceKm * 1000.0) / avgMps

        // Cross-check against physical bounds (critical when multi-drive query strides points or segment is sub-50m)
        let maxPhysicalCrawlSec = max(22.0, (distanceKm * 1000.0) / 0.75)
        let minPhysicalBurstSec = max(4.0, (distanceKm * 1000.0) / max(4.5, Double(max(16, maxSpd)) / 3.6))

        if let fb = fallbackMinutes, distanceKm > 1.5, activeSec < 15.0 {
            return max(10, fb * 60)
        }
        if activeSec < minPhysicalBurstSec * 0.75 || activeSec > maxPhysicalCrawlSec {
            return max(4, Int(kinematicEstimate.rounded()))
        }
        return max(4, Int(activeSec.rounded()))
    }

    private static func computePointManualAffinities(track: [DriveTrackPoint], redLightMask: [Bool]) -> [Double] {
        var scores = Array(repeating: 0.0, count: track.count)
        for i in 0..<track.count {
            if redLightMask[i] {
                // Routine red-light braking & stationary queue wait is normal FSD behavior, NOT human takeover
                scores[i] = -2.40
                continue
            }

            let spd = track[i].speedKmh
            var sc = 0.0

            if spd >= 2 && spd <= 22 {
                sc += 1.35
            } else if spd >= 23 && spd <= 36 {
                sc += 0.35
            } else if spd <= 1 {
                sc -= 0.75
            }

            var accel = 0.0
            if i > 0 {
                let dt = track[i].date.timeIntervalSince(track[i - 1].date)
                if dt > 0.2 && dt <= 10.0 {
                    accel = (Double(spd - track[i - 1].speedKmh) / 3.6) / dt
                    if accel <= -1.85 { sc += 1.80 }
                    if accel <= -2.65 { sc += 1.30 }
                }
                let dPower = abs(track[i].powerKw - track[i - 1].powerKw)
                if dPower >= 18 { sc += 0.85 }
            }

            var turnDeg = 0.0
            if i > 0 && i + 1 < track.count {
                turnDeg = headingDeltaDegrees(a: track[i - 1], b: track[i], c: track[i + 1])
                if turnDeg >= 24.0 && spd >= 3 {
                    sc += 1.85
                }
            }

            if spd >= 48 && abs(accel) < 0.45 && turnDeg < 10.0 {
                sc -= 1.25
            }
            scores[i] = sc
        }
        return scores
    }

    private static func classifyPhase(
        startIndex: Int,
        endIndex: Int,
        trackCount: Int,
        cumKm: [Double],
        totalKm: Double
    ) -> ManualTakeoverPhase {
        let startDist = cumKm[startIndex]
        let endRemain = max(0.0, totalKm - cumKm[endIndex])
        if startIndex <= 2 && startDist <= 0.06 {
            return .departure
        }
        if endIndex >= trackCount - 3 && endRemain <= 0.06 {
            return .arrival
        }
        return .midRoute
    }

    private static func midpointCoordinate(
        track: [DriveTrackPoint],
        cumKm: [Double],
        startIndex: Int,
        endIndex: Int
    ) -> (lat: Double, lon: Double) {
        if endIndex <= startIndex + 1 {
            let p0 = track[startIndex]
            let p1 = track[min(track.count - 1, endIndex)]
            return ((p0.latitude + p1.latitude) * 0.5, (p0.longitude + p1.longitude) * 0.5)
        }
        let targetMid = 0.5 * (cumKm[startIndex] + cumKm[endIndex])
        var bestIdx = (startIndex + endIndex) / 2
        var bestDiff = Double.greatestFiniteMagnitude
        for idx in startIndex...endIndex {
            let diff = abs(cumKm[idx] - targetMid)
            if diff < bestDiff {
                bestDiff = diff
                bestIdx = idx
            }
        }
        return (track[bestIdx].latitude, track[bestIdx].longitude)
    }

    private static func buildCalibratedCumulativeKm(drive: DriveRecord, track: [DriveTrackPoint]) -> [Double] {
        var raw = Array(repeating: 0.0, count: track.count)
        for i in 1..<track.count {
            raw[i] = raw[i - 1] + haversineKm(
                lat1: track[i - 1].latitude, lon1: track[i - 1].longitude,
                lat2: track[i].latitude, lon2: track[i].longitude
            )
        }
        let rawTotal = raw.last ?? 0.0
        if rawTotal > 0.015 && drive.distanceKm > 0.015 {
            let scale = drive.distanceKm / rawTotal
            return raw.map { $0 * scale }
        }
        if let o0 = track.first?.odometerKm, let oLast = track.last?.odometerKm, oLast - o0 > 0.015 {
            return track.map { max(0.0, ($0.odometerKm ?? o0) - o0) }
        }
        return raw
    }

    private static func firstTrackIndex(in track: [DriveTrackPoint], onOrAfter date: Date) -> Int {
        for (i, pt) in track.enumerated() where pt.date >= date {
            return min(track.count - 2, i)
        }
        return max(0, track.count - 2)
    }

    private static func lastTrackIndex(in track: [DriveTrackPoint], onOrBefore date: Date) -> Int {
        for i in stride(from: track.count - 1, through: 0, by: -1) where track[i].date <= date {
            return i
        }
        return min(track.count - 1, 1)
    }

    private static func headingDeltaDegrees(a: DriveTrackPoint, b: DriveTrackPoint, c: DriveTrackPoint) -> Double {
        let b1 = bearingDegrees(lat1: a.latitude, lon1: a.longitude, lat2: b.latitude, lon2: b.longitude)
        let b2 = bearingDegrees(lat1: b.latitude, lon1: b.longitude, lat2: c.latitude, lon2: c.longitude)
        var diff = abs(b2 - b1).truncatingRemainder(dividingBy: 360.0)
        if diff > 180.0 { diff = 360.0 - diff }
        return diff
    }

    private static func bearingDegrees(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let phi1 = lat1 * .pi / 180.0
        let phi2 = lat2 * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let y = sin(dLon) * cos(phi2)
        let x = cos(phi1) * sin(phi2) - sin(phi1) * cos(phi2) * cos(dLon)
        return atan2(y, x) * 180.0 / .pi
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
