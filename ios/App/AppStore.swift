import Foundation
import SwiftUI
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif
#if os(iOS)
import UIKit
#endif

@MainActor
final class AppStore: ObservableObject {
    @Published var config: AppConfiguration {
        didSet { saveConfig() }
    }
    @Published var customCarName: String {
        didSet { UserDefaults.standard.set(customCarName, forKey: customCarNameKey) }
    }
    @Published var defaultChargeUnitPriceText: String {
        didSet { UserDefaults.standard.set(defaultChargeUnitPriceText, forKey: defaultChargeUnitPriceKey) }
    }
    @Published var chargeTariffSchedule: ChargeTariffSchedule {
        didSet { saveChargeTariffSchedule() }
    }
    @Published var chargeBillingBasis: ChargeBillingBasis {
        didSet { UserDefaults.standard.set(chargeBillingBasis.rawValue, forKey: chargeBillingBasisKey) }
    }
    @Published var chargeCostOverrides: [Int: ChargeCostOverride] = [:] {
        didSet { saveChargeCostOverrides() }
    }
    @Published var selectedTab: Int = 0
    @Published var overview: VehicleOverview?
    @Published var drives: [DriveRecord] = []
    @Published var charges: [ChargeRecord] = []
    @Published var fsdSummary: FSDSummary?
    @Published var fleetStatus: FleetSetupStatus?
    @Published var firmwareUpdates: [FirmwareUpdateRecord] = []
    @Published var recentStates: [RawVehicleStateInterval] = []
    @Published var notifications: [DriveFSDNotification] = []

    @Published var isLoading = false
    @Published var toastMessage: String?
    @Published var toastIsError = false
    @Published var notificationsAuthorized = false

    let grafana = GrafanaClient()
    let companion = CompanionClient()

    private let configKey = "tetefsd.appConfig.v1"
    private let customCarNameKey = "tetefsd.customCarName.v1"
    private let defaultChargeUnitPriceKey = "tetefsd.charge.defaultUnitPrice.v1"
    private let chargeTariffScheduleKey = "tetefsd.charge.tariffSchedule.v1"
    private let chargeBillingBasisKey = "tetefsd.charge.billingBasis.v1"
    private let chargeCostOverridesKey = "tetefsd.charge.costOverrides.v1"
    private let cacheFileName = "tetefsd_dashboard_cache_v1.json"

    var defaultChargeUnitPrice: Double? {
        ChargePricingResolver.parseDecimalInput(defaultChargeUnitPriceText)
    }

    func resolvedCost(for charge: ChargeRecord) -> ResolvedChargeCost? {
        ChargePricingResolver.resolve(
            for: charge,
            overrides: chargeCostOverrides,
            defaultUnitPrice: defaultChargeUnitPrice,
            billingBasis: chargeBillingBasis,
            tariffSchedule: chargeTariffSchedule
        )
    }

    func setCustomChargeCost(chargeID: Int, totalCost: Double, unitPricePerKwh: Double?) {
        chargeCostOverrides[chargeID] = ChargeCostOverride(
            totalCost: max(0, totalCost),
            unitPricePerKwh: unitPricePerKwh.map { max(0, $0) }
        )
    }

    func clearCustomChargeCost(chargeID: Int) {
        chargeCostOverrides.removeValue(forKey: chargeID)
    }

    var displayCarName: String {
        let trimmed = customCarName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return overview?.carName ?? "Model Y"
    }
    private var sseTask: Task<Void, Never>?
    private var toastDismissTask: Task<Void, Never>?
    #if os(iOS)
    private var bgKeepAliveID: UIBackgroundTaskIdentifier = .invalid
    #endif

    var fsdActivatedDateString: String? {
        if let d = fsdSummary?.fsdActivatedDate, !d.isEmpty { return d }
        if let d = fleetStatus?.fsdActivatedDate, !d.isEmpty { return d }
        let local = Self.bundledLocalDefault("DefaultFSDActivatedDate")
        return local.isEmpty ? nil : local
    }

    var fsdActivatedAt: Date? {
        FSDAnalyticsAggregator.parseActivationDate(fsdActivatedDateString)
    }

