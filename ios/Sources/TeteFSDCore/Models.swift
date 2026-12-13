import Foundation

public struct AppConfiguration: Codable, Equatable, Sendable {
    public var grafanaURL: String
    public var grafanaToken: String
    public var companionURL: String
    public var datasourceUID: String
    public var carID: Int

    public init(
        grafanaURL: String = "",
        grafanaToken: String = "",
        companionURL: String = "",
        datasourceUID: String = "",
        carID: Int = 1
    ) {
        self.grafanaURL = grafanaURL
        self.grafanaToken = grafanaToken
        self.companionURL = companionURL
        self.datasourceUID = datasourceUID
        self.carID = carID
    }

    public var isConfigured: Bool {
        !grafanaURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !grafanaToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct VehicleOverview: Codable, Equatable, Sendable {
    public var carName: String
    public var vin: String
    public var model: String
    public var state: String
    public var stateSince: Date?
    public var batteryLevel: Int
    public var ratedRangeKm: Double
    public var odometerKm: Double
    public var insideTemp: Double?
    public var outsideTemp: Double?
    public var tpmsFL: Double?
    public var tpmsFR: Double?
    public var tpmsRL: Double?
    public var tpmsRR: Double?
    public var latitude: Double
    public var longitude: Double
    public var updatedAt: Date
    public var efficiencyWhPerKm: Double?
    public var softwareVersion: String?
    public var elevationMeters: Int?

    public init(
        carName: String,
        vin: String,
        model: String,
        state: String,
        stateSince: Date?,
        batteryLevel: Int,
        ratedRangeKm: Double,
        odometerKm: Double,
        insideTemp: Double?,
        outsideTemp: Double?,
        tpmsFL: Double?,
        tpmsFR: Double?,
        tpmsRL: Double?,
        tpmsRR: Double?,
        latitude: Double,
        longitude: Double,
        updatedAt: Date,
        efficiencyWhPerKm: Double?,
        softwareVersion: String? = nil,
        elevationMeters: Int? = nil
    ) {
        self.carName = carName
        self.vin = vin
        self.model = model
        self.state = state
        self.stateSince = stateSince
        self.batteryLevel = batteryLevel
        self.ratedRangeKm = ratedRangeKm
        self.odometerKm = odometerKm
        self.insideTemp = insideTemp
        self.outsideTemp = outsideTemp
        self.tpmsFL = tpmsFL
        self.tpmsFR = tpmsFR
        self.tpmsRL = tpmsRL
        self.tpmsRR = tpmsRR
        self.latitude = latitude
        self.longitude = longitude
        self.updatedAt = updatedAt
        self.efficiencyWhPerKm = efficiencyWhPerKm
        self.softwareVersion = softwareVersion
        self.elevationMeters = elevationMeters
    }

    public var stateLabelChinese: String {
        switch state.lowercased() {
        case "online": return "在线"
        case "asleep": return "已休眠"
        case "offline": return "离线"
        case "driving": return "行驶中"
        case "charging": return "充电中"
        case "suspended": return "准备休眠"
        default: return state
        }
    }
}

public enum DriveFSDEra: String, Equatable, Sendable {
    case preFSD
    case fsdBeforeTelemetry
    case postTelemetryPendingThreshold
    case telemetryTracked
}

public struct DriveRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: Int
    public var startDate: Date
    public var endDate: Date?
    public var startAddress: String
    public var endAddress: String
    public var distanceKm: Double
    public var durationMin: Int
    public var startSoc: Int?
    public var endSoc: Int?
    public var speedMaxKmh: Int?
    public var fsdKm: Double?
    public var fsdPercentage: Double?
    public var fsdVersion: String?
    public var rawFsdKm: Double?
    public var rawFsdPercentage: Double?
    public var sampledTotalKm: Double?
    public var outsideTempAvg: Double?
    public var insideTempAvg: Double?
    public var powerMaxKw: Int?
    public var powerMinKw: Int?
    public var startRatedRangeKm: Double?
    public var endRatedRangeKm: Double?
    public var ascentMeters: Int?
    public var descentMeters: Int?

    public init(
        id: Int,
        startDate: Date,
        endDate: Date?,
        startAddress: String,
        endAddress: String,
        distanceKm: Double,
        durationMin: Int,
        startSoc: Int?,
        endSoc: Int?,
        speedMaxKmh: Int?,
        fsdKm: Double? = nil,
        fsdPercentage: Double? = nil,
        fsdVersion: String? = nil,
        rawFsdKm: Double? = nil,
        rawFsdPercentage: Double? = nil,
        sampledTotalKm: Double? = nil,
        outsideTempAvg: Double? = nil,
        insideTempAvg: Double? = nil,
        powerMaxKw: Int? = nil,
        powerMinKw: Int? = nil,
        startRatedRangeKm: Double? = nil,
        endRatedRangeKm: Double? = nil,
        ascentMeters: Int? = nil,
        descentMeters: Int? = nil
    ) {
        self.id = id
        self.startDate = startDate
        self.endDate = endDate
        self.startAddress = startAddress
        self.endAddress = endAddress
        self.distanceKm = distanceKm
        self.durationMin = durationMin
        self.startSoc = startSoc
        self.endSoc = endSoc
        self.speedMaxKmh = speedMaxKmh
        self.fsdKm = fsdKm
        self.fsdPercentage = fsdPercentage
        self.fsdVersion = fsdVersion
        self.rawFsdKm = rawFsdKm
        self.rawFsdPercentage = rawFsdPercentage
        self.sampledTotalKm = sampledTotalKm
        self.outsideTempAvg = outsideTempAvg
        self.insideTempAvg = insideTempAvg
        self.powerMaxKw = powerMaxKw
        self.powerMinKw = powerMinKw
        self.startRatedRangeKm = startRatedRangeKm
        self.endRatedRangeKm = endRatedRangeKm
        self.ascentMeters = ascentMeters
        self.descentMeters = descentMeters
    }

    public var manualKm: Double? {
        guard let fsdKm else { return nil }
        return max(0, distanceKm - fsdKm)
    }

    public var socDelta: Int? {
        guard let s = startSoc, let e = endSoc else { return nil }
        return s - e
    }

    public var formattedFSDVersionBadge: String? {
        guard let raw = fsdVersion?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("202") {
            return "固件 \(raw)"
        }
        if raw.lowercased().hasPrefix("v") {
            return "FSD \(raw)"
        }
        return "FSD v\(raw)"
    }

    public func fsdEra(activatedAt: Date?, telemetryEnabledAt: Date? = nil) -> DriveFSDEra {
        if fsdPercentage != nil {
            return .telemetryTracked
        }
        if let activatedAt, startDate < activatedAt {
            return .preFSD
        }
        if let telemetryEnabledAt, startDate >= telemetryEnabledAt {
            return .postTelemetryPendingThreshold
        }
        return .fsdBeforeTelemetry
    }
}

public struct DriveTrackPoint: Identifiable, Codable, Equatable, Sendable {
    public var id: Int
    public var date: Date
    public var latitude: Double
    public var longitude: Double
    public var speedKmh: Int
    public var powerKw: Int
    public var batteryLevel: Int
    public var odometerKm: Double?
    public var elevationMeters: Int?
    public var outsideTemp: Double?
    public var ratedRangeKm: Double?

