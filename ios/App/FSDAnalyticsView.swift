import SwiftUI
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

struct FSDAnalyticsView: View {
    @EnvironmentObject var store: AppStore
    @State private var selectedPeriod: FSDAnalyticsPeriod = .daily
    @State private var selectedBucketID: String?
    @State private var showCalibrationNote = false

    private var activationFilterResult: (active: [DriveRecord], excludedCount: Int, excludedKm: Double) {
        FSDAnalyticsAggregator.filterPostActivationDrives(store.drives, activatedAt: store.fsdActivatedAt)
    }

    private var activeDrives: [DriveRecord] {
        activationFilterResult.active
    }

    private var periodBuckets: [FSDPeriodBucket] {
        switch selectedPeriod {
        case .daily, .monthly, .yearly:
            return FSDAnalyticsAggregator.buckets(for: activeDrives, period: selectedPeriod)
        case .allTime:
            return [allTimeBucket]
        }
    }

    private var allTimeBucket: FSDPeriodBucket {
        FSDAnalyticsAggregator.allTimeBucket(for: activeDrives, fallbackSummary: store.fsdSummary)
    }

    private var activeIndex: Int {
        guard !periodBuckets.isEmpty else { return 0 }
        if let id = selectedBucketID,
           let idx = periodBuckets.firstIndex(where: { $0.id == id }) {
            return idx
        }
        return 0
    }

    private var activeBucket: FSDPeriodBucket? {
        guard !periodBuckets.isEmpty else { return nil }
        return periodBuckets[activeIndex]
    }

    private var chartItems: [FSDChartItem] {
        switch selectedPeriod {
        case .daily:
            return FSDAnalyticsAggregator.chartItems(from: periodBuckets, period: .daily, maxCount: 30)
        case .monthly:
            return FSDAnalyticsAggregator.chartItems(from: periodBuckets, period: .monthly, maxCount: 18)
        case .yearly:
            return FSDAnalyticsAggregator.chartItems(from: periodBuckets, period: .yearly, maxCount: 20)
        case .allTime:
            let monthly = FSDAnalyticsAggregator.buckets(for: activeDrives, period: .monthly)
            return FSDAnalyticsAggregator.chartItems(from: monthly, period: .allTime, maxCount: 18)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                periodPicker
                eraCalibrationBanner
                if selectedPeriod == .allTime {
                    allTimeHeroCard
                    allTimeBentoGrid
                    if !chartItems.isEmpty {
                        trendChartCard(title: "月度里程与智驾演进", interactiveSelection: false)
                    }
                    topFSDDrivesSection
                } else if let bucket = activeBucket {
                    spotlightCard(bucket)
                    if !chartItems.isEmpty {
                        trendChartCard(title: "\(selectedPeriod.title)里程与 FSD 趋势", interactiveSelection: true)
                    }
                    if selectedPeriod == .daily && !bucket.drives.isEmpty {
                        selectedDayDrivesSection(bucket)
                    }
                    breakdownListSection
                } else {
                    emptyStateCard
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
        .background(TetePalette.canvas.ignoresSafeArea())
        .navigationTitle("FSD 智驾表现")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                NavigationLink {
                    MultiDriveSummaryView(initialPreset: .last7Days)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "map.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text("路线汇总")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(TetePalette.accent)
                }
            }
        }
        .refreshable {
            await store.refreshAll()
        }
    }

    // MARK: - Segmented Period Picker

