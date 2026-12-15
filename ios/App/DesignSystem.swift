import SwiftUI
#if os(iOS)
import UIKit
import MapKit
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

// MARK: - v2.0 Map Base Styles & Reversed-B4 Continuous Rainbow Speed Palette

enum TeteMapStyle: String, CaseIterable, Identifiable {
    static let storageKey = "tetefsd.map.baseStyle"

    case muted = "muted"
    case obsidianDark = "obsidianDark"
    case standard = "standard"
    case satellite = "satellite"

    var id: String { rawValue }

    static func resolve(_ raw: String) -> TeteMapStyle {
        TeteMapStyle(rawValue: raw) ?? .muted
    }

    var title: String {
        switch self {
        case .muted: return "极简浅灰"
        case .obsidianDark: return "暗夜深邃"
        case .standard: return "标准彩色"
        case .satellite: return "卫星实景"
        }
    }

    var shortTitle: String {
        switch self {
        case .muted: return "极简"
        case .obsidianDark: return "暗夜"
        case .standard: return "标准"
        case .satellite: return "卫星"
        }
    }

    var iconName: String {
        switch self {
        case .muted: return "map"
        case .obsidianDark: return "moon.stars.fill"
        case .standard: return "paintbrush.fill"
        case .satellite: return "globe.asia.australia.fill"
        }
    }

    func usesDarkTrajectoryPalette(appIsDark: Bool) -> Bool {
        switch self {
        case .muted, .standard:
            return appIsDark
        case .obsidianDark, .satellite:
            return true
        }
    }

    #if os(iOS)
    func apply(to map: MKMapView, appIsDark: Bool) {
        switch self {
        case .muted:
            map.overrideUserInterfaceStyle = appIsDark ? .dark : .light
            let cfg = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            cfg.pointOfInterestFilter = .excludingAll
            cfg.showsTraffic = false
            map.preferredConfiguration = cfg
        case .obsidianDark:
            map.overrideUserInterfaceStyle = .dark
            let cfg = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            cfg.pointOfInterestFilter = .excludingAll
            cfg.showsTraffic = false
            map.preferredConfiguration = cfg
        case .standard:
            map.overrideUserInterfaceStyle = appIsDark ? .dark : .light
            let cfg = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .default)
            cfg.showsTraffic = false
            map.preferredConfiguration = cfg
        case .satellite:
            map.overrideUserInterfaceStyle = .dark
            let cfg = MKHybridMapConfiguration(elevationStyle: .flat)
            cfg.pointOfInterestFilter = .excludingAll
            cfg.showsTraffic = false
            map.preferredConfiguration = cfg
        }
    }

    func moatSpecification(appIsDark: Bool, isDimmed: Bool) -> (
        outerColor: UIColor,
        outerExtra: CGFloat,
        innerColor: UIColor,
        innerExtra: CGFloat
    ) {
        if self == .satellite {
            return (
                outerColor: UIColor(white: 0.04, alpha: isDimmed ? 0.22 : 0.74),
                outerExtra: 4.0,
                innerColor: UIColor(white: 1.0, alpha: isDimmed ? 0.24 : 0.93),
                innerExtra: 2.2
            )
        } else if self == .obsidianDark || appIsDark {
            return (
                outerColor: UIColor(white: 0.03, alpha: isDimmed ? 0.25 : 0.92),
                outerExtra: 3.4,
                innerColor: UIColor(white: 1.0, alpha: isDimmed ? 0.08 : 0.26),
                innerExtra: 1.3
            )
        } else {
            return (
                outerColor: UIColor(white: 0.08, alpha: isDimmed ? 0.14 : 0.48),
                outerExtra: 3.8,
                innerColor: UIColor(white: 1.0, alpha: isDimmed ? 0.32 : 0.97),
                innerExtra: 2.2
            )
        }
    }
    #endif
}

/// Reversed-B4 continuous rainbow speed spectrum (`0 km/h` 烈焰绯红 -> 亮琥珀橙 -> 明快琥珀金 -> 皇家蔚蓝 -> 天青蓝 -> 极光青碧 -> `110+ km/h` 极速鲜翠绿 [最快]).
enum TeteSpeedRainbowPalette {
    static let binStepKmh: Int = 3
    static let binCount: Int = 40 // 0 .. 117+ km/h in 3 km/h steps

    struct RGB {
        let r: CGFloat
        let g: CGFloat
        let b: CGFloat
    }