    public init(
        id: Int,
        date: Date,
        latitude: Double,
        longitude: Double,
        speedKmh: Int,
        powerKw: Int,
        batteryLevel: Int,
        odometerKm: Double? = nil,
        elevationMeters: Int? = nil,
        outsideTemp: Double? = nil,
        ratedRangeKm: Double? = nil
    ) {
        self.id = id
        self.date = date
        self.latitude = latitude
        self.longitude = longitude
        self.speedKmh = speedKmh
        self.powerKw = powerKw
        self.batteryLevel = batteryLevel
        self.odometerKm = odometerKm
        self.elevationMeters = elevationMeters
        self.outsideTemp = outsideTemp
        self.ratedRangeKm = ratedRangeKm
    }
}

public enum ChargerTier: String, Codable, CaseIterable, Identifiable, Sendable {
    case homeAC = "homeAC"
    case fastDC = "fastDC"
    case supercharger = "supercharger"

    public var id: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .homeAC: return "家充"
        case .fastDC: return "快充"
        case .supercharger: return "超充"
        }
    }

    public var fullTitle: String {
        switch self {
        case .homeAC: return "居民家充 (交流慢充)"
        case .fastDC: return "直流快充"
        case .supercharger: return "超级充电"
        }
    }
}

public enum HomeTariffBand: String, Codable, CaseIterable, Identifiable, Sendable {
    case valley = "valley"
    case flat = "flat"
    case peak = "peak"
    case sharpPeak = "sharpPeak"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .valley: return "谷段"
        case .flat: return "平段"
        case .peak: return "峰段"
        case .sharpPeak: return "尖段"
        }
    }

    public var timeSlotDescription: String {
        switch self {
        case .valley: return "23:00 - 次日07:00"
        case .flat: return "07:00 - 17:00"
        case .peak: return "17:00 - 20:00 / 22:00 - 23:00"
        case .sharpPeak: return "20:00 - 22:00"
        }
    }
}

/// 国网湖北省电力有限公司 · 居民充电桩分时电价 + 快充/超充默认单价配置
public struct ChargeTariffSchedule: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var valleyPrice: Double      // 谷段 23:00-次日07:00: 0.43 元/度
    public var flatPrice: Double        // 平段 07:00-17:00: 0.58 元/度
    public var peakPrice: Double        // 峰段 17:00-20:00, 22:00-23:00: 0.68 元/度
    public var sharpPeakPrice: Double   // 尖段 20:00-22:00: 0.78 元/度
    public var fastDCPrice: Double      // 快充默认: 1.00 元/度
    public var superchargerPrice: Double // 超充默认: 1.50 元/度

    public init(
        isEnabled: Bool = true,
        valleyPrice: Double = 0.43,
        flatPrice: Double = 0.58,
        peakPrice: Double = 0.68,
        sharpPeakPrice: Double = 0.78,
        fastDCPrice: Double = 1.00,
        superchargerPrice: Double = 1.50
    ) {
        self.isEnabled = isEnabled
        self.valleyPrice = max(0, valleyPrice)
        self.flatPrice = max(0, flatPrice)
        self.peakPrice = max(0, peakPrice)
        self.sharpPeakPrice = max(0, sharpPeakPrice)
        self.fastDCPrice = max(0, fastDCPrice)
        self.superchargerPrice = max(0, superchargerPrice)
    }

    public static let hubeiStateGridDefault = ChargeTariffSchedule()

    public func price(for band: HomeTariffBand) -> Double {
        switch band {
        case .valley: return valleyPrice
        case .flat: return flatPrice
        case .peak: return peakPrice
        case .sharpPeak: return sharpPeakPrice
        }
    }
}

