import SwiftUI
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

struct MainTabView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $store.selectedTab) {
                OverviewTabView()
                    .tabItem {
                        Label("总览", systemImage: "car.fill")
                    }
                    .tag(0)

                DrivesTabView()
                    .tabItem {
                        Label("行程", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                    }
                    .tag(1)

                ChargesTabView()
                    .tabItem {
                        Label("充电", systemImage: "bolt.fill")
                    }
                    .tag(2)

                CamCutTabView()
                    .tabItem {
                        Label("影像", systemImage: "video.fill")
                    }
                    .tag(3)

                SettingsTabView()
                    .tabItem {
                        Label("设置", systemImage: "slider.horizontal.3")
                    }
                    .tag(4)
            }
            .tint(TetePalette.accent)

            if let msg = store.toastMessage {
                BottomToastPill(text: msg, isError: store.toastIsError) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        store.toastMessage = nil
                    }
                }
                .padding(.bottom, 62)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(20)
            }
        }
    }
}

struct BottomToastPill: View {
    let text: String
    let isError: Bool
    let onDismiss: () -> Void

    var body: some View {
        Button(action: onDismiss) {
            HStack(spacing: 10) {
                Circle()
                    .fill(isError ? Color.orange : TetePalette.emerald)
                    .frame(width: 8, height: 8)
                Text(text)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(TetePalette.toastFG)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(TetePalette.toastBG)
                    .shadow(color: Color.black.opacity(0.18), radius: 16, x: 0, y: 8)
            )
            .padding(.horizontal, 20)
        }
        .buttonStyle(.plain)
    }
}
