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
                if syncAppIconWithTheme {
                    AppIconThemeManager.apply(for: themeMode, systemIsDark: systemColorScheme == .dark)
                }
                Task { await store.refreshAll() }
            }
            #endif
        }
        .onChange(of: systemColorScheme) { newScheme in
            #if os(iOS)
            if scenePhase == .active && syncAppIconWithTheme && themeMode == .system {
                AppIconThemeManager.apply(for: .system, systemIsDark: newScheme == .dark)
            }
            #endif
        }
    }
}
