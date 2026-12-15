import SwiftUI
import MapKit
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

/// 1:1 Vector Replica of Tesla In-Car Active FSD / Autosteer Blue Steering-Wheel Badge Icon
struct TeslaFSDSteeringWheelIcon: View {
    var size: CGFloat = 19

    var body: some View {
        Canvas { context, canvasSize in
            let d = min(canvasSize.width, canvasSize.height)
            let center = CGPoint(x: canvasSize.width / 2.0, y: canvasSize.height / 2.0)
            let discRect = CGRect(x: center.x - d / 2.0, y: center.y - d / 2.0, width: d, height: d)

            // 1. Tesla FSD active electric-blue circular disc
            let discPath = Path(ellipseIn: discRect)
            context.fill(
                discPath,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 48/255, green: 128/255, blue: 255/255),
                        Color(red: 28/255, green: 94/255, blue: 235/255)
                    ]),
                    startPoint: CGPoint(x: center.x, y: discRect.minY),
                    endPoint: CGPoint(x: center.x, y: discRect.maxY)
                )
            )

            // 2. Crisp white outer steering wheel rim
            let r = d * 0.315
            let rimRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2.0, height: r * 2.0)
            context.stroke(
                Path(ellipseIn: rimRect),
                with: .color(.white),
                style: StrokeStyle(lineWidth: max(1.2, d * 0.095), lineCap: .round, lineJoin: .round)
            )

            // 3. Sculpted Tesla 3-spoke airbag hub & lower spokes
            var hub = Path()
            hub.move(to: CGPoint(x: center.x - r * 0.88, y: center.y - r * 0.08))
            hub.addQuadCurve(
                to: CGPoint(x: center.x + r * 0.88, y: center.y - r * 0.08),
                control: CGPoint(x: center.x, y: center.y - r * 0.24)
            )
            hub.addLine(to: CGPoint(x: center.x + r * 0.88, y: center.y + r * 0.14))
            hub.addQuadCurve(
                to: CGPoint(x: center.x + r * 0.17, y: center.y + r * 0.26),
                control: CGPoint(x: center.x + r * 0.42, y: center.y + r * 0.16)
            )
            hub.addLine(to: CGPoint(x: center.x + r * 0.14, y: center.y + r * 0.88))
            hub.addLine(to: CGPoint(x: center.x - r * 0.14, y: center.y + r * 0.88))
            hub.addLine(to: CGPoint(x: center.x - r * 0.17, y: center.y + r * 0.26))
            hub.addQuadCurve(
                to: CGPoint(x: center.x - r * 0.88, y: center.y + r * 0.14),
                control: CGPoint(x: center.x - r * 0.42, y: center.y + r * 0.16)
            )
            hub.closeSubpath()
            context.fill(hub, with: .color(.white))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private enum OverviewFSDMileageMode: String, CaseIterable, Identifiable {
    case vehicleTotal = "vehicleTotal"
    case telemetryTracked = "telemetryTracked"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .vehicleTotal: return "车机 FSD 总里程"
        case .telemetryTracked: return "遥测后统计里程"
        }
    }

    var iconName: String {
        switch self {
        case .vehicleTotal: return "gauge.with.dots.needle.67percent"
        case .telemetryTracked: return "antenna.radiowaves.left.and.right"
        }
    }
}

#if os(iOS)
import UIKit

/// Fallback UIKit KVO scroll-offset probe for iOS 16 / iOS 17 (walks superview chain to enclosing UIScrollView).
private struct UIKitScrollOffsetProbe: UIViewRepresentable {
    var onOffsetChange: (CGFloat) -> Void

    func makeUIView(context: Context) -> ProbeUIView {
        let v = ProbeUIView()
        v.onOffsetChange = onOffsetChange
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        return v
    }

    func updateUIView(_ uiView: ProbeUIView, context: Context) {
        uiView.onOffsetChange = onOffsetChange
        uiView.attachIfNeeded()
    }

    final class ProbeUIView: UIView {
        var onOffsetChange: ((CGFloat) -> Void)?
        private weak var observedScrollView: UIScrollView?
        private var kvoToken: NSKeyValueObservation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attachIfNeeded()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            attachIfNeeded()
        }

        func attachIfNeeded() {
            guard window != nil else { return }
            var cur: UIView? = superview
            while let node = cur {
                if let sv = node as? UIScrollView {
                    if observedScrollView !== sv {
                        observedScrollView = sv
                        kvoToken = sv.observe(\.contentOffset, options: [.initial, .new]) { [weak self, weak sv] _, _ in
                            guard let self, let sv else { return }
                            let y = max(0, sv.contentOffset.y + sv.adjustedContentInset.top)
                            DispatchQueue.main.async {
                                self.onOffsetChange?(y)
                            }
                        }
                    }
                    return
                }
                cur = node.superview
            }
        }
    }
}
#endif

/// Engine-level vertical scroll offset tracker:
/// - iOS 18 / iOS 26+: uses Apple's first-party `onScrollGeometryChange` (100% reliable at 120Hz, immune to GeometryReader `.global` freeze).
/// - iOS 16 / iOS 17: uses direct `UIScrollView.contentOffset` KVO probe.
struct ReliableScrollOffsetModifier: ViewModifier {
    @Binding var scrolledY: CGFloat

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geo in
                max(0, geo.contentOffset.y + geo.contentInsets.top)
            } action: { _, newValue in
                scrolledY = newValue
            }
        } else {
            content.background(alignment: .top) {
                #if os(iOS)
                UIKitScrollOffsetProbe { y in
                    if abs(scrolledY - y) > 0.5 {
                        scrolledY = y
                    }
                }
                .frame(width: 0, height: 0)
                #endif
            }
        }
    }
}

/// 100% Unified Root Tab Top Header Row:
/// Guarantees identical Y-position (`padding(.top, 10)`), identical `30pt .bold` title baseline,
/// and 100% horizontally level right-side setting/action pill (`height: 38` container) across all 5 tabs!
struct UnifiedTabHeaderRow<Accessory: View, Trailing: View>: View {
    let title: String
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var trailing: () -> Trailing

    init(
        title: String,
        @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() },
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.accessory = accessory
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(title)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(TetePalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .layoutPriority(1)
                accessory()
            }

            Spacer(minLength: 8)

            trailing()
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(minHeight: 38)
    }
}

struct UnifiedHeaderCapsuleLabel: View {
    let icon: String
    let title: String
    var compact: Bool = false

    var body: some View {
        HStack(alignment: .center, spacing: compact ? 4.5 : 5.5) {
            Image(systemName: icon)
                .font(.system(size: compact ? 10.5 : 12, weight: .semibold))
                .frame(width: compact ? 13 : 15, height: compact ? 13 : 15, alignment: .center)
            Text(title)
                .font(.system(size: compact ? 11.5 : 13, weight: .semibold))
        }
        .foregroundStyle(TetePalette.accent)
        .padding(.horizontal, compact ? 9.5 : 12.5)
        .frame(height: compact ? 28 : 34)
        .background(TetePalette.accentSoft, in: Capsule())
    }
}

