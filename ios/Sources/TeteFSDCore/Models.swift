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
        longitude: Double? = nil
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
    }

    public var addedRangeKm: Double? {
        guard let s = startRatedRangeKm, let e = endRatedRangeKm else { return nil }
        return max(0, e - s)
    }

    public var chargingEfficiencyPct: Double? {
        guard let used = energyUsedKwh, used > 0.1, energyAddedKwh > 0 else { return nil }
        return min(100.0, (energyAddedKwh / used) * 100.0)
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

public struct DashboardCacheSnapshot: Codable, Equatable, Sendable {
    public var overview: VehicleOverview?
    public var drives: [DriveRecord]
    public var charges: [ChargeRecord]
    public var fsdSummary: FSDSummary?
    public var fleetStatus: FleetSetupStatus?
    public var firmwareUpdates: [FirmwareUpdateRecord]?
    public var cachedAt: Date

    public init(
        overview: VehicleOverview? = nil,
        drives: [DriveRecord] = [],
        charges: [ChargeRecord] = [],
        fsdSummary: FSDSummary? = nil,
        fleetStatus: FleetSetupStatus? = nil,
        firmwareUpdates: [FirmwareUpdateRecord]? = nil,
        cachedAt: Date = Date()
    ) {
        self.overview = overview
        self.drives = drives
        self.charges = charges
        self.fsdSummary = fsdSummary
        self.fleetStatus = fleetStatus
        self.firmwareUpdates = firmwareUpdates
        self.cachedAt = cachedAt
    }
}
