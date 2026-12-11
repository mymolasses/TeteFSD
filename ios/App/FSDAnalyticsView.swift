import SwiftUI
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

struct FSDAnalyticsView: View {
    @EnvironmentObject var store: AppStore
    @State private var selectedPeriod: FSDAnalyticsPeriod = .daily
    @State private var selectedBucketID: String?

    private var periodBuckets: [FSDPeriodBucket] {
        switch selectedPeriod {
        case .daily, .monthly, .yearly:
            return FSDAnalyticsAggregator.buckets(for: store.drives, period: selectedPeriod)
        case .allTime:
            return [allTimeBucket]
        }
    }

    private var allTimeBucket: FSDPeriodBucket {
        FSDAnalyticsAggregator.allTimeBucket(for: store.drives, fallbackSummary: store.fsdSummary)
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
            let monthly = FSDAnalyticsAggregator.buckets(for: store.drives, period: .monthly)
            return FSDAnalyticsAggregator.chartItems(from: monthly, period: .allTime, maxCount: 18)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                periodPicker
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

        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(bucket.title)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(TetePalette.textPrimary)
                    Text("共 \(bucket.totalDrives) 段行程 · \(formatDuration(bucket.durationMin))")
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

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    if let pct = bucket.fsdPercentage {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(String(format: "%.1f", pct))
                                .font(.system(size: 42, weight: .bold, design: .rounded).monospacedDigit())
                            Text("%")
                                .font(.system(size: 20, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(TetePalette.accent)
                        Text("FSD 遥测智驾占比")
                            .font(.system(size: 12))
                            .foregroundStyle(TetePalette.textSecondary)
                    } else {
                        Text("--")
                            .font(.system(size: 38, weight: .bold, design: .rounded))
                            .foregroundStyle(TetePalette.textTertiary)
                        Text("开启遥测前历史行程")
                            .font(.system(size: 12))
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(String(format: "FSD %.1f km", bucket.fsdKm))
                        .font(.system(size: 17, weight: .bold).monospacedDigit())
                        .foregroundStyle(bucket.trackedDrives > 0 ? TetePalette.accent : TetePalette.textSecondary)
                    Text(String(format: "总里程 %.1f km", bucket.totalDistanceKm))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)
                }
            }

            segmentedCompositionBar(bucket: bucket)

            HStack {
                miniStatItem(label: "FSD 智驾", value: String(format: "%.1f km", bucket.fsdKm), tint: TetePalette.accent)
                Spacer()
                miniStatItem(
                    label: "人工驾驶",
                    value: bucket.trackedDrives > 0 ? String(format: "%.1f km", bucket.manualKm) : "--",
                    tint: TetePalette.textPrimary
                )
                Spacer()
                miniStatItem(
                    label: "未含遥测",
                    value: String(format: "%.1f km", bucket.untrackedKm),
                    tint: TetePalette.textSecondary
                )
            }
        }
        .surfaceCard(padding: 20)
    }

    // MARK: - All-Time Hero & Bento Grid

    private var allTimeHeroCard: some View {
        let b = allTimeBucket
        let pct = b.fsdPercentage ?? 0

        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("全量累计智驾表现")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(TetePalette.textPrimary)
                    Text(allTimeDateSpanText)
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)
                }
                Spacer()
                if let ver = store.fsdSummary?.fsdVersion, !ver.isEmpty {
                    Text("v\(ver)")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(TetePalette.accentSoft, in: Capsule())
                        .foregroundStyle(TetePalette.accent)
                }
            }

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(String(format: "%.1f", pct))
                            .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                        Text("%")
                            .font(.system(size: 21, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(TetePalette.accent)
                    Text(b.trackedDrives > 0 ? "已统计遥测行程 FSD 占比" : "开启遥测后自动累计 FSD 占比")
                        .font(.system(size: 12))
                        .foregroundStyle(TetePalette.textSecondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(String(format: "%.1f km", b.fsdKm))
                        .font(.system(size: 18, weight: .bold).monospacedDigit())
                        .foregroundStyle(TetePalette.textPrimary)
                    Text(String(format: "占全量总里程 %.1f%%", b.overallFsdSharePercentage))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)
                }
            }

            segmentedCompositionBar(bucket: b)
        }
        .surfaceCard(padding: 20)
    }

    private var allTimeBentoGrid: some View {
        let b = allTimeBucket
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            bentoTile(
                title: "全量历史总里程",
                value: String(format: "%.1f km", b.totalDistanceKm),
                sub: "共 \(b.totalDrives) 段历史行程"
            )
            bentoTile(
                title: "累计 FSD 智驾里程",
                value: String(format: "%.1f km", b.fsdKm),
                sub: "遥测覆盖 \(b.trackedDrives) 段 (\(String(format: "%.1f", b.trackedDistanceKm)) km)"
            )
            bentoTile(
                title: "累计人工接管里程",
                value: b.trackedDrives > 0 ? String(format: "%.1f km", b.manualKm) : "--",
                sub: b.trackedDrives > 0 ? "遥测行程内人工里程" : "等待首段遥测行程"
            )
            bentoTile(
                title: "累计总驾驶时长",
                value: formatDuration(b.durationMin),
                sub: "覆盖全部已同步行程"
            )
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
        let topDrives = store.drives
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
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(bucket.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                    Text("\(bucket.totalDrives) 段行程 · \(formatDuration(bucket.durationMin))")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    if let pct = bucket.fsdPercentage {
                        Text(String(format: "FSD %.1f%% · %.1f km", pct, bucket.fsdKm))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(TetePalette.accentSoft, in: Capsule())
                            .foregroundStyle(TetePalette.accent)
                    } else {
                        Text("未含遥测")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(TetePalette.subtle, in: Capsule())
                            .foregroundStyle(TetePalette.textTertiary)
                    }
                    Text(String(format: "总里程 %.1f km", bucket.totalDistanceKm))
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)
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

    private func miniStatItem(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(TetePalette.textSecondary)
            Text(value)
                .font(.system(size: 13, weight: .bold).monospacedDigit())
                .foregroundStyle(tint)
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
        guard let newest = store.drives.map(\.startDate).max(),
              let oldest = store.drives.map(\.startDate).min() else {
            return "历史全量行程统计"
        }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy.MM.dd"
        return "\(fmt.string(from: oldest)) — \(fmt.string(from: newest))"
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
