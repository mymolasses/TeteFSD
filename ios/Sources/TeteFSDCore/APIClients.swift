import Foundation

public enum TeteFSDAPIError: Error, LocalizedError {
    case invalidURL
    case unauthorized
    case httpError(Int, String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "服务器地址格式无效，请检查 URL 设置"
        case .unauthorized: return "Token 校验失败（401），请检查 Grafana API Token"
        case .httpError(let code, let detail): return "请求失败（HTTP \(code)）：\(detail)"
        }
    }
}

public actor GrafanaClient {
    public init() {}

    public func testConnection(config: AppConfiguration) async throws -> String {
        let base = config.grafanaURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/health") else { throw TeteFSDAPIError.invalidURL }
        let (data, resp) = try await URLSession.shared.data(from: url)
        try Self.validateHTTP(resp, data: data)
        let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let ver = (obj["version"] as? String) ?? "OK"

        guard let orgURL = URL(string: "\(base)/api/org") else { throw TeteFSDAPIError.invalidURL }
        var orgReq = URLRequest(url: orgURL)
        orgReq.setValue("Bearer \(config.grafanaToken)", forHTTPHeaderField: "Authorization")
        let (orgData, orgResp) = try await URLSession.shared.data(for: orgReq)
        try Self.validateHTTP(orgResp, data: orgData)
        return "Grafana \(ver) 已连接"
    }

    public func fetchOverview(config: AppConfiguration) async throws -> VehicleOverview? {
        let cid = config.carID
        let queries: [[String: Any]] = [
            makeQuery(refId: "car", uid: config.datasourceUID, sql: "SELECT id, name, model, marketing_name, vin, efficiency FROM cars WHERE id = \(cid) LIMIT 1;"),
            makeQuery(refId: "state", uid: config.datasourceUID, sql: "SELECT state, start_date FROM states WHERE car_id = \(cid) ORDER BY start_date DESC LIMIT 1;"),
            makeQuery(refId: "pos", uid: config.datasourceUID, sql: "SELECT date, latitude, longitude, battery_level, ideal_battery_range_km, rated_battery_range_km, odometer, inside_temp, outside_temp, elevation FROM positions WHERE car_id = \(cid) ORDER BY date DESC LIMIT 1;"),
            makeQuery(refId: "upd", uid: config.datasourceUID, sql: "SELECT id, start_date, version FROM updates WHERE car_id = \(cid) ORDER BY start_date DESC LIMIT 1;"),
            makeQuery(refId: "tpms", uid: config.datasourceUID, sql: """
                SELECT
                  (SELECT tpms_pressure_fl FROM positions WHERE car_id = \(cid) AND tpms_pressure_fl > 0 ORDER BY date DESC LIMIT 1) AS fl,
                  (SELECT tpms_pressure_fr FROM positions WHERE car_id = \(cid) AND tpms_pressure_fr > 0 ORDER BY date DESC LIMIT 1) AS fr,
                  (SELECT tpms_pressure_rl FROM positions WHERE car_id = \(cid) AND tpms_pressure_rl > 0 ORDER BY date DESC LIMIT 1) AS rl,
                  (SELECT tpms_pressure_rr FROM positions WHERE car_id = \(cid) AND tpms_pressure_rr > 0 ORDER BY date DESC LIMIT 1) AS rr;
                """)
        ]
        let data = try await executeQueries(config: config, queries: queries)
        return try GrafanaDecoder.decodeOverview(from: data)
    }

    public func fetchDrives(config: AppConfiguration, limit: Int = 60) async throws -> [DriveRecord] {
        let cid = config.carID
        let richAddressColumns = """
            sg.name AS start_geofence,
            sa.display_name AS start_display_name,
            sa.state AS start_state,
            sa.city AS start_city,
            sa.county AS start_county,
            sa.neighbourhood AS start_neighbourhood,
            sa.road AS start_road,
            sa.house_number AS start_house_number,
            sa.name AS start_poi_name,
            eg.name AS end_geofence,
            ea.display_name AS end_display_name,
            ea.state AS end_state,
            ea.city AS end_city,
            ea.county AS end_county,
            ea.neighbourhood AS end_neighbourhood,
            ea.road AS end_road,
            ea.house_number AS end_house_number,
            ea.name AS end_poi_name,
            """
        let sqlWithDualFSD = """
            SELECT d.id, d.start_date, d.end_date,
                   COALESCE(sg.name, sa.name, sa.road, '起点') AS start_addr,
                   COALESCE(eg.name, ea.name, ea.road, '终点') AS end_addr,
                   \(richAddressColumns)
                   d.distance, d.duration_min,
                   sp.battery_level AS start_soc, ep.battery_level AS end_soc,
                   d.speed_max,
                   d.outside_temp_avg, d.inside_temp_avg, d.power_max, d.power_min,
                   d.start_rated_range_km, d.end_rated_range_km, d.ascent, d.descent,
                   f.fsd_km, f.fsd_percentage, f.fsd_version,
                   f.raw_fsd_km, f.raw_fsd_percentage, f.sampled_total_km
            FROM drives d
            LEFT JOIN addresses sa ON sa.id = d.start_address_id
            LEFT JOIN addresses ea ON ea.id = d.end_address_id
            LEFT JOIN geofences sg ON sg.id = d.start_geofence_id
            LEFT JOIN geofences eg ON eg.id = d.end_geofence_id
            LEFT JOIN positions sp ON sp.id = d.start_position_id
            LEFT JOIN positions ep ON ep.id = d.end_position_id
            LEFT JOIN drive_fsd_stats f ON f.drive_id = d.id
            WHERE d.car_id = \(cid) AND d.end_date IS NOT NULL
            ORDER BY d.start_date DESC
            LIMIT \(limit);
            """
        do {
            let data = try await executeQueries(
                config: config,
                queries: [makeQuery(refId: "drives", uid: config.datasourceUID, sql: sqlWithDualFSD)]
            )
            return try GrafanaDecoder.decodeDrives(from: data, refId: "drives")
        } catch {
            let sqlLegacyFSD = """
                SELECT d.id, d.start_date, d.end_date,
                       COALESCE(sg.name, sa.name, sa.road, '起点') AS start_addr,
                       COALESCE(eg.name, ea.name, ea.road, '终点') AS end_addr,
                       \(richAddressColumns)
                       d.distance, d.duration_min,
                       sp.battery_level AS start_soc, ep.battery_level AS end_soc,
                       d.speed_max,
                       f.fsd_km, f.fsd_percentage, f.fsd_version
                FROM drives d
                LEFT JOIN addresses sa ON sa.id = d.start_address_id
                LEFT JOIN addresses ea ON ea.id = d.end_address_id
                LEFT JOIN geofences sg ON sg.id = d.start_geofence_id
                LEFT JOIN geofences eg ON eg.id = d.end_geofence_id
                LEFT JOIN positions sp ON sp.id = d.start_position_id
                LEFT JOIN positions ep ON ep.id = d.end_position_id
                LEFT JOIN drive_fsd_stats f ON f.drive_id = d.id
                WHERE d.car_id = \(cid) AND d.end_date IS NOT NULL
                ORDER BY d.start_date DESC
                LIMIT \(limit);
                """
            if let data = try? await executeQueries(
                config: config,
                queries: [makeQuery(refId: "drives", uid: config.datasourceUID, sql: sqlLegacyFSD)]
            ), let decoded = try? GrafanaDecoder.decodeDrives(from: data, refId: "drives") {
                return decoded
            }
            // Graceful fallback if drive_fsd_stats table has not been initialized yet
            let fallbackSQL = """
                SELECT d.id, d.start_date, d.end_date,
                       COALESCE(sg.name, sa.name, sa.road, '起点') AS start_addr,
                       COALESCE(eg.name, ea.name, ea.road, '终点') AS end_addr,
                       d.distance, d.duration_min,
                       sp.battery_level AS start_soc, ep.battery_level AS end_soc,
                       d.speed_max
                FROM drives d
                LEFT JOIN addresses sa ON sa.id = d.start_address_id
                LEFT JOIN addresses ea ON ea.id = d.end_address_id
                LEFT JOIN geofences sg ON sg.id = d.start_geofence_id
                LEFT JOIN geofences eg ON eg.id = d.end_geofence_id
                LEFT JOIN positions sp ON sp.id = d.start_position_id
                LEFT JOIN positions ep ON ep.id = d.end_position_id
                WHERE d.car_id = \(cid) AND d.end_date IS NOT NULL
                ORDER BY d.start_date DESC
                LIMIT \(limit);
                """
            let data = try await executeQueries(
                config: config,
                queries: [makeQuery(refId: "drives", uid: config.datasourceUID, sql: fallbackSQL)]
            )
            return try GrafanaDecoder.decodeDrives(from: data, refId: "drives")
        }
    }

    public func fetchDriveTrack(config: AppConfiguration, driveID: Int) async throws -> [DriveTrackPoint] {
        let sql = """
            SELECT id, date, latitude, longitude, COALESCE(speed, 0) AS speed,
                   COALESCE(power, 0) AS power, COALESCE(battery_level, 0) AS battery_level,
                   odometer, elevation, outside_temp, rated_battery_range_km
            FROM positions
            WHERE drive_id = \(driveID)
            ORDER BY date ASC;
            """
        let data = try await executeQueries(
            config: config,
            queries: [makeQuery(refId: "track", uid: config.datasourceUID, sql: sql)]
        )
        return try GrafanaDecoder.decodeTrackPoints(from: data, refId: "track")
    }

    /// Fetches GPS speed trajectories for up to hundreds of drives in a SINGLE PostgreSQL query, adaptively striding intermediate points while preserving exact start, end, and peak-speed coordinates of every trip.
    public func fetchMultiDriveTracks(config: AppConfiguration, driveIDs: [Int]) async throws -> [Int: [DriveTrackPoint]] {
        let uniqueIDs = Array(Set(driveIDs.filter { $0 > 0 })).sorted().suffix(240)
        guard !uniqueIDs.isEmpty else { return [:] }
        let cid = config.carID
        let idCSV = uniqueIDs.map(String.init).joined(separator: ",")
        let stride = uniqueIDs.count <= 8 ? 1 : min(12, max(2, uniqueIDs.count / 5))

        let sql: String
        if stride <= 1 {
            sql = """
                SELECT drive_id, id, date, latitude, longitude, COALESCE(speed, 0) AS speed,
                       COALESCE(power, 0) AS power, COALESCE(battery_level, 0) AS battery_level,
                       odometer, elevation, outside_temp, rated_battery_range_km
                FROM positions
                WHERE car_id = \(cid) AND drive_id IN (\(idCSV))
                  AND latitude IS NOT NULL AND longitude IS NOT NULL
                ORDER BY drive_id ASC, date ASC;
                """
        } else {
            sql = """
                WITH ranked AS (
                  SELECT drive_id, id, date, latitude, longitude,
                         COALESCE(speed, 0) AS speed,
                         COALESCE(power, 0) AS power,
                         COALESCE(battery_level, 0) AS battery_level,
                         odometer, elevation, outside_temp, rated_battery_range_km,
                         ROW_NUMBER() OVER (PARTITION BY drive_id ORDER BY date ASC) AS rn,
                         COUNT(*) OVER (PARTITION BY drive_id) AS cnt,
                         MAX(COALESCE(speed, 0)) OVER (PARTITION BY drive_id) AS peak_spd
                  FROM positions
                  WHERE car_id = \(cid) AND drive_id IN (\(idCSV))
                    AND latitude IS NOT NULL AND longitude IS NOT NULL
                )
                SELECT drive_id, id, date, latitude, longitude, speed, power, battery_level,
                       odometer, elevation, outside_temp, rated_battery_range_km
                FROM ranked
                WHERE rn = 1 OR rn = cnt OR speed = peak_spd OR (rn % \(stride)) = 0
                ORDER BY drive_id ASC, date ASC;
                """
        }

        let data = try await executeQueries(
            config: config,
            queries: [makeQuery(refId: "multitrack", uid: config.datasourceUID, sql: sql)]
        )
        return try GrafanaDecoder.decodeMultiDriveTracks(from: data, refId: "multitrack")
    }

    public func fetchCharges(config: AppConfiguration, limit: Int = 40) async throws -> [ChargeRecord] {
        let cid = config.carID
        let richSQL = """
            SELECT cp.id, cp.start_date, cp.end_date,
                   COALESCE(g.name, a.name, a.road, '充电地点') AS address,
                   g.name AS geofence_name,
                   a.display_name AS addr_display_name,
                   a.state AS addr_state,
                   a.city AS addr_city,
                   a.county AS addr_county,
                   a.neighbourhood AS addr_neighbourhood,
                   a.road AS addr_road,
                   a.house_number AS addr_house_number,
                   a.name AS addr_poi_name,
                   COALESCE(cp.charge_energy_added, 0) AS charge_energy_added,
                   cp.charge_energy_used,
                   COALESCE(cp.start_battery_level, 0) AS start_battery_level,
                   COALESCE(cp.end_battery_level, 0) AS end_battery_level,
                   COALESCE(cp.duration_min, 0) AS duration_min,
                   cp.start_rated_range_km, cp.end_rated_range_km,
                   cp.outside_temp_avg, cp.cost,
                   p.latitude, p.longitude,
                   cs.max_power_kw,
                   cs.is_fast_charger,
                   cs.fast_charger_brand,
                   cs.fast_charger_type
            FROM charging_processes cp
            LEFT JOIN addresses a ON a.id = cp.address_id
            LEFT JOIN geofences g ON g.id = cp.geofence_id
            LEFT JOIN positions p ON p.id = cp.position_id
            LEFT JOIN LATERAL (
              SELECT MAX(c.charger_power) AS max_power_kw,
                     BOOL_OR(COALESCE(c.fast_charger_present, false)) AS is_fast_charger,
                     MAX(NULLIF(c.fast_charger_brand, '')) AS fast_charger_brand,
                     MAX(NULLIF(c.fast_charger_type, '')) AS fast_charger_type
              FROM charges c
              WHERE c.charging_process_id = cp.id
            ) cs ON TRUE
            WHERE cp.car_id = \(cid) AND cp.end_date IS NOT NULL
            ORDER BY cp.start_date DESC
            LIMIT \(limit);
            """
        do {
            let data = try await executeQueries(
                config: config,
                queries: [makeQuery(refId: "charges", uid: config.datasourceUID, sql: richSQL)]
            )
            return try GrafanaDecoder.decodeCharges(from: data, refId: "charges")
        } catch {
            let fallbackSQL = """
                SELECT cp.id, cp.start_date, cp.end_date,
                       COALESCE(g.name, a.name, a.road, '充电地点') AS address,
                       COALESCE(cp.charge_energy_added, 0) AS charge_energy_added,
                       cp.charge_energy_used,
                       COALESCE(cp.start_battery_level, 0) AS start_battery_level,
                       COALESCE(cp.end_battery_level, 0) AS end_battery_level,
                       COALESCE(cp.duration_min, 0) AS duration_min,
                       cp.start_rated_range_km, cp.end_rated_range_km,
                       cp.outside_temp_avg, cp.cost,
                       p.latitude, p.longitude
                FROM charging_processes cp
                LEFT JOIN addresses a ON a.id = cp.address_id
                LEFT JOIN geofences g ON g.id = cp.geofence_id
                LEFT JOIN positions p ON p.id = cp.position_id
                WHERE cp.car_id = \(cid) AND cp.end_date IS NOT NULL
                ORDER BY cp.start_date DESC
                LIMIT \(limit);
                """
            let data = try await executeQueries(
                config: config,
                queries: [makeQuery(refId: "charges", uid: config.datasourceUID, sql: fallbackSQL)]
            )
            return try GrafanaDecoder.decodeCharges(from: data, refId: "charges")
        }
    }

    public func fetchChargeCurve(config: AppConfiguration, chargeID: Int) async throws -> [ChargeCurvePoint] {
        let sql = """
            SELECT id, date, COALESCE(battery_level, 0) AS battery_level,
                   COALESCE(charger_power, 0) AS charger_power,
                   COALESCE(charger_voltage, 0) AS charger_voltage,
                   COALESCE(charger_actual_current, 0) AS charger_actual_current,
                   COALESCE(charge_energy_added, 0) AS charge_energy_added,
                   rated_battery_range_km, outside_temp, charger_phases, fast_charger_type
            FROM charges
            WHERE charging_process_id = \(chargeID)
            ORDER BY date ASC;
            """
        let data = try await executeQueries(
            config: config,
            queries: [makeQuery(refId: "curve", uid: config.datasourceUID, sql: sql)]
        )
        return try GrafanaDecoder.decodeChargeCurve(from: data, refId: "curve")
    }

    public func fetchFirmwareUpdates(config: AppConfiguration, limit: Int = 60) async throws -> [FirmwareUpdateRecord] {
        let cid = config.carID
        let sql = """
            SELECT id, start_date, version
            FROM updates
            WHERE car_id = \(cid) AND version IS NOT NULL
            ORDER BY start_date DESC
            LIMIT \(limit);
            """
        let data = try await executeQueries(
            config: config,
            queries: [makeQuery(refId: "updates", uid: config.datasourceUID, sql: sql)]
        )
        return try GrafanaDecoder.decodeFirmwareUpdates(from: data, refId: "updates")
    }

    public func fetchRecentStates(config: AppConfiguration, hours: Int = 28) async throws -> [RawVehicleStateInterval] {
        let cid = config.carID
        let safeHours = max(24, min(72, hours))
        let sql = """
            SELECT state, start_date, COALESCE(end_date, NOW()) AS end_date
            FROM states
            WHERE car_id = \(cid)
              AND COALESCE(end_date, NOW()) >= (NOW() - INTERVAL '\(safeHours) hours')
            ORDER BY start_date ASC;
            """
        let data = try await executeQueries(
            config: config,
            queries: [makeQuery(refId: "states", uid: config.datasourceUID, sql: sql)]
        )
        return try GrafanaDecoder.decodeVehicleStates(from: data, refId: "states")
    }

    public func fetchFSDSamples(
        config: AppConfiguration,
        from startDate: Date,
        to endDate: Date,
        limit: Int = 2400
    ) async throws -> [FSDTelemetrySamplePoint] {
        let cid = config.carID
        let fromEpoch = Int(startDate.timeIntervalSince1970.rounded(.down))
        let toEpoch = Int(endDate.timeIntervalSince1970.rounded(.up))
        let safeLimit = max(50, min(6000, limit))
        let sql = """
            SELECT s.id, s.ts, s.miles_since_reset, s.fsd_miles_since_reset
            FROM public.fsd_telemetry_samples s
            WHERE (
                s.vin = (SELECT c.vin FROM cars c WHERE c.id = \(cid) LIMIT 1)
                OR NOT EXISTS (SELECT 1 FROM cars c WHERE c.id = \(cid) AND c.vin IS NOT NULL)
            )
              AND s.ts >= TO_TIMESTAMP(\(fromEpoch))
              AND s.ts <= TO_TIMESTAMP(\(toEpoch))
            ORDER BY s.ts ASC, s.id ASC
            LIMIT \(safeLimit);
            """
        let data = try await executeQueries(
            config: config,
            queries: [makeQuery(refId: "fsdsamples", uid: config.datasourceUID, sql: sql)]
        )
        return try GrafanaDecoder.decodeFSDSamples(from: data, refId: "fsdsamples")
    }

    private func makeQuery(refId: String, uid: String, sql: String) -> [String: Any] {
        [
            "refId": refId,
            "datasource": ["type": "grafana-postgresql-datasource", "uid": uid],
            "rawSql": sql,
            "format": "table"
        ]
    }

    private func executeQueries(config: AppConfiguration, queries: [[String: Any]]) async throws -> Data {
        let base = config.grafanaURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/ds/query") else { throw TeteFSDAPIError.invalidURL }
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.httpMethod = "POST"
        req.setValue("Bearer \(config.grafanaToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("TeteFSD/1.7 (iOS)", forHTTPHeaderField: "User-Agent")
        let body: [String: Any] = ["queries": queries, "from": "now-90d", "to": "now"]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        try Self.validateHTTP(resp, data: data)
        return data
    }

    static func validateHTTP(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw TeteFSDAPIError.unauthorized
        }
        if !(200...299).contains(http.statusCode) {
            let text = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw TeteFSDAPIError.httpError(http.statusCode, text)
        }
    }
}