public struct ChargeRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: Int
    public var startDate: Date
    public var endDate: Date?
    public var address: String
    public var energyAddedKwh: Double
    public var energyUsedKwh: Double?
    public var startSoc: Int
    public var endSoc: Int
    public var durationMin: Int
    public var startRatedRangeKm: Double?
    public var endRatedRangeKm: Double?
    public var outsideTempAvg: Double?
    public var cost: Double?
    public var latitude: Double?
    public var longitude: Double?
    public var maxPowerKw: Double?
    public var isFastCharger: Bool?
    public var fastChargerBrand: String?
    public var fastChargerType: String?

    public init(
        id: Int,
        startDate: Date,
        endDate: Date?,
        address: String,
        energyAddedKwh: Double,
        startSoc: Int,
        endSoc: Int,
        durationMin: Int,
        energyUsedKwh: Double? = nil,
        startRatedRangeKm: Double? = nil,
        endRatedRangeKm: Double? = nil,
        outsideTempAvg: Double? = nil,
        cost: Double? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        maxPowerKw: Double? = nil,
        isFastCharger: Bool? = nil,
        fastChargerBrand: String? = nil,
        fastChargerType: String? = nil
    ) {
        self.id = id
        self.startDate = startDate
        self.endDate = endDate
        self.address = address
        self.energyAddedKwh = energyAddedKwh
        self.startSoc = startSoc
        self.endSoc = endSoc
        self.durationMin = durationMin
        self.energyUsedKwh = energyUsedKwh
        self.startRatedRangeKm = startRatedRangeKm
        self.endRatedRangeKm = endRatedRangeKm
        self.outsideTempAvg = outsideTempAvg
        self.cost = cost
        self.latitude = latitude
        self.longitude = longitude
        self.maxPowerKw = maxPowerKw
        self.isFastCharger = isFastCharger
        self.fastChargerBrand = fastChargerBrand
        self.fastChargerType = fastChargerType
    }

    public var estimatedPowerKw: Double {
        let peak = maxPowerKw ?? 0
        let avg: Double = durationMin > 0 ? (energyAddedKwh / (Double(durationMin) / 60.0)) : 0
        return max(peak, avg)
    }

    /// Automatically classifies Home AC (e.g. 3.5/7/11 kW Tesla Wall Connector where `fast_charger_present == false` and `fast_charger_type == "ACSingleWireCAN"`) vs third-party DC Fast Charger vs Tesla Supercharger.
    public var detectedChargerTier: ChargerTier {
        let lowerAddr = address.lowercased()
        let lowerType = (fastChargerType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lowerBrand = (fastChargerBrand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let power = estimatedPowerKw

        if lowerAddr.contains("超充") || lowerAddr.contains("超级充电") || lowerAddr.contains("supercharger") {
            return .supercharger
        }

        // Tesla Home Wall Connector reports fast_charger_present = false, fast_charger_brand = "Tesla", fast_charger_type = "ACSingleWireCAN", power <= 11.5 kW
        let isExplicitAC = (lowerType.contains("ac") && isFastCharger != true && power < 18.0)
        if isExplicitAC {
            return .homeAC
        }

        let isDC = (isFastCharger == true) || (power >= 18.0) || (lowerType == "gb" || lowerType == "combo" || lowerType == "chademo" || lowerType == "mcsinglewirecan")
        if isDC {
            if lowerBrand == "tesla" || power >= 110.0 {
                return .supercharger
            }
            return .fastDC
        }

        if lowerAddr.contains("快充") {
            return .fastDC
        }
        return .homeAC
    }

    public var addedRangeKm: Double? {
        guard let s = startRatedRangeKm, let e = endRatedRangeKm else { return nil }
        return max(0, e - s)
    }

    public var chargingEfficiencyPct: Double? {
        guard let used = energyUsedKwh, used > 0.1, energyAddedKwh > 0 else { return nil }
        return min(100.0, (energyAddedKwh / used) * 100.0)
    }

    public func billableEnergyKwh(basis: ChargeBillingBasis) -> Double {
        switch basis {
        case .energyAdded:
            return max(0, energyAddedKwh)
        case .energyUsed:
            if let used = energyUsedKwh, used > 0.01 {
                return max(0, used)
            }
            return max(0, energyAddedKwh)
        }
    }
}

public enum ChargeBillingBasis: String, Codable, CaseIterable, Identifiable, Sendable {
    case energyAdded = "energyAdded"
    case energyUsed = "energyUsed"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .energyAdded: return "按充入电量 (+kWh)"
        case .energyUsed: return "按桩端耗电 (含损耗)"
        }
    }

    public var shortTitle: String {
        switch self {
        case .energyAdded: return "充入电量"
        case .energyUsed: return "桩端耗电"
        }
    }
}

public struct ChargeCostOverride: Codable, Equatable, Sendable {
    public var totalCost: Double
    public var unitPricePerKwh: Double?
    public var updatedAt: Date

    public init(totalCost: Double, unitPricePerKwh: Double? = nil, updatedAt: Date = Date()) {
        self.totalCost = max(0, totalCost)
        self.unitPricePerKwh = unitPricePerKwh.map { max(0, $0) }
        self.updatedAt = updatedAt
    }
}

public struct HomeTimeOfUseBreakdown: Equatable, Sendable {
    public let weightedUnitPrice: Double
    public let valleyFraction: Double
    public let flatFraction: Double
    public let peakFraction: Double
    public let sharpPeakFraction: Double

    public var activeBands: [HomeTariffBand] {
        var bands: [HomeTariffBand] = []
        if sharpPeakFraction > 0.01 { bands.append(.sharpPeak) }
        if peakFraction > 0.01 { bands.append(.peak) }
        if flatFraction > 0.01 { bands.append(.flat) }
        if valleyFraction > 0.01 { bands.append(.valley) }
        return bands
    }

    public var summaryLabel: String {
        if valleyFraction >= 0.985 { return "家充·谷段" }
        if flatFraction >= 0.985 { return "家充·平段" }
        if peakFraction >= 0.985 { return "家充·峰段" }
        if sharpPeakFraction >= 0.985 { return "家充·尖段" }
        let names = activeBands.map { String($0.title.prefix(1)) }.joined(separator: "+")
        return names.isEmpty ? "家充分时" : "家充分时(\(names))"
    }
}

public struct ResolvedChargeCost: Equatable, Sendable {
    public enum Source: String, Equatable, Sendable {
        case customOverride = "customOverride"
        case databaseCost = "databaseCost"
        case homeTimeOfUse = "homeTimeOfUse"
        case tierDefault = "tierDefault"
        case defaultPrice = "defaultPrice"

        public var label: String {
            switch self {
            case .customOverride: return "手动改价"
            case .databaseCost: return "记录原价"
            case .homeTimeOfUse: return "家充分时"
            case .tierDefault: return "默认电价"
            case .defaultPrice: return "默认单价"
            }
        }
    }

    public let totalCost: Double
    public let unitPricePerKwh: Double
    public let energyKwh: Double
    public let source: Source
    public let chargerTier: ChargerTier
    public let rateDetailLabel: String
    public let touBreakdown: HomeTimeOfUseBreakdown?

    public init(
        totalCost: Double,
        unitPricePerKwh: Double,
        energyKwh: Double,
        source: Source,
        chargerTier: ChargerTier = .homeAC,
        rateDetailLabel: String = "",
        touBreakdown: HomeTimeOfUseBreakdown? = nil
    ) {
        self.totalCost = totalCost
        self.unitPricePerKwh = unitPricePerKwh
        self.energyKwh = energyKwh
        self.source = source
        self.chargerTier = chargerTier
        self.rateDetailLabel = rateDetailLabel.isEmpty ? source.label : rateDetailLabel
        self.touBreakdown = touBreakdown
    }
}

public enum ChargePricingResolver {
    private static let shanghaiTimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current

