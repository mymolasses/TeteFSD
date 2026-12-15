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
    static let binCount: Int = 38 // 0 .. 111+ km/h in 3 km/h steps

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
/// Native Apple VectorKit Metal GPU multi-layer vector route builder (`MKMultiPolyline` + `MKMultiPolylineRenderer` with `shouldRasterize = false`).
/// Eliminates legacy `CATiledLayer` bitmap rasterization so pinch-zoom in/out renders at 120Hz 3x Retina vector sharpness with zero momentary stroke bloating or pixelation.
enum TeteVectorRouteBuilder {
    struct StyledOverlay {
        let multiPolyline: MKMultiPolyline
        let strokeColor: UIColor
        let lineWidth: CGFloat
    }

    struct TrailInput {
        let driveID: Int
        /// Already converted to GCJ-02 coordinates paired with speed in km/h.
        let points: [(coord: CLLocationCoordinate2D, speedKmh: Int)]
    }

    struct PrecomputedTrail {
        let driveID: Int
        let fullPolyline: MKPolyline
        let binPolylines: [[MKPolyline]] // count == TeteSpeedRainbowPalette.binCount
        let startCoord: CLLocationCoordinate2D
        let endCoord: CLLocationCoordinate2D
        let boundingRect: MKMapRect
    }

    /// Filters sub-1.8m stationary GPS jitter and subdivides steep acceleration/deceleration segments
    /// so speed-bin color transitions glide seamlessly along ramps without gaps.
    static func precomputeTrail(_ input: TrailInput) -> PrecomputedTrail? {
        guard input.points.count >= 2 else { return nil }

        // 1. Remove sub-1.8m stacked stationary GPS micro-jitter (always preserving first & last point)
        var cleaned: [(coord: CLLocationCoordinate2D, mp: MKMapPoint, speed: Int)] = []
        cleaned.reserveCapacity(input.points.count)

        for (idx, item) in input.points.enumerated() {
            let mp = MKMapPoint(item.coord)
            if cleaned.isEmpty {
                cleaned.append((item.coord, mp, max(0, item.speedKmh)))
            } else if idx == input.points.count - 1 {
                if cleaned.last!.mp.distance(to: mp) >= 0.3 || cleaned.count == 1 {
                    cleaned.append((item.coord, mp, max(0, item.speedKmh)))
                } else {
                    cleaned[cleaned.count - 1] = (item.coord, mp, max(0, item.speedKmh))
                }
            } else if cleaned.last!.mp.distance(to: mp) >= 1.8 {
                cleaned.append((item.coord, mp, max(0, item.speedKmh)))
            }
        }

        guard cleaned.count >= 2 else { return nil }

        // 2. Build full continuous polyline for seamless moat strokes + bounding rect
        var fullCoords = cleaned.map(\.coord)
        let fullPoly = MKPolyline(coordinates: &fullCoords, count: fullCoords.count)

        var minX = Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude
        for pt in cleaned {
            minX = min(minX, pt.mp.x)
            minY = min(minY, pt.mp.y)
            maxX = max(maxX, pt.mp.x)
            maxY = max(maxY, pt.mp.y)
        }
        let pad = 2200.0
        let bRect = MKMapRect(
            x: minX - pad,
            y: minY - pad,
            width: max(400, (maxX - minX) + pad * 2),
            height: max(400, (maxY - minY) + pad * 2)
        )

        // 3. Subdivide steep speed changes & merge contiguous same-bin vertex runs into connected MKPolylines
        var binChains = Array(repeating: [MKPolyline](), count: TeteSpeedRainbowPalette.binCount)
        var activeBin: Int? = nil
        var activeChain: [CLLocationCoordinate2D] = []

        func flushActiveChain() {
            if let b = activeBin, activeChain.count >= 2 {
                var coords = activeChain
                binChains[b].append(MKPolyline(coordinates: &coords, count: coords.count))
            }
            activeBin = nil
            activeChain.removeAll(keepingCapacity: true)
        }

        func appendSegment(c0: CLLocationCoordinate2D, c1: CLLocationCoordinate2D, avgSpeed: Int) {
            let bin = TeteSpeedRainbowPalette.binIndex(forSpeedKmh: avgSpeed)
            if activeBin == bin {
                activeChain.append(c1)
            } else {
                flushActiveChain()
                activeBin = bin
                activeChain.append(c0)
                activeChain.append(c1)
            }
        }

        for i in 0..<(cleaned.count - 1) {
            let a = cleaned[i]
            let b = cleaned[i + 1]
            let dv = abs(b.speed - a.speed)
            let distMeters = a.mp.distance(to: b.mp)

            if dv >= 6 && distMeters >= 8.0 {
                let steps = min(8, max(2, dv / 3))
                var prevCoord = a.coord
                var prevSpd = Double(a.speed)
                for step in 1...steps {
                    let t = Double(step) / Double(steps)
                    let nextCoord = (step == steps)
                        ? b.coord
                        : CLLocationCoordinate2D(
                            latitude: a.coord.latitude + (b.coord.latitude - a.coord.latitude) * t,
                            longitude: a.coord.longitude + (b.coord.longitude - a.coord.longitude) * t
                        )
                    let nextSpd = Double(a.speed) + Double(b.speed - a.speed) * t
                    let midSpd = Int(((prevSpd + nextSpd) * 0.5).rounded())
                    appendSegment(c0: prevCoord, c1: nextCoord, avgSpeed: midSpd)
                    prevCoord = nextCoord
                    prevSpd = nextSpd
                }
            } else {
                let avgSpd = (a.speed + b.speed) / 2
                appendSegment(c0: a.coord, c1: b.coord, avgSpeed: avgSpd)
            }
        }
        flushActiveChain()

        return PrecomputedTrail(
            driveID: input.driveID,
            fullPolyline: fullPoly,
            binPolylines: binChains,
            startCoord: cleaned.first!.coord,
            endCoord: cleaned.last!.coord,
            boundingRect: bRect
        )
    }