    private static let lightWarmStops: [(spd: CGFloat, rgb: RGB)] = [
        (10, RGB(r: 225/255, g: 29/255,  b: 72/255)),  // 烈焰绯红 (最慢拥堵)
        (26, RGB(r: 249/255, g: 115/255, b: 22/255)),  // 亮琥珀橙
        (47, RGB(r: 244/255, g: 174/255, b: 10/255))   // 明快琥珀金
    ]

    private static let lightCoolStops: [(spd: CGFloat, rgb: RGB)] = [
        (48,  RGB(r: 29/255,  g: 104/255, b: 228/255)), // 皇家宝蓝
        (66,  RGB(r: 2/255,   g: 138/255, b: 208/255)), // 深海蔚蓝 (方案 4 经典蔚蓝)
        (84,  RGB(r: 6/255,   g: 172/255, b: 168/255)), // 极光青碧
        (98,  RGB(r: 12/255,  g: 185/255, b: 114/255)), // 翡翠亮绿
        (112, RGB(r: 20/255,  g: 198/255, b: 74/255))   // 极速鲜翠绿 (最快！)
    ]

    private static let darkWarmStops: [(spd: CGFloat, rgb: RGB)] = [
        (10, RGB(r: 251/255, g: 54/255,  b: 96/255)),
        (26, RGB(r: 251/255, g: 136/255, b: 36/255)),
        (47, RGB(r: 252/255, g: 202/255, b: 22/255))
    ]

    private static let darkCoolStops: [(spd: CGFloat, rgb: RGB)] = [
        (48,  RGB(r: 68/255,  g: 138/255, b: 255/255)),
        (66,  RGB(r: 42/255,  g: 182/255, b: 246/255)),
        (84,  RGB(r: 24/255,  g: 206/255, b: 198/255)),
        (98,  RGB(r: 24/255,  g: 218/255, b: 136/255)),
        (112, RGB(r: 38/255,  g: 232/255, b: 96/255))
    ]

    static func binIndex(forSpeedKmh speed: Int) -> Int {
        min(binCount - 1, max(0, speed / binStepKmh))
    }

    static func rgb(forSpeedKmh speed: CGFloat, isDarkMap: Bool) -> RGB {
        let s = max(0, speed)
        let ramp = (s <= 47.2)
            ? (isDarkMap ? darkWarmStops : lightWarmStops)
            : (isDarkMap ? darkCoolStops : lightCoolStops)

        if s <= ramp.first!.spd { return ramp.first!.rgb }
        for idx in 0..<(ramp.count - 1) {
            let a = ramp[idx]
            let b = ramp[idx + 1]
            if s <= b.spd {
                let span = max(0.001, b.spd - a.spd)
                let t = min(1.0, max(0.0, (s - a.spd) / span))
                return RGB(
                    r: a.rgb.r + (b.rgb.r - a.rgb.r) * t,
                    g: a.rgb.g + (b.rgb.g - a.rgb.g) * t,
                    b: a.rgb.b + (b.rgb.b - a.rgb.b) * t
                )
            }
        }
        return ramp.last!.rgb
    }

    static func swiftUIColor(forSpeedKmh speed: CGFloat, isDarkMap: Bool) -> Color {
        let c = rgb(forSpeedKmh: speed, isDarkMap: isDarkMap)
        return Color(red: Double(c.r), green: Double(c.g), blue: Double(c.b))
    }

    static func legendGradientStops(isDarkMap: Bool) -> [Gradient.Stop] {
        [
            .init(color: swiftUIColor(forSpeedKmh: 8,   isDarkMap: isDarkMap), location: 0.00),
            .init(color: swiftUIColor(forSpeedKmh: 26,  isDarkMap: isDarkMap), location: 0.22),
            .init(color: swiftUIColor(forSpeedKmh: 47,  isDarkMap: isDarkMap), location: 0.41),
            .init(color: swiftUIColor(forSpeedKmh: 49,  isDarkMap: isDarkMap), location: 0.47),
            .init(color: swiftUIColor(forSpeedKmh: 66,  isDarkMap: isDarkMap), location: 0.63),
            .init(color: swiftUIColor(forSpeedKmh: 86,  isDarkMap: isDarkMap), location: 0.80),
            .init(color: swiftUIColor(forSpeedKmh: 114, isDarkMap: isDarkMap), location: 1.00)
        ]
    }