    public static func parseDecimalInput(_ raw: String) -> Double? {
        let cleaned = raw
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "元", with: "")
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let v = Double(cleaned), v.isFinite, v >= 0 else {
            return nil
        }
        return v
    }

    public static func computeTotalCost(unitPrice: Double, energyKwh: Double) -> Double {
        max(0, unitPrice) * max(0, energyKwh)
    }

    public static func computeUnitPrice(totalCost: Double, energyKwh: Double) -> Double {
        guard energyKwh > 0.0001 else { return 0 }
        return max(0, totalCost) / energyKwh
    }

    public static func formatUnitPriceInput(_ value: Double) -> String {
        let s = String(format: "%.4f", max(0, value))
        var trimmed = s.replacingOccurrences(of: #"(\.\d*?[1-9])0+$"#, with: "$1", options: .regularExpression)
        trimmed = trimmed.replacingOccurrences(of: #"\.0000$"#, with: ".00", options: .regularExpression)
        return trimmed
    }

    /// Returns the State Grid Hubei residential EV tariff band at a specific instant in `timeZone` (`Asia/Shanghai` by default).
    public static func tariffBand(at date: Date, timeZone: TimeZone? = nil) -> HomeTariffBand {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone ?? shanghaiTimeZone
        let hour = cal.component(.hour, from: date)
        if hour >= 23 || hour < 7 {
            return .valley
        } else if hour < 17 {
            return .flat
        } else if hour < 20 {
            return .peak
        } else if hour < 22 {
            return .sharpPeak
        } else {
            return .peak // 22:00 - 23:00
        }
    }

    /// Integrates `[startDate, endDate]` across exact daily State Grid Hubei tariff boundaries (`07:00, 17:00, 20:00, 22:00, 23:00, 24:00`).
    public static func calculateHomeTimeOfUse(
        startDate: Date,
        endDate: Date?,
        durationMin: Int,
        schedule: ChargeTariffSchedule,
        timeZone: TimeZone? = nil
    ) -> HomeTimeOfUseBreakdown {
        let tz = timeZone ?? shanghaiTimeZone
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz

        let resolvedEnd: Date = {
            if let e = endDate, e.timeIntervalSince(startDate) >= 1.0 {
                return e
            }
            if durationMin > 0 {
                return startDate.addingTimeInterval(Double(durationMin) * 60.0)
            }
            return startDate
        }()

        let totalSpan = resolvedEnd.timeIntervalSince(startDate)
        guard totalSpan >= 1.0 else {
            let band = tariffBand(at: startDate, timeZone: tz)
            return HomeTimeOfUseBreakdown(
                weightedUnitPrice: schedule.price(for: band),
                valleyFraction: band == .valley ? 1.0 : 0.0,
                flatFraction: band == .flat ? 1.0 : 0.0,
                peakFraction: band == .peak ? 1.0 : 0.0,
                sharpPeakFraction: band == .sharpPeak ? 1.0 : 0.0
            )
        }

        // Daily band intervals in hours from local midnight:
        // [0, 7): valley, [7, 17): flat, [17, 20): peak, [20, 22): sharpPeak, [22, 23): peak, [23, 24): valley
        let dailySegments: [(startHour: Int, endHour: Int, band: HomeTariffBand)] = [
            (0, 7, .valley),
            (7, 17, .flat),
            (17, 20, .peak),
            (20, 22, .sharpPeak),
            (22, 23, .peak),
            (23, 24, .valley)
        ]

        var valleySec = 0.0
        var flatSec = 0.0
        var peakSec = 0.0
        var sharpSec = 0.0

        var dayCursor = cal.startOfDay(for: startDate)
        var safetyCounter = 0
        while dayCursor < resolvedEnd && safetyCounter < 14 {
            safetyCounter += 1
            guard let nextDay = cal.date(byAdding: .day, value: 1, to: dayCursor) else { break }

            for seg in dailySegments {
                let segStart: Date
                if seg.startHour == 0 {
                    segStart = dayCursor
                } else {
                    segStart = cal.date(bySettingHour: seg.startHour, minute: 0, second: 0, of: dayCursor) ?? dayCursor.addingTimeInterval(Double(seg.startHour) * 3600.0)
                }
                let segEnd: Date
                if seg.endHour == 24 {
                    segEnd = nextDay
                } else {
                    segEnd = cal.date(bySettingHour: seg.endHour, minute: 0, second: 0, of: dayCursor) ?? dayCursor.addingTimeInterval(Double(seg.endHour) * 3600.0)
                }

                let overlapStart = max(startDate, segStart)
                let overlapEnd = min(resolvedEnd, segEnd)
                let overlap = overlapEnd.timeIntervalSince(overlapStart)
                if overlap > 0 {
                    switch seg.band {
                    case .valley: valleySec += overlap
                    case .flat: flatSec += overlap
                    case .peak: peakSec += overlap
                    case .sharpPeak: sharpSec += overlap
                    }
                }
            }
            dayCursor = nextDay
        }

        let accumTotal = valleySec + flatSec + peakSec + sharpSec
        guard accumTotal > 0.001 else {
            let band = tariffBand(at: startDate, timeZone: tz)
            return HomeTimeOfUseBreakdown(
                weightedUnitPrice: schedule.price(for: band),
                valleyFraction: band == .valley ? 1.0 : 0.0,
                flatFraction: band == .flat ? 1.0 : 0.0,
                peakFraction: band == .peak ? 1.0 : 0.0,
                sharpPeakFraction: band == .sharpPeak ? 1.0 : 0.0
            )
        }

        let fValley = valleySec / accumTotal
        let fFlat = flatSec / accumTotal
        let fPeak = peakSec / accumTotal
        let fSharp = sharpSec / accumTotal

        let weightedPrice =
            fValley * schedule.valleyPrice +
            fFlat * schedule.flatPrice +
            fPeak * schedule.peakPrice +
            fSharp * schedule.sharpPeakPrice

        return HomeTimeOfUseBreakdown(
            weightedUnitPrice: weightedPrice,
            valleyFraction: fValley,
            flatFraction: fFlat,
            peakFraction: fPeak,
            sharpPeakFraction: fSharp
        )
    }

    public static func resolve(
        for charge: ChargeRecord,
        overrides: [Int: ChargeCostOverride],
        defaultUnitPrice: Double?,
        billingBasis: ChargeBillingBasis = .energyAdded,
        tariffSchedule: ChargeTariffSchedule? = nil,
        timeZone: TimeZone? = nil
    ) -> ResolvedChargeCost? {
        let kwh = charge.billableEnergyKwh(basis: billingBasis)
        let tier = charge.detectedChargerTier

        if let custom = overrides[charge.id] {
            let unit = custom.unitPricePerKwh ?? computeUnitPrice(totalCost: custom.totalCost, energyKwh: kwh)
            return ResolvedChargeCost(
                totalCost: custom.totalCost,
                unitPricePerKwh: unit,
                energyKwh: kwh,
                source: .customOverride,
                chargerTier: tier,
                rateDetailLabel: "手动改价"
            )
        }
        if let dbCost = charge.cost, dbCost.isFinite, dbCost > 0.0001 {
            return ResolvedChargeCost(
                totalCost: dbCost,
                unitPricePerKwh: computeUnitPrice(totalCost: dbCost, energyKwh: kwh),
                energyKwh: kwh,
                source: .databaseCost,
                chargerTier: tier,
                rateDetailLabel: "记录原价"
            )
        }
        if let schedule = tariffSchedule, schedule.isEnabled {
            switch tier {
            case .homeAC:
                let tou = calculateHomeTimeOfUse(
                    startDate: charge.startDate,
                    endDate: charge.endDate,
                    durationMin: charge.durationMin,
                    schedule: schedule,
                    timeZone: timeZone
                )
                return ResolvedChargeCost(
                    totalCost: computeTotalCost(unitPrice: tou.weightedUnitPrice, energyKwh: kwh),
                    unitPricePerKwh: tou.weightedUnitPrice,
                    energyKwh: kwh,
                    source: .homeTimeOfUse,
                    chargerTier: .homeAC,
                    rateDetailLabel: tou.summaryLabel,
                    touBreakdown: tou
                )
            case .fastDC:
                let unit = schedule.fastDCPrice
                return ResolvedChargeCost(
                    totalCost: computeTotalCost(unitPrice: unit, energyKwh: kwh),
                    unitPricePerKwh: unit,
                    energyKwh: kwh,
                    source: .tierDefault,
                    chargerTier: .fastDC,
                    rateDetailLabel: "快充默认"
                )
            case .supercharger:
                let unit = schedule.superchargerPrice
                return ResolvedChargeCost(
                    totalCost: computeTotalCost(unitPrice: unit, energyKwh: kwh),
                    unitPricePerKwh: unit,
                    energyKwh: kwh,
                    source: .tierDefault,
                    chargerTier: .supercharger,
                    rateDetailLabel: "超充默认"
                )
            }
        }
        if let defPrice = defaultUnitPrice, defPrice.isFinite, defPrice >= 0 {
            return ResolvedChargeCost(
                totalCost: computeTotalCost(unitPrice: defPrice, energyKwh: kwh),
                unitPricePerKwh: defPrice,
                energyKwh: kwh,
                source: .defaultPrice,
                chargerTier: tier,
                rateDetailLabel: "默认单价"
            )
        }
        return nil
    }
}

/// Converts OpenStreetMap Nominatim `addresses` rows from TeslaMate into detailed, natural Chinese addresses (e.g. `"武汉市汉阳区洲头街道两湖路 · 龙湖春江彼岸"` instead of bare `"两湖路"`).
public enum TeslaMateAddressFormatter {
    private static let countryTokens: Set<String> = ["中国", "中华人民共和国", "China", "CN", "PRC"]

    private static func clean(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed != "<invalid>" else {
            return nil
        }
        return trimmed
    }

    private static func isPostalCode(_ token: String) -> Bool {
        guard (5...6).contains(token.count) else { return false }
        return token.unicodeScalars.allSatisfy { CharacterSet.decimalDigits.contains($0) }
    }

    private static func isProvinceLevel(_ token: String, stateHint: String?) -> Bool {
        if let st = stateHint, token == st { return true }
        return token.hasSuffix("省")
            || token.hasSuffix("自治区")
            || token.hasSuffix("特别行政区")
    }

    private static func isAdminUnit(_ token: String) -> Bool {
        let suffixes = ["市", "州", "盟", "地区", "区", "县", "旗", "街道", "镇", "乡", "苏木"]
        return suffixes.contains { token.hasSuffix($0) } || token.contains("街道（") || token.contains("街道(")
    }

    private static func isResidentialQuarterNoise(_ token: String) -> Bool {
        token.hasSuffix("社区") || token.hasSuffix("居委会") || token.hasSuffix("村委会")
    }

    public static func format(
        geofence: String? = nil,
        displayName: String? = nil,
        state: String? = nil,
        city: String? = nil,
        county: String? = nil,
        neighbourhood: String? = nil,
        road: String? = nil,
        houseNumber: String? = nil,
        poiName: String? = nil,
        fallback: String
    ) -> String {
        let cleanGeo = clean(geofence)
        let cleanDisp = clean(displayName)
        let cleanState = clean(state)
        let cleanCity = clean(city)
        let cleanCounty = clean(county)
        let cleanNb = clean(neighbourhood)
        let cleanRoad = clean(road)
        let cleanHouse = clean(houseNumber)
        let cleanPOI = clean(poiName)

        let roadWithHouse: String? = {
            guard let r = cleanRoad else { return nil }
            guard let h = cleanHouse else { return r }
            if r.contains(h) { return r }
            let digitsOnly = h.unicodeScalars.allSatisfy { CharacterSet.decimalDigits.contains($0) || $0 == "-" }
            return digitsOnly ? "\(r)\(h)号" : "\(r)\(h)"
        }()

        var detailed = ""

        if let disp = cleanDisp {
            // Nominatim display_name is ordered from finest (road/POI) -> coarsest (postcode, country)
            let rawParts = disp
                .replacingOccurrences(of: "，", with: ",")
                .components(separatedBy: ",")
                .compactMap { clean($0) }

            var filtered = rawParts.filter { tok in
                !countryTokens.contains(tok) && !isPostalCode(tok)
            }
            if filtered.count > 1 {
                let withoutProv = filtered.filter { !isProvinceLevel($0, stateHint: cleanState) }
                if !withoutProv.isEmpty {
                    filtered = withoutProv
                }
            }

            // Reverse into Chinese macroscopic -> microscopic order: [市, 区/县, 街道, 路名, 小区/商场]
            var ordered: [String] = []
            for tok in filtered.reversed() {
                if ordered.last != tok {
                    ordered.append(tok)
                }
            }

            // Drop redundant "XX社区" when we already have subdistrict ("XX街道") + road/POI
            let hasSubdistrict = ordered.contains { $0.contains("街道") || $0.hasSuffix("镇") || $0.hasSuffix("乡") }
            if hasSubdistrict && ordered.count >= 4 {
                let pruned = ordered.filter { !isResidentialQuarterNoise($0) }
                if pruned.count >= 3 {
                    ordered = pruned
                }
            }

            // Clean bureaucratic duplicate like ["东湖生态旅游风景区", "东湖风景区街道（洪山）"] when no road exists
            if cleanRoad == nil && ordered.count >= 3 {
                let last = ordered[ordered.count - 1]
                let prev = ordered[ordered.count - 2]
                if (last.contains("街道（") || last.contains("街道(")) && prev.contains("风景区") {
                    ordered.removeLast()
                }
            }

            // Replace bare road token with road + houseNumber if houseNumber is present
            if let r = cleanRoad, let rh = roadWithHouse, r != rh {
                for i in ordered.indices where ordered[i] == r {
                    ordered[i] = rh
                }
            }

            // In Nominatim, polygon POI/estate (e.g. "龙湖春江彼岸", "武汉恒隆广场") often sits one level broader than the matched road segment ("两湖路", "游艺路").
            // Swap `[..., POI, road]` -> `[..., road, "· POI"]` for natural Chinese reading order!
            if ordered.count >= 2 {
                let lastIdx = ordered.count - 1
                let prevIdx = ordered.count - 2
                let lastTok = ordered[lastIdx]
                let prevTok = ordered[prevIdx]
                let lastIsRoad = (lastTok == cleanRoad || lastTok == roadWithHouse)
                if lastIsRoad && !isAdminUnit(prevTok) && !isResidentialQuarterNoise(prevTok) && prevTok != lastTok {
                    ordered[prevIdx] = lastTok
                    ordered[lastIdx] = "·\(prevTok)"
                } else if !lastIsRoad && (prevTok == cleanRoad || prevTok == roadWithHouse) && !isAdminUnit(lastTok) {
                    ordered[lastIdx] = "·\(lastTok)"
                }
            }

            detailed = ordered.joined()
        } else {
            // Structured fallback when display_name is absent
            var parts: [String] = []
            for candidate in [cleanCity, cleanCounty, cleanNb, roadWithHouse] {
                if let c = candidate, !parts.contains(c) {
                    parts.append(c)
                }
            }
            if let poi = cleanPOI, poi != cleanRoad, poi != roadWithHouse, !parts.contains(poi) {
                if parts.isEmpty {
                    parts.append(poi)
                } else {
                    parts.append("·\(poi)")
                }
            }
            detailed = parts.joined()
        }

        if let geo = cleanGeo {
            if detailed.isEmpty || detailed == geo {
                return geo
            }
            if detailed.contains(geo) {
                return detailed
            }
            return "\(geo)·\(detailed)"
        }

        if !detailed.isEmpty {
            return detailed
        }
        return clean(fallback) ?? "未知位置"
    }
}

public struct ChargeCurvePoint: Identifiable, Codable, Equatable, Sendable {
    public var id: Int
    public var date: Date
    public var batteryLevel: Int
    public var powerKw: Double
    public var voltageV: Int
    public var currentA: Int
    public var energyAddedKwh: Double
    public var ratedRangeKm: Double?
    public var outsideTemp: Double?
    public var chargerPhases: Int?
    public var fastChargerType: String?

    public init(
        id: Int,
        date: Date,
        batteryLevel: Int,
        powerKw: Double,
        voltageV: Int,
        currentA: Int,
        energyAddedKwh: Double,
        ratedRangeKm: Double? = nil,
        outsideTemp: Double? = nil,
        chargerPhases: Int? = nil,
        fastChargerType: String? = nil
    ) {
        self.id = id
        self.date = date
        self.batteryLevel = batteryLevel
        self.powerKw = powerKw
        self.voltageV = voltageV
        self.currentA = currentA
        self.energyAddedKwh = energyAddedKwh
        self.ratedRangeKm = ratedRangeKm
        self.outsideTemp = outsideTemp
        self.chargerPhases = chargerPhases
        self.fastChargerType = fastChargerType
    }
}

public struct FirmwareUpdateRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: Int
    public var startDate: Date
    public var version: String

    public init(id: Int, startDate: Date, version: String) {
        self.id = id
        self.startDate = startDate
        self.version = version
    }
}

