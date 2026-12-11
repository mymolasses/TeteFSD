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
    @Environment(\.scenePhase) private var scenePhase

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
                        Task {
                            store.showToast("特斯拉账号授权已完成")
                            await store.refreshAll()
                        }
                    }
                }
        }
        .onChange(of: scenePhase) { newPhase in
            #if os(iOS)
            if newPhase == .background {
                NotificationManager.shared.scheduleBackgroundRefresh()
            } else if newPhase == .active {
                Task { await store.refreshAll() }
            }
            #endif
        }
    }
}