    #if os(iOS)
    static func uiColor(forBin bin: Int, isDarkMap: Bool, alpha: CGFloat = 0.96) -> UIColor {
        let centerSpeed = CGFloat(bin * binStepKmh) + CGFloat(binStepKmh) * 0.5
        let c = rgb(forSpeedKmh: centerSpeed, isDarkMap: isDarkMap)
        return UIColor(red: c.r, green: c.g, blue: c.b, alpha: alpha)
    }
    #endif
}

struct MapStyleSwitcherMenu: View {
    @AppStorage(TeteMapStyle.storageKey) private var mapStyleRaw: String = TeteMapStyle.muted.rawValue

    private var currentStyle: TeteMapStyle {
        TeteMapStyle.resolve(mapStyleRaw)
    }

    var body: some View {
        Menu {
            ForEach(TeteMapStyle.allCases) { style in
                Button {
                    #if os(iOS)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    #endif
                    mapStyleRaw = style.rawValue
                } label: {
                    Label(
                        currentStyle == style ? "\(style.title)（当前）" : style.title,
                        systemImage: currentStyle == style ? "checkmark" : style.iconName
                    )
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "square.3.layers.3d")
                    .font(.system(size: 10, weight: .bold))
                Text(currentStyle.shortTitle)
                    .font(.system(size: 11.2, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8.5)
            .frame(height: 32)
            .background(Color.black.opacity(0.68), in: Capsule())
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct SpeedRainbowLegendCapsule: View {
    var isDarkMap: Bool = false

    var body: some View {
        HStack(spacing: 5.5) {
            Text("0")
                .font(.system(size: 10, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)

            Capsule()
                .fill(
                    LinearGradient(
                        gradient: Gradient(stops: TeteSpeedRainbowPalette.legendGradientStops(isDarkMap: isDarkMap)),
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 82, height: 7.5)
                .overlay(
                    Capsule()
                        .stroke(Color.white.opacity(0.46), lineWidth: 0.7)
                )

            Text("110+ km/h")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.92))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.68), in: Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }
}

#if os(iOS)
enum TeteRouteDrawing {
    struct RawMapSegment {
        let start: MKMapPoint
        let end: MKMapPoint
        let speedKmh: Int
    }

    struct ScreenSegment {
        let p0: CGPoint
        let p1: CGPoint
        let speedKmh: Int
    }

    static func decimateToScreenSegments(
        segments: [RawMapSegment],
        zoomScale: MKZoomScale,
        pointConverter: (MKMapPoint) -> CGPoint
    ) -> [ScreenSegment] {
        guard !segments.isEmpty else { return [] }
        let safeZoom = max(zoomScale, 0.0000001)
        let minDist = 1.4 / safeZoom

        var result: [ScreenSegment] = []
        result.reserveCapacity(min(segments.count, 512))

        var anchorPt = pointConverter(segments[0].start)
        var speedSum = 0
        var speedCount = 0

        for i in 0..<segments.count {
            let endPt = pointConverter(segments[i].end)
            speedSum += segments[i].speedKmh
            speedCount += 1

            let dist = hypot(endPt.x - anchorPt.x, endPt.y - anchorPt.y)
            let isLast = (i == segments.count - 1)

            if dist >= minDist || (isLast && result.isEmpty) {
                let avgSpd = speedSum / max(1, speedCount)
                result.append(ScreenSegment(p0: anchorPt, p1: endPt, speedKmh: avgSpd))
                anchorPt = endPt
                speedSum = 0
                speedCount = 0
            } else if isLast, !result.isEmpty {
                let lastIdx = result.count - 1
                result[lastIdx] = ScreenSegment(
                    p0: result[lastIdx].p0,
                    p1: endPt,
                    speedKmh: result[lastIdx].speedKmh
                )
            }
        }
        return result
    }

    static func drawTrail(
        screenSegments: [ScreenSegment],
        in context: CGContext,
        zoomScale: MKZoomScale,
        coreWidth: CGFloat,
        mapStyle: TeteMapStyle,
        appIsDark: Bool,
        isDimmed: Bool,
        avoidPoints: [CGPoint],
        placedChevrons: inout [CGPoint]
    ) {
        guard !screenSegments.isEmpty else { return }
        let safeZoom = max(zoomScale, 0.0000001)

        let fullPath = CGMutablePath()
        fullPath.move(to: screenSegments[0].p0)
        for seg in screenSegments {
            fullPath.addLine(to: seg.p1)
        }

        context.setLineCap(.round)
        context.setLineJoin(.round)

        // 1. Double-layer high-contrast isolation moat (prevents green/blue speed strokes from ever blending into map tiles)
        let moat = mapStyle.moatSpecification(appIsDark: appIsDark, isDimmed: isDimmed)
        context.setStrokeColor(moat.outerColor.cgColor)
        context.setLineWidth(coreWidth + moat.outerExtra / safeZoom)
        context.addPath(fullPath)
        context.strokePath()

        context.setStrokeColor(moat.innerColor.cgColor)
        context.setLineWidth(coreWidth + moat.innerExtra / safeZoom)
        context.addPath(fullPath)
        context.strokePath()

        // 2. 40-bin batched continuous rainbow speed strokes
        let useDarkPalette = mapStyle.usesDarkTrajectoryPalette(appIsDark: appIsDark)
        let coreAlpha: CGFloat = isDimmed ? 0.24 : 0.97
        var binPaths = [CGMutablePath?](repeating: nil, count: TeteSpeedRainbowPalette.binCount)

        for seg in screenSegments {
            let bin = TeteSpeedRainbowPalette.binIndex(forSpeedKmh: seg.speedKmh)
            if binPaths[bin] == nil {
                binPaths[bin] = CGMutablePath()
            }
            binPaths[bin]!.move(to: seg.p0)
            binPaths[bin]!.addLine(to: seg.p1)
        }

        context.setLineWidth(coreWidth)
        for bin in 0..<TeteSpeedRainbowPalette.binCount {
            guard let path = binPaths[bin] else { continue }
            context.setStrokeColor(
                TeteSpeedRainbowPalette.uiColor(forBin: bin, isDarkMap: useDarkPalette, alpha: coreAlpha).cgColor
            )
            context.addPath(path)
            context.strokePath()
        }

        // 3. Subtle white directional chevrons (`›`) along active trajectories
        guard !isDimmed else { return }
        let spacingUnits = 54.0 / safeZoom
        var nextTargetUnits = 26.0 / safeZoom
        let pinClearance = 24.0 / safeZoom
        let peerClearance = 30.0 / safeZoom
        let armLen = 2.6 / safeZoom
        let wingHalf = 2.15 / safeZoom

        let chevronPath = CGMutablePath()
        var hasChevrons = false
        var accumulated: CGFloat = 0

        for seg in screenSegments {
            let dx = seg.p1.x - seg.p0.x
            let dy = seg.p1.y - seg.p0.y
            let segLen = hypot(dx, dy)
            guard segLen > 0.0001 else { continue }

            while accumulated + segLen >= nextTargetUnits {
                let offset = nextTargetUnits - accumulated
                let t = offset / segLen
                let cx = seg.p0.x + dx * t
                let cy = seg.p0.y + dy * t
                nextTargetUnits += spacingUnits

                let nearPin = avoidPoints.contains { hypot(cx - $0.x, cy - $0.y) < pinClearance }
                if nearPin { continue }
                let nearPeer = placedChevrons.contains { hypot(cx - $0.x, cy - $0.y) < peerClearance }
                if nearPeer { continue }

                placedChevrons.append(CGPoint(x: cx, y: cy))

                let ux = dx / segLen
                let uy = dy / segLen
                let nx = -uy
                let ny = ux

                let tip = CGPoint(x: cx + ux * (armLen * 0.55), y: cy + uy * (armLen * 0.55))
                let bx = cx - ux * (armLen * 0.55)
                let by = cy - uy * (armLen * 0.55)
                let w1 = CGPoint(x: bx + nx * wingHalf, y: by + ny * wingHalf)
                let w2 = CGPoint(x: bx - nx * wingHalf, y: by - ny * wingHalf)

                chevronPath.move(to: w1)
                chevronPath.addLine(to: tip)
                chevronPath.addLine(to: w2)
                hasChevrons = true
            }
            accumulated += segLen
        }

        if hasChevrons {
            context.setStrokeColor(UIColor(white: 0.0, alpha: 0.30).cgColor)
            context.setLineWidth(2.1 / safeZoom)
            context.addPath(chevronPath)
            context.strokePath()

            context.setStrokeColor(UIColor(white: 1.0, alpha: 0.92).cgColor)
            context.setLineWidth(1.3 / safeZoom)
            context.addPath(chevronPath)
            context.strokePath()
        }
    }
}
#endif