public struct FSDSummary: Codable, Equatable, Sendable {
    public var vin: String
    public var trackedDrives: Int
    public var totalKm: Double
    public var fsdKm: Double
    public var fsdPercentage: Double
    public var fsdVersion: String?
    public var telemetryConfigured: Bool
    public var calibrationMode: String?
    public var fsdActivatedDate: String?
    public var fsdActivatedAt: String?
    public var fsdActivatedOdometerKm: Double?
    public var currentOdometerKm: Double?
    public var telemetryEnabledAt: String?
    public var trackedTotalKm: Double?
    public var trackedFsdKm: Double?
    public var untrackedTotalKm: Double?
    public var untrackedFsdKm: Double?
    public var preFsdExcludedKm: Double?

    enum CodingKeys: String, CodingKey {
        case vin
        case trackedDrives = "tracked_drives"
        case totalKm = "total_km"
        case fsdKm = "fsd_km"
        case fsdPercentage = "fsd_percentage"
        case fsdVersion = "fsd_version"
        case telemetryConfigured = "telemetry_configured"
        case calibrationMode = "calibration_mode"
        case fsdActivatedDate = "fsd_activated_date"
        case fsdActivatedAt = "fsd_activated_at"
        case fsdActivatedOdometerKm = "fsd_activated_odometer_km"
        case currentOdometerKm = "current_odometer_km"
        case telemetryEnabledAt = "telemetry_enabled_at"
        case trackedTotalKm = "tracked_total_km"
        case trackedFsdKm = "tracked_fsd_km"
        case untrackedTotalKm = "untracked_total_km"
        case untrackedFsdKm = "untracked_fsd_km"
        case preFsdExcludedKm = "pre_fsd_excluded_km"
    }
}