public actor CompanionClient {
    public init() {}

    private func makeRequest(config: AppConfiguration, path: String, method: String = "GET", jsonBody: [String: Any]? = nil) throws -> URLRequest {
        let base = config.companionURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)\(path)") else { throw TeteFSDAPIError.invalidURL }
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.httpMethod = method
        req.setValue("Bearer \(config.grafanaToken)", forHTTPHeaderField: "Authorization")
        if let jsonBody {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: jsonBody)
        }
        return req
    }

    public func fetchFSDSummary(config: AppConfiguration) async throws -> FSDSummary {
        let req = try makeRequest(config: config, path: "/api/fsd/summary")
        let (data, resp) = try await URLSession.shared.data(for: req)
        try GrafanaClient.validateHTTP(resp, data: data)
        return try JSONDecoder().decode(FSDSummary.self, from: data)
    }

    public func fetchNotifications(config: AppConfiguration, afterID: Int) async throws -> [DriveFSDNotification] {
        let req = try makeRequest(config: config, path: "/api/notifications?after_id=\(afterID)")
        let (data, resp) = try await URLSession.shared.data(for: req)
        try GrafanaClient.validateHTTP(resp, data: data)
        struct Wrapper: Codable { let notifications: [DriveFSDNotification] }
        return try JSONDecoder().decode(Wrapper.self, from: data).notifications
    }

    public func triggerTestNotification(config: AppConfiguration) async throws -> DriveFSDNotification {
        let req = try makeRequest(config: config, path: "/api/notifications/test", method: "POST", jsonBody: [:])
        let (data, resp) = try await URLSession.shared.data(for: req)
        try GrafanaClient.validateHTTP(resp, data: data)
        struct Wrapper: Codable { let notification: DriveFSDNotification }
        return try JSONDecoder().decode(Wrapper.self, from: data).notification
    }

    public func fetchFleetStatus(config: AppConfiguration) async throws -> FleetSetupStatus {
        let req = try makeRequest(config: config, path: "/api/fleet/status")
        let (data, resp) = try await URLSession.shared.data(for: req)
        try GrafanaClient.validateHTTP(resp, data: data)
        return try JSONDecoder().decode(FleetSetupStatus.self, from: data)
    }

    public func saveFleetConfig(
        config: AppConfiguration,
        clientID: String,
        clientSecret: String,
        vin: String,
        barkURL: String,
        fsdActivatedDate: String? = nil,
        fsdActivatedOdometerKm: String? = nil
    ) async throws -> FleetSetupStatus {
        var payload: [String: Any] = ["client_id": clientID, "vin": vin, "bark_url": barkURL]
        if !clientSecret.isEmpty {
            payload["client_secret"] = clientSecret
        }
        if let fsdActivatedDate {
            payload["fsd_activated_date"] = fsdActivatedDate
        }
        if let fsdActivatedOdometerKm {
            payload["fsd_activated_odometer_km"] = fsdActivatedOdometerKm
        }
        let req = try makeRequest(config: config, path: "/api/fleet/config", method: "POST", jsonBody: payload)
        let (data, resp) = try await URLSession.shared.data(for: req)
        try GrafanaClient.validateHTTP(resp, data: data)
        return try JSONDecoder().decode(FleetSetupStatus.self, from: data)
    }

    public func registerPartner(config: AppConfiguration) async throws {
        let req = try makeRequest(config: config, path: "/api/fleet/register-partner", method: "POST", jsonBody: [:])
        let (data, resp) = try await URLSession.shared.data(for: req)
        try GrafanaClient.validateHTTP(resp, data: data)
    }

    public func fetchOAuthAuthorizeURL(config: AppConfiguration) async throws -> URL {
        let req = try makeRequest(config: config, path: "/api/fleet/oauth-url")
        let (data, resp) = try await URLSession.shared.data(for: req)
        try GrafanaClient.validateHTTP(resp, data: data)
        struct Resp: Codable { let authorize_url: String }
        let str = try JSONDecoder().decode(Resp.self, from: data).authorize_url
        guard let url = URL(string: str) else { throw TeteFSDAPIError.invalidURL }
        return url
    }

    public func checkKeyPaired(config: AppConfiguration) async throws -> Bool {
        let req = try makeRequest(config: config, path: "/api/fleet/check-key")
        let (data, resp) = try await URLSession.shared.data(for: req)
        try GrafanaClient.validateHTTP(resp, data: data)
        struct Resp: Codable { let key_paired: Bool }
        return try JSONDecoder().decode(Resp.self, from: data).key_paired
    }

    public func enableVehicleTelemetry(config: AppConfiguration) async throws {
        let req = try makeRequest(config: config, path: "/api/fleet/enable-telemetry", method: "POST", jsonBody: [:])
        let (data, resp) = try await URLSession.shared.data(for: req)
        try GrafanaClient.validateHTTP(resp, data: data)
    }
}