/// Unified 22×22pt badge icon + 16pt Bold title across all Home (`总览`) section headers,
/// keeping every module's icon center-X and title left-edge aligned on one strict vertical grid line.
struct OverviewSectionTitleLabel<IconContent: View>: View {
    let title: String
    @ViewBuilder var icon: () -> IconContent

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            ZStack {
                icon()
            }
            .frame(width: 22, height: 22, alignment: .center)

            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(TetePalette.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Native-matched frosted sticky inline navigation bar + status-bar safe-area blur shield for tabs with custom top headers.
struct PinnedCollapsedTabBar<Trailing: View>: View {
    let title: String
    let scrolledDistance: CGFloat
    @ViewBuilder var trailing: () -> Trailing

    private var statusShieldOpacity: Double {
        min(1.0, max(0.0, Double((scrolledDistance - 2.0) / 12.0)))
    }

    private var barCollapseProgress: Double {
        min(1.0, max(0.0, Double((scrolledDistance - 20.0) / 22.0)))
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(TetePalette.textPrimary)
                    .lineLimit(1)

                HStack {
                    Spacer(minLength: 0)
                    trailing()
                }
                .padding(.horizontal, 16)
            }
            .frame(height: 44)
            .opacity(barCollapseProgress)
            .offset(y: -4.0 * (1.0 - barCollapseProgress))

            Rectangle()
                .fill(TetePalette.hairline)
                .frame(height: 0.6)
                .opacity(barCollapseProgress)
        }
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Rectangle().fill(TetePalette.canvas.opacity(0.86))
            }
            .opacity(max(statusShieldOpacity, barCollapseProgress))
            .ignoresSafeArea(edges: .top)
        }
        .allowsHitTesting(barCollapseProgress > 0.5)
        .zIndex(100)
    }
}