public struct DriveFSDNotification: Identifiable, Codable, Equatable, Sendable {
    public var id: Int
    public var driveId: Int?
    public var title: String
    public var body: String
    public var totalKm: Double
    public var fsdKm: Double
    public var fsdPercentage: Double
    public var fsdVersion: String?
    public var createdAt: String

    public init(
        id: Int,
        driveId: Int?,
        title: String,
        body: String,
        totalKm: Double,
        fsdKm: Double,
        fsdPercentage: Double,
        fsdVersion: String?,
        createdAt: String
    ) {
        self.id = id
        self.driveId = driveId
        self.title = title
        self.body = body
        self.totalKm = totalKm
        self.fsdKm = fsdKm
        self.fsdPercentage = fsdPercentage
        self.fsdVersion = fsdVersion
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case driveId = "drive_id"
        case title
        case body
        case totalKm = "total_km"
        case fsdKm = "fsd_km"
        case fsdPercentage = "fsd_percentage"
        case fsdVersion = "fsd_version"
        case createdAt = "created_at"
    }
}

public struct FleetSetupStatus: Codable, Equatable, Sendable {
    public var domain: String
    public var telemetryHost: String
    public var telemetryPort: Int
    public var publicKeyURL: String
    public var redirectURI: String
    public var virtualKeyURL: String
    public var clientID: String
    public var hasClientSecret: Bool
    public var vin: String
    public var barkURL: String
    public var partnerRegistered: Bool
    public var oauthConnected: Bool
    public var keyPaired: Bool
    public var telemetryConfigured: Bool
    public var fsdActivatedDate: String?
    public var fsdActivatedOdometerKm: Double?
    public var currentOdometerKm: Double?
    public var telemetryEnabledAt: String?

