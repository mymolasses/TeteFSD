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

    /// Maps in-app theme mode + system Dark Mode state to iOS alternate AppIcon (`nil` = Black B2 default primary, `"AppIconLight"` = White C).
    public func desiredAlternateIconName(systemIsDark: Bool) -> String? {
        switch self {
        case .system: return systemIsDark ? nil : "AppIconLight"
        case .light: return "AppIconLight"
        case .dark: return nil
        }
    }
}

/// Horizontal wrapping layout that never reports a minimum width wider than `proposal.width`,
/// preventing multi-badge / legend rows from stretching vertical `ScrollView` containers off-screen.
struct FlowHStackLayout: Layout {
    var hSpacing: CGFloat = 10
    var vSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var curX: CGFloat = 0
        var curY: CGFloat = 0
        var rowH: CGFloat = 0
        var usedW: CGFloat = 0

        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if curX > 0 && curX + sz.width > maxW {
                curX = 0
                curY += rowH + vSpacing
                rowH = 0
            }
            usedW = max(usedW, min(maxW, curX + sz.width))
            rowH = max(rowH, sz.height)
            curX += sz.width + hSpacing
        }
        return CGSize(width: proposal.width ?? usedW, height: curY + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var curX = bounds.minX
        var curY = bounds.minY
        var rowH: CGFloat = 0

        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if curX > bounds.minX && curX + sz.width > bounds.maxX + 0.5 {
                curX = bounds.minX
                curY += rowH + vSpacing
                rowH = 0
            }
            sub.place(
                at: CGPoint(x: curX, y: curY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: min(sz.width, bounds.width), height: sz.height)
            )
            rowH = max(rowH, sz.height)
            curX += sz.width + hSpacing
        }
    }
}

#if os(iOS)
@MainActor
enum AppIconThemeManager {
    static let syncWithThemeStorageKey = "tetefsd.syncAppIconWithTheme"

    static var currentAlternateIconName: String? {
        guard UIApplication.shared.supportsAlternateIcons else { return nil }
        return UIApplication.shared.alternateIconName
    }

    static var isSystemDarkMode: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let scene = scenes.first {
            return scene.screen.traitCollection.userInterfaceStyle == .dark
        }
        return UIScreen.main.traitCollection.userInterfaceStyle == .dark
    }

    static func apply(for mode: AppThemeMode, systemIsDark: Bool? = nil, onApplied: ((String?) -> Void)? = nil, onError: ((String) -> Void)? = nil) {
        let dark = systemIsDark ?? isSystemDarkMode
        apply(alternateName: mode.desiredAlternateIconName(systemIsDark: dark), onApplied: onApplied, onError: onError)
    }

    static func apply(alternateName: String?, onApplied: ((String?) -> Void)? = nil, onError: ((String) -> Void)? = nil) {
        guard UIApplication.shared.supportsAlternateIcons else { return }
        guard UIApplication.shared.alternateIconName != alternateName else {
            onApplied?(alternateName)
            return
        }
        UIApplication.shared.setAlternateIconName(alternateName) { error in
            DispatchQueue.main.async {
                if let error {
                    onError?(error.localizedDescription)
                } else {
                    onApplied?(alternateName)
                }
            }
        }
    }
}

/// Miniature vector replica of the Light (C) / Dark (B2) FSD Steering Wheel App Icon for Settings preview.
struct FSDAppIconMiniPreview: View {
    let isDark: Bool
    var size: CGFloat = 32
    var isSelected: Bool = false

