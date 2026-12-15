import Foundation

public enum GrafanaDecodeError: Error, LocalizedError {
    case invalidPayload
    case queryError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPayload: return "Grafana 返回数据格式异常"
        case .queryError(let msg): return "Grafana 查询错误：\(msg)"
        }
    }
}

public enum GrafanaDecoder {
    public static func extractRows(from data: Data, refId: String) throws -> [[String: Any]] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [String: Any],
              let queryObj = results[refId] as? [String: Any] else {
            throw GrafanaDecodeError.invalidPayload
        }
        if let errMsg = queryObj["error"] as? String, !errMsg.isEmpty {
            throw GrafanaDecodeError.queryError(errMsg)
        }
        guard let frames = queryObj["frames"] as? [[String: Any]],
              let firstFrame = frames.first,
              let schema = firstFrame["schema"] as? [String: Any],
              let fields = schema["fields"] as? [[String: Any]],
              let dataBlock = firstFrame["data"] as? [String: Any],
              let columns = dataBlock["values"] as? [[Any]] else {
            return []
        }
        guard !fields.isEmpty, !columns.isEmpty else { return [] }
        let rowCount = columns[0].count
        var rows: [[String: Any]] = []
        rows.reserveCapacity(rowCount)

        for r in 0..<rowCount {
            var dict: [String: Any] = [:]
            for (cIdx, field) in fields.enumerated() where cIdx < columns.count {
                guard let name = field["name"] as? String else { continue }
                let col = columns[cIdx]
                if r < col.count {
                    let val = col[r]
                    if !(val is NSNull) {
                        dict[name] = val
                    }
                }
            }
            rows.append(dict)
        }
        return rows
    }

    public static func decodeDrives(from data: Data, refId: String = "drives") throws -> [DriveRecord] {
        let rows = try extractRows(from: data, refId: refId)
        return rows.compactMap { row in
            guard let id = asInt(row["id"]),
                  let startDate = asDate(row["start_date"]) else {
                return nil
            }
            let startFormatted = TeslaMateAddressFormatter.format(
                geofence: asString(row["start_geofence"]),
                displayName: asString(row["start_display_name"]),
                state: asString(row["start_state"]),
                city: asString(row["start_city"]),
                county: asString(row["start_county"]),
                neighbourhood: asString(row["start_neighbourhood"]),
                road: asString(row["start_road"]),
                houseNumber: asString(row["start_house_number"]),
                poiName: asString(row["start_poi_name"]),
                fallback: asString(row["start_addr"]) ?? "未知起点"
            )
            let endFormatted = TeslaMateAddressFormatter.format(
                geofence: asString(row["end_geofence"]),
                displayName: asString(row["end_display_name"]),
                state: asString(row["end_state"]),
                city: asString(row["end_city"]),
                county: asString(row["end_county"]),
                neighbourhood: asString(row["end_neighbourhood"]),
                road: asString(row["end_road"]),
                houseNumber: asString(row["end_house_number"]),
                poiName: asString(row["end_poi_name"]),
                fallback: asString(row["end_addr"]) ?? "未知终点"
            )
            return DriveRecord(
                id: id,
                startDate: startDate,
                endDate: asDate(row["end_date"]),
                startAddress: startFormatted,
                endAddress: endFormatted,
                distanceKm: asDouble(row["distance"]) ?? 0,
                durationMin: asInt(row["duration_min"]) ?? 0,
                startSoc: asInt(row["start_soc"]),
                endSoc: asInt(row["end_soc"]),
                speedMaxKmh: asInt(row["speed_max"]),
                fsdKm: asDouble(row["fsd_km"]),
                fsdPercentage: asDouble(row["fsd_percentage"]),
                fsdVersion: asString(row["fsd_version"]),
                rawFsdKm: asDouble(row["raw_fsd_km"]),
                rawFsdPercentage: asDouble(row["raw_fsd_percentage"]),
                sampledTotalKm: asDouble(row["sampled_total_km"]),
                outsideTempAvg: asDouble(row["outside_temp_avg"]),
                insideTempAvg: asDouble(row["inside_temp_avg"]),
                powerMaxKw: asInt(row["power_max"]),
                powerMinKw: asInt(row["power_min"]),
                startRatedRangeKm: asDouble(row["start_rated_range_km"]),
                endRatedRangeKm: asDouble(row["end_rated_range_km"]),
                ascentMeters: asInt(row["ascent"]),
                descentMeters: asInt(row["descent"])
            )
        }
    }

    public static func decodeTrackPoints(from data: Data, refId: String = "track") throws -> [DriveTrackPoint] {
        let rows = try extractRows(from: data, refId: refId)
        return rows.enumerated().compactMap { idx, row in
            guard let date = asDate(row["date"]),
                  let lat = asDouble(row["latitude"]),
                  let lon = asDouble(row["longitude"]) else {
                return nil
            }
            return DriveTrackPoint(
                id: asInt(row["id"]) ?? idx,
                date: date,
                latitude: lat,
                longitude: lon,
                speedKmh: asInt(row["speed"]) ?? 0,
                powerKw: asInt(row["power"]) ?? 0,
                batteryLevel: asInt(row["battery_level"]) ?? 0,
                odometerKm: asDouble(row["odometer"]),
                elevationMeters: asInt(row["elevation"]),
                outsideTemp: asDouble(row["outside_temp"]),
                ratedRangeKm: asDouble(row["rated_battery_range_km"])
            )
        }
    }

    public static func decodeMultiDriveTracks(from data: Data, refId: String = "multitrack") throws -> [Int: [DriveTrackPoint]] {
        let rows = try extractRows(from: data, refId: refId)
        var grouped: [Int: [DriveTrackPoint]] = [:]
        for (idx, row) in rows.enumerated() {
            guard let driveID = asInt(row["drive_id"]),
                  let date = asDate(row["date"]),
                  let lat = asDouble(row["latitude"]),
                  let lon = asDouble(row["longitude"]) else {
                continue
            }
            let pt = DriveTrackPoint(
                id: asInt(row["id"]) ?? idx,
                date: date,
                latitude: lat,
                longitude: lon,
                speedKmh: asInt(row["speed"]) ?? 0,
                powerKw: asInt(row["power"]) ?? 0,
                batteryLevel: asInt(row["battery_level"]) ?? 0,
                odometerKm: asDouble(row["odometer"]),
                elevationMeters: asInt(row["elevation"]),
                outsideTemp: asDouble(row["outside_temp"]),
                ratedRangeKm: asDouble(row["rated_battery_range_km"])
            )
            grouped[driveID, default: []].append(pt)
        }
        return grouped
    }

    public static func decodeCharges(from data: Data, refId: String = "charges") throws -> [ChargeRecord] {
        let rows = try extractRows(from: data, refId: refId)
        return rows.compactMap { row in
            guard let id = asInt(row["id"]),
                  let startDate = asDate(row["start_date"]) else {
                return nil
            }
            let detailedAddress = TeslaMateAddressFormatter.format(
                geofence: asString(row["geofence_name"]),
                displayName: asString(row["addr_display_name"]),
                state: asString(row["addr_state"]),
                city: asString(row["addr_city"]),
                county: asString(row["addr_county"]),
                neighbourhood: asString(row["addr_neighbourhood"]),
                road: asString(row["addr_road"]),
                houseNumber: asString(row["addr_house_number"]),
                poiName: asString(row["addr_poi_name"]),
                fallback: asString(row["address"]) ?? "充电站"
            )
            return ChargeRecord(
                id: id,
                startDate: startDate,
                endDate: asDate(row["end_date"]),
                address: detailedAddress,
                energyAddedKwh: asDouble(row["charge_energy_added"]) ?? 0,
                startSoc: asInt(row["start_battery_level"]) ?? 0,
                endSoc: asInt(row["end_battery_level"]) ?? 0,
                durationMin: asInt(row["duration_min"]) ?? 0,
                energyUsedKwh: asDouble(row["charge_energy_used"]),
                startRatedRangeKm: asDouble(row["start_rated_range_km"]),
                endRatedRangeKm: asDouble(row["end_rated_range_km"]),
                outsideTempAvg: asDouble(row["outside_temp_avg"]),
                cost: asDouble(row["cost"]),
                latitude: asDouble(row["latitude"]),
                longitude: asDouble(row["longitude"]),
                maxPowerKw: asDouble(row["max_power_kw"]),
                isFastCharger: asBool(row["is_fast_charger"]),
                fastChargerBrand: asString(row["fast_charger_brand"]),
                fastChargerType: asString(row["fast_charger_type"])
            )
        }
    }

    public static func decodeChargeCurve(from data: Data, refId: String = "curve") throws -> [ChargeCurvePoint] {
        let rows = try extractRows(from: data, refId: refId)
        return rows.enumerated().compactMap { idx, row in
            guard let date = asDate(row["date"]) else { return nil }
            return ChargeCurvePoint(
                id: asInt(row["id"]) ?? idx,
                date: date,
                batteryLevel: asInt(row["battery_level"]) ?? 0,
                powerKw: asDouble(row["charger_power"]) ?? 0,
                voltageV: asInt(row["charger_voltage"]) ?? 0,
                currentA: asInt(row["charger_actual_current"]) ?? 0,
                energyAddedKwh: asDouble(row["charge_energy_added"]) ?? 0,
                ratedRangeKm: asDouble(row["rated_battery_range_km"]),
                outsideTemp: asDouble(row["outside_temp"]),
                chargerPhases: asInt(row["charger_phases"]),
                fastChargerType: asString(row["fast_charger_type"])
            )
        }
    }

    public static func decodeFirmwareUpdates(from data: Data, refId: String = "updates") throws -> [FirmwareUpdateRecord] {
        let rows = try extractRows(from: data, refId: refId)
        return rows.enumerated().compactMap { idx, row in
            guard let startDate = asDate(row["start_date"]),
                  let rawVer = asString(row["version"]),
                  let cleanVer = TeslaFirmwareFSDMapper.cleanFirmwareToken(rawVer) else {
                return nil
            }
            return FirmwareUpdateRecord(
                id: asInt(row["id"]) ?? idx,
                startDate: startDate,
                version: cleanVer
            )
        }
    }

    public static func decodeVehicleStates(from data: Data, refId: String = "states") throws -> [RawVehicleStateInterval] {
        let rows = try extractRows(from: data, refId: refId)
        let now = Date()
        return rows.compactMap { row in
            guard let state = asString(row["state"]),
                  let start = asDate(row["start_date"]) else {
                return nil
            }
            let end = asDate(row["end_date"]) ?? now
            guard end >= start else { return nil }
            return RawVehicleStateInterval(state: state, startDate: start, endDate: end)
        }
    }

    public static func decodeFSDSamples(from data: Data, refId: String = "fsdsamples") throws -> [FSDTelemetrySamplePoint] {
        let rows = try extractRows(from: data, refId: refId)
        return rows.enumerated().compactMap { idx, row in
            guard let ts = asDate(row["ts"]) else { return nil }
            return FSDTelemetrySamplePoint(
                id: asInt(row["id"]) ?? idx,
                ts: ts,
                milesSinceReset: asDouble(row["miles_since_reset"]),
                fsdMilesSinceReset: asDouble(row["fsd_miles_since_reset"])
            )
        }
    }

    public static func decodeOverview(from data: Data) throws -> VehicleOverview? {
        let posRows = try extractRows(from: data, refId: "pos")
        guard let pos = posRows.first else { return nil }
        let carRows = (try? extractRows(from: data, refId: "car")) ?? []
        let stateRows = (try? extractRows(from: data, refId: "state")) ?? []
        let tpmsRows = (try? extractRows(from: data, refId: "tpms")) ?? []
        let updRows = (try? extractRows(from: data, refId: "upd")) ?? []

        let car = carRows.first ?? [:]
        let st = stateRows.first ?? [:]
        let tpms = tpmsRows.first ?? [:]
        let upd = updRows.first ?? [:]

        let modelCode = asString(car["model"]) ?? "Y"
        let marketing = asString(car["marketing_name"]) ?? ""
        let rawName = asString(car["name"])
        let displayName = (rawName?.isEmpty == false) ? rawName! : "Model \(modelCode) \(marketing)".trimmingCharacters(in: .whitespaces)
        let effRatio = asDouble(car["efficiency"])

        return VehicleOverview(
            carName: displayName,
            vin: asString(car["vin"]) ?? "",
            model: "Model \(modelCode)",
            state: asString(st["state"]) ?? "online",
            stateSince: asDate(st["start_date"]),
            batteryLevel: asInt(pos["battery_level"]) ?? 0,
            ratedRangeKm: asDouble(pos["rated_battery_range_km"]) ?? asDouble(pos["ideal_battery_range_km"]) ?? 0,
            odometerKm: asDouble(pos["odometer"]) ?? 0,
            insideTemp: asDouble(pos["inside_temp"]),
            outsideTemp: asDouble(pos["outside_temp"]),
            tpmsFL: asDouble(tpms["fl"]),
            tpmsFR: asDouble(tpms["fr"]),
            tpmsRL: asDouble(tpms["rl"]),
            tpmsRR: asDouble(tpms["rr"]),
            latitude: asDouble(pos["latitude"]) ?? 30.5799,
            longitude: asDouble(pos["longitude"]) ?? 114.2699,
            updatedAt: asDate(pos["date"]) ?? Date(),
            efficiencyWhPerKm: effRatio.map { $0 * 1000.0 },
            softwareVersion: TeslaFirmwareFSDMapper.cleanFirmwareToken(asString(upd["version"])),
            elevationMeters: asInt(pos["elevation"])
        )
    }

    public static func asDouble(_ val: Any?) -> Double? {
        switch val {
        case let d as Double: return d
        case let i as Int: return Double(i)
        case let n as NSNumber: return n.doubleValue
        case let s as String: return Double(s)
        default: return nil
        }
    }

    public static func asInt(_ val: Any?) -> Int? {
        switch val {
        case let i as Int: return i
        case let n as NSNumber: return n.intValue
        case let d as Double: return Int(d.rounded())
        case let s as String: return Int(s) ?? Double(s).map { Int($0.rounded()) }
        default: return nil
        }
    }

    public static func asString(_ val: Any?) -> String? {
        if let s = val as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    public static func asBool(_ val: Any?) -> Bool? {
        switch val {
        case let b as Bool: return b
        case let i as Int: return i != 0
        case let n as NSNumber: return n.boolValue
        case let s as String:
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "t", "1", "yes": return true
            case "false", "f", "0", "no": return false
            default: return nil
            }
        default:
            return nil
        }
    }

    public static func asDate(_ val: Any?) -> Date? {
        if let ms = asDouble(val) {
            return Date(timeIntervalSince1970: ms > 10_000_000_000 ? ms / 1000.0 : ms)
        }
        if let s = val as? String {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = iso.date(from: s) { return d }
            iso.formatOptions = [.withInternetDateTime]
            return iso.date(from: s)
        }
        return nil
    }
}