    enum CodingKeys: String, CodingKey {
        case domain
        case telemetryHost = "telemetry_host"
        case telemetryPort = "telemetry_port"
        case publicKeyURL = "public_key_url"
        case redirectURI = "redirect_uri"
        case virtualKeyURL = "virtual_key_url"
        case clientID = "client_id"
        case hasClientSecret = "has_client_secret"
        case vin
        case barkURL = "bark_url"
        case partnerRegistered = "partner_registered"
        case oauthConnected = "oauth_connected"
        case keyPaired = "key_paired"
        case telemetryConfigured = "telemetry_configured"
        case fsdActivatedDate = "fsd_activated_date"
        case fsdActivatedOdometerKm = "fsd_activated_odometer_km"
        case currentOdometerKm = "current_odometer_km"
        case telemetryEnabledAt = "telemetry_enabled_at"
    }
}

public struct RawVehicleStateInterval: Codable, Equatable, Sendable {
    public var state: String
    public var startDate: Date
    public var endDate: Date

    public init(state: String, startDate: Date, endDate: Date) {
        self.state = state
        self.startDate = startDate
        self.endDate = endDate
    }
}

public enum VehicleTimelineStateKind: String, CaseIterable, Codable, Equatable, Sendable {
    case driving = "driving"
    case charging = "charging"
    case online = "online"
    case asleep = "asleep"
    case offline = "offline"

    public var labelChinese: String {
        switch self {
        case .driving: return "行驶"
        case .charging: return "充电"
        case .online: return "在线"
        case .asleep: return "休眠"
        case .offline: return "离线"
        }
    }
}

public struct VehicleTimelineSegment: Identifiable, Equatable, Sendable {
    public var id: Int
    public var kind: VehicleTimelineStateKind
    public var startFraction: Double
    public var endFraction: Double
    public var durationSec: Double

    public init(
        id: Int,
        kind: VehicleTimelineStateKind,
        startFraction: Double,
        endFraction: Double,
        durationSec: Double
    ) {
        self.id = id
        self.kind = kind
        self.startFraction = startFraction
        self.endFraction = endFraction
        self.durationSec = durationSec
    }
}

public struct TodayBoardSummary: Equatable, Sendable {
    public var dayOffset: Int // 0 = 今日, -1 = 昨日
    public var driveCount: Int
    public var totalDistanceKm: Double
    public var totalDurationMin: Int
    public var totalEnergyUsedKwh: Double
    public var avgConsumptionWhPerKm: Double
    public var fsdDistanceKm: Double
    public var fsdPercentage: Double?
    public var timelineSegments: [VehicleTimelineSegment]
    public var drivingSec24h: Double
    public var chargingSec24h: Double
    public var onlineSec24h: Double
    public var asleepSec24h: Double
    public var offlineSec24h: Double
}