    var body: some View {
        Canvas { context, canvasSize in
            let w = min(canvasSize.width, canvasSize.height)
            let rect = CGRect(x: 0, y: 0, width: w, height: w)
            let corner = w * 0.2237
            let squircle = Path(roundedRect: rect, cornerRadius: corner, style: .continuous)

            if isDark {
                context.fill(
                    squircle,
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(red: 26/255, green: 28/255, blue: 33/255),
                            Color(red: 8/255, green: 9/255, blue: 12/255)
                        ]),
                        startPoint: CGPoint(x: w * 0.5, y: 0),
                        endPoint: CGPoint(x: w * 0.5, y: w)
                    )
                )
            } else {
                context.fill(
                    squircle,
                    with: .linearGradient(
                        Gradient(colors: [
                            Color.white,
                            Color(red: 235/255, green: 241/255, blue: 250/255)
                        ]),
                        startPoint: CGPoint(x: w * 0.5, y: 0),
                        endPoint: CGPoint(x: w * 0.5, y: w)
                    )
                )
            }

            let cx = w * 0.5
            let cy = w * 0.5
            let R = w * (318.0 / 1024.0)
            let rIn = 0.785 * R
            func p(_ ux: CGFloat, _ uy: CGFloat) -> CGPoint {
                CGPoint(x: cx + ux * R, y: cy + uy * R)
            }

            var wheel = Path()
            wheel.addEllipse(in: CGRect(x: cx - R, y: cy - R, width: R * 2, height: R * 2))

            var topWin = Path()
            topWin.addArc(center: CGPoint(x: cx, y: cy), radius: rIn, startAngle: .degrees(-153), endAngle: .degrees(-27), clockwise: false)
            topWin.addQuadCurve(to: p(0.6373, -0.2550), control: p(0.7511, -0.2550))
            topWin.addQuadCurve(to: p(-0.6373, -0.2550), control: p(0.0, -0.2760))
            topWin.addQuadCurve(to: p(-0.6994, -0.3564), control: p(-0.7511, -0.2550))
            topWin.closeSubpath()
            wheel.addPath(topWin)

            var rightKid = Path()
            rightKid.addArc(center: CGPoint(x: cx, y: cy), radius: rIn, startAngle: .degrees(16), endAngle: .degrees(69), clockwise: false)
            rightKid.addQuadCurve(to: p(0.1550, 0.6461), control: p(0.1550, 0.7814))
            rightKid.addCurve(to: p(0.6782, 0.1150), control1: p(0.1550, 0.3650), control2: p(0.3950, 0.1150))
            rightKid.addQuadCurve(to: p(0.7546, 0.2164), control: p(0.7837, 0.1150))
            rightKid.closeSubpath()
            wheel.addPath(rightKid)

            var leftKid = Path()
            leftKid.addArc(center: CGPoint(x: cx, y: cy), radius: rIn, startAngle: .degrees(111), endAngle: .degrees(164), clockwise: false)
            leftKid.addQuadCurve(to: p(-0.6782, 0.1150), control: p(-0.7837, 0.1150))
            leftKid.addCurve(to: p(-0.1550, 0.6461), control1: p(-0.3950, 0.1150), control2: p(-0.1550, 0.3650))
            leftKid.addQuadCurve(to: p(-0.2813, 0.7329), control: p(-0.1550, 0.7814))
            leftKid.closeSubpath()
            wheel.addPath(leftKid)

            let holeR = 0.192 * R
            let holeC = p(0.0, 0.088)
            wheel.addEllipse(in: CGRect(x: holeC.x - holeR, y: holeC.y - holeR, width: holeR * 2, height: holeR * 2))

            let wheelFill: GraphicsContext.Shading = isDark
                ? .color(.white)
                : .linearGradient(
                    Gradient(colors: [
                        Color(red: 59/255, green: 138/255, blue: 255/255),
                        Color(red: 26/255, green: 73/255, blue: 208/255)
                    ]),
                    startPoint: CGPoint(x: cx, y: cy - R),
                    endPoint: CGPoint(x: cx, y: cy + R)
                )
            context.fill(wheel, with: wheelFill, style: FillStyle(eoFill: true))
        }
        .frame(width: size, height: size)
        .overlay(
            RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous)
                .stroke(isSelected ? TetePalette.accent : Color.primary.opacity(0.14), lineWidth: isSelected ? 2 : 0.8)
        )
        .shadow(color: Color.black.opacity(0.10), radius: 3, x: 0, y: 1.5)
    }
}
#endif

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