struct OverviewTabView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("tetefsd.themeMode") private var themeModeRaw: String = AppThemeMode.system.rawValue
    @AppStorage("tetefsd.overview.fsdMileageMode") private var fsdMileageModeRaw: String = OverviewFSDMileageMode.vehicleTotal.rawValue
    @State private var showFSDBreakdownNote = false
    @State private var mapRecenterTrigger: Int = 0
    @State private var scrolledDistance: CGFloat = 0
    @State private var boardDayOffset: Int = 0 // 0 = 今日, -1 = 昨日, -N = 任意历史日期
    @State private var showBoardDatePickerSheet = false
    @State private var showTodayEnergyHint = false
    @State private var show24hStateHint = false

    private var activeFSDMode: OverviewFSDMileageMode {
        OverviewFSDMileageMode(rawValue: fsdMileageModeRaw) ?? .vehicleTotal
    }

    var body: some View {
        NavigationStack {
            GeometryReader { viewportGeo in
                ZStack(alignment: .top) {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 13) {
                            headerBar
                            vehicleHeroCard
                            todayBoardCard
                            fsdOverviewSection
                            if !store.drives.isEmpty {
                                todayAndLatestDriveCard
                            }
                            telemetryGridCard
                            vehicleMapCard
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                        .padding(.bottom, 28)
                        .frame(width: viewportGeo.size.width)
                    }
                    .modifier(ReliableScrollOffsetModifier(scrolledY: $scrolledDistance))
                    .background(TetePalette.canvas.ignoresSafeArea())
                    .refreshable {
                        await store.refreshAll()
                    }

                    PinnedCollapsedTabBar(title: "总览", scrolledDistance: scrolledDistance) {
                        Button {
                            Task { await store.refreshAll() }
                        } label: {
                            Group {
                                if store.isLoading {
                                    ProgressView().scaleEffect(0.75)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 13.5, weight: .semibold))
                                }
                            }
                            .foregroundStyle(TetePalette.accent)
                            .frame(width: 30, height: 30)
                            .background(TetePalette.accentSoft, in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showBoardDatePickerSheet) {
                TodayBoardDatePickerSheet(
                    boardDayOffset: $boardDayOffset,
                    drives: store.drives
                )
            }
        }
    }

    private var headerBar: some View {
        let ov = store.overview
        let fsdVersionLabel: String? = {
            guard let ver = store.fsdSummary?.fsdVersion, !ver.isEmpty else { return nil }
            if ver.hasPrefix("202") { return "智驾固件 \(ver)" }
            return ver.lowercased().hasPrefix("v") ? "FSD \(ver)" : "FSD v\(ver)"
        }()

        let shortFirmware: String? = {
            guard let sw = ov?.softwareVersion, !sw.isEmpty else { return nil }
            return sw.split(separator: " ").first.map(String.init) ?? sw
        }()

        return VStack(alignment: .leading, spacing: 6) {
            UnifiedTabHeaderRow(title: store.displayCarName) {
                EmptyView()
            } trailing: {
                HStack(spacing: 8) {
                    Button {
                        toggleDayNight()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: colorScheme == .dark ? "moon.fill" : "sun.max.fill")
                                .font(.system(size: 12, weight: .semibold))
                            Text(colorScheme == .dark ? "暗夜" : "白昼")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(TetePalette.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(TetePalette.subtle, in: Capsule())
                    }
                    .buttonStyle(PressableScaleStyle())

                    Button {
                        Task { await store.refreshAll() }
                    } label: {
                        Group {
                            if store.isLoading {
                                ProgressView().scaleEffect(0.8)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                        }
                        .foregroundStyle(TetePalette.textPrimary)
                        .frame(width: 34, height: 34)
                        .background(TetePalette.subtle, in: Circle())
                    }
                    .buttonStyle(PressableScaleStyle())
                }
            }

            // Second Row: Sync status + Firmware badge + FSD Version capsule (keeps Row 1 car name 100% spacious & never truncated!)
            HStack(alignment: .center, spacing: 6) {
                HStack(spacing: 4.5) {
                    if store.isLoading {
                        Circle()
                            .fill(TetePalette.accent)
                            .frame(width: 5.5, height: 5.5)
                    }
                    Text(subtitleText)
                        .font(.system(size: 12))
                        .foregroundStyle(store.isLoading ? TetePalette.accent : TetePalette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.80)
                }

                if let shortFirmware {
                    Text(shortFirmware)
                        .font(.system(size: 10.8, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(TetePalette.subtle, in: Capsule())
                        .foregroundStyle(TetePalette.textSecondary)
                        .fixedSize(horizontal: true, vertical: false)
                }

                if let fsdVersionLabel {
                    HStack(spacing: 4) {
                        TeslaFSDSteeringWheelIcon(size: 12.5)
                        Text(fsdVersionLabel)
                            .font(.system(size: 10.8, weight: .semibold).monospacedDigit())
                    }
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 2.5)
                    .background(TetePalette.accentSoft, in: Capsule())
                    .foregroundStyle(TetePalette.accent)
                    .fixedSize(horizontal: true, vertical: false)
                }

                Spacer(minLength: 0)
            }
        }
    }

    private var subtitleText: String {
        if let dt = store.overview?.updatedAt {
            let t = dt.formatted(date: .omitted, time: .shortened)
            return store.isLoading ? "同步车况中 · \(t)" : "数据更新于 \(t)"
        }
        return store.isLoading ? "正在同步实时车况..." : "下拉刷新同步实时车况"
    }

    private var vehicleHeroCard: some View {
        let ov = store.overview
        let soc = min(100, max(0, ov?.batteryLevel ?? 0))
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                HStack(alignment: .center, spacing: 12) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(soc)")
                            .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.textPrimary)
                        Text("%")
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .foregroundStyle(TetePalette.textSecondary)
                    }

                    Rectangle()
                        .fill(TetePalette.hairline)
                        .frame(width: 1, height: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("表显额定续航")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(TetePalette.textSecondary)
                        Text(String(format: "%.0f km", ov?.ratedRangeKm ?? 0))
                            .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.textPrimary)
                    }
                }

                Spacer(minLength: 6)

                VStack(alignment: .trailing, spacing: 5) {
                    HStack(spacing: 5.5) {
                        Circle()
                            .fill(statusDotColor(ov?.state))
                            .frame(width: 6.5, height: 6.5)
                        Text(stateWithDurationText(ov))
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(statusDotColor(ov?.state).opacity(0.14), in: Capsule())
                    .foregroundStyle(statusDotColor(ov?.state))

                    Text("累计 \(store.drives.count) 段行程 · \(store.charges.count) 次补能")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(TetePalette.textTertiary)
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(TetePalette.subtle)
                    Capsule()
                        .fill(TetePalette.emerald)
                        .frame(width: geo.size.width * CGFloat(soc) / 100.0)
                        .animation(.easeOut(duration: 0.3), value: soc)
                }
            }
            .frame(height: 7.5)

            // Integrated 4-column recessed cockpit quick-telemetry strip (eliminates top blank space!)
            HStack(spacing: 0) {
                heroMiniMetric(
                    label: "车内 / 车外",
                    value: compactTempText(inside: ov?.insideTemp, outside: ov?.outsideTemp),
                    alignment: .leading
                )
                Spacer(minLength: 4)
                Rectangle().fill(TetePalette.hairline).frame(width: 1, height: 24)
                Spacer(minLength: 4)
                heroMiniMetric(
                    label: "当前海拔",
                    value: ov?.elevationMeters.map { "\($0) m" } ?? "-- m",
                    alignment: .center
                )
                Spacer(minLength: 4)
                Rectangle().fill(TetePalette.hairline).frame(width: 1, height: 24)
                Spacer(minLength: 4)
                heroMiniMetric(
                    label: "总里程",
                    value: String(format: "%.0f km", ov?.odometerKm ?? 0),
                    alignment: .center
                )
                Spacer(minLength: 4)
                Rectangle().fill(TetePalette.hairline).frame(width: 1, height: 24)
                Spacer(minLength: 4)
                heroMiniMetric(
                    label: "基准能耗",
                    value: ov?.efficiencyWhPerKm.map { String(format: "%.0f Wh", $0) } ?? "-- Wh",
                    alignment: .trailing
                )
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8.5)
            .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .surfaceCard(padding: 16)
    }

    private func heroMiniMetric(label: String, value: String, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2.5) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(TetePalette.textTertiary)
            Text(value)
                .font(.system(size: 12, weight: .bold).monospacedDigit())
                .foregroundStyle(TetePalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    // MARK: - 特特管家同款「今日看板」+「近 24 小时车辆状态」连续时间轴

    private struct ActiveDriveDayInfo {
        let dayOffset: Int
        let date: Date
        let shortLabel: String
        let driveCount: Int
        let totalKm: Double
    }

    private func formatBoardShortDayLabel(offset: Int, date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        switch offset {
        case 0: return "今日"
        case -1: return "昨日"
        case -2: return "前日"
        default:
            let df = DateFormatter()
            df.locale = Locale(identifier: "zh_CN")
            df.dateFormat = calendar.component(.year, from: date) == calendar.component(.year, from: now)
                ? "MM/dd"
                : "yy/MM/dd"
            return df.string(from: date)
        }
    }

    private func fallbackActiveDriveDay(forCurrentOffset currentOffset: Int, now: Date = Date(), calendar: Calendar = .current) -> ActiveDriveDayInfo? {
        guard !store.drives.isEmpty else { return nil }
        let todayStart = calendar.startOfDay(for: now)
        let currentStart = calendar.date(byAdding: .day, value: currentOffset, to: todayStart) ?? todayStart

        // Group drives by startOfDay descending
        var buckets: [Date: [DriveRecord]] = [:]
        for d in store.drives {
            let day = calendar.startOfDay(for: d.startDate)
            buckets[day, default: []].append(d)
        }
        let sortedDays = buckets.keys.sorted(by: >)
        // Prefer the nearest active day strictly earlier than currentStart; otherwise fall back to most recent active day overall
        guard let targetDay = sortedDays.first(where: { $0 < currentStart }) ?? sortedDays.first(where: { $0 != currentStart }),
              let list = buckets[targetDay] else {
            return nil
        }
        let offset = calendar.dateComponents([.day], from: todayStart, to: targetDay).day ?? -1
        let short = formatBoardShortDayLabel(offset: offset, date: targetDay, now: now, calendar: calendar)
        let km = list.map(\.distanceKm).reduce(0, +)
        return ActiveDriveDayInfo(
            dayOffset: min(0, offset),
            date: targetDay,
            shortLabel: short,
            driveCount: list.count,
            totalKm: km
        )
    }

    private var todayBoardCard: some View {
        let now = Date()
        let cal = Calendar.current
        let targetBoardDate = cal.date(byAdding: .day, value: boardDayOffset, to: now) ?? now
        let shortDayLabel = formatBoardShortDayLabel(offset: boardDayOffset, date: targetBoardDate, now: now, calendar: cal)
        let boardTitleText = "\(shortDayLabel)看板"

        let board = TodayBoardAggregator.compute(
            dayOffset: boardDayOffset,
            referenceNow: now,
            calendar: cal,
            overview: store.overview,
            drives: store.drives,
            charges: store.charges,
            recentStates: store.recentStates
        )
        let tealAccent = Color(red: 13/255, green: 180/255, blue: 185/255)
        let currentStateText = store.overview?.stateLabelChinese ?? "在线"
        let currentStateColor = statusDotColor(store.overview?.state)
        let canStepForward = (boardDayOffset < 0)

        return VStack(alignment: .leading, spacing: 14) {
            // 1. Header Row: Unified 22×22 Teal Badge + 动态日期看板标题 (+ 回今日) + 驾驶 X 次 + [ ‹ | 📅 | › ] 日期切换胶囊
            HStack(alignment: .center, spacing: 6) {
                HStack(alignment: .center, spacing: 6) {
                    OverviewSectionTitleLabel(title: boardTitleText) {
                        ZStack {
                            Circle()
                                .fill(tealAccent.opacity(0.15))
                            Image(systemName: "chart.bar.xaxis")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(tealAccent)
                        }
                    }

                    if boardDayOffset < 0 {
                        Button {
                            #if os(iOS)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            #endif
                            withAnimation(.easeInOut(duration: 0.2)) {
                                boardDayOffset = 0
                            }
                        } label: {
                            Text("回今日")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(tealAccent)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2.5)
                                .background(tealAccent.opacity(0.13), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }

                Spacer(minLength: 4)

                HStack(alignment: .center, spacing: 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("驾驶")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(TetePalette.textSecondary)
                        Text("\(board.driveCount)")
                            .font(.system(size: 15.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.textPrimary)
                        Text("次")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    // Unmistakable Date Stepper + Calendar Picker Capsule (replaces copy-looking square.on.square!)
                    HStack(spacing: 0) {
                        Button {
                            #if os(iOS)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            #endif
                            withAnimation(.easeInOut(duration: 0.2)) {
                                boardDayOffset -= 1
                            }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(tealAccent)
                                .frame(width: 26, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("前一天看板")

                        Rectangle()
                            .fill(tealAccent.opacity(0.25))
                            .frame(width: 0.8, height: 14)

                        Button {
                            #if os(iOS)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            #endif
                            showBoardDatePickerSheet = true
                        } label: {
                            Image(systemName: "calendar")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(tealAccent)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("选择看板日期")

                        Rectangle()
                            .fill(tealAccent.opacity(0.25))
                            .frame(width: 0.8, height: 14)

                        Button {
                            guard canStepForward else { return }
                            #if os(iOS)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            #endif
                            withAnimation(.easeInOut(duration: 0.2)) {
                                boardDayOffset = min(0, boardDayOffset + 1)
                            }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(canStepForward ? tealAccent : TetePalette.textTertiary.opacity(0.45))
                                .frame(width: 26, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!canStepForward)
                        .accessibilityLabel("后一天看板")
                    }
                    .background(tealAccent.opacity(0.12), in: Capsule())
                    .overlay(
                        Capsule().stroke(tealAccent.opacity(0.42), lineWidth: 0.9)
                    )
                }
            }

            // 2. 4-Column Daily Driving & Energy Metrics (总里程 / 时长 / 能耗 / 耗电量)
            HStack(alignment: .top, spacing: 6) {
                boardMetricColumn(
                    title: "总里程",
                    value: String(format: "%.2f", board.totalDistanceKm),
                    unit: "km",
                    showInfoIcon: false
                )
                Spacer(minLength: 2)
                boardMetricColumn(
                    title: "时长",
                    value: TodayBoardAggregator.formatMinutesChinese(board.totalDurationMin),
                    unit: "",
                    showInfoIcon: false
                )
                Spacer(minLength: 2)
                boardMetricColumn(
                    title: "能耗",
                    value: String(format: "%.1f", board.avgConsumptionWhPerKm),
                    unit: "Wh/km",
                    showInfoIcon: true
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showTodayEnergyHint.toggle()
                    }
                }
                Spacer(minLength: 2)
                boardMetricColumn(
                    title: "耗电量",
                    value: String(format: "%.1f", board.totalEnergyUsedKwh),
                    unit: "kWh",
                    showInfoIcon: true
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showTodayEnergyHint.toggle()
                    }
                }
            }

            if showTodayEnergyHint {
                Text("说明：耗电量与能耗依据 TeslaMate 行程起止表显额定续航差值 × 车型基准效率系数换算；右上角可通过「‹ / 日历 / ›」切换任意日期或一键跳至最近有行程的日期。")
                    .font(.system(size: 11))
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineSpacing(2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            if board.driveCount > 0 {
                NavigationLink {
                    MultiDriveSummaryView(
                        initialPreset: .daily,
                        initialDailyAnchor: targetBoardDate
                    )
                } label: {
                    HStack(spacing: 6) {
                        if let dayPct = board.fsdPercentage {
                            let pctStr = dayPct >= 99.95 ? "100%" : String(format: "%.1f%%", dayPct)
                            TeslaFSDSteeringWheelIcon(size: 14)
                            Text(String(format: "%@ FSD 智驾 %.2f km（%@）", shortDayLabel, board.fsdDistanceKm, pctStr))
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(TetePalette.accent)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        } else {
                            Image(systemName: "road.lanes")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(TetePalette.accent)
                            Text(String(format: "%@共行驶 %d 段 · %.2f km", shortDayLabel, board.driveCount, board.totalDistanceKm))
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(TetePalette.accent)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }

                        Spacer(minLength: 4)

                        HStack(spacing: 2) {
                            Text("\(boardDayOffset == 0 ? "今日" : (boardDayOffset == -1 ? "昨日" : "当日"))轨迹")
                                .font(.system(size: 11, weight: .semibold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .bold))
                        }
                        .foregroundStyle(TetePalette.accent)
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6.5)
                    .background(TetePalette.accentSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
            } else if let fallbackDay = fallbackActiveDriveDay(forCurrentOffset: boardDayOffset, now: now, calendar: cal) {
                Button {
                    #if os(iOS)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    #endif
                    withAnimation(.easeInOut(duration: 0.22)) {
                        boardDayOffset = fallbackDay.dayOffset
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar.badge.clock")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(tealAccent)
                        Text("\(shortDayLabel)未出行")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(TetePalette.textSecondary)
                        Spacer(minLength: 4)
                        HStack(spacing: 2.5) {
                            Text(String(format: "跳至%@（%d段·%.1fkm）", fallbackDay.shortLabel, fallbackDay.driveCount, fallbackDay.totalKm))
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .bold))
                        }
                        .foregroundStyle(tealAccent)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6.5)
                    .background(tealAccent.opacity(0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Divider().overlay(TetePalette.hairline)

            // 3. 近 24 小时车辆状态 (Continuous Segmented Timeline Bar + Axis + Durations)
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .center, spacing: 8) {
                    Text("近 24 小时车辆状态")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)

                    Spacer()

                    HStack(spacing: 5) {
                        Circle()
                            .fill(currentStateColor)
                            .frame(width: 6.5, height: 6.5)
                        Text(currentStateText)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(TetePalette.textSecondary)
                    }

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            show24hStateHint.toggle()
                        }
                    } label: {
                        Image(systemName: "questionmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(TetePalette.textSecondary)
                            .frame(width: 22, height: 22)
                            .background(TetePalette.subtle, in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                // Segmented 24h Capsule Timeline Bar
                Canvas { context, size in
                    let fullRect = CGRect(origin: .zero, size: size)
                    context.fill(Path(roundedRect: fullRect, cornerRadius: size.height / 2.0), with: .color(Color(red: 34/255, green: 197/255, blue: 94/255)))
                    for seg in board.timelineSegments {
                        let x0 = CGFloat(seg.startFraction) * size.width
                        let x1 = CGFloat(seg.endFraction) * size.width
                        let w = max(1.0, x1 - x0)
                        let segRect = CGRect(x: x0, y: 0, width: w, height: size.height)
                        context.fill(Path(segRect), with: .color(timelineColor(for: seg.kind)))
                    }
                }
                .frame(height: 13.5)
                .clipShape(Capsule())

                // 24h Time Axis Labels
                HStack {
                    Text("24小时前")
                    Spacer()
                    Text("18小时前")
                    Spacer()
                    Text("12小时前")
                    Spacer()
                    Text("6小时前")
                    Spacer()
                    Text("现在")
                }
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(TetePalette.textTertiary)

                // State Duration Legend (Adaptive wrapping FlowHStackLayout — never stretches page wider than screen!)
                FlowHStackLayout(hSpacing: 11, vSpacing: 6) {
                    stateDurationLegendItem(kind: .driving, seconds: board.drivingSec24h)
                    if board.chargingSec24h >= 60 {
                        stateDurationLegendItem(kind: .charging, seconds: board.chargingSec24h)
                    }
                    stateDurationLegendItem(kind: .online, seconds: board.onlineSec24h)
                    stateDurationLegendItem(kind: .asleep, seconds: board.asleepSec24h)
                    if board.offlineSec24h >= 60 {
                        stateDurationLegendItem(kind: .offline, seconds: board.offlineSec24h)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if show24hStateHint {
                    Text("状态流融合了过去 24 小时 TeslaMate 车辆在线/休眠记录与行程、补能区间：蓝色代表行驶、橙色代表充电、绿色代表在线唤醒、紫色代表深度休眠。")
                        .font(.system(size: 11))
                        .foregroundStyle(TetePalette.textSecondary)
                        .lineSpacing(2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
        }
        .surfaceCard(padding: 16)
    }

    private func boardMetricColumn(
        title: String,
        value: String,
        unit: String,
        showInfoIcon: Bool,
        onTapInfo: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(TetePalette.textSecondary)
                if showInfoIcon, let onTapInfo {
                    Button(action: onTapInfo) {
                        Image(systemName: "exclamationmark.circle")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.orange)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 17.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(TetePalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(TetePalette.textSecondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func timelineColor(for kind: VehicleTimelineStateKind) -> Color {
        switch kind {
        case .driving: return Color(red: 29/255, green: 148/255, blue: 242/255)
        case .charging: return Color.orange
        case .online: return Color(red: 34/255, green: 197/255, blue: 94/255)
        case .asleep: return Color(red: 99/255, green: 102/255, blue: 241/255)
        case .offline: return Color(red: 148/255, green: 163/255, blue: 184/255)
        }
    }

    private func stateDurationLegendItem(kind: VehicleTimelineStateKind, seconds: Double) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(timelineColor(for: kind))
                .frame(width: 6.5, height: 6.5)
            Text(kind.labelChinese)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(TetePalette.textPrimary)
            Text(TodayBoardAggregator.formatSecondsChinese(seconds))
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(TetePalette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var fsdOverviewSection: some View {
        let sum = store.fsdSummary
        let vehiclePct = sum?.fsdPercentage ?? computedLocalFSDPercentage
        let vehicleFsdKm = sum?.fsdKm ?? computedLocalFSDKm
        let vehicleTotalKm = sum?.totalKm ?? computedLocalTrackedTotalKm
        let vehicleManualKm = max(0, vehicleTotalKm - vehicleFsdKm)

        let localTrackedDrives = store.drives.filter { $0.fsdKm != nil }
        let count = max(sum?.trackedDrives ?? 0, localTrackedDrives.count)
        let actDate = store.fsdActivatedDateString
        let telTime = store.telemetryEnabledDisplayText
        let trackedTotal = (sum?.trackedTotalKm ?? 0) > 0.01 ? (sum?.trackedTotalKm ?? 0) : computedLocalTrackedTotalKm
        let trackedFsd = (sum?.trackedFsdKm ?? 0) > 0.01 ? (sum?.trackedFsdKm ?? 0) : computedLocalFSDKm
        let trackedManual = max(0, trackedTotal - trackedFsd)
        let trackedPct = trackedTotal > 0.05 ? min(100.0, max(0.0, (trackedFsd / trackedTotal) * 100.0)) : 0.0

        let untrackedTotal = sum?.untrackedTotalKm ?? max(0, vehicleTotalKm - trackedTotal)
        let untrackedFsd = sum?.untrackedFsdKm ?? max(0, vehicleFsdKm - trackedFsd)
        let preExcluded = sum?.preFsdExcludedKm ?? 0

        let isTelemetryMode = (activeFSDMode == .telemetryTracked)
        let displayPct = isTelemetryMode ? trackedPct : vehiclePct
        let displayFsdKm = isTelemetryMode ? trackedFsd : vehicleFsdKm
        let displayTotalKm = isTelemetryMode ? trackedTotal : vehicleTotalKm
        let displayManualKm = isTelemetryMode ? trackedManual : vehicleManualKm
        let hasTelemetryData = (count > 0 || trackedTotal > 0.05)

        return VStack(alignment: .leading, spacing: 11) {
            // 1. Header Row: Unified 22×22 Tesla FSD Blue Steering Wheel Badge + 16pt Bold Title + Analytics Link
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 8) {
                    OverviewSectionTitleLabel(title: "FSD 智驾表现") {
                        TeslaFSDSteeringWheelIcon(size: 20.5)
                    }

                    Spacer(minLength: 8)

                    NavigationLink {
                        FSDAnalyticsView()
                    } label: {
                        HStack(spacing: 2.5) {
                            Text("日/月/年/全量")
                                .font(.system(size: 12, weight: .medium))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(TetePalette.textSecondary)
                    }
                    .buttonStyle(.plain)
                }

                Text(
                    isTelemetryMode
                        ? ("自 \(telTime ?? "开启实时遥测") 起 · 已逐段统计 \(count) 段行程")
                        : (actDate.map { "自 \($0) 启用以来 · 已剔除开通前里程" } ?? "车机累计智驾总表统计")
                )
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(TetePalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            // 2. 1-Tap Mode Switcher: [车机 FSD 总里程 | 遥测后统计里程]
            HStack(spacing: 4) {
                ForEach(OverviewFSDMileageMode.allCases) { mode in
                    let selected = (activeFSDMode == mode)
                    Button {
                        #if os(iOS)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        #endif
                        withAnimation(.easeOut(duration: 0.2)) {
                            fsdMileageModeRaw = mode.rawValue
                        }
                    } label: {
                        HStack(alignment: .center, spacing: 5) {
                            Image(systemName: mode.iconName)
                                .font(.system(size: 11.5, weight: .semibold))
                                .frame(width: 14, height: 14, alignment: .center)
                            Text(mode.title)
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(selected ? TetePalette.accent : TetePalette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6.5)
                        .background(
                            Group {
                                if selected {
                                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                        .fill(TetePalette.card)
                                        .shadow(color: Color.black.opacity(0.05), radius: 2, x: 0, y: 1)
                                }
                            }
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3.5)
            .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            // 3. Tappable Core FSD Ratio + Progress + 3-Column Bento Summary Strip
            NavigationLink {
                FSDAnalyticsView()
            } label: {
                VStack(alignment: .leading, spacing: 11) {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 3) {
                            if isTelemetryMode && !hasTelemetryData {
                                Text("--")
                                    .font(.system(size: 36, weight: .bold, design: .rounded))
                                    .foregroundStyle(TetePalette.textTertiary)
                            } else {
                                HStack(alignment: .firstTextBaseline, spacing: 2) {
                                    Text(String(format: "%.1f", displayPct))
                                        .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                                    Text("%")
                                        .font(.system(size: 19, weight: .semibold, design: .rounded))
                                }
                                .foregroundStyle(TetePalette.accent)
                            }
                            Text(
                                isTelemetryMode
                                    ? "遥测后统计 FSD 占比"
                                    : (actDate != nil ? "启用以来车机真实总占比" : "车机累计智驾占比")
                            )
                            .font(.system(size: 11))
                            .foregroundStyle(TetePalette.textSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        }
                        .fixedSize(horizontal: true, vertical: false)

                        Spacer(minLength: 6)

                        VStack(alignment: .trailing, spacing: 3) {
                            (
                                Text(String(format: "FSD %.2f", displayFsdKm))
                                    .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundColor(TetePalette.accent)
                                +
                                Text(String(format: " / %.2f km", displayTotalKm))
                                    .font(.system(size: 12.2, weight: .medium, design: .rounded).monospacedDigit())
                                    .foregroundColor(TetePalette.textSecondary)
                            )
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)

                            Text(
                                isTelemetryMode
                                    ? "遥测智驾 / 遥测总程"
                                    : (actDate != nil ? "车机智驾 / 启用后总程" : "智驾里程 / 累计总程")
                            )
                            .font(.system(size: 10.8).monospacedDigit())
                            .foregroundStyle(TetePalette.textTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                        }
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(TetePalette.subtle)
                            Capsule()
                                .fill(TetePalette.accent)
                                .frame(width: geo.size.width * CGFloat(min(100, max(0, displayPct))) / 100.0)
                                .animation(.easeOut(duration: 0.25), value: displayPct)
                        }
                    }
                    .frame(height: 7.5)

                    // Compact 3-column Bento metric bar (replaces loose floating caption lines!)
                    HStack(spacing: 0) {
                        fsdBentoColumn(
                            label: isTelemetryMode ? "遥测 FSD 总程" : "车机 FSD 总程",
                            value: String(format: "%.2f km", displayFsdKm),
                            tint: TetePalette.accent,
                            alignment: .leading
                        )
                        Spacer(minLength: 4)
                        Rectangle().fill(TetePalette.hairline).frame(width: 1, height: 24)
                        Spacer(minLength: 4)
                        fsdBentoColumn(
                            label: "人工驾驶",
                            value: String(format: "%.2f km", displayManualKm),
                            tint: TetePalette.textPrimary,
                            alignment: .center
                        )
                        Spacer(minLength: 4)
                        Rectangle().fill(TetePalette.hairline).frame(width: 1, height: 24)
                        Spacer(minLength: 4)
                        fsdBentoColumn(
                            label: isTelemetryMode ? "车机 FSD 总表" : "遥测后已统计",
                            value: isTelemetryMode
                                ? String(format: "%.2f km", vehicleFsdKm)
                                : String(format: "%.2f km · %d段", trackedFsd, count),
                            tint: isTelemetryMode ? TetePalette.textPrimary : TetePalette.emerald,
                            alignment: .trailing
                        )
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8.5)
                    .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableScaleStyle())

            // 三阶段数据口径说明（默认折叠隐藏，点击展开全部）
            if sum != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showFSDBreakdownNote.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(TetePalette.accent)
                            Text("FSD 统计口径与阶段明细")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(TetePalette.textSecondary)
                            Spacer()
                            Text(showFSDBreakdownNote ? "收起" : "展开")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(TetePalette.accent)
                            Image(systemName: showFSDBreakdownNote ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(TetePalette.accent)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showFSDBreakdownNote {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Circle().fill(TetePalette.accent).frame(width: 6, height: 6)
                                Text("已开遥测单程" + (telTime.map { " (\($0)起)" } ?? ""))
                                    .foregroundStyle(TetePalette.textSecondary)
                                Spacer()
                                Text(
                                    count > 0
                                        ? String(format: "%d段 · FSD %.2f / %.2f km", count, trackedFsd, trackedTotal)
                                        : "新行程停车自动逐段记录"
                                )
                                .foregroundStyle(TetePalette.textPrimary)
                            }
                            if untrackedTotal > 0.05 {
                                HStack {
                                    Circle().fill(TetePalette.emerald).frame(width: 6, height: 6)
                                    Text("未开遥测期累计" + (actDate.map { " (\($0)起)" } ?? ""))
                                        .foregroundStyle(TetePalette.textSecondary)
                                    Spacer()
                                    Text(String(format: "FSD %.2f / %.2f km", untrackedFsd, untrackedTotal))
                                        .foregroundStyle(TetePalette.textPrimary)
                                }
                            }
                            if let actDate {
                                HStack {
                                    Circle().fill(TetePalette.textTertiary).frame(width: 6, height: 6)
                                    Text("未开通 FSD 期 (\(actDate)前)")
                                        .foregroundStyle(TetePalette.textSecondary)
                                    Spacer()
                                    Text(
                                        preExcluded > 0.5
                                            ? String(format: "已剔除 %.0f km 不计入分母", preExcluded)
                                            : "已自动剔除不计入分母"
                                    )
                                    .foregroundStyle(TetePalette.textTertiary)
                                }
                            }
                        }
                        .font(.system(size: 11).monospacedDigit())
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8.5)
                .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            if !(store.fleetStatus?.telemetryConfigured ?? false) && count == 0 && vehicleFsdKm < 0.1 {
                Text("前往「设置」完成车内虚拟钥匙配对并开启实时遥测后，每次停车将自动计算并推送本次 FSD 占比。")
                    .font(.system(size: 12))
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineSpacing(3)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .surfaceCard(padding: 16)
    }

    private func fsdBentoColumn(label: String, value: String, tint: Color, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2.5) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(TetePalette.textTertiary)
            Text(value)
                .font(.system(size: 12, weight: .bold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
    }

    private var todayAndLatestDriveCard: some View {
        let cal = Calendar.current
        let todayDrives = store.drives.filter { cal.isDateInToday($0.startDate) }
        let todayKm = todayDrives.map(\.distanceKm).reduce(0, +)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                OverviewSectionTitleLabel(title: "最近一次行程") {
                    ZStack {
                        Circle()
                            .fill(TetePalette.accentSoft)
                        Image(systemName: "road.lanes")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(TetePalette.accent)
                    }
                }
                Spacer(minLength: 6)

                Button {
                    #if os(iOS)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    #endif
                    store.selectedTab = 1
                } label: {
                    HStack(alignment: .center, spacing: 3.5) {
                        Text(
                            !todayDrives.isEmpty
                                ? String(format: "今日%d段 · %.1fkm", todayDrives.count, todayKm)
                                : "全部行程"
                        )
                        .font(.system(size: 11.2, weight: .semibold).monospacedDigit())
                        .lineLimit(1)

                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .foregroundStyle(!todayDrives.isEmpty ? TetePalette.accent : TetePalette.textSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(!todayDrives.isEmpty ? TetePalette.accentSoft : TetePalette.subtle, in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.plain)
            }

            if let latest = store.drives.first {
                let avgSpeedKmh: Int? = {
                    guard latest.durationMin > 0, latest.distanceKm > 0.1 else { return nil }
                    return Int((latest.distanceKm / (Double(latest.durationMin) / 60.0)).rounded())
                }()

                NavigationLink {
                    DriveDetailView(drive: latest)
                } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        // Top metadata bar: Concise MM/dd HH:mm · duration · avg speed on left, FSD ratio capsule on right (zero truncation!)
                        HStack(alignment: .center, spacing: 6) {
                            Text(latestDriveMetaSubtitle(latest, avgSpeedKmh: avgSpeedKmh))
                                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(TetePalette.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)

                            Spacer(minLength: 4)

                            if let pct = latest.fsdPercentage {
                                let pctText = pct >= 99.95 ? "FSD 100%" : String(format: "FSD %.1f%%", pct)
                                Text(pctText)
                                    .font(.system(size: 11.2, weight: .bold).monospacedDigit())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(TetePalette.accentSoft, in: Capsule())
                                    .foregroundStyle(TetePalette.accent)
                                    .fixedSize(horizontal: true, vertical: false)
                            } else {
                                Text("未开遥测")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 3)
                                    .background(TetePalette.emerald.opacity(0.14), in: Capsule())
                                    .foregroundStyle(TetePalette.emerald)
                                    .fixedSize(horizontal: true, vertical: false)
                            }

                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(TetePalette.textTertiary)
                        }

                        // Balanced 2-column body: Detailed Start/End Addresses on Left + FSD/Total Mileage & SOC Delta on Right
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .firstTextBaseline, spacing: 7) {
                                    Circle()
                                        .fill(TetePalette.emerald)
                                        .frame(width: 6, height: 6)
                                        .offset(y: -1)
                                    Text(latest.startAddress)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(TetePalette.textPrimary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                HStack(alignment: .firstTextBaseline, spacing: 7) {
                                    Circle()
                                        .fill(TetePalette.accent)
                                        .frame(width: 6, height: 6)
                                        .offset(y: -1)
                                    Text(latest.endAddress)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(TetePalette.textPrimary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                            }

                            Spacer(minLength: 6)

                            VStack(alignment: .trailing, spacing: 5) {
                                if let fsdKm = latest.fsdKm {
                                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                                        Text(String(format: "FSD %.2f", fsdKm))
                                            .font(.system(size: 13.4, weight: .bold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(TetePalette.accent)
                                        Text(String(format: "/ %.2f km", latest.distanceKm))
                                            .font(.system(size: 11.2, weight: .medium, design: .rounded).monospacedDigit())
                                            .foregroundStyle(TetePalette.textSecondary)
                                    }
                                    .fixedSize(horizontal: true, vertical: false)
                                } else {
                                    Text(String(format: "%.2f km", latest.distanceKm))
                                        .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(TetePalette.textPrimary)
                                }

                                if let s = latest.startSoc, let e = latest.endSoc {
                                    let delta = e - s
                                    HStack(spacing: 4) {
                                        Text("\(s)% → \(e)%")
                                            .font(.system(size: 11.8, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(TetePalette.textSecondary)
                                        if delta != 0 {
                                            Text(String(format: "(%+d%%)", delta))
                                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                                .foregroundStyle(TetePalette.textTertiary)
                                        }
                                    }
                                } else if let maxSpd = latest.speedMaxKmh, maxSpd > 0 {
                                    Text("极速 \(maxSpd) km/h")
                                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                        .foregroundStyle(TetePalette.textSecondary)
                                }
                            }
                            .fixedSize(horizontal: true, vertical: false)
                        }

                        if let pct = latest.fsdPercentage {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(TetePalette.card)
                                    Capsule()
                                        .fill(TetePalette.accent)
                                        .frame(width: geo.size.width * CGFloat(min(100.0, max(0.0, pct))) / 100.0)
                                }
                            }
                            .frame(height: 4.5)
                        }
                    }
                    .padding(13)
                    .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableScaleStyle())
            }
        }
        .surfaceCard(padding: 16)
    }

    private func latestDriveMetaSubtitle(_ drive: DriveRecord, avgSpeedKmh: Int?) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "MM/dd HH:mm"
        let timeStr = df.string(from: drive.startDate)

        let mins = max(0, drive.durationMin)
        let durStr: String
        if mins >= 60 {
            let h = mins / 60
            let m = mins % 60
            durStr = m > 0 ? "\(h)h\(m)m" : "\(h)h"
        } else {
            durStr = "\(mins)分"
        }

        let base = "\(timeStr) · \(durStr)"
        if let avgSpeedKmh, avgSpeedKmh > 0 {
            return "\(base) · 均速\(avgSpeedKmh)km/h"
        }
        return base
    }

    private var telemetryGridCard: some View {
        let ov = store.overview
        return VStack(spacing: 12) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                metricTile(title: "前轮胎压 (左 / 右)", value: tpmsPair(ov?.tpmsFL, ov?.tpmsFR))
                metricTile(title: "后轮胎压 (左 / 右)", value: tpmsPair(ov?.tpmsRL, ov?.tpmsRR))
            }

            if let latestCharge = store.charges.first {
                let costInfo = store.resolvedCost(for: latestCharge)
                let tier = costInfo?.chargerTier ?? latestCharge.detectedChargerTier
                let tierBadge: String = {
                    if let info = costInfo, info.source == .homeTimeOfUse {
                        return info.rateDetailLabel
                    }
                    return tier.shortTitle
                }()
                let tierColor: Color = {
                    switch tier {
                    case .homeAC: return TetePalette.emerald
                    case .fastDC: return TetePalette.accent
                    case .supercharger: return Color.red
                    }
                }()

                NavigationLink {
                    ChargeDetailView(charge: latestCharge)
                } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        // Tier 1: Unified 22×22 Bolt Badge + 最近一次补能 <-> [分时档位彩色胶囊] + > (clean top-right, no unit price!)
                        HStack(alignment: .center, spacing: 8) {
                            OverviewSectionTitleLabel(title: "最近一次补能") {
                                ZStack {
                                    Circle()
                                        .fill(tierColor.opacity(0.15))
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 11.5, weight: .bold))
                                        .foregroundStyle(tierColor)
                                }
                            }

                            Spacer(minLength: 6)

                            HStack(alignment: .center, spacing: 6) {
                                Text(tierBadge)
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(tierColor)
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 2.5)
                                    .background(tierColor.opacity(0.14), in: Capsule())
                                    .fixedSize(horizontal: true, vertical: false)

                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(TetePalette.textTertiary)
                            }
                            .fixedSize(horizontal: true, vertical: false)
                        }

                        // Tier 2: Left [1~2 行地址 + 时间与SOC] <-> Right [紧凑成对 +kWh 与 ¥金额]
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(latestCharge.address.isEmpty ? "充电站点" : latestCharge.address)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(TetePalette.textPrimary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)

                                Text("\(latestCharge.startSoc)% → \(latestCharge.endSoc)% · \(overviewChargeTimeAndDuration(latestCharge))")
                                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(TetePalette.textSecondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.82)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            VStack(alignment: .trailing, spacing: 4) {
                                Text(String(format: "+%.2f kWh", latestCharge.energyAddedKwh))
                                    .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(TetePalette.emerald)

                                if let costInfo {
                                    Text(String(format: "¥%.2f", costInfo.totalCost))
                                        .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(TetePalette.price)
                                }
                            }
                            .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .contentShape(Rectangle())
                    .surfaceCard(padding: 16)
                }
                .buttonStyle(PressableScaleStyle())
            }
        }
    }

    private func overviewChargeTimeAndDuration(_ chg: ChargeRecord) -> String {
        let cal = Calendar.current
        let startFmt = DateFormatter()
        startFmt.locale = Locale(identifier: "zh_CN")
        startFmt.dateFormat = "MM/dd HH:mm"
        let startStr = startFmt.string(from: chg.startDate)

        let durText: String = {
            let mins = max(0, chg.durationMin)
            guard mins > 0 else { return "" }
            if mins >= 60 {
                let h = mins / 60
                let m = mins % 60
                return m > 0 ? " · \(h)h\(m)m" : " · \(h)h"
            }
            return " · \(mins)分"
        }()

        let resolvedEnd = chg.endDate ?? (chg.durationMin > 0 ? chg.startDate.addingTimeInterval(Double(chg.durationMin) * 60.0) : nil)
        guard let end = resolvedEnd else {
            return "\(startStr) ~ 充电中\(durText)"
        }
        let endFmt = DateFormatter()
        endFmt.locale = Locale(identifier: "zh_CN")
        endFmt.dateFormat = cal.isDate(chg.startDate, inSameDayAs: end) ? "HH:mm" : "MM/dd HH:mm"
        return "\(startStr) - \(endFmt.string(from: end))\(durText)"
    }

    private var vehicleMapCard: some View {
        let rawLat = store.overview?.latitude ?? 30.579902
        let rawLon = store.overview?.longitude ?? 114.269986
        let gcj = CoordinateTransform.wgs84ToGCJ02(latitude: rawLat, longitude: rawLon)
        let coord = CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                OverviewSectionTitleLabel(title: "车辆位置") {
                    ZStack {
                        Circle()
                            .fill(TetePalette.accentSoft)
                        Image(systemName: "location.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(TetePalette.accent)
                    }
                }
                Spacer()
                if let vin = store.overview?.vin, !vin.isEmpty {
                    Text(String(vin.suffix(6)))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(TetePalette.textTertiary)
                }
            }
            ZStack(alignment: .bottomTrailing) {
                SinglePinMapView(
                    coordinate: coord,
                    title: store.displayCarName,
                    isDark: colorScheme == .dark,
                    recenterTrigger: mapRecenterTrigger
                )
                .frame(height: 186)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    MapStyleSwitcherMenu()
                        .padding(10)
                }

                Button {
                    #if os(iOS)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    #endif
                    mapRecenterTrigger &+= 1
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "location.fill")
                            .font(.system(size: 11.5, weight: .bold))
                        Text("定位车辆")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(TetePalette.accent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(TetePalette.card.opacity(0.94), in: Capsule())
                    .overlay(Capsule().stroke(TetePalette.hairline, lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.14), radius: 6, x: 0, y: 2)
                }
                .buttonStyle(PressableScaleStyle())
                .padding(10)
            }
        }
        .surfaceCard(padding: 16)
    }

    private func toggleDayNight() {
        themeModeRaw = (colorScheme == .dark) ? AppThemeMode.light.rawValue : AppThemeMode.dark.rawValue
    }

    private var computedLocalFSDKm: Double {
        store.drives.compactMap(\.fsdKm).reduce(0, +)
    }

    private var computedLocalTrackedTotalKm: Double {
        store.drives.filter { $0.fsdKm != nil }.map(\.distanceKm).reduce(0, +)
    }

    private var computedLocalFSDPercentage: Double {
        let t = computedLocalTrackedTotalKm
        return t > 0 ? (computedLocalFSDKm / t * 100.0) : 0
    }

    private func metricTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(TetePalette.textSecondary)
            Text(value)
                .font(.system(size: 16, weight: .bold).monospacedDigit())
                .foregroundStyle(TetePalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(padding: 16)
    }

    private func compactTempText(inside: Double?, outside: Double?) -> String {
        let iStr = inside.map { String(format: "%.1f°", $0) } ?? "--"
        let oStr = outside.map { String(format: "%.1f°", $0) } ?? "--"
        return "\(iStr)/\(oStr)"
    }

    private func tpmsPair(_ a: Double?, _ b: Double?) -> String {
        let s1 = a.map { String(format: "%.2f", $0) } ?? "--"
        let s2 = b.map { String(format: "%.2f", $0) } ?? "--"
        return "\(s1) / \(s2) bar"
    }

    private func stateWithDurationText(_ ov: VehicleOverview?) -> String {
        let base = ov?.stateLabelChinese ?? "离线"
        guard let since = ov?.stateSince else { return base }
        let secs = max(0, Int(Date().timeIntervalSince(since)))
        if secs < 60 { return base }
        let mins = secs / 60
        if mins < 60 { return "\(base) · \(mins)分" }
        let hrs = mins / 60
        if hrs < 24 { return "\(base) · \(hrs)小时" }
        return "\(base) · \(hrs / 24)天"
    }

    private func elevationAndDrivesText(_ ov: VehicleOverview?) -> String {
        let elev = ov?.elevationMeters.map { "\($0) m" } ?? "-- m"
        return "\(elev) · \(store.drives.count) 段"
    }

    private func efficiencyAndRangeText(_ ov: VehicleOverview?) -> String {
        let eff = ov?.efficiencyWhPerKm.map { String(format: "%.0f Wh", $0) } ?? "-- Wh"
        let rng = ov.map { String(format: "%.0f km", $0.ratedRangeKm) } ?? "-- km"
        return "\(eff) · \(rng)"
    }

    private func statusDotColor(_ state: String?) -> Color {
        switch (state ?? "").lowercased() {
        case "driving": return TetePalette.accent
        case "charging", "online": return TetePalette.emerald
        default: return TetePalette.textSecondary
        }
    }
}

private struct TodayBoardDatePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var boardDayOffset: Int
    let drives: [DriveRecord]

    @State private var pickedDate: Date = Date()

    private struct ActiveDayChip: Identifiable {
        let offset: Int
        let date: Date
        let label: String
        let count: Int
        let km: Double
        var id: Int { offset }
    }

    private var recentActiveDays: [ActiveDayChip] {
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        var buckets: [Date: [DriveRecord]] = [:]
        for d in drives {
            buckets[cal.startOfDay(for: d.startDate), default: []].append(d)
        }
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "MM月dd日"

        return buckets.keys.sorted(by: >).prefix(8).map { day in
            let off = min(0, cal.dateComponents([.day], from: todayStart, to: day).day ?? 0)
            let list = buckets[day] ?? []
            let prefix: String
            switch off {
            case 0: prefix = "今日"
            case -1: prefix = "昨日"
            case -2: prefix = "前日"
            default: prefix = df.string(from: day)
            }
            return ActiveDayChip(
                offset: off,
                date: day,
                label: prefix,
                count: list.count,
                km: list.map(\.distanceKm).reduce(0, +)
            )
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !recentActiveDays.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("最近有行程的日期（一键直达）")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(TetePalette.textSecondary)

                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                                ForEach(recentActiveDays) { item in
                                    let isSel = (boardDayOffset == item.offset)
                                    Button {
                                        #if os(iOS)
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        #endif
                                        boardDayOffset = item.offset
                                        dismiss()
                                    } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(item.label)
                                                    .font(.system(size: 13, weight: .bold))
                                                    .foregroundStyle(isSel ? Color.white : TetePalette.textPrimary)
                                                Text(String(format: "%d 段 · %.1f km", item.count, item.km))
                                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                                    .foregroundStyle(isSel ? Color.white.opacity(0.88) : TetePalette.textSecondary)
                                            }
                                            Spacer()
                                            Image(systemName: isSel ? "checkmark.circle.fill" : "chevron.right")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(isSel ? Color.white : TetePalette.textTertiary)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 9)
                                        .background(
                                            isSel ? TetePalette.accent : TetePalette.subtle,
                                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .surfaceCard(padding: 14)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("按日历自选任意日期")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(TetePalette.textSecondary)

                        DatePicker(
                            "看板日期",
                            selection: $pickedDate,
                            in: ...Date(),
                            displayedComponents: .date
                        )
                        .datePickerStyle(.graphical)
                        .environment(\.locale, Locale(identifier: "zh_CN"))
                        .onChange(of: pickedDate) { newDate in
                            let cal = Calendar.current
                            let todayStart = cal.startOfDay(for: Date())
                            let targetStart = cal.startOfDay(for: newDate)
                            let off = min(0, cal.dateComponents([.day], from: todayStart, to: targetStart).day ?? 0)
                            if off != boardDayOffset {
                                boardDayOffset = off
                                dismiss()
                            }
                        }
                    }
                    .surfaceCard(padding: 14)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(TetePalette.canvas.ignoresSafeArea())
            .navigationTitle("切换看板日期")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if boardDayOffset != 0 {
                        Button("回到今日") {
                            boardDayOffset = 0
                            dismiss()
                        }
                        .font(.system(size: 14, weight: .semibold))
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .semibold))
                }
            }
            .onAppear {
                let cal = Calendar.current
                pickedDate = cal.date(byAdding: .day, value: boardDayOffset, to: Date()) ?? Date()
            }
        }
    }
}