public enum TodayBoardAggregator {
    public static func compute(
        dayOffset: Int = 0,
        referenceNow: Date = Date(),
        calendar: Calendar = .current,
        overview: VehicleOverview?,
        drives: [DriveRecord],
        charges: [ChargeRecord],
        recentStates: [RawVehicleStateInterval]
    ) -> TodayBoardSummary {
        let targetDate = calendar.date(byAdding: .day, value: dayOffset, to: referenceNow) ?? referenceNow
        let dayDrives = drives.filter { calendar.isDate($0.startDate, inSameDayAs: targetDate) }

        let driveCount = dayDrives.count
        let totalKm = dayDrives.map(\.distanceKm).reduce(0, +)
        let totalMin = dayDrives.map(\.durationMin).reduce(0, +)

        // TeslaMate baseline vehicle efficiency (e.g. 140 Wh/km = 0.140 kWh/km on Model Y SR)
        let baselineWhPerKm = min(260.0, max(105.0, overview?.efficiencyWhPerKm ?? 140.0))
        let effKwhPerKm = baselineWhPerKm / 1000.0

        var energySumKwh = 0.0
        for d in dayDrives {
            if let sr = d.startRatedRangeKm, let er = d.endRatedRangeKm, sr >= er {
                energySumKwh += max(0.0, (sr - er) * effKwhPerKm)
            } else if let s = d.startSoc, let e = d.endSoc, s >= e {
                energySumKwh += max(0.0, Double(s - e) / 100.0 * 60.0)
            } else if d.distanceKm > 0.01 {
                energySumKwh += d.distanceKm * effKwhPerKm
            }
        }
        let avgWhKm = totalKm > 0.05 ? (energySumKwh * 1000.0 / totalKm) : 0.0

        let trackedDayDrives = dayDrives.filter { $0.fsdKm != nil }
        let trackedDayTotal = trackedDayDrives.map(\.distanceKm).reduce(0, +)
        let trackedDayFsd = trackedDayDrives.compactMap(\.fsdKm).reduce(0, +)
        let dayFsdPct: Double? = trackedDayTotal > 0.05
            ? min(100.0, max(0.0, (trackedDayFsd / trackedDayTotal) * 100.0))
            : nil

        // Build exact 24-hour continuous state timeline over [now - 86400s, now]
        let windowSpanSec: Double = 86_400.0
        let winEnd = referenceNow
        let winStart = winEnd.addingTimeInterval(-windowSpanSec)

        let driveSpans: [(Date, Date)] = drives.compactMap { d in
            let s = d.startDate
            let e = d.endDate ?? (d.durationMin > 0 ? s.addingTimeInterval(Double(d.durationMin) * 60.0) : s)
            guard e > winStart, s < winEnd, e > s else { return nil }
            return (max(winStart, s), min(winEnd, e))
        }

        let chargeSpans: [(Date, Date)] = charges.compactMap { c in
            let s = c.startDate
            let e = c.endDate ?? (c.durationMin > 0 ? s.addingTimeInterval(Double(c.durationMin) * 60.0) : s)
            guard e > winStart, s < winEnd, e > s else { return nil }
            return (max(winStart, s), min(winEnd, e))
        }

        let clippedStates: [(VehicleTimelineStateKind, Date, Date)] = recentStates.compactMap { st in
            guard st.endDate > winStart, st.startDate < winEnd, st.endDate > st.startDate else { return nil }
            let kind = classifyBaseState(st.state)
            return (kind, max(winStart, st.startDate), min(winEnd, st.endDate))
        }

        var boundaryTimestamps: [TimeInterval] = [winStart.timeIntervalSince1970, winEnd.timeIntervalSince1970]
        for (s, e) in driveSpans {
            boundaryTimestamps.append(s.timeIntervalSince1970)
            boundaryTimestamps.append(e.timeIntervalSince1970)
        }
        for (s, e) in chargeSpans {
            boundaryTimestamps.append(s.timeIntervalSince1970)
            boundaryTimestamps.append(e.timeIntervalSince1970)
        }
        for (_, s, e) in clippedStates {
            boundaryTimestamps.append(s.timeIntervalSince1970)
            boundaryTimestamps.append(e.timeIntervalSince1970)
        }
        boundaryTimestamps.sort()

        var dedupBounds: [TimeInterval] = []
        dedupBounds.reserveCapacity(boundaryTimestamps.count)
        for ts in boundaryTimestamps {
            if let last = dedupBounds.last, abs(ts - last) < 0.25 {
                continue
            }
            dedupBounds.append(ts)
        }

        let fallbackKind: VehicleTimelineStateKind = {
            guard let raw = overview?.state else { return .asleep }
            let k = classifyBaseState(raw)
            // Do not smear instantaneous "driving"/"charging" across 24h fallback gaps
            return (k == .driving || k == .charging) ? .online : k
        }()

        var rawSlices: [(kind: VehicleTimelineStateKind, startTs: TimeInterval, endTs: TimeInterval)] = []
        if dedupBounds.count >= 2 {
            for idx in 0..<(dedupBounds.count - 1) {
                let t0 = dedupBounds[idx]
                let t1 = dedupBounds[idx + 1]
                guard t1 > t0 else { continue }
                let midDate = Date(timeIntervalSince1970: 0.5 * (t0 + t1))

                let resolvedKind: VehicleTimelineStateKind
                if driveSpans.contains(where: { midDate >= $0.0 && midDate <= $0.1 }) {
                    resolvedKind = .driving
                } else if chargeSpans.contains(where: { midDate >= $0.0 && midDate <= $0.1 }) {
                    resolvedKind = .charging
                } else if let matched = clippedStates.last(where: { midDate >= $0.1 && midDate <= $0.2 }) {
                    resolvedKind = matched.0
                } else {
                    resolvedKind = fallbackKind
                }

                if let last = rawSlices.last, last.kind == resolvedKind {
                    rawSlices[rawSlices.count - 1].endTs = t1
                } else {
                    rawSlices.append((resolvedKind, t0, t1))
                }
            }
        }

        let winStartTs = winStart.timeIntervalSince1970
        var drivingSec = 0.0
        var chargingSec = 0.0
        var onlineSec = 0.0
        var asleepSec = 0.0
        var offlineSec = 0.0

        var segments: [VehicleTimelineSegment] = []
        segments.reserveCapacity(rawSlices.count)

        for (i, sl) in rawSlices.enumerated() {
            let dur = max(0, sl.endTs - sl.startTs)
            let sf = min(1.0, max(0.0, (sl.startTs - winStartTs) / windowSpanSec))
            let ef = min(1.0, max(sf, (sl.endTs - winStartTs) / windowSpanSec))
            segments.append(
                VehicleTimelineSegment(
                    id: i,
                    kind: sl.kind,
                    startFraction: sf,
                    endFraction: ef,
                    durationSec: dur
                )
            )
            switch sl.kind {
            case .driving: drivingSec += dur
            case .charging: chargingSec += dur
            case .online: onlineSec += dur
            case .asleep: asleepSec += dur
            case .offline: offlineSec += dur
            }
        }

        return TodayBoardSummary(
            dayOffset: dayOffset,
            driveCount: driveCount,
            totalDistanceKm: totalKm,
            totalDurationMin: totalMin,
            totalEnergyUsedKwh: energySumKwh,
            avgConsumptionWhPerKm: avgWhKm,
            fsdDistanceKm: trackedDayFsd,
            fsdPercentage: dayFsdPct,
            timelineSegments: segments,
            drivingSec24h: drivingSec,
            chargingSec24h: chargingSec,
            onlineSec24h: onlineSec,
            asleepSec24h: asleepSec,
            offlineSec24h: offlineSec
        )
    }

    public static func classifyBaseState(_ raw: String) -> VehicleTimelineStateKind {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "driving": return .driving
        case "charging": return .charging
        case "asleep", "suspended": return .asleep
        case "offline": return .offline
        default: return .online
        }
    }

    public static func formatMinutesChinese(_ totalMinutes: Int) -> String {
        let mins = max(0, totalMinutes)
        if mins == 0 { return "0 分" }
        if mins < 60 { return "\(mins) 分" }
        let h = mins / 60
        let m = mins % 60
        return m > 0 ? "\(h)时\(m)分" : "\(h)时"
    }

    public static func formatSecondsChinese(_ seconds: Double) -> String {
        let mins = Int((max(0, seconds) / 60.0).rounded())
        if mins == 0 { return "0分" }
        if mins < 60 { return "\(mins)分" }
        let h = mins / 60
        let m = mins % 60
        return m > 0 ? "\(h)时\(m)分" : "\(h)时"
    }
}

public struct DashboardCacheSnapshot: Codable, Equatable, Sendable {
    public var overview: VehicleOverview?
    public var drives: [DriveRecord]
    public var charges: [ChargeRecord]
    public var fsdSummary: FSDSummary?
    public var fleetStatus: FleetSetupStatus?
    public var firmwareUpdates: [FirmwareUpdateRecord]?
    public var recentStates: [RawVehicleStateInterval]?
    public var cachedAt: Date

    public init(
        overview: VehicleOverview? = nil,
        drives: [DriveRecord] = [],
        charges: [ChargeRecord] = [],
        fsdSummary: FSDSummary? = nil,
        fleetStatus: FleetSetupStatus? = nil,
        firmwareUpdates: [FirmwareUpdateRecord]? = nil,
        recentStates: [RawVehicleStateInterval]? = nil,
        cachedAt: Date = Date()
    ) {
        self.overview = overview
        self.drives = drives
        self.charges = charges
        self.fsdSummary = fsdSummary
        self.fleetStatus = fleetStatus
        self.firmwareUpdates = firmwareUpdates
        self.recentStates = recentStates
        self.cachedAt = cachedAt
    }
}