    var telemetryEnabledAt: Date? {
        guard let raw = fsdSummary?.telemetryEnabledAt ?? fleetStatus?.telemetryEnabledAt,
              !raw.isEmpty else {
            return nil
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return iso.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
    }

    var telemetryEnabledDisplayText: String? {
        guard let dt = telemetryEnabledAt else { return nil }
        let out = DateFormatter()
        out.locale = Locale(identifier: "zh_CN")
        out.dateFormat = "MM月dd日 HH:mm"
        return out.string(from: dt)
    }

    static func bundledLocalDefault(_ key: String) -> String {
        guard let url = Bundle.main.url(forResource: "LocalDefaults", withExtension: "plist"),
              let dict = NSDictionary(contentsOf: url) as? [String: Any],
              let val = dict[key] as? String else {
            return ""
        }
        return val
    }

    init() {
        self.customCarName = UserDefaults.standard.string(forKey: "tetefsd.customCarName.v1") ?? ""
        self.defaultChargeUnitPriceText = UserDefaults.standard.string(forKey: "tetefsd.charge.defaultUnitPrice.v1") ?? ""
        if let rawTariff = UserDefaults.standard.data(forKey: "tetefsd.charge.tariffSchedule.v1"),
           let decodedTariff = try? JSONDecoder().decode(ChargeTariffSchedule.self, from: rawTariff) {
            self.chargeTariffSchedule = decodedTariff
        } else {
            self.chargeTariffSchedule = .hubeiStateGridDefault
        }
        let rawBasis = UserDefaults.standard.string(forKey: "tetefsd.charge.billingBasis.v1") ?? ""
        self.chargeBillingBasis = ChargeBillingBasis(rawValue: rawBasis) ?? .energyAdded
        if let rawOverrides = UserDefaults.standard.data(forKey: "tetefsd.charge.costOverrides.v1"),
           let decodedOverrides = try? JSONDecoder().decode([Int: ChargeCostOverride].self, from: rawOverrides) {
            self.chargeCostOverrides = decodedOverrides
        } else {
            self.chargeCostOverrides = [:]
        }
        if let raw = UserDefaults.standard.data(forKey: "tetefsd.appConfig.v1"),
           let decoded = try? JSONDecoder().decode(AppConfiguration.self, from: raw) {
            self.config = decoded
        } else {
            self.config = AppConfiguration(
                grafanaURL: Self.bundledLocalDefault("DefaultGrafanaURL"),
                grafanaToken: Self.bundledLocalDefault("DefaultGrafanaToken"),
                companionURL: Self.bundledLocalDefault("DefaultCompanionURL"),
                datasourceUID: Self.bundledLocalDefault("DefaultDatasourceUID"),
                carID: 1
            )
        }
        loadCachedDashboardSnapshot()
    }

    private static var dashboardCacheURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("tetefsd_dashboard_cache_v1.json")
    }

    private func loadCachedDashboardSnapshot() {
        guard let url = Self.dashboardCacheURL,
              let data = try? Data(contentsOf: url),
              let snap = try? JSONDecoder().decode(DashboardCacheSnapshot.self, from: data) else {
            return
        }
        if let ov = snap.overview { self.overview = ov }
        if !snap.drives.isEmpty { self.drives = snap.drives }
        if !snap.charges.isEmpty { self.charges = snap.charges }
        if let sum = snap.fsdSummary { self.fsdSummary = sum }
        if let flt = snap.fleetStatus { self.fleetStatus = flt }
        if let upds = snap.firmwareUpdates, !upds.isEmpty { self.firmwareUpdates = upds }
        if let sts = snap.recentStates, !sts.isEmpty { self.recentStates = sts }
    }

