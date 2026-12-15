import SwiftUI
import MapKit
import Charts
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

enum MultiDriveListSortMode: String, CaseIterable, Identifiable {
    case newest = "newest"
    case highestFSD = "highestFSD"
    case longestDistance = "longestDistance"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newest: return "按时间最新"
        case .highestFSD: return "FSD% 最高"
        case .longestDistance: return "里程最长"
        }
    }
}

struct MultiDriveSummaryView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var quickRange: MultiDriveQuickRange
    @State private var dailyAnchorDate: Date
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var scopeFilter: MultiDriveScopeFilter
    @State private var isProgrammaticDateSync = false

    @State private var trackCache: [Int: [DriveTrackPoint]] = [:]
    @State private var isLoadingTracks = false
    @State private var isMapExpanded = false
    @State private var mapRecenterSeed: Int = 0
    @State private var highlightedDriveID: Int? = nil
    @State private var listSortMode: MultiDriveListSortMode = .newest
    @State private var showCustomTimePickers: Bool = false
    @State private var selectedDailyChartItemID: String? = nil
    @AppStorage(TeteMapStyle.storageKey) private var mapStyleRaw: String = TeteMapStyle.muted.rawValue

    init(
        initialPreset: MultiDriveQuickRange = .last7Days,
        initialDailyAnchor: Date? = nil,
        customStart: Date? = nil,
        customEnd: Date? = nil
    ) {
        let now = Date()
        let cal = Calendar.current
        if let customStart, let customEnd {
            _quickRange = State(initialValue: initialPreset)
            _dailyAnchorDate = State(initialValue: customStart)
            _startDate = State(initialValue: min(customStart, customEnd))
            _endDate = State(initialValue: max(customStart, customEnd))
        } else {
            let anchor = initialDailyAnchor ?? now
            let win = initialPreset.resolveWindow(referenceNow: now, dailyAnchor: anchor, calendar: cal)
            _quickRange = State(initialValue: initialPreset)
            _dailyAnchorDate = State(initialValue: anchor)
            _startDate = State(initialValue: win.start)
            _endDate = State(initialValue: win.end)
        }
        _scopeFilter = State(initialValue: .postActivation)
    }

    private var effectiveScope: MultiDriveScopeFilter {
        if store.fsdActivatedAt == nil && scopeFilter == .postActivation {
            return .allInRange
        }
        if let act = store.fsdActivatedAt, scopeFilter == .postActivation, endDate < act {
            return .allInRange
        }
        return scopeFilter
    }

    private var summary: MultiDriveCollectionSummary {
        FSDAnalyticsAggregator.summarizeMultiDriveRange(
            drives: store.drives,
            startDate: startDate,
            endDate: endDate,
            scope: effectiveScope,
            activatedAt: store.fsdActivatedAt,
            baselineEfficiencyWhPerKm: store.overview?.efficiencyWhPerKm
        )
    }

    private var sortedMatchedDrives: [DriveRecord] {
        let list = summary.matchedDrives
        switch listSortMode {
        case .newest:
            return list.sorted { $0.startDate > $1.startDate }
        case .highestFSD:
            return list.sorted {
                let lhsPct = $0.fsdPercentage ?? -1
                let rhsPct = $1.fsdPercentage ?? -1
                if abs(lhsPct - rhsPct) > 0.05 { return lhsPct > rhsPct }
                return $0.distanceKm > $1.distanceKm
            }
        case .longestDistance:
            return list.sorted { $0.distanceKm > $1.distanceKm }
        }
    }

    private var dailyTrendItems: [FSDChartItem] {
        let buckets = FSDAnalyticsAggregator.buckets(for: summary.matchedDrives, period: .daily)
        return FSDAnalyticsAggregator.chartItems(from: buckets, period: .daily, maxCount: 31)
    }

    private var activeTrails: [MultiDriveMapTrail] {
        // Chronological order so newer routes render cleanly on top
        let chronological = summary.matchedDrives.sorted { $0.startDate < $1.startDate }
        return chronological.compactMap { drv in
            guard let pts = trackCache[drv.id], pts.count >= 2 else { return nil }
            return MultiDriveMapTrail(
                driveID: drv.id,
                points: pts
            )
        }
    }

    private var overallPeakPointFromTracks: (point: DriveTrackPoint, speedKmh: Int)? {
        var bestPt: DriveTrackPoint?
        var bestSpd = 0
        for drv in summary.matchedDrives {
            if let pts = trackCache[drv.id] {
                for p in pts where p.speedKmh > bestSpd {
                    bestSpd = p.speedKmh
                    bestPt = p
                }
            }
        }
        guard let bestPt, bestSpd > 0 else { return nil }
        return (bestPt, bestSpd)
    }

    var body: some View {
        let sum = summary
        let matchIDKey = sum.matchedDrives.map { String($0.id) }.joined(separator: ",")

        return GeometryReader { viewportGeo in
            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(spacing: 16) {
                        dateRangeFilterCard
                        combinedRouteMapCard(
                            sum: sum,
                            viewportHeight: viewportGeo.size.height,
                            scrollProxy: scrollProxy
                        )
                        .id("multiDriveMapAnchor")

                        fsdHeroSummaryCard(sum: sum)

                        if sum.totalDrives > 0 {
                            aggregatedTelemetryBentoCard(sum: sum)
                            if dailyTrendItems.count >= 2 {
                                dailyBreakdownChartCard
                            }
                            matchedDrivesCollectionSection(sum: sum, scrollProxy: scrollProxy)
                        } else {
                            emptyRangeCard
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 32)
                }
            }
        }
        .background(TetePalette.canvas.ignoresSafeArea())
        .toolbar(.visible, for: .navigationBar)
        .navigationTitle("多段行程路线与智驾汇总")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // If Today initially has 0 drives in .daily mode, keep preset accurate; fetch missing tracks immediately
            Task { await loadMissingTracksIfNeeded() }
        }
        .onChange(of: matchIDKey) { _ in
            if let hl = highlightedDriveID, !sum.matchedDrives.contains(where: { $0.id == hl }) {
                highlightedDriveID = nil
            }
            Task { await loadMissingTracksIfNeeded() }
        }
    }

    // MARK: - 1. Quick Presets (每日 / 近七天 / 近一月 / 当月) + Exact Start/End Date & Time Selector

    private var dateRangeFilterCard: some View {
        let availableScopes: [MultiDriveScopeFilter] = store.fsdActivatedAt != nil
            ? [.postActivation, .fsdTrackedOnly, .allInRange]
            : [.allInRange, .fsdTrackedOnly]

        return VStack(alignment: .leading, spacing: 9) {
            // 1. Compact Quick Range Segmented Bar (11.8pt font, slim 5.5pt vertical padding — matches app-wide proportions)
            HStack(spacing: 3) {
                ForEach(MultiDriveQuickRange.quickPresetCases) { preset in
                    let isSelected = (quickRange == preset && !showCustomTimePickers)
                    Button {
                        #if os(iOS)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        #endif
                        showCustomTimePickers = false
                        applyQuickPreset(preset)
                    } label: {
                        Text(preset.title)
                            .font(.system(size: 11.8, weight: .semibold))
                            .foregroundStyle(isSelected ? TetePalette.textPrimary : TetePalette.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5.5)
                            .background(
                                Group {
                                    if isSelected {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(TetePalette.card)
                                    }
                                }
                            )
                    }
                    .buttonStyle(.plain)
                }

                let isCustomSelected = (quickRange == .custom || showCustomTimePickers)
                Button {
                    #if os(iOS)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    #endif
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showCustomTimePickers.toggle()
                    }
                } label: {
                    Text("自定义")
                        .font(.system(size: 11.8, weight: .semibold))
                        .foregroundStyle(isCustomSelected ? TetePalette.accent : TetePalette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5.5)
                        .background(
                            Group {
                                if isCustomSelected {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(TetePalette.card)
                                }
                            }
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(3)
            .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 10.5, style: .continuous))

            // 2. Slim Active Date / Range Indicator Row
            if quickRange == .daily && !showCustomTimePickers {
                let cal = Calendar.current
                let canStepNext = !cal.isDateInToday(dailyAnchorDate) && dailyAnchorDate < Date()
                HStack(alignment: .center) {
                    Button {
                        #if os(iOS)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        #endif
                        stepDailyAnchor(byDays: -1)
                    } label: {
                        HStack(spacing: 2.5) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .bold))
                            Text("前一天")
                                .font(.system(size: 11.2, weight: .semibold))
                        }
                        .foregroundStyle(TetePalette.accent)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4)
                        .background(TetePalette.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 4)

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showCustomTimePickers = true
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "calendar")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(TetePalette.accent)
                            Text(formatDailyAnchorTitle(dailyAnchorDate))
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(TetePalette.textPrimary)
                        }
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 4)

                    Button {
                        guard canStepNext else { return }
                        #if os(iOS)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        #endif
                        stepDailyAnchor(byDays: 1)
                    } label: {
                        HStack(spacing: 2.5) {
                            Text("后一天")
                                .font(.system(size: 11.2, weight: .semibold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(canStepNext ? TetePalette.accent : TetePalette.textTertiary)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4)
                        .background(canStepNext ? TetePalette.accentSoft : TetePalette.subtle, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canStepNext)
                }
            } else {
                HStack(alignment: .center) {
                    HStack(spacing: 5) {
                        Image(systemName: "calendar")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(TetePalette.accent)
                        Text(compactWindowSummaryText)
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(TetePalette.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    Spacer(minLength: 6)
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showCustomTimePickers.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(showCustomTimePickers ? "收起时间" : "精确时分")
                                .font(.system(size: 11.2, weight: .semibold))
                            Image(systemName: showCustomTimePickers ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9.5, weight: .bold))
                        }
                        .foregroundStyle(TetePalette.accent)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 2)
            }

            // 3. On-Demand Scaled Start & End Date/Time Pickers (hidden by default; scaled to ~13.5pt when expanded so UIKit 17pt font never dominates!)
            if showCustomTimePickers || quickRange == .custom {
                VStack(spacing: 6) {
                    HStack {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(TetePalette.emerald)
                                .frame(width: 5.5, height: 5.5)
                            Text("起始时间")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(TetePalette.textSecondary)
                        }
                        Spacer()
                        DatePicker(
                            "",
                            selection: $startDate,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                        .labelsHidden()
                        .environment(\.locale, Locale(identifier: "zh_CN"))
                        .scaleEffect(0.82, anchor: .trailing)
                        .frame(height: 28)
                        .onChange(of: startDate) { _ in
                            if !isProgrammaticDateSync {
                                quickRange = .custom
                                highlightedDriveID = nil
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                    HStack {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(TetePalette.accent)
                                .frame(width: 5.5, height: 5.5)
                            Text("结束时间")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(TetePalette.textSecondary)
                        }
                        Spacer()
                        DatePicker(
                            "",
                            selection: $endDate,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                        .labelsHidden()
                        .environment(\.locale, Locale(identifier: "zh_CN"))
                        .scaleEffect(0.82, anchor: .trailing)
                        .frame(height: 28)
                        .onChange(of: endDate) { _ in
                            if !isProgrammaticDateSync {
                                quickRange = .custom
                                highlightedDriveID = nil
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }

            // 4. Compact Scope Filter Pills
            HStack(spacing: 5) {
                Text("统计范围")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(TetePalette.textSecondary)
                Spacer()
                ForEach(availableScopes) { sc in
                    let selected = (effectiveScope == sc)
                    Button {
                        #if os(iOS)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        #endif
                        withAnimation(.easeOut(duration: 0.18)) {
                            scopeFilter = sc
                        }
                    } label: {
                        Text(sc.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(selected ? Color.white : TetePalette.textPrimary)
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 4)
                            .background(selected ? TetePalette.accent : TetePalette.subtle, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .surfaceCard(padding: 13)
    }

    private var compactWindowSummaryText: String {
        let sFmt = DateFormatter()
        sFmt.locale = Locale(identifier: "zh_CN")
        sFmt.dateFormat = "yyyy/MM/dd HH:mm"
        let eFmt = DateFormatter()
        eFmt.locale = Locale(identifier: "zh_CN")
        let sameYear = Calendar.current.component(.year, from: startDate) == Calendar.current.component(.year, from: endDate)
        eFmt.dateFormat = sameYear ? "MM/dd HH:mm" : "yyyy/MM/dd HH:mm"
        return "\(sFmt.string(from: startDate)) ~ \(eFmt.string(from: endDate))"
    }

    private var formattedRangeTimeBadge: String {
        let cal = Calendar.current
        let nowYear = cal.component(.year, from: Date())
        let sComp = cal.dateComponents([.year, .month, .day, .hour, .minute], from: startDate)
        let eComp = cal.dateComponents([.year, .month, .day, .hour, .minute], from: endDate)
        let sameDay = cal.isDate(startDate, inSameDayAs: endDate)
        let sameYear = (sComp.year == eComp.year)
        let isFullDayBounds = (sComp.hour == 0 && sComp.minute == 0 && eComp.hour == 23 && eComp.minute == 59)

        let sFmt = DateFormatter()
        sFmt.locale = Locale(identifier: "en_US_POSIX")
        let eFmt = DateFormatter()
        eFmt.locale = Locale(identifier: "en_US_POSIX")

        if sameDay {
            sFmt.dateFormat = (sComp.year == nowYear) ? "MM/dd HH:mm" : "yy/MM/dd HH:mm"
            eFmt.dateFormat = "HH:mm"
            return "\(sFmt.string(from: startDate)) - \(eFmt.string(from: endDate))"
        } else if isFullDayBounds {
            if sameYear {
                sFmt.dateFormat = "yyyy/MM/dd"
                eFmt.dateFormat = "MM/dd"
            } else {
                sFmt.dateFormat = "yy/MM/dd"
                eFmt.dateFormat = "yy/MM/dd"
            }
            return "\(sFmt.string(from: startDate)) ~ \(eFmt.string(from: endDate))"
        } else {
            sFmt.dateFormat = (sameYear && sComp.year == nowYear) ? "MM/dd HH:mm" : "yy/MM/dd HH:mm"
            eFmt.dateFormat = sameYear ? "MM/dd HH:mm" : "yy/MM/dd HH:mm"
            return "\(sFmt.string(from: startDate))~\(eFmt.string(from: endDate))"
        }
    }

    // MARK: - 2. Combined Multi-Trip Speed Route Map Card

    private func combinedRouteMapCard(
        sum: MultiDriveCollectionSummary,
        viewportHeight: CGFloat,
        scrollProxy: ScrollViewProxy
    ) -> some View {
        let expandedMapH = max(430, viewportHeight - 214)
        let mapH: CGFloat = isMapExpanded ? expandedMapH : 276
        let trails = activeTrails
        let peakInfo = overallPeakPointFromTracks
        let mapStyle = TeteMapStyle.resolve(mapStyleRaw)
        let useDarkLegend = mapStyle.usesDarkTrajectoryPalette(appIsDark: colorScheme == .dark)

        return ZStack(alignment: .bottomLeading) {
            if !trails.isEmpty {
                #if os(iOS)
                MultiDriveRouteMapView(
                    trails: trails,
                    highlightedDriveID: highlightedDriveID,
                    peakPoint: peakInfo?.point,
                    maxSpeedKmh: max(sum.maxSpeedKmh, peakInfo?.speedKmh ?? 0),
                    recenterSeed: mapRecenterSeed,
                    mapStyle: mapStyle,
                    isDark: colorScheme == .dark
                )
                #endif
            } else if isLoadingTracks && sum.totalDrives > 0 {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("正在合并加载 \(sum.totalDrives) 段行程轨迹...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(TetePalette.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(TetePalette.card)
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "map")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(TetePalette.textTertiary)
                    Text(sum.totalDrives == 0 ? "所选时间段内暂无行程轨迹" : "暂无 GPS 轨迹坐标点")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(TetePalette.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(TetePalette.card)
            }
        }
        .overlay(alignment: .top) {
            if !trails.isEmpty {
                HStack(spacing: 4) {
                    if isMapExpanded {
                        HStack(spacing: 3.5) {
                            Image(systemName: "clock")
                                .font(.system(size: 9.5, weight: .bold))
                                .opacity(0.86)
                            Text(formattedRangeTimeBadge)
                                .font(.system(size: 10.8, weight: .semibold).monospacedDigit())
                                .lineLimit(1)
                                .minimumScaleFactor(0.55)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8.5)
                        .frame(height: 32)
                        .background(Color.black.opacity(0.68), in: Capsule())
                        .layoutPriority(1)
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 5) {
                        MapStyleSwitcherMenu()

                        Image(systemName: "location.viewfinder")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Color.black.opacity(0.68), in: Circle())
                            .contentShape(Circle())
                            .highPriorityGesture(
                                TapGesture().onEnded {
                                    #if os(iOS)
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    #endif
                                    highlightedDriveID = nil
                                    mapRecenterSeed += 1
                                }
                            )

                        HStack(spacing: 3) {
                            Image(systemName: isMapExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .bold))
                            Text(isMapExpanded ? "收起" : "大图")
                                .font(.system(size: 11.2, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8.5)
                        .frame(height: 32)
                        .background(Color.black.opacity(0.68), in: Capsule())
                        .contentShape(Capsule())
                        .highPriorityGesture(
                            TapGesture().onEnded {
                                #if os(iOS)
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                #endif
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                                    isMapExpanded.toggle()
                                    if isMapExpanded {
                                        scrollProxy.scrollTo("multiDriveMapAnchor", anchor: .top)
                                    }
                                }
                            }
                        )
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .padding(10)
            }
        }
        .overlay(alignment: .bottom) {
            if !trails.isEmpty {
                HStack(spacing: 6) {
                    SpeedRainbowLegendCapsule(isDarkMap: useDarkLegend)

                    Spacer(minLength: 6)

                    if highlightedDriveID != nil {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("全部 \(trails.count) 段")
                                .font(.system(size: 11, weight: .bold).monospacedDigit())
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(TetePalette.accent.opacity(0.94), in: Capsule())
                        .contentShape(Capsule())
                        .highPriorityGesture(
                            TapGesture().onEnded {
                                #if os(iOS)
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                #endif
                                highlightedDriveID = nil
                                mapRecenterSeed += 1
                            }
                        )
                        .fixedSize(horizontal: true, vertical: false)
                    } else {
                        HStack(spacing: 4) {
                            if isLoadingTracks {
                                ProgressView().tint(.white).scaleEffect(0.65)
                            }
                            Text("\(trails.count) 段轨迹")
                                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 9.5)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.68), in: Capsule())
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .padding(10)
            }
        }
        .frame(height: mapH)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(TetePalette.hairline, lineWidth: 1)
        )
    }

    // MARK: - 3. Multi-Trip FSD Ratio & Mileage Hero Card (1:1 Visually Aligned with DriveDetailView + Range Time Badge)

    private func formatTwoDecimalKm(_ km: Double) -> String {
        String(format: "%.2f km", max(0.0, km))
    }

    private func compactRangeDuration(_ mins: Int) -> String {
        let m = max(0, mins)
        if m < 60 { return "\(m) 分钟" }
        let h = m / 60
        let rem = m % 60
        return rem > 0 ? "\(h)h \(rem)m" : "\(h) 小时"
    }

    private func fsdHeroSummaryCard(sum: MultiDriveCollectionSummary) -> some View {
        let denomKm = sum.trackedDrives > 0 ? sum.trackedDistanceKm : sum.totalDistanceKm
        let manualVal = max(0.0, sum.manualKm)
        let versionBadgeText: String = {
            if let firstVer = sum.fsdVersions.first {
                return sum.fsdVersions.count > 1 ? "\(firstVer) +\(sum.fsdVersions.count - 1)" : firstVer
            }
            return sum.trackedDrives > 0 ? "实时遥测" : "共 \(sum.totalDrives) 段"
        }()

        return VStack(alignment: .leading, spacing: 12) {
            // Row 1: Pure 2-Column Header — [🛞 区间 FSD 汇总] on Left <-> [🕒 区间时间] on Right
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    TeslaFSDSteeringWheelIcon(size: 16.5)
                    Text("区间 FSD 汇总")
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(TetePalette.textPrimary)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 4)

                HStack(alignment: .center, spacing: 3.5) {
                    Image(systemName: "clock")
                        .font(.system(size: 9.8, weight: .semibold))
                        .foregroundStyle(TetePalette.textTertiary)
                    Text(formattedRangeTimeBadge)
                        .font(.system(size: 11.2, weight: .semibold).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(TetePalette.subtle, in: Capsule())
            }

            // Row 2: Visually Balanced 1:1 Height Split — Left Hero (Caption + Percentage + Version) <-> Right 2×2 Recessed Matrix
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(sum.trackedDrives > 0 ? "区间智驾占比" : (sum.totalDrives == 0 ? "当前暂无行程" : "未开单程遥测"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(TetePalette.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    if let pct = sum.fsdPercentage {
                        HStack(alignment: .firstTextBaseline, spacing: 1.5) {
                            Text(String(format: "%.1f", pct))
                                .font(.system(size: 35, weight: .bold, design: .rounded).monospacedDigit())
                            Text("%")
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(TetePalette.accent)
                        .fixedSize(horizontal: true, vertical: false)
                    } else {
                        Text(sum.totalDrives == 0 ? "0.0%" : "--")
                            .font(.system(size: 33, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.textTertiary)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    HStack(spacing: 4) {
                        Circle()
                            .fill(sum.trackedDrives > 0 ? TetePalette.accent : TetePalette.textTertiary)
                            .frame(width: 5, height: 5)
                        Text(versionBadgeText)
                            .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(sum.trackedDrives > 0 ? TetePalette.accentSoft : TetePalette.subtle, in: Capsule())
                    .foregroundStyle(sum.trackedDrives > 0 ? TetePalette.accent : TetePalette.textSecondary)
                    .fixedSize(horizontal: true, vertical: false)
                }

                // Right 2×2 Recessed Telemetry Matrix (all km accurate to 2 decimal places: 0.01 km)
                VStack(spacing: 5.5) {
                    HStack(spacing: 8) {
                        fsdMatrixCell(
                            caption: "智驾里程",
                            value: sum.trackedDrives > 0 ? formatTwoDecimalKm(sum.fsdKm) : "--",
                            valueTint: sum.trackedDrives > 0 ? TetePalette.accent : TetePalette.textTertiary
                        )
                        Rectangle()
                            .fill(TetePalette.hairline)
                            .frame(width: 1, height: 25)
                        fsdMatrixCell(
                            caption: sum.untrackedKm > 0.05 ? "已遥测程" : "区间总计",
                            value: formatTwoDecimalKm(denomKm),
                            valueTint: TetePalette.textPrimary
                        )
                    }

                    Rectangle()
                        .fill(TetePalette.hairline)
                        .frame(height: 1)

                    HStack(spacing: 8) {
                        fsdMatrixCell(
                            caption: "人工驾驶",
                            value: sum.trackedDrives > 0 ? formatTwoDecimalKm(manualVal) : "--",
                            valueTint: sum.trackedDrives > 0
                                ? (manualVal < 0.005 ? TetePalette.emerald : TetePalette.textPrimary)
                                : TetePalette.textTertiary
                        )
                        Rectangle()
                            .fill(TetePalette.hairline)
                            .frame(width: 1, height: 25)
                        if sum.untrackedKm > 0.05 {
                            fsdMatrixCell(
                                caption: "区间总计",
                                value: formatTwoDecimalKm(sum.totalDistanceKm),
                                valueTint: TetePalette.textPrimary
                            )
                        } else {
                            fsdMatrixCell(
                                caption: "耗时 (\(sum.totalDrives)段)",
                                value: compactRangeDuration(sum.totalDurationMin),
                                valueTint: TetePalette.textPrimary
                            )
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7.5)
                .frame(maxWidth: .infinity)
                .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(TetePalette.hairline, lineWidth: 1)
                )
            }

            // Row 3: Clean Blue FSD Ratio Progress Bar
            GeometryReader { geo in
                let baseTotal = max(0.01, sum.totalDistanceKm)
                let fsdW = geo.size.width * CGFloat(min(1.0, max(0.0, sum.fsdKm / baseTotal)))
                ZStack(alignment: .leading) {
                    Capsule().fill(TetePalette.subtle)
                    if fsdW > 0.5 {
                        Capsule()
                            .fill(TetePalette.accent)
                            .frame(width: fsdW)
                    }
                }
            }
            .frame(height: 7.5)

            if sum.untrackedKm > 0.05 && sum.totalDrives > 0 {
                Text("区间共 \(sum.totalDrives) 段行程 · 已开单程遥测 \(sum.trackedDrives) 段 · 累计耗时 \(formatMinutes(sum.totalDurationMin))")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
        }
        .surfaceCard(padding: 16)
    }

    private func fsdMatrixCell(caption: String, value: String, valueTint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2.5) {
            Text(caption)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(TetePalette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(value)
                .font(.system(size: 12.8, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(valueTint)
                .lineLimit(1)
                .minimumScaleFactor(0.68)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 4. 12-Item Aggregated Driving, Energy & Environment Bento Grid

    private struct BentoCellItem: Identifiable {
        let id: String
        let icon: String
        let iconColor: Color
        let label: String
        let value: String
    }

    private func aggregatedTelemetryBentoCard(sum: MultiDriveCollectionSummary) -> some View {
        let items: [BentoCellItem] = [
            BentoCellItem(
                id: "totalKm",
                icon: "road.lanes",
                iconColor: TetePalette.accent,
                label: "区间总里程",
                value: String(format: "%.2f km", sum.totalDistanceKm)
            ),
            BentoCellItem(
                id: "dailyAvg",
                icon: "calendar",
                iconColor: TetePalette.emerald,
                label: "日均行驶(\(sum.activeDaysCount)天)",
                value: String(format: "%.2f km", sum.avgDailyKm)
            ),
            BentoCellItem(
                id: "duration",
                icon: "clock.fill",
                iconColor: .orange,
                label: "累计驾驶时长",
                value: formatMinutes(sum.totalDurationMin)
            ),
            BentoCellItem(
                id: "avgSpd",
                icon: "gauge.with.dots.needle.50percent",
                iconColor: TetePalette.accent,
                label: "综合平均车速",
                value: String(format: "%.1f km/h", sum.avgSpeedKmh)
            ),
            BentoCellItem(
                id: "maxSpd",
                icon: "speedometer",
                iconColor: .red,
                label: "区间最高极速",
                value: sum.maxSpeedKmh > 0 ? "\(sum.maxSpeedKmh) km/h" : "--"
            ),
            BentoCellItem(
                id: "energy",
                icon: "bolt.fill",
                iconColor: .yellow,
                label: "累计净耗电量",
                value: String(format: "%.1f kWh", sum.estimatedEnergyKwh)
            ),
            BentoCellItem(
                id: "whPerKm",
                icon: "leaf.fill",
                iconColor: TetePalette.emerald,
                label: "综合平均能耗",
                value: String(format: "%.1f Wh/km", sum.avgWhPerKm)
            ),
            BentoCellItem(
                id: "socDelta",
                icon: "battery.75percent",
                iconColor: TetePalette.emerald,
                label: "累计消耗电量",
                value: "\(sum.totalSocConsumed)%"
            ),
            BentoCellItem(
                id: "rangeAch",
                icon: "percent",
                iconColor: .cyan,
                label: "综合续航达成",
                value: sum.rangeAchievementPct.map { String(format: "%.1f%%", $0) } ?? "--"
            ),
            BentoCellItem(
                id: "elev",
                icon: "mountain.2.fill",
                iconColor: .brown,
                label: "累计爬升/下降",
                value: "↑\(sum.totalAscentMeters) ↓\(sum.totalDescentMeters)m"
            ),
            BentoCellItem(
                id: "temp",
                icon: "thermometer.medium",
                iconColor: .teal,
                label: "平均室外温度",
                value: sum.avgOutsideTempC.map { String(format: "%.1f°C", $0) } ?? "--"
            ),
            BentoCellItem(
                id: "longest",
                icon: "trophy.fill",
                iconColor: .purple,
                label: sum.highestSingleFsdKm > 0.1 ? "单程最高FSD" : "最长单程",
                value: String(format: "%.2f km", sum.highestSingleFsdKm > 0.1 ? sum.highestSingleFsdKm : sum.longestDriveKm)
            )
        ]

        let cols = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8)
        ]

        return VStack(alignment: .leading, spacing: 12) {
            Text("区间综合出行数据集合")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TetePalette.textPrimary)

            LazyVGrid(columns: cols, spacing: 8) {
                ForEach(items) { cell in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 4) {
                            Image(systemName: cell.icon)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(cell.iconColor)
                            Text(cell.label)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(TetePalette.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        Text(cell.value)
                            .font(.system(size: 13.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }
        }
        .surfaceCard(padding: 16)
    }

    // MARK: - 5. Daily FSD Breakdown Scrollable Zero-Truncation Stacked Bar Chart

    private var dailyBreakdownChartCard: some View {
        let items = dailyTrendItems
        let rawMax = items.map(\.totalKm).max() ?? 10.0
        let ceilingKm = niceChartAxisCeiling(rawMax)
        let hasSecondaryRow = items.contains { $0.secondaryLabel != nil }
        let barAreaHeight: CGFloat = 122
        let activeItem = items.first(where: { $0.id == selectedDailyChartItemID }) ?? items.last
        let itemsSignature = items.map(\.id).joined(separator: "|")

        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2.5) {
                    Text("区间每日里程与 FSD 分布")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)

                    if let activeItem {
                        let ratioText: String = {
                            guard activeItem.fsdKm > 0.01, activeItem.totalKm > 0.01 else { return "" }
                            let pct = min(100.0, (activeItem.fsdKm / activeItem.totalKm) * 100.0)
                            return String(format: " · FSD %.2f km (%.0f%%)", activeItem.fsdKm, pct)
                        }()
                        Text(
                            String(format: "%@：共 %.2f km%@", activeItem.primaryLabel, activeItem.totalKm, ratioText)
                            + (items.count > 6 ? " · 左右滑动浏览" : "")
                        )
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    }
                }
                Spacer(minLength: 6)
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        Circle().fill(TetePalette.accent).frame(width: 7, height: 7)
                        Text("FSD")
                            .font(.system(size: 11))
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                    HStack(spacing: 4) {
                        Circle().fill(TetePalette.textTertiary.opacity(0.45)).frame(width: 7, height: 7)
                        Text("人工/其他")
                            .font(.system(size: 11))
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            HStack(alignment: .top, spacing: 8) {
                GeometryReader { geo in
                    let minColWidth: CGFloat = 46
                    let dynamicColWidth: CGFloat = items.count <= 6
                        ? max(minColWidth, geo.size.width / CGFloat(max(items.count, 1)))
                        : minColWidth

                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            ZStack(alignment: .topLeading) {
                                // Reference gridlines spanning full scrollable width
                                VStack(spacing: 0) {
                                    Rectangle().fill(TetePalette.hairline).frame(height: 1)
                                    Spacer()
                                    Rectangle().fill(TetePalette.hairline).frame(height: 1)
                                    Spacer()
                                    Rectangle().fill(TetePalette.hairline).frame(height: 1)
                                }
                                .frame(
                                    width: max(geo.size.width, dynamicColWidth * CGFloat(items.count)),
                                    height: barAreaHeight
                                )
                                .padding(.top, 18)

                                HStack(alignment: .bottom, spacing: 0) {
                                    ForEach(items) { item in
                                        let isSelected = (item.id == activeItem?.id)
                                        dailyChartColumn(
                                            item: item,
                                            ceilingKm: ceilingKm,
                                            barAreaHeight: barAreaHeight,
                                            columnWidth: dynamicColWidth,
                                            hasSecondaryRow: hasSecondaryRow,
                                            isSelected: isSelected
                                        )
                                        .id(item.id)
                                    }
                                }
                            }
                        }
                        .onAppear {
                            if let lastID = items.last?.id {
                                DispatchQueue.main.async {
                                    proxy.scrollTo(lastID, anchor: .trailing)
                                }
                            }
                        }
                        .onChange(of: itemsSignature) { _ in
                            selectedDailyChartItemID = items.last?.id
                            if let lastID = items.last?.id {
                                DispatchQueue.main.async {
                                    proxy.scrollTo(lastID, anchor: .trailing)
                                }
                            }
                        }
                    }
                }
                .frame(height: barAreaHeight + (hasSecondaryRow ? 52 : 40))

                // Pinned right-side Y-axis scale (km)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(chartAxisKmText(ceilingKm))
                    Spacer()
                    Text(chartAxisKmText(ceilingKm / 2.0))
                    Spacer()
                    Text("0")
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(TetePalette.textTertiary)
                .frame(width: 30, height: barAreaHeight)
                .padding(.top, 18)
            }
        }
        .surfaceCard(padding: 16)
    }

    private func dailyChartColumn(
        item: FSDChartItem,
        ceilingKm: Double,
        barAreaHeight: CGFloat,
        columnWidth: CGFloat,
        hasSecondaryRow: Bool,
        isSelected: Bool
    ) -> some View {
        let safeCeiling = max(ceilingKm, 1.0)
        let totalHeight = item.totalKm > 0
            ? max(6, CGFloat(min(1.0, item.totalKm / safeCeiling)) * barAreaHeight)
            : 2
        let fsdRatio = item.totalKm > 0 ? min(1.0, max(0.0, item.fsdKm / item.totalKm)) : 0
        let fsdHeight = item.fsdKm > 0 ? max(4, totalHeight * CGFloat(fsdRatio)) : 0
        let otherHeight = max(0, totalHeight - fsdHeight)

        return Button {
            #if os(iOS)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
            withAnimation(.easeOut(duration: 0.16)) {
                selectedDailyChartItemID = item.id
            }
        } label: {
            VStack(spacing: 5) {
                Group {
                    if isSelected {
                        Text(String(format: "%.0f", item.totalKm))
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(item.fsdKm > 0 ? TetePalette.accent : TetePalette.textPrimary)
                            .fixedSize(horizontal: true, vertical: false)
                    } else {
                        Color.clear
                    }
                }
                .frame(height: 13)

                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    VStack(spacing: 0) {
                        if otherHeight > 0 {
                            Rectangle()
                                .fill(isSelected ? TetePalette.textSecondary.opacity(0.48) : TetePalette.textTertiary.opacity(0.28))
                                .frame(height: otherHeight)
                        }
                        if fsdHeight > 0 {
                            Rectangle()
                                .fill(TetePalette.accent.opacity(isSelected ? 1.0 : 0.85))
                                .frame(height: fsdHeight)
                        }
                    }
                    .frame(width: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .frame(height: barAreaHeight)

                VStack(spacing: 1) {
                    Text(item.primaryLabel)
                        .font(.system(size: 10.8, weight: isSelected ? .bold : .medium).monospacedDigit())
                        .foregroundStyle(isSelected ? TetePalette.accent : TetePalette.textSecondary)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, isSelected ? 5 : 0)
                        .padding(.vertical, 1)
                        .background(
                            Group {
                                if isSelected {
                                    Capsule().fill(TetePalette.accentSoft)
                                }
                            }
                        )

                    if hasSecondaryRow {
                        Text(item.secondaryLabel ?? " ")
                            .font(.system(size: 9, weight: .semibold).monospacedDigit())
                            .foregroundStyle(TetePalette.textTertiary)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
            .frame(width: columnWidth)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func niceChartAxisCeiling(_ maxVal: Double) -> Double {
        guard maxVal > 0 else { return 10 }
        let raw = maxVal * 1.12
        if raw <= 10 { return 10 }
        if raw <= 25 { return ceil(raw / 5.0) * 5.0 }
        if raw <= 100 { return ceil(raw / 10.0) * 10.0 }
        if raw <= 500 { return ceil(raw / 50.0) * 50.0 }
        return ceil(raw / 100.0) * 100.0
    }

    private func chartAxisKmText(_ val: Double) -> String {
        val >= 10 ? String(format: "%.0f", val) : String(format: "%.1f", val)
    }

    // MARK: - 6. Matched Trips Collection List

    private func matchedDrivesCollectionSection(
        sum: MultiDriveCollectionSummary,
        scrollProxy: ScrollViewProxy
    ) -> some View {
        let list = sortedMatchedDrives
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("包含行程明细 (\(list.count))")
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(TetePalette.textPrimary)
                Spacer()
                Menu {
                    ForEach(MultiDriveListSortMode.allCases) { mode in
                        Button {
                            listSortMode = mode
                        } label: {
                            HStack {
                                Text(mode.title)
                                if listSortMode == mode {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(listSortMode.title)
                            .font(.system(size: 12, weight: .semibold))
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    .foregroundStyle(TetePalette.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(TetePalette.accentSoft, in: Capsule())
                }
            }

            LazyVStack(spacing: 12) {
                ForEach(list) { drive in
                    let hasTrack = (trackCache[drive.id]?.count ?? 0) >= 2
                    let isFocused = (highlightedDriveID == drive.id)

                    VStack(alignment: .leading, spacing: 11) {
                        NavigationLink {
                            DriveDetailView(drive: drive)
                        } label: {
                            DriveRowCard(drive: drive, rendersCardChrome: false)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableScaleStyle())

                        if hasTrack {
                            Divider().overlay(TetePalette.hairline)

                            HStack(alignment: .center, spacing: 8) {
                                Button {
                                    #if os(iOS)
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    #endif
                                    highlightedDriveID = isFocused ? nil : drive.id
                                    withAnimation(.easeInOut(duration: 0.25)) {
                                        scrollProxy.scrollTo("multiDriveMapAnchor", anchor: .top)
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: isFocused ? "eye.fill" : "location.magnifyingglass")
                                            .font(.system(size: 10, weight: .bold))
                                        Text(isFocused ? "地图高亮中 · 再点取消" : "地图定位")
                                            .font(.system(size: 11, weight: .semibold))
                                    }
                                    .foregroundStyle(isFocused ? Color.white : TetePalette.accent)
                                    .padding(.horizontal, 9.5)
                                    .padding(.vertical, 4.5)
                                    .background(isFocused ? TetePalette.accent : TetePalette.accentSoft, in: Capsule())
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                NavigationLink {
                                    DriveDetailView(drive: drive)
                                } label: {
                                    HStack(spacing: 2.5) {
                                        Text("行程详情")
                                            .font(.system(size: 11.5, weight: .medium))
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 10, weight: .semibold))
                                    }
                                    .foregroundStyle(TetePalette.textSecondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .surfaceCard(padding: 16)
                }
            }
        }
    }

    private var emptyRangeCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(TetePalette.textTertiary)
            Text("该时间区间内暂无符合条件的行程")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TetePalette.textPrimary)
            Text("可点击上方「近七天 / 近一月 / 当月」快捷按钮，或自由调整起止日期与精确时间。")
                .font(.system(size: 12.5))
                .foregroundStyle(TetePalette.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .surfaceCard(padding: 16)
    }

    // MARK: - Helpers

    private func applyQuickPreset(_ preset: MultiDriveQuickRange) {
        isProgrammaticDateSync = true
        quickRange = preset
        highlightedDriveID = nil
        let now = Date()
        if preset == .daily {
            // If today has no drives yet, still anchor to today unless user steps back
            dailyAnchorDate = now
        }
        let win = preset.resolveWindow(referenceNow: now, dailyAnchor: dailyAnchorDate)
        startDate = win.start
        endDate = win.end
        DispatchQueue.main.async {
            self.isProgrammaticDateSync = false
        }
    }

    private func stepDailyAnchor(byDays delta: Int) {
        let cal = Calendar.current
        guard let nextDay = cal.date(byAdding: .day, value: delta, to: dailyAnchorDate) else { return }
        isProgrammaticDateSync = true
        dailyAnchorDate = nextDay
        quickRange = .daily
        highlightedDriveID = nil
        let win = MultiDriveQuickRange.daily.resolveWindow(referenceNow: Date(), dailyAnchor: nextDay, calendar: cal)
        startDate = win.start
        endDate = win.end
        DispatchQueue.main.async {
            self.isProgrammaticDateSync = false
        }
    }

    private func formatDailyAnchorTitle(_ date: Date) -> String {
        let cal = Calendar.current
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "yyyy年MM月dd日"
        let base = df.string(from: date)
        if cal.isDateInToday(date) { return "\(base) (今天)" }
        if cal.isDateInYesterday(date) { return "\(base) (昨天)" }
        return base
    }

    private func formatMinutes(_ mins: Int) -> String {
        if mins < 60 { return "\(mins) 分钟" }
        let h = mins / 60
        let m = mins % 60
        return m > 0 ? "\(h)h \(m)m" : "\(h) 小时"
    }

    private func formatShortMonthDayClock(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MM/dd HH:mm"
        return df.string(from: date)
    }

    private func loadMissingTracksIfNeeded() async {
        guard store.config.isConfigured else { return }
        let neededIDs = summary.matchedDrives.map(\.id).filter { trackCache[$0] == nil }
        guard !neededIDs.isEmpty else { return }

        isLoadingTracks = true
        let fetched = (try? await store.grafana.fetchMultiDriveTracks(config: store.config, driveIDs: neededIDs)) ?? [:]
        var updated = trackCache
        for id in neededIDs {
            updated[id] = fetched[id] ?? []
        }
        trackCache = updated
        isLoadingTracks = false
    }
}

// MARK: - MapKit Combined Multi-Trip Speed Polyline Renderer

#if os(iOS)
struct MultiDriveMapTrail {
    let driveID: Int
    let points: [DriveTrackPoint]
}

final class MultiTripRouteOverlay: NSObject, MKOverlay {
    struct RenderedTrail {
        let driveID: Int
        let segments: [TeteRouteDrawing.RawMapSegment]
        let startCoord: CLLocationCoordinate2D
        let endCoord: CLLocationCoordinate2D
        let boundingRect: MKMapRect
    }

    let coordinate: CLLocationCoordinate2D
    let boundingMapRect: MKMapRect
    let trails: [RenderedTrail]

    init(rawTrails: [MultiDriveMapTrail]) {
        var outTrails: [RenderedTrail] = []
        outTrails.reserveCapacity(rawTrails.count)

        var globalMinX = Double.greatestFiniteMagnitude
        var globalMinY = Double.greatestFiniteMagnitude
        var globalMaxX = -Double.greatestFiniteMagnitude
        var globalMaxY = -Double.greatestFiniteMagnitude

        for trail in rawTrails where trail.points.count >= 2 {
            let gcjPts: [(coord: CLLocationCoordinate2D, spd: Int)] = trail.points.map { pt in
                let g = CoordinateTransform.wgs84ToGCJ02(latitude: pt.latitude, longitude: pt.longitude)
                return (CLLocationCoordinate2D(latitude: g.latitude, longitude: g.longitude), pt.speedKmh)
            }
            var segs: [TeteRouteDrawing.RawMapSegment] = []
            segs.reserveCapacity(gcjPts.count - 1)
            var tMinX = Double.greatestFiniteMagnitude
            var tMinY = Double.greatestFiniteMagnitude
            var tMaxX = -Double.greatestFiniteMagnitude
            var tMaxY = -Double.greatestFiniteMagnitude

            for i in 0..<(gcjPts.count - 1) {
                let p0 = MKMapPoint(gcjPts[i].coord)
                let p1 = MKMapPoint(gcjPts[i + 1].coord)
                let avgSpd = (gcjPts[i].spd + gcjPts[i + 1].spd) / 2
                segs.append(TeteRouteDrawing.RawMapSegment(start: p0, end: p1, speedKmh: avgSpd))
                tMinX = min(tMinX, p0.x, p1.x)
                tMinY = min(tMinY, p0.y, p1.y)
                tMaxX = max(tMaxX, p0.x, p1.x)
                tMaxY = max(tMaxY, p0.y, p1.y)
            }

            globalMinX = min(globalMinX, tMinX)
            globalMinY = min(globalMinY, tMinY)
            globalMaxX = max(globalMaxX, tMaxX)
            globalMaxY = max(globalMaxY, tMaxY)

            let tPad = 1800.0
            let tRect = MKMapRect(
                x: tMinX - tPad,
                y: tMinY - tPad,
                width: max(400, (tMaxX - tMinX) + tPad * 2),
                height: max(400, (tMaxY - tMinY) + tPad * 2)
            )

            outTrails.append(
                RenderedTrail(
                    driveID: trail.driveID,
                    segments: segs,
                    startCoord: gcjPts.first!.coord,
                    endCoord: gcjPts.last!.coord,
                    boundingRect: tRect
                )
            )
        }

        if outTrails.isEmpty || !globalMinX.isFinite {
            self.coordinate = CLLocationCoordinate2D(latitude: 30.58, longitude: 114.27)
            self.boundingMapRect = .world
            self.trails = []
        } else {
            let pad = 2800.0
            let rect = MKMapRect(
                x: globalMinX - pad,
                y: globalMinY - pad,
                width: max(500, (globalMaxX - globalMinX) + pad * 2),
                height: max(500, (globalMaxY - globalMinY) + pad * 2)
            )
            self.boundingMapRect = rect
            self.coordinate = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
            self.trails = outTrails
        }
        super.init()
    }
}

final class MultiTripRouteOverlayRenderer: MKOverlayRenderer {
    private let multiOverlay: MultiTripRouteOverlay
    var highlightedDriveID: Int?
    var mapStyle: TeteMapStyle
    var appIsDark: Bool

    init(
        multiOverlay: MultiTripRouteOverlay,
        highlightedDriveID: Int?,
        mapStyle: TeteMapStyle,
        appIsDark: Bool
    ) {
        self.multiOverlay = multiOverlay
        self.highlightedDriveID = highlightedDriveID
        self.mapStyle = mapStyle
        self.appIsDark = appIsDark
        super.init(overlay: multiOverlay)
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard !multiOverlay.trails.isEmpty else { return }
        let safeZoom = max(zoomScale, 0.0000001)
        let baseCoreW = max(1.8, (multiOverlay.trails.count > 20 ? 4.1 : 4.8) / safeZoom)

        context.saveGState()

        let orderedTrails: [MultiTripRouteOverlay.RenderedTrail]
        if let hl = highlightedDriveID {
            orderedTrails = multiOverlay.trails.filter { $0.driveID != hl } + multiOverlay.trails.filter { $0.driveID == hl }
        } else {
            orderedTrails = multiOverlay.trails
        }

        var avoidPts: [CGPoint] = []
        if let hl = highlightedDriveID, let focused = multiOverlay.trails.first(where: { $0.driveID == hl }) {
            avoidPts.append(point(for: MKMapPoint(focused.startCoord)))
            avoidPts.append(point(for: MKMapPoint(focused.endCoord)))
        } else {
            if let first = multiOverlay.trails.first {
                avoidPts.append(point(for: MKMapPoint(first.startCoord)))
            }
            if let last = multiOverlay.trails.last {
                avoidPts.append(point(for: MKMapPoint(last.endCoord)))
            }
        }

        var placedChevrons: [CGPoint] = []
        for trail in orderedTrails where !trail.segments.isEmpty {
            let isDimmed = (highlightedDriveID != nil && trail.driveID != highlightedDriveID)
            let isFocused = (highlightedDriveID != nil && trail.driveID == highlightedDriveID)
            let lineW = isFocused ? (baseCoreW * 1.32) : baseCoreW

            let screenSegs = TeteRouteDrawing.decimateToScreenSegments(
                segments: trail.segments,
                zoomScale: safeZoom,
                pointConverter: { self.point(for: $0) }
            )

            TeteRouteDrawing.drawTrail(
                screenSegments: screenSegs,
                in: context,
                zoomScale: safeZoom,
                coreWidth: lineW,
                mapStyle: mapStyle,
                appIsDark: appIsDark,
                isDimmed: isDimmed,
                avoidPoints: avoidPts,
                placedChevrons: &placedChevrons
            )
        }

        context.restoreGState()
    }
}

struct MultiDriveRouteMapView: UIViewRepresentable {
    let trails: [MultiDriveMapTrail]
    let highlightedDriveID: Int?
    let peakPoint: DriveTrackPoint?
    let maxSpeedKmh: Int
    let recenterSeed: Int
    let mapStyle: TeteMapStyle
    let isDark: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.isRotateEnabled = false
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.mapStyle = mapStyle
        context.coordinator.appIsDark = isDark
        let styleSig = "\(mapStyle.rawValue)-\(isDark)"
        let styleChanged = (context.coordinator.lastStyleSignature != styleSig)
        if styleChanged {
            context.coordinator.lastStyleSignature = styleSig
            mapStyle.apply(to: map, appIsDark: isDark)
        }

        guard !trails.isEmpty else { return }

        let geometrySig = "\(trails.map(\.driveID))-\(trails.reduce(0) { $0 + $1.points.count })"
        let annotationSig = "\(geometrySig)-\(highlightedDriveID ?? -1)-\(maxSpeedKmh)"
        let needsGeometryRebuild = (context.coordinator.lastGeometrySignature != geometrySig)
        let needsAnnotationRebuild = needsGeometryRebuild || (context.coordinator.lastAnnotationSignature != annotationSig)
        let needsStyleRepaint = styleChanged || (context.coordinator.highlightedDriveID != highlightedDriveID)
        let needsRecenter = (context.coordinator.lastRecenterSeed != recenterSeed)
            || (context.coordinator.lastHighlightedID != highlightedDriveID)
            || (context.coordinator.lastDriveSetKey != "\(trails.map(\.driveID))")

        context.coordinator.highlightedDriveID = highlightedDriveID

        if needsGeometryRebuild {
            context.coordinator.lastGeometrySignature = geometrySig
            map.removeOverlays(map.overlays)
            let overlay = MultiTripRouteOverlay(rawTrails: trails)
            context.coordinator.currentOverlay = overlay
            map.addOverlay(overlay)
        } else if needsStyleRepaint {
            if let overlay = context.coordinator.currentOverlay,
               let renderer = (map.renderer(for: overlay) as? MultiTripRouteOverlayRenderer) ?? context.coordinator.activeRenderer {
                renderer.highlightedDriveID = highlightedDriveID
                renderer.mapStyle = mapStyle
                renderer.appIsDark = isDark
                renderer.setNeedsDisplay()
                renderer.setNeedsDisplay(overlay.boundingMapRect)
            } else if let overlay = context.coordinator.currentOverlay {
                map.removeOverlay(overlay)
                map.addOverlay(overlay)
            }
        }

        if needsAnnotationRebuild, let overlay = context.coordinator.currentOverlay {
            context.coordinator.lastAnnotationSignature = annotationSig
            map.removeAnnotations(map.annotations)

            var anns: [RouteBadgeAnnotation] = []
            if let hl = highlightedDriveID,
               let focused = overlay.trails.first(where: { $0.driveID == hl }) {
                anns.append(RouteBadgeAnnotation(coordinate: focused.startCoord, kind: .start))
                anns.append(RouteBadgeAnnotation(coordinate: focused.endCoord, kind: .end))
            } else {
                if let firstTrail = overlay.trails.first {
                    anns.append(RouteBadgeAnnotation(coordinate: firstTrail.startCoord, kind: .start))
                }
                if let lastTrail = overlay.trails.last {
                    anns.append(RouteBadgeAnnotation(coordinate: lastTrail.endCoord, kind: .end))
                }
                if maxSpeedKmh > 0, let pk = peakPoint {
                    let gcj = CoordinateTransform.wgs84ToGCJ02(latitude: pk.latitude, longitude: pk.longitude)
                    anns.append(
                        RouteBadgeAnnotation(
                            coordinate: CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude),
                            kind: .peakSpeed(maxSpeedKmh)
                        )
                    )
                }
            }
            map.addAnnotations(anns)
        }

        if needsRecenter, let overlay = context.coordinator.currentOverlay {
            let hadPriorSet = context.coordinator.lastDriveSetKey != nil
            context.coordinator.lastDriveSetKey = "\(trails.map(\.driveID))"
            context.coordinator.lastRecenterSeed = recenterSeed
            context.coordinator.lastHighlightedID = highlightedDriveID

            let targetRect: MKMapRect
            if let hl = highlightedDriveID,
               let focused = overlay.trails.first(where: { $0.driveID == hl }) {
                targetRect = focused.boundingRect
            } else {
                targetRect = overlay.boundingMapRect
            }
            map.setVisibleMapRect(
                targetRect,
                edgePadding: UIEdgeInsets(top: 46, left: 34, bottom: 46, right: 34),
                animated: hadPriorSet
            )
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var lastGeometrySignature: String?
        var lastAnnotationSignature: String?
        var lastDriveSetKey: String?
        var lastStyleSignature: String?
        var lastRecenterSeed: Int = -1
        var lastHighlightedID: Int? = nil
        var highlightedDriveID: Int? = nil
        var mapStyle: TeteMapStyle = .muted
        var appIsDark: Bool = false
        var currentOverlay: MultiTripRouteOverlay?
        weak var activeRenderer: MultiTripRouteOverlayRenderer?

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let multi = overlay as? MultiTripRouteOverlay {
                let r = MultiTripRouteOverlayRenderer(
                    multiOverlay: multi,
                    highlightedDriveID: highlightedDriveID,
                    mapStyle: mapStyle,
                    appIsDark: appIsDark
                )
                activeRenderer = r
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let badge = annotation as? RouteBadgeAnnotation else { return nil }
            let reuseID = "MultiRouteBadgeAnnotation"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: reuseID)
                ?? MKAnnotationView(annotation: badge, reuseIdentifier: reuseID)
            view.annotation = badge
            view.canShowCallout = false
            view.displayPriority = .required

            switch badge.kind {
            case .start:
                view.image = Self.renderCircleBadge(text: "起", fill: UIColor(red: 22/255, green: 163/255, blue: 74/255, alpha: 1.0))
                view.centerOffset = CGPoint(x: 0, y: -14)
                view.zPriority = .defaultSelected
            case .end:
                view.image = Self.renderCircleBadge(text: "终", fill: UIColor(red: 37/255, green: 99/255, blue: 235/255, alpha: 1.0))
                view.centerOffset = CGPoint(x: 0, y: -14)
                view.zPriority = .defaultSelected
            case .peakSpeed(let kmh):
                view.image = Self.renderPeakPill(kmh: kmh)
                view.centerOffset = CGPoint(x: 0, y: -18)
                view.zPriority = .max
            }
            return view
        }

        private static func renderCircleBadge(text: String, fill: UIColor) -> UIImage {
            let sz = CGSize(width: 30, height: 34)
            return UIGraphicsImageRenderer(size: sz).image { ctx in
                let cg = ctx.cgContext
                cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 4, color: UIColor.black.withAlphaComponent(0.28).cgColor)
                let circleRect = CGRect(x: 2, y: 1, width: 26, height: 26)
                let tipPath = UIBezierPath()
                tipPath.move(to: CGPoint(x: 11, y: 24))
                tipPath.addLine(to: CGPoint(x: 15, y: 32))
                tipPath.addLine(to: CGPoint(x: 19, y: 24))
                tipPath.close()
                UIColor.white.setFill()
                tipPath.fill()
                UIBezierPath(ovalIn: circleRect).fill()
                cg.setShadow(offset: .zero, blur: 0, color: nil)

                let inner = circleRect.insetBy(dx: 2.0, dy: 2.0)
                fill.setFill()
                UIBezierPath(ovalIn: inner).fill()

                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 12, weight: .bold),
                    .foregroundColor: UIColor.white
                ]
                let ns = text as NSString
                let tSz = ns.size(withAttributes: attrs)
                ns.draw(
                    at: CGPoint(x: inner.midX - tSz.width / 2.0, y: inner.midY - tSz.height / 2.0),
                    withAttributes: attrs
                )
            }
        }

        private static func renderPeakPill(kmh: Int) -> UIImage {
            let label = "极速 \(kmh)km/h" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 11.5, weight: .bold),
                .foregroundColor: UIColor(white: 0.10, alpha: 1.0)
            ]
            let tSz = label.size(withAttributes: attrs)
            let pillW = tSz.width + 18
            let pillH: CGFloat = 24
            let canvasSz = CGSize(width: pillW + 8, height: pillH + 10)
            return UIGraphicsImageRenderer(size: canvasSz).image { ctx in
                let cg = ctx.cgContext
                cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 5, color: UIColor.black.withAlphaComponent(0.24).cgColor)
                let pillRect = CGRect(x: 4, y: 2, width: pillW, height: pillH)
                UIColor.white.setFill()
                UIBezierPath(roundedRect: pillRect, cornerRadius: pillH / 2.0).fill()

                let pointer = UIBezierPath()
                pointer.move(to: CGPoint(x: canvasSz.width / 2.0 - 4, y: pillRect.maxY - 1))
                pointer.addLine(to: CGPoint(x: canvasSz.width / 2.0, y: pillRect.maxY + 5))
                pointer.addLine(to: CGPoint(x: canvasSz.width / 2.0 + 4, y: pillRect.maxY - 1))
                pointer.close()
                pointer.fill()

                cg.setShadow(offset: .zero, blur: 0, color: nil)
                label.draw(
                    at: CGPoint(x: pillRect.midX - tSz.width / 2.0, y: pillRect.midY - tSz.height / 2.0),
                    withAttributes: attrs
                )
            }
        }
    }
}
#endif