    /// Quantizes map span (degrees) into 4 discrete settled-zoom tiers so zoomed-out provincial/national views keep slender strokes without rebuilding mid-pinch.
    static func zoomTier(forMapRect rect: MKMapRect) -> Int {
        guard !rect.isNull, !rect.isEmpty, rect.size.width < MKMapSize.world.width * 0.9 else { return 0 }
        let span = MKCoordinateRegion(rect).span
        return zoomTier(forSpanDelta: max(span.latitudeDelta, span.longitudeDelta))
    }

    static func zoomTier(forSpanDelta delta: CLLocationDegrees) -> Int {
        if delta < 0.20 { return 0 }      // Street & urban district
        if delta < 0.95 { return 1 }      // Inter-city metropolitan
        if delta < 3.60 { return 2 }      // Provincial
        return 3                          // National / continental
    }

    static func zoomWidthScale(forTier tier: Int) -> CGFloat {
        switch tier {
        case 0: return 1.00
        case 1: return 0.88
        case 2: return 0.72
        default: return 0.58
        }
    }

    /// Assembles ordered bottom-to-top GPU vector overlays (moats underneath all cores -> speed bins in ascending order).
    static func assembleVectorLayers(
        trails: [PrecomputedTrail],
        highlightedDriveID: Int?,
        baseCoreWidth: CGFloat,
        zoomTier: Int = 0,
        mapStyle: TeteMapStyle,
        appIsDark: Bool
    ) -> [StyledOverlay] {
        guard !trails.isEmpty else { return [] }
        let useDarkPalette = mapStyle.usesDarkTrajectoryPalette(appIsDark: appIsDark)
        let zScale = zoomWidthScale(forTier: zoomTier)
        var layers: [StyledOverlay] = []

        func appendTrailGroup(_ group: [PrecomputedTrail], coreWidth: CGFloat, isDimmed: Bool) {
            guard !group.isEmpty else { return }
            let fullPolys = group.map(\.fullPolyline)
            let moat = mapStyle.moatSpecification(appIsDark: appIsDark, isDimmed: isDimmed)
            let scaledCore = coreWidth * zScale
            let scaledOuterExtra = moat.outerExtra * zScale
            let scaledInnerExtra = moat.innerExtra * zScale

            // Layer 1: Outer shadow/obsidian moat across entire group
            layers.append(
                StyledOverlay(
                    multiPolyline: MKMultiPolyline(fullPolys),
                    strokeColor: moat.outerColor,
                    lineWidth: scaledCore + scaledOuterExtra
                )
            )

            // Layer 2: Crisp pure-white / silver isolation moat across entire group
            layers.append(
                StyledOverlay(
                    multiPolyline: MKMultiPolyline(fullPolys),
                    strokeColor: moat.innerColor,
                    lineWidth: scaledCore + scaledInnerExtra
                )
            )

            if isDimmed {
                // Single unified translucent ghost core so dimmed background routes never double-darken at joints
                let ghostColor = useDarkPalette
                    ? UIColor(red: 148/255, green: 163/255, blue: 184/255, alpha: 0.28)
                    : UIColor(red: 100/255, green: 116/255, blue: 139/255, alpha: 0.30)
                layers.append(
                    StyledOverlay(
                        multiPolyline: MKMultiPolyline(fullPolys),
                        strokeColor: ghostColor,
                        lineWidth: scaledCore
                    )
                )
            } else {
                // Layer 3: Continuous rainbow speed bins (opaque alpha = 1.0 eliminates round-cap overlap dots!)
                for bin in 0..<TeteSpeedRainbowPalette.binCount {
                    var polysForBin: [MKPolyline] = []
                    for t in group where !t.binPolylines[bin].isEmpty {
                        polysForBin.append(contentsOf: t.binPolylines[bin])
                    }
                    guard !polysForBin.isEmpty else { continue }
                    layers.append(
                        StyledOverlay(
                            multiPolyline: MKMultiPolyline(polysForBin),
                            strokeColor: TeteSpeedRainbowPalette.uiColor(forBin: bin, isDarkMap: useDarkPalette, alpha: 1.0),
                            lineWidth: scaledCore
                        )
                    )
                }
            }
        }

        if let hl = highlightedDriveID {
            let dimmedGroup = trails.filter { $0.driveID != hl }
            let focusedGroup = trails.filter { $0.driveID == hl }
            appendTrailGroup(dimmedGroup, coreWidth: max(2.4, baseCoreWidth * 0.76), isDimmed: true)
            appendTrailGroup(focusedGroup, coreWidth: max(4.8, baseCoreWidth * 1.24), isDimmed: false)
        } else {
            appendTrailGroup(trails, coreWidth: baseCoreWidth, isDimmed: false)
        }

        return layers
    }

    static func makeMetalRenderer(for multiPolyline: MKMultiPolyline, strokeColor: UIColor, lineWidth: CGFloat) -> MKMultiPolylineRenderer {
        let renderer = MKMultiPolylineRenderer(multiPolyline: multiPolyline)
        renderer.shouldRasterize = false
        renderer.strokeColor = strokeColor
        renderer.lineWidth = lineWidth
        renderer.lineCap = .round
        renderer.lineJoin = .round
        return renderer
    }
}
#endif
