import Foundation

public struct GeoCoordinate: Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public enum CoordinateTransform {
    private static let a = 6378245.0
    private static let ee = 0.00669342162296594323

    public static func isOutOfMainlandChina(latitude: Double, longitude: Double) -> Bool {
        if longitude < 72.004 || longitude > 137.8347 { return true }
        if latitude < 0.8293 || latitude > 55.8271 { return true }
        return false
    }

    public static func wgs84ToGCJ02(latitude wgLat: Double, longitude wgLon: Double) -> GeoCoordinate {
        if isOutOfMainlandChina(latitude: wgLat, longitude: wgLon) {
            return GeoCoordinate(latitude: wgLat, longitude: wgLon)
        }
        var dLat = transformLat(x: wgLon - 105.0, y: wgLat - 35.0)
        var dLon = transformLon(x: wgLon - 105.0, y: wgLat - 35.0)
        let radLat = wgLat / 180.0 * Double.pi
        var magic = sin(radLat)
        magic = 1 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1 - ee)) / (magic * sqrtMagic) * Double.pi)
        dLon = (dLon * 180.0) / (a / sqrtMagic * cos(radLat) * Double.pi)
        return GeoCoordinate(latitude: wgLat + dLat, longitude: wgLon + dLon)
    }

    private static func transformLat(x: Double, y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * Double.pi) + 40.0 * sin(y / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * Double.pi) + 320.0 * sin(y * Double.pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLon(x: Double, y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * Double.pi) + 40.0 * sin(x / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * Double.pi) + 300.0 * sin(x / 30.0 * Double.pi)) * 2.0 / 3.0
        return ret
    }
}

public struct FSDNotificationDeduplicator: Sendable {
    public private(set) var lastSeenID: Int

    public init(lastSeenID: Int = 0) {
        self.lastSeenID = lastSeenID
    }

    public mutating func filterNew(_ notifications: [DriveFSDNotification]) -> [DriveFSDNotification] {
        let fresh = notifications
            .filter { $0.id > lastSeenID }
            .sorted { $0.id < $1.id }
        if let maxID = fresh.last?.id {
            lastSeenID = max(lastSeenID, maxID)
        }
        return fresh
    }
}