    private func persistDashboardSnapshot() {
        guard let url = Self.dashboardCacheURL else { return }
        let snap = DashboardCacheSnapshot(
            overview: overview,
            drives: drives,
            charges: charges,
            fsdSummary: fsdSummary,
            fleetStatus: fleetStatus,
            firmwareUpdates: firmwareUpdates,
            recentStates: recentStates,
            cachedAt: Date()
        )
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snap) {
                try? data.write(to: url, options: [.atomic])
            }
        }
    }

    private func saveConfig() {
        if let encoded = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(encoded, forKey: configKey)
        }
    }

    private func saveChargeCostOverrides() {
        if let encoded = try? JSONEncoder().encode(chargeCostOverrides) {
            UserDefaults.standard.set(encoded, forKey: chargeCostOverridesKey)
        }
    }

    private func saveChargeTariffSchedule() {
        if let encoded = try? JSONEncoder().encode(chargeTariffSchedule) {
            UserDefaults.standard.set(encoded, forKey: chargeTariffScheduleKey)
        }
    }

    func bootstrap() async {
        NotificationManager.shared.configure()
        notificationsAuthorized = await NotificationManager.shared.requestAuthorization()
        await refreshAll()
        startSSEListener()
    }

    func refreshAll() async {
        guard config.isConfigured else { return }
        isLoading = true
        defer { isLoading = false }

        async let ovTask = try? grafana.fetchOverview(config: config)
        async let drvTask = try? grafana.fetchDrives(config: config, limit: 5000)
        async let chgTask = try? grafana.fetchCharges(config: config, limit: 2000)
        async let updTask = try? grafana.fetchFirmwareUpdates(config: config, limit: 60)
        async let stTask = try? grafana.fetchRecentStates(config: config, hours: 28)
        async let sumTask = try? companion.fetchFSDSummary(config: config)
        async let fltTask = try? companion.fetchFleetStatus(config: config)
        async let ntfTask = try? companion.fetchNotifications(
            config: config,
            afterID: 0
        )

        let (ov, drv, chg, upd, sts, sum, flt, ntf) = await (ovTask, drvTask, chgTask, updTask, stTask, sumTask, fltTask, ntfTask)
        if let ov { self.overview = ov }
        if let drv { self.drives = drv }
        if let chg { self.charges = chg }
        if let upd { self.firmwareUpdates = upd }
        if let sts { self.recentStates = sts }
        if let sum { self.fsdSummary = sum }
        if let flt { self.fleetStatus = flt }
        if let ntf {
            self.notifications = ntf
            await NotificationManager.shared.deliverNewNotifications(ntf)
        }

        if ov != nil || drv != nil || sum != nil || flt != nil {
            persistDashboardSnapshot()
        }

        if ov == nil && drv == nil && self.overview == nil && self.drives.isEmpty {
            showToast("无法连接 Grafana，请检查网络或 Token", isError: true)
        }
    }

    func showToast(_ message: String, isError: Bool = false) {
        toastDismissTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            self.toastIsError = isError
            self.toastMessage = message
        }
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.22)) {
                    self?.toastMessage = nil
                }
            }
        }
    }

    func pollPendingNotificationsInBackground() async {
        guard config.isConfigured else { return }
        let lastID = NotificationManager.shared.lastSeenNotificationID()
        if let fresh = try? await companion.fetchNotifications(config: config, afterID: lastID),
           !fresh.isEmpty {
            await NotificationManager.shared.deliverNewNotifications(fresh)
        }
    }

    #if os(iOS)
    func handleEnteringBackground() {
        NotificationManager.shared.scheduleBackgroundRefresh()
        if bgKeepAliveID != .invalid {
            UIApplication.shared.endBackgroundTask(bgKeepAliveID)
            bgKeepAliveID = .invalid
        }
        bgKeepAliveID = UIApplication.shared.beginBackgroundTask(withName: "TeteFSDSSEGraceWindow") { [weak self] in
            Task { @MainActor in
                guard let self, self.bgKeepAliveID != .invalid else { return }
                UIApplication.shared.endBackgroundTask(self.bgKeepAliveID)
                self.bgKeepAliveID = .invalid
            }
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            await self?.pollPendingNotificationsInBackground()
            try? await Task.sleep(nanoseconds: 14_000_000_000)
            await self?.pollPendingNotificationsInBackground()
            await MainActor.run {
                guard let self, self.bgKeepAliveID != .invalid else { return }
                UIApplication.shared.endBackgroundTask(self.bgKeepAliveID)
                self.bgKeepAliveID = .invalid
            }
        }
    }
    #endif

    func startSSEListener() {
        sseTask?.cancel()
        guard config.isConfigured else { return }
        let currentConfig = config
        sseTask = Task.detached { [weak self] in
            let base = currentConfig.companionURL
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let url = URL(string: "\(base)/api/events") else { return }
            while !Task.isCancelled {
                do {
                    var req = URLRequest(url: url, timeoutInterval: 3600)
                    req.setValue("Bearer \(currentConfig.grafanaToken)", forHTTPHeaderField: "Authorization")
                    let (bytes, resp) = try await URLSession.shared.bytes(for: req)
                    guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                        try await Task.sleep(nanoseconds: 10_000_000_000)
                        continue
                    }
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        if line.hasPrefix("data: ") {
                            let jsonStr = String(line.dropFirst(6))
                            if let data = jsonStr.data(using: .utf8),
                               let notif = try? JSONDecoder().decode(DriveFSDNotification.self, from: data) {
                                await NotificationManager.shared.deliverNewNotifications([notif])
                                await self?.refreshAll()
                            }
                        }
                    }
                } catch {
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                }
            }
        }
    }

    func sendTestNotification() async {
        do {
            let item = try await companion.triggerTestNotification(config: config)
            await NotificationManager.shared.deliverNewNotifications([item])
            showToast("测试通知已推送：\(item.title)")
            await refreshAll()
        } catch {
            // Fallback local preview if server companion isn't reachable
            let fallback = DriveFSDNotification(
                id: Int(Date().timeIntervalSince1970),
                driveId: nil,
                title: "行程已完成 · FSD 智驾 87.5%",
                body: "总里程 25.6 km，其中 FSD 辅助驾驶 22.4 km（本地预览 · 34 分钟）",
                totalKm: 25.6,
                fsdKm: 22.4,
                fsdPercentage: 87.5,
                fsdVersion: "14.2",
                createdAt: ISO8601DateFormatter().string(from: Date())
            )
            await NotificationManager.shared.postLocalNotification(fallback)
            showToast("已发送本地测试通知")
        }
    }
}
