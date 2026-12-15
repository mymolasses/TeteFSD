import SwiftUI
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif
#if os(iOS)
import BackgroundTasks
#endif

@main
struct TeteFSDApp: App {
    @StateObject private var store = AppStore()
    @AppStorage("tetefsd.themeMode") private var themeModeRaw: String = AppThemeMode.system.rawValue
    @AppStorage("tetefsd.syncAppIconWithTheme") private var syncAppIconWithTheme: Bool = true
    @AppStorage("tetefsd.lastSyncedSystemDark") private var lastSyncedSystemDark: Int = -1
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var systemColorScheme

    private var themeMode: AppThemeMode {
        AppThemeMode(rawValue: themeModeRaw) ?? .system
    }

    init() {
        #if os(iOS)
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: NotificationManager.bgTaskIdentifier,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            NotificationManager.shared.scheduleBackgroundRefresh()
            let work = Task {
                let bgStore = await AppStore()
                await bgStore.pollPendingNotificationsInBackground()
                refreshTask.setTaskCompleted(success: true)
            }
            refreshTask.expirationHandler = {
                work.cancel()
            }
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(store)
                .preferredColorScheme(themeMode.colorScheme)
                .task {
                    await store.bootstrap()
                }
                .onOpenURL { url in
                    if url.scheme == "tetefsd" {
                        let host = (url.host ?? "").lowercased()
                        Task {
                            if host == "drives" {
                                store.selectedTab = 1
                                await store.refreshAll()
                            } else {
                                store.showToast("特斯拉账号授权已完成")
                                await store.refreshAll()
                            }
                        }
                    }
                }
        }
        .onChange(of: scenePhase) { newPhase in
            #if os(iOS)
            if newPhase == .background {
                store.handleEnteringBackground()
            } else if newPhase == .active {
                store.startSSEListener()
                let nowDark = AppIconThemeManager.isSystemDarkMode
                let nowFlag = nowDark ? 1 : 0
                if lastSyncedSystemDark == -1 {
                    // First launch on v1.9.5+: keep the Black default primary icon untouched until theme or system appearance changes
                    lastSyncedSystemDark = nowFlag
                    if let cur = AppIconThemeManager.currentAlternateIconName, cur != "AppIconLight" {
                        AppIconThemeManager.apply(alternateName: nil)
                    }
                } else if themeMode == .system && lastSyncedSystemDark != nowFlag {
                    lastSyncedSystemDark = nowFlag
                    if syncAppIconWithTheme {
                        AppIconThemeManager.apply(for: .system, systemIsDark: nowDark)
                    }
                }
                Task { await store.refreshAll() }
            }
            #endif
        }
        .onChange(of: themeModeRaw) { newRaw in
            #if os(iOS)
            guard scenePhase == .active, syncAppIconWithTheme else { return }
            let mode = AppThemeMode(rawValue: newRaw) ?? .system
            let nowDark = AppIconThemeManager.isSystemDarkMode
            lastSyncedSystemDark = nowDark ? 1 : 0
            AppIconThemeManager.apply(for: mode, systemIsDark: nowDark)
            #endif
        }
        .onChange(of: systemColorScheme) { newScheme in
            #if os(iOS)
            let isDark = (newScheme == .dark)
            let flag = isDark ? 1 : 0
            guard scenePhase == .active, lastSyncedSystemDark != flag else { return }
            lastSyncedSystemDark = flag
            if syncAppIconWithTheme && themeMode == .system {
                AppIconThemeManager.apply(for: .system, systemIsDark: isDark)
            }
            #endif
        }
    }
}
