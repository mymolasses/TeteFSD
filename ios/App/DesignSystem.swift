import SwiftUI
#if os(iOS)
import UIKit
#endif

public enum AppThemeMode: String, CaseIterable, Identifiable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "纯净白昼"
        case .dark: return "曜石暗夜"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

#if os(iOS)
enum TetePalette {
    private static func dynamic(lightHex: UInt32, lightAlpha: CGFloat = 1.0, darkHex: UInt32, darkAlpha: CGFloat = 1.0) -> Color {
        Color(UIColor { traits in
            let hex = (traits.userInterfaceStyle == .dark) ? darkHex : lightHex
            let alpha = (traits.userInterfaceStyle == .dark) ? darkAlpha : lightAlpha
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return UIColor(red: r, green: g, blue: b, alpha: alpha)
        })
    }

    // 60% Primary Canvas
    static let canvas = dynamic(lightHex: 0xF5F6F8, darkHex: 0x0B0C0E)
    // 30% Card & Recessed Surfaces
    static let card = dynamic(lightHex: 0xFFFFFF, darkHex: 0x15171C)
    static let subtle = dynamic(lightHex: 0xEEF0F4, darkHex: 0x1E2128)
    static let hairline = dynamic(lightHex: 0x111318, lightAlpha: 0.06, darkHex: 0xFFFFFF, darkAlpha: 0.06)

    // Typography
    static let textPrimary = dynamic(lightHex: 0x111318, darkHex: 0xF4F6F9)
    static let textSecondary = dynamic(lightHex: 0x68707E, darkHex: 0x8A93A2)
    static let textTertiary = dynamic(lightHex: 0x9AA1AE, darkHex: 0x5B6372)

    // 10% Accent & Status
    static let accent = dynamic(lightHex: 0x2563EB, darkHex: 0x4F7CFF)
    static let accentSoft = dynamic(lightHex: 0x2563EB, lightAlpha: 0.10, darkHex: 0x4F7CFF, darkAlpha: 0.14)
    static let emerald = Color(red: 16/255, green: 185/255, blue: 129/255)
    // Semantic Billing / Currency Warm Amber-Orange (WCAG high-contrast on white & obsidian)
    static let price = dynamic(lightHex: 0xEA580C, darkHex: 0xFB923C)
    static let priceSoft = dynamic(lightHex: 0xEA580C, lightAlpha: 0.11, darkHex: 0xFB923C, darkAlpha: 0.16)

    // Buttons
    static let primaryBtnBG = dynamic(lightHex: 0x111318, darkHex: 0x3E6AE1)
    static let primaryBtnFG = Color.white
    static let secondaryBtnBG = dynamic(lightHex: 0xEEF0F4, darkHex: 0x1E2128)
    static let secondaryBtnFG = dynamic(lightHex: 0x111318, darkHex: 0xF4F6F9)

    // Bottom Toast
    static let toastBG = dynamic(lightHex: 0x111318, lightAlpha: 0.94, darkHex: 0xF4F6F9, darkAlpha: 0.96)
    static let toastFG = dynamic(lightHex: 0xFFFFFF, darkHex: 0x111318)
}

struct SurfaceCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var padding: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(TetePalette.card)
                    .shadow(
                        color: colorScheme == .dark ? .clear : Color.black.opacity(0.04),
                        radius: 14,
                        x: 0,
                        y: 4
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(TetePalette.hairline, lineWidth: 1)
            )
    }
}

extension View {
    func surfaceCard(padding: CGFloat = 18) -> some View {
        modifier(SurfaceCardModifier(padding: padding))
    }
}

struct PressableScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

enum TeteButtonVariant {
    case primary
    case secondary
}

struct TeteActionButton: View {
    let title: String
    var doneBadge: Bool = false
    var variant: TeteButtonVariant = .secondary
    let action: () async throws -> Void

    private enum Phase: Equatable {
        case idle
        case loading
        case success
    }

    @State private var phase: Phase = .idle

    var body: some View {
        Button {
            guard phase != .loading else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Task {
                withAnimation(.easeOut(duration: 0.2)) { phase = .loading }
                do {
                    try await action()
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    withAnimation(.easeOut(duration: 0.22)) { phase = .success }
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    withAnimation(.easeOut(duration: 0.22)) { phase = .idle }
                } catch {
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    withAnimation(.easeOut(duration: 0.2)) { phase = .idle }
                }
            }
        } label: {
            HStack(spacing: 8) {
                switch phase {
                case .idle:
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                    if doneBadge {
                        Spacer()
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                            Text("已就绪")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(variant == .primary ? Color.white.opacity(0.9) : TetePalette.emerald)
                    }
                case .loading:
                    ProgressView()
                        .tint(foregroundColor)
                        .scaleEffect(0.88)
                    Text("正在处理...")
                        .font(.system(size: 15, weight: .semibold))
                case .success:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                    Text("已完成")
                        .font(.system(size: 15, weight: .semibold))
                }
            }
            .foregroundStyle(foregroundColor)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: doneBadge && phase == .idle ? .leading : .center)
            .padding(.horizontal, 16)
            .background(backgroundColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableScaleStyle())
    }

    private var backgroundColor: Color {
        if phase == .success {
            return TetePalette.emerald.opacity(0.16)
        }
        return variant == .primary ? TetePalette.primaryBtnBG : TetePalette.secondaryBtnBG
    }

    private var foregroundColor: Color {
        if phase == .success {
            return TetePalette.emerald
        }
        return variant == .primary ? TetePalette.primaryBtnFG : TetePalette.secondaryBtnFG
    }
}
#endif