    private var periodPicker: some View {
        HStack(spacing: 4) {
            ForEach(FSDAnalyticsPeriod.allCases) { period in
                let isSelected = (selectedPeriod == period)
                Button {
                    #if os(iOS)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    #endif
                    withAnimation(.easeOut(duration: 0.2)) {
                        selectedPeriod = period
                        selectedBucketID = nil
                    }
                } label: {
                    Text(period.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isSelected ? TetePalette.textPrimary : TetePalette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            Group {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(TetePalette.card)
                                }
                            }
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    // MARK: - Daily / Monthly / Yearly Spotlight Card

    private func spotlightCard(_ bucket: FSDPeriodBucket) -> some View {
        let canGoOlder = activeIndex + 1 < periodBuckets.count
        let canGoNewer = activeIndex > 0
        let actual = rawActualMileageAndCount(for: bucket)
        let denomKm = bucket.trackedDrives > 0 ? bucket.trackedDistanceKm : bucket.totalDistanceKm

        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(bucket.title)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(TetePalette.textPrimary)
                    Text("遥测 \(bucket.trackedDrives) 段 / 共 \(actual.count) 段 · 用时 \(formatDuration(bucket.durationMin))")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    stepperButton(systemImage: "chevron.left", enabled: canGoOlder) {
                        if canGoOlder {
                            withAnimation(.easeOut(duration: 0.18)) {
                                selectedBucketID = periodBuckets[activeIndex + 1].id
                            }
                        }
                    }
                    stepperButton(systemImage: "chevron.right", enabled: canGoNewer) {
                        if canGoNewer {
                            withAnimation(.easeOut(duration: 0.18)) {
                                selectedBucketID = periodBuckets[activeIndex - 1].id
                            }
                        }
                    }
                }
            }

            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    if let pct = bucket.fsdPercentage {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(String(format: "%.1f", pct))
                                .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                            Text("%")
                                .font(.system(size: 20, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(TetePalette.accent)
                        Text("开启遥测后 FSD 智驾占比")
                            .font(.system(size: 12))
                            .foregroundStyle(TetePalette.textSecondary)
                    } else {
                        Text("--")
                            .font(.system(size: 38, weight: .bold, design: .rounded))
                            .foregroundStyle(TetePalette.textTertiary)
                        Text("未开遥测期（已纳入全量总表）")
                            .font(.system(size: 12))
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                }

                Spacer(minLength: 10)

                VStack(alignment: .trailing, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(String(format: "FSD %.1f km", bucket.fsdKm))
                            .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(bucket.trackedDrives > 0 ? TetePalette.accent : TetePalette.textPrimary)
                        Text(String(format: "/ %.1f km", denomKm))
                            .font(.system(size: 14, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                    Text(
                        actual.km > denomKm + 0.05
                            ? String(format: "含未遥测全期实跑 %.1f km", actual.km)
                            : String(format: "人工接管 %.1f km", bucket.manualKm)
                    )
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(TetePalette.textTertiary)
                }
            }

            segmentedCompositionBar(bucket: bucket)

            Divider().overlay(TetePalette.hairline)

            HStack(spacing: 0) {
                cleanMetricColumn(
                    label: "开启遥测后总程",
                    value: String(format: "%.1f km", bucket.trackedDistanceKm),
                    tint: TetePalette.accent,
                    alignment: .leading
                )
                Spacer()
                Rectangle().fill(TetePalette.hairline).frame(width: 1, height: 28)
                Spacer()
                cleanMetricColumn(
                    label: "人工接管里程",
                    value: bucket.trackedDrives > 0 ? String(format: "%.1f km", bucket.manualKm) : "--",
                    tint: TetePalette.textPrimary,
                    alignment: .center
                )
                Spacer()
                Rectangle().fill(TetePalette.hairline).frame(width: 1, height: 28)
                Spacer()
                cleanMetricColumn(
                    label: "本期实际总里程",
                    value: String(format: "%.1f km", actual.km),
                    tint: TetePalette.textPrimary,
                    alignment: .trailing
                )
            }

            let bucketBounds = resolvedWindowForBucket(bucket)
            NavigationLink {
                MultiDriveSummaryView(
                    initialPreset: selectedPeriod == .daily ? .daily : .custom,
                    customStart: bucketBounds.start,
                    customEnd: bucketBounds.end
                )
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "map.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("查看本期 \(actual.count) 段行程合并路线与综合统计")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(TetePalette.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(TetePalette.accentSoft, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .surfaceCard(padding: 20)
    }

    private func resolvedWindowForBucket(_ bucket: FSDPeriodBucket) -> (start: Date, end: Date) {
        let cal = Calendar.current
        let start = cal.startOfDay(for: bucket.periodStart)
        let end: Date
        switch selectedPeriod {
        case .daily:
            end = cal.date(byAdding: DateComponents(day: 1, second: -1), to: start) ?? bucket.periodStart
        case .monthly:
            end = cal.date(byAdding: DateComponents(month: 1, second: -1), to: start) ?? bucket.periodStart
        case .yearly, .allTime:
            end = cal.date(byAdding: DateComponents(year: 1, second: -1), to: start) ?? Date()
        }
        return (start, min(end, Date()))
    }

    // MARK: - All-Time Hero & Bento Grid

    private var eraCalibrationBanner: some View {
        let actDate = store.fsdActivatedDateString
        let telTime = store.telemetryEnabledDisplayText
        let excludedCnt = activationFilterResult.excludedCount
        let preExcludedKm = store.fsdSummary?.preFsdExcludedKm ?? activationFilterResult.excludedKm
        let telLabel = telTime ?? "开启实时遥测时刻"
        let actLabel = actDate ?? "FSD 启用日"
        let isAllTime = (selectedPeriod == .allTime)

        let bannerTitle: String = isAllTime
            ? "全量总表融合口径（自 \(actLabel) 启用起）"
            : "\(selectedPeriod.title)占比口径说明（自 \(telLabel) 遥测起算）"

        let bannerBody: String = {
            if isAllTime {
                var text = "全量页通过车机硬件总表显锚点，将「\(actLabel) ~ \(telLabel) 前」车机累计的 FSD 里程与开启遥测后的每段新行程完整合并"
                if actDate != nil {
                    var parts: [String] = []
                    if excludedCnt > 0 { parts.append("\(excludedCnt) 段") }
                    if preExcludedKm > 0.5 { parts.append(String(format: "%.0f km", preExcludedKm)) }
                    let detail = parts.isEmpty ? "" : "（\(parts.joined(separator: " · "))）"
                    text += "，并已 100% 剔除 \(actLabel) 前未开通 FSD 里程\(detail)。"
                } else {
                    text += "。"
                }
                return text
            } else {
                return "由于特斯拉官方不提供开启遥测前的分日/分月历史明细，「每日 / 每月 / 每年」的 FSD 占比（%）严格从 \(telLabel) 开启实时遥测后的新行程起算（已遥测 FSD 里程 ÷ 已遥测总里程）；同周期内开启遥测前的行程单独列为「未开遥测期」不混入分母，查看启用以来含历史总表的完整占比请切至「全量」。"
            }
        }()

        return VStack(alignment: .leading, spacing: 7) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showCalibrationNote.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isAllTime ? "checkmark.shield.fill" : "info.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(TetePalette.accent)
                    Text(bannerTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer()
                    Text(showCalibrationNote ? "收起" : "展开")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TetePalette.accent)
                    Image(systemName: showCalibrationNote ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(TetePalette.accent)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showCalibrationNote {
                Text(bannerBody)
                    .font(.system(size: 11))
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineSpacing(2.5)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private var allTimeHeroCard: some View {
        let b = allTimeBucket
        let sum = store.fsdSummary
        let pct = b.fsdPercentage ?? 0
        let actDate = store.fsdActivatedDateString
        let trackedTotalKm = sum?.trackedTotalKm ?? store.drives.filter { $0.fsdKm != nil }.map(\.distanceKm).reduce(0, +)
        let trackedFsdKm = sum?.trackedFsdKm ?? store.drives.compactMap(\.fsdKm).reduce(0, +)
        let actualVehicleOdo = sum?.currentOdometerKm ?? store.overview?.odometerKm ?? store.drives.map(\.distanceKm).reduce(0, +)

        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(actDate != nil ? "FSD 启用以来累计表现" : "全量累计智驾表现")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(TetePalette.textPrimary)
                    Text(allTimeDateSpanText)
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)
                }
                Spacer()
                if let ver = store.fsdSummary?.fsdVersion, !ver.isEmpty {
                    let label = ver.hasPrefix("202") ? "固件 \(ver)" : (ver.lowercased().hasPrefix("v") ? "FSD \(ver)" : "FSD v\(ver)")
                    Text(label)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(TetePalette.accentSoft, in: Capsule())
                        .foregroundStyle(TetePalette.accent)
                }
            }

            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(String(format: "%.1f", pct))
                            .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                        Text("%")
                            .font(.system(size: 21, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(TetePalette.accent)
                    Text(actDate != nil ? "启用以来真实 FSD 占比" : "累计遥测 FSD 占比")
                        .font(.system(size: 12))
                        .foregroundStyle(TetePalette.textSecondary)
                }

                Spacer(minLength: 10)

                VStack(alignment: .trailing, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(String(format: "FSD %.1f km", b.fsdKm))
                            .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.accent)
                        Text(String(format: "/ %.1f km", b.totalDistanceKm))
                            .font(.system(size: 14, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                    Text(String(format: "人工驾驶 %.1f km · 已剔除开通前里程", max(0, b.totalDistanceKm - b.fsdKm)))
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(TetePalette.textTertiary)
                }
            }

            segmentedCompositionBar(bucket: b)

            Divider().overlay(TetePalette.hairline)

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("开启遥测后")
                        .font(.system(size: 11))
                        .foregroundStyle(TetePalette.textSecondary)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(String(format: "%.1f", trackedFsdKm))
                            .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(TetePalette.accent)
                        Text(String(format: "/ %.1f km", trackedTotalKm))
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                }
                Spacer()
                Rectangle().fill(TetePalette.hairline).frame(width: 1, height: 28)
                Spacer()
                cleanMetricColumn(
                    label: "启用后总里程",
                    value: String(format: "%.1f km", b.totalDistanceKm),
                    tint: TetePalette.textPrimary,
                    alignment: .center
                )
                Spacer()
                Rectangle().fill(TetePalette.hairline).frame(width: 1, height: 28)
                Spacer()
                cleanMetricColumn(
                    label: "整车实际总里程",
                    value: String(format: "%.0f km", actualVehicleOdo),
                    tint: TetePalette.textPrimary,
                    alignment: .trailing
                )
            }
        }
        .surfaceCard(padding: 20)
    }

    private struct AllTimeTileData: Identifiable {
        let id: Int
        let title: String
        let value: String
        let sub: String
    }

    private var allTimeBentoGrid: some View {
        let b = allTimeBucket
        let sum = store.fsdSummary
        let localTrackedDrives = store.drives.filter { $0.fsdKm != nil }
        let trackedCnt = sum?.trackedDrives ?? localTrackedDrives.count
        let trackedTotalKm = sum?.trackedTotalKm ?? localTrackedDrives.map(\.distanceKm).reduce(0, +)
        let trackedFsdKm = sum?.trackedFsdKm ?? localTrackedDrives.compactMap(\.fsdKm).reduce(0, +)
        let untrackedFsd = sum?.untrackedFsdKm ?? max(0, b.fsdKm - trackedFsdKm)
        let startOdo = sum?.fsdActivatedOdometerKm
        let currOdo = sum?.currentOdometerKm
        let actualVehicleOdo = currOdo ?? store.overview?.odometerKm ?? store.drives.map(\.distanceKm).reduce(0, +)
        let preExcl = sum?.preFsdExcludedKm ?? activationFilterResult.excludedKm

        let tiles: [AllTimeTileData] = [
            AllTimeTileData(
                id: 0,
                title: "开启遥测后总里程",
                value: String(format: "%.1f km", trackedTotalKm),
                sub: String(format: "FSD %.1f / %.1f km（%d 段）", trackedFsdKm, trackedTotalKm, trackedCnt)
            ),
            AllTimeTileData(
                id: 1,
                title: "车辆实际总里程",
                value: String(format: "%.1f km", actualVehicleOdo),
                sub: preExcl > 0.5
                    ? String(format: "已剔除开通前 %.0f km", preExcl)
                    : "全量历史共 \(store.drives.count) 段"
            ),
            AllTimeTileData(
                id: 2,
                title: "车机表显统计区间",
                value: String(format: "%.1f km", b.totalDistanceKm),
                sub: (startOdo != nil && currOdo != nil)
                    ? String(format: "表显 %.0f → %.0f km", startOdo!, currOdo!)
                    : "未开遥测期 FSD \(String(format: "%.1f", untrackedFsd)) km"
            ),
            AllTimeTileData(
                id: 3,
                title: "启用后累计驾驶时长",
                value: formatDuration(b.durationMin),
                sub: "已同步 \(b.totalDrives) 段开通后行程"
            )
        ]

        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(tiles) { tile in
                bentoTile(title: tile.title, value: tile.value, sub: tile.sub)
            }
        }
    }

    // MARK: - Scrollable Interactive Stacked Bar Chart

    private func trendChartCard(title: String, interactiveSelection: Bool) -> some View {
        let items = chartItems
        let rawMax = items.map(\.totalKm).max() ?? 10.0
        let ceilingKm = niceAxisCeiling(rawMax)
        let hasSecondaryRow = items.contains { $0.secondaryLabel != nil }
        let barAreaHeight: CGFloat = 124

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                    if items.count > 5 {
                        Text(interactiveSelection ? "左右滑动浏览 · 点击柱体切换周期" : "左右滑动查看完整月度趋势")
                            .font(.system(size: 11))
                            .foregroundStyle(TetePalette.textTertiary)
                    }
                }
                Spacer()
                HStack(spacing: 10) {
                    legendDot(label: "FSD", color: TetePalette.accent)
                    legendDot(label: "其他", color: TetePalette.textTertiary.opacity(0.45))
                }
            }

            HStack(alignment: .top, spacing: 8) {
                GeometryReader { geo in
                    let minColWidth: CGFloat = 48
                    let dynamicColWidth: CGFloat = items.count <= 5
                        ? max(minColWidth, geo.size.width / CGFloat(max(items.count, 1)))
                        : minColWidth

                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            ZStack(alignment: .topLeading) {
                                // Horizontal reference gridlines spanning full scrollable content width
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
                                .padding(.top, 20)

                                HStack(alignment: .bottom, spacing: 0) {
                                    ForEach(items) { item in
                                        let isSelected = interactiveSelection && (item.id == activeBucket?.id)
                                        chartColumn(
                                            item: item,
                                            ceilingKm: ceilingKm,
                                            barAreaHeight: barAreaHeight,
                                            columnWidth: dynamicColWidth,
                                            hasSecondaryRow: hasSecondaryRow,
                                            isSelected: isSelected,
                                            interactive: interactiveSelection
                                        )
                                        .id(item.id)
                                    }
                                }
                            }
                        }
                        .onAppear {
                            if let targetID = (interactiveSelection ? activeBucket?.id : nil) ?? items.last?.id {
                                DispatchQueue.main.async {
                                    proxy.scrollTo(targetID, anchor: .trailing)
                                }
                            }
                        }
                        .onChange(of: selectedPeriod) { _ in
                            if let latestID = chartItems.last?.id {
                                DispatchQueue.main.async {
                                    withAnimation(.easeOut(duration: 0.22)) {
                                        proxy.scrollTo(latestID, anchor: .trailing)
                                    }
                                }
                            }
                        }
                        .onChange(of: selectedBucketID) { newID in
                            if let targetID = newID ?? chartItems.last?.id {
                                withAnimation(.easeOut(duration: 0.22)) {
                                    proxy.scrollTo(targetID, anchor: .center)
                                }
                            }
                        }
                    }
                }
                .frame(height: barAreaHeight + (hasSecondaryRow ? 56 : 44))

                // Right-side Y-axis scale (km)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(axisKmText(ceilingKm))
                    Spacer()
                    Text(axisKmText(ceilingKm / 2.0))
                    Spacer()
                    Text("0")
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(TetePalette.textTertiary)
                .frame(width: 34, height: barAreaHeight)
                .padding(.top, 20)
            }
        }
        .surfaceCard(padding: 18)
    }

    private func chartColumn(
        item: FSDChartItem,
        ceilingKm: Double,
        barAreaHeight: CGFloat,
        columnWidth: CGFloat,
        hasSecondaryRow: Bool,
        isSelected: Bool,
        interactive: Bool
    ) -> some View {
        let safeCeiling = max(ceilingKm, 1.0)
        let totalHeight = item.totalKm > 0
            ? max(6, CGFloat(min(1.0, item.totalKm / safeCeiling)) * barAreaHeight)
            : 2
        let fsdRatio = item.totalKm > 0 ? min(1.0, max(0.0, item.fsdKm / item.totalKm)) : 0
        let fsdHeight = item.fsdKm > 0 ? max(4, totalHeight * CGFloat(fsdRatio)) : 0
        let otherHeight = max(0, totalHeight - fsdHeight)

        return Button {
            guard interactive else { return }
            #if os(iOS)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
            withAnimation(.easeOut(duration: 0.18)) {
                selectedBucketID = item.id
            }
        } label: {
            VStack(spacing: 6) {
                // Top value indicator (shown on selected bar so numbers never crowd)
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
                .frame(height: 14)

                // Stacked vertical bar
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
                                .fill(TetePalette.accent.opacity(isSelected || !interactive ? 1.0 : 0.82))
                                .frame(height: fsdHeight)
                        }
                    }
                    .frame(width: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .frame(height: barAreaHeight)

                // Untruncated X-axis label (guaranteed fixed horizontal size inside >=48pt column)
                VStack(spacing: 1) {
                    Text(item.primaryLabel)
                        .font(.system(size: 11, weight: isSelected ? .bold : .medium).monospacedDigit())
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

    private func niceAxisCeiling(_ maxVal: Double) -> Double {
        guard maxVal > 0 else { return 10 }
        let raw = maxVal * 1.12
        if raw <= 10 { return 10 }
        if raw <= 25 { return ceil(raw / 5.0) * 5.0 }
        if raw <= 100 { return ceil(raw / 10.0) * 10.0 }
        if raw <= 500 { return ceil(raw / 50.0) * 50.0 }
        return ceil(raw / 100.0) * 100.0
    }

    private func axisKmText(_ km: Double) -> String {
        if km >= 1000 {
            return String(format: "%.1fk", km / 1000.0)
        }
        return String(format: "%.0f", km)
    }

    // MARK: - Selected Day Drives & All-Time Top FSD Drives

    private func selectedDayDrivesSection(_ bucket: FSDPeriodBucket) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(bucket.title) 行程明细 (\(bucket.drives.count))")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(TetePalette.textSecondary)
                .padding(.horizontal, 4)

            ForEach(bucket.drives) { drive in
                NavigationLink {
                    DriveDetailView(drive: drive)
                } label: {
                    DriveRowCard(drive: drive)
                }
                .buttonStyle(PressableScaleStyle())
            }
        }
    }

    private var topFSDDrivesSection: some View {
        let topDrives = activeDrives
            .filter { ($0.fsdKm ?? 0) > 0 }
            .sorted { ($0.fsdKm ?? 0) > ($1.fsdKm ?? 0) }
            .prefix(5)

        return Group {
            if !topDrives.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("单程 FSD 智驾里程榜")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(TetePalette.textSecondary)
                        .padding(.horizontal, 4)

                    ForEach(Array(topDrives)) { drive in
                        NavigationLink {
                            DriveDetailView(drive: drive)
                        } label: {
                            DriveRowCard(drive: drive)
                        }
                        .buttonStyle(PressableScaleStyle())
                    }
                }
            }
        }
    }

    // MARK: - Breakdown List

    private var breakdownListSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(selectedPeriod.title)汇总列表 (\(periodBuckets.count))")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(TetePalette.textSecondary)
                .padding(.horizontal, 4)

            LazyVStack(spacing: 10) {
                ForEach(periodBuckets) { bucket in
                    let isCurrent = (bucket.id == activeBucket?.id)
                    Button {
                        #if os(iOS)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        #endif
                        withAnimation(.easeOut(duration: 0.2)) {
                            selectedBucketID = bucket.id
                        }
                    } label: {
                        bucketRowCard(bucket, isSelected: isCurrent)
                    }
                    .buttonStyle(PressableScaleStyle())
                }
            }
        }
    }

    private func bucketRowCard(_ bucket: FSDPeriodBucket, isSelected: Bool) -> some View {
        let actual = rawActualMileageAndCount(for: bucket)
        let denomKm = bucket.trackedDrives > 0 ? bucket.trackedDistanceKm : bucket.totalDistanceKm
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(bucket.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                    Text("遥测 \(bucket.trackedDrives) 段 / 共 \(actual.count) 段 · \(formatDuration(bucket.durationMin))")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 4) {
                    if let pct = bucket.fsdPercentage {
                        Text(String(format: "FSD %.1f%%", pct))
                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                            .padding(.horizontal, 9.5)
                            .padding(.vertical, 3.5)
                            .background(TetePalette.accentSoft, in: Capsule())
                            .foregroundStyle(TetePalette.accent)
                    } else {
                        Text("未开遥测 · 计入总表")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(TetePalette.emerald.opacity(0.13), in: Capsule())
                            .foregroundStyle(TetePalette.emerald)
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 2.5) {
                        if bucket.trackedDrives > 0 {
                            Text(String(format: "FSD %.1f km", bucket.fsdKm))
                                .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(TetePalette.accent)
                            Text(String(format: "/ %.1f km", denomKm))
                                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(TetePalette.textSecondary)
                        } else {
                            Text(String(format: "实际总计 %.1f km", actual.km))
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                                .foregroundStyle(TetePalette.textSecondary)
                        }
                    }
                }
            }

            if let pct = bucket.fsdPercentage {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(TetePalette.subtle)
                        Capsule()
                            .fill(TetePalette.accent)
                            .frame(width: geo.size.width * CGFloat(min(100, max(0, pct))) / 100.0)
                    }
                }
                .frame(height: 5)
            }
        }
        .surfaceCard(padding: 16)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(isSelected ? TetePalette.accent.opacity(0.55) : Color.clear, lineWidth: 1.5)
        )
    }

    // MARK: - Helpers

    private var emptyStateCard: some View {
        VStack(spacing: 8) {
            Text("暂无行程统计数据")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(TetePalette.textPrimary)
            Text("下拉刷新从 Grafana 同步历史行程后，即可按每日、每月、每年及全量查看驾驶统计。")
                .font(.system(size: 13))
                .foregroundStyle(TetePalette.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .surfaceCard(padding: 16)
    }

    private func segmentedCompositionBar(bucket: FSDPeriodBucket) -> some View {
        let total = max(bucket.totalDistanceKm, 0.001)
        let fsdRatio = min(1.0, max(0.0, bucket.fsdKm / total))
        let manualRatio = min(1.0 - fsdRatio, max(0.0, bucket.manualKm / total))

        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(TetePalette.subtle)
                if fsdRatio + manualRatio > 0 {
                    Capsule()
                        .fill(TetePalette.textTertiary.opacity(0.45))
                        .frame(width: geo.size.width * CGFloat(fsdRatio + manualRatio))
                }
                if fsdRatio > 0 {
                    Capsule()
                        .fill(TetePalette.accent)
                        .frame(width: geo.size.width * CGFloat(fsdRatio))
                }
            }
        }
        .frame(height: 8)
    }

    private func stepperButton(systemImage: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(enabled ? TetePalette.textPrimary : TetePalette.textTertiary.opacity(0.5))
                .frame(width: 30, height: 30)
                .background(TetePalette.subtle, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func cleanMetricColumn(
        label: String,
        value: String,
        tint: Color,
        alignment: HorizontalAlignment
    ) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(TetePalette.textSecondary)
            Text(value)
                .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func bentoTile(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(TetePalette.textSecondary)
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(TetePalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(sub)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(TetePalette.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(padding: 16)
    }

    private func legendDot(label: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(TetePalette.textSecondary)
        }
    }

    private var allTimeDateSpanText: String {
        if let actDate = store.fsdActivatedDateString {
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy.MM.dd"
            let latest = activeDrives.map(\.startDate).max() ?? Date()
            return "\(actDate.replacingOccurrences(of: "-", with: ".")) — \(fmt.string(from: latest))"
        }
        guard let newest = activeDrives.map(\.startDate).max(),
              let oldest = activeDrives.map(\.startDate).min() else {
            return "历史全量行程统计"
        }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy.MM.dd"
        return "\(fmt.string(from: oldest)) — \(fmt.string(from: newest))"
    }

    private func rawActualMileageAndCount(for bucket: FSDPeriodBucket) -> (km: Double, count: Int) {
        let cal = Calendar.current
        var totalKm = 0.0
        var cnt = 0
        for drv in store.drives {
            let comps = cal.dateComponents([.year, .month, .day], from: drv.startDate)
            let y = comps.year ?? 1970
            let m = comps.month ?? 1
            let d = comps.day ?? 1
            let key: String
            switch selectedPeriod {
            case .daily:
                key = String(format: "%04d-%02d-%02d", y, m, d)
            case .monthly:
                key = String(format: "%04d-%02d", y, m)
            case .yearly:
                key = String(format: "%04d", y)
            case .allTime:
                key = bucket.id
            }
            if key == bucket.id {
                totalKm += drv.distanceKm
                cnt += 1
            }
        }
        if cnt == 0 {
            return (bucket.totalDistanceKm, bucket.totalDrives)
        }
        return (max(bucket.totalDistanceKm, totalKm), max(bucket.totalDrives, cnt))
    }

    private func formatDuration(_ minutes: Int) -> String {
        if minutes >= 60 {
            let h = minutes / 60
            let m = minutes % 60
            return m > 0 ? "\(h)小时\(m)分" : "\(h)小时"
        }
        return "\(minutes)分钟"
    }
}
