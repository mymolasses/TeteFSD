import SwiftUI
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

private enum DrivesFilterMode: String, CaseIterable {
    case all
    case postActivation
    case telemetryOnly
}

struct DrivesTabView: View {
    @EnvironmentObject var store: AppStore
    @State private var filterMode: DrivesFilterMode = .all
    @State private var showEraExplanation = false
    @State private var scrolledDistance: CGFloat = 0
    @State private var selectedYear: Int? = nil
    @State private var selectedMonth: Int? = nil

    private struct YearMonthPair: Hashable, Identifiable {
        let year: Int
        let month: Int
        var id: String { "\(year)-\(month)" }
    }

    private var shanghaiCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return cal
    }

    private var availableYears: [Int] {
        let cal = shanghaiCalendar
        let years = Set(store.drives.map { cal.component(.year, from: $0.startDate) })
        return years.sorted(by: >)
    }

    private var availableMonthsInSelectedYear: [Int] {
        let cal = shanghaiCalendar
        let targetYear = selectedYear ?? availableYears.first
        guard let yr = targetYear else { return [] }
        let months = Set(
            store.drives
                .filter { cal.component(.year, from: $0.startDate) == yr }
                .map { cal.component(.month, from: $0.startDate) }
        )
        return months.sorted(by: >)
    }

    private var availableYearMonthPairs: [YearMonthPair] {
        let cal = shanghaiCalendar
        var seen = Set<YearMonthPair>()
        var ordered: [YearMonthPair] = []
        for drv in store.drives {
            let p = YearMonthPair(
                year: cal.component(.year, from: drv.startDate),
                month: cal.component(.month, from: drv.startDate)
            )
            if seen.insert(p).inserted {
                ordered.append(p)
            }
        }
        return ordered.sorted { a, b in
            if a.year != b.year { return a.year > b.year }
            return a.month > b.month
        }
    }

    private var dateFilteredDrives: [DriveRecord] {
        let cal = shanghaiCalendar
        return store.drives.filter { drv in
            if let yr = selectedYear, cal.component(.year, from: drv.startDate) != yr {
                return false
            }
            if let mo = selectedMonth, cal.component(.month, from: drv.startDate) != mo {
                return false
            }
            return true
        }
    }

    private var postActivationDrives: [DriveRecord] {
        FSDAnalyticsAggregator.filterPostActivationDrives(dateFilteredDrives, activatedAt: store.fsdActivatedAt).active
    }

    private var trackedDrives: [DriveRecord] {
        dateFilteredDrives.filter { $0.fsdPercentage != nil }
    }

    private var filteredDrives: [DriveRecord] {
        switch filterMode {
        case .all:
            return dateFilteredDrives
        case .postActivation:
            return postActivationDrives
        case .telemetryOnly:
            return trackedDrives
        }
    }

    private var hasActiveDateOrStageFilter: Bool {
        selectedYear != nil || selectedMonth != nil || filterMode != .all
    }

    private var summaryPeriodTitle: String {
        if let yr = selectedYear, let mo = selectedMonth {
            return "\(yr)年\(mo)月 行驶里程"
        } else if let yr = selectedYear {
            return "\(yr)年全年 行驶里程"
        } else if let mo = selectedMonth {
            return "\(mo)月 行驶里程"
        }
        return "累计行驶里程"
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                ScrollView {
                    VStack(spacing: 13) {
                        topHeaderRow
                        if !store.drives.isEmpty {
                            yearMonthFilterBar
                            periodSummaryCard
                        }
                        filterBar
                        eraLegendStrip
                        if filteredDrives.isEmpty {
                            emptyState
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(filteredDrives) { drive in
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
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                }
                .modifier(ReliableScrollOffsetModifier(scrolledY: $scrolledDistance))
                .background(TetePalette.canvas.ignoresSafeArea())
                .refreshable {
                    await store.refreshAll()
                }

                PinnedCollapsedTabBar(title: "行程记录", scrolledDistance: scrolledDistance) {
                    NavigationLink {
                        MultiDriveSummaryView(initialPreset: .last7Days)
                    } label: {
                        UnifiedHeaderCapsuleLabel(icon: "map.fill", title: "多段汇总", compact: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var topHeaderRow: some View {
        UnifiedTabHeaderRow(title: "行程记录") {
            EmptyView()
        } trailing: {
            NavigationLink {
                MultiDriveSummaryView(initialPreset: .last7Days)
            } label: {
                UnifiedHeaderCapsuleLabel(icon: "map.fill", title: "多段汇总")
            }
            .buttonStyle(PressableScaleStyle())
        }
    }

    private var yearMonthFilterBar: some View {
        let cal = shanghaiCalendar
        let multiYear = availableYears.count > 1

        return VStack(alignment: .leading, spacing: 8) {
            // Row 1: Year Filter Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    yearMonthChip(
                        title: "全部 (\(store.drives.count))",
                        selected: selectedYear == nil && selectedMonth == nil
                    ) {
                        withAnimation(.easeOut(duration: 0.2)) {
                            selectedYear = nil
                            selectedMonth = nil
                        }
                    }

                    ForEach(availableYears, id: \.self) { yr in
                        let count = store.drives.filter { cal.component(.year, from: $0.startDate) == yr }.count
                        let isSelected = (selectedYear == yr && selectedMonth == nil) || (selectedYear == yr && multiYear)
                        yearMonthChip(
                            title: "\(yr)年 (\(count))",
                            selected: isSelected
                        ) {
                            withAnimation(.easeOut(duration: 0.2)) {
                                if selectedYear == yr && selectedMonth == nil {
                                    selectedYear = nil
                                } else {
                                    selectedYear = yr
                                    if let mo = selectedMonth {
                                        let hasMo = store.drives.contains {
                                            cal.component(.year, from: $0.startDate) == yr &&
                                            cal.component(.month, from: $0.startDate) == mo
                                        }
                                        if !hasMo { selectedMonth = nil }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Row 2: Month Filter Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    yearMonthChip(
                        title: selectedYear != nil ? "全年" : "全部月份",
                        selected: selectedMonth == nil,
                        compact: true
                    ) {
                        withAnimation(.easeOut(duration: 0.2)) {
                            selectedMonth = nil
                        }
                    }

                    if let yr = selectedYear {
                        ForEach(availableMonthsInSelectedYear, id: \.self) { mo in
                            let count = store.drives.filter {
                                cal.component(.year, from: $0.startDate) == yr &&
                                cal.component(.month, from: $0.startDate) == mo
                            }.count
                            yearMonthChip(
                                title: "\(mo)月 (\(count))",
                                selected: selectedMonth == mo,
                                compact: true
                            ) {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    selectedMonth = (selectedMonth == mo) ? nil : mo
                                }
                            }
                        }
                    } else if !multiYear, let onlyYear = availableYears.first {
                        ForEach(availableMonthsInSelectedYear, id: \.self) { mo in
                            let count = store.drives.filter {
                                cal.component(.year, from: $0.startDate) == onlyYear &&
                                cal.component(.month, from: $0.startDate) == mo
                            }.count
                            yearMonthChip(
                                title: "\(mo)月 (\(count))",
                                selected: selectedMonth == mo,
                                compact: true
                            ) {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    if selectedMonth == mo {
                                        selectedMonth = nil
                                        selectedYear = nil
                                    } else {
                                        selectedYear = onlyYear
                                        selectedMonth = mo
                                    }
                                }
                            }
                        }
                    } else {
                        ForEach(availableYearMonthPairs) { pair in
                            let count = store.drives.filter {
                                cal.component(.year, from: $0.startDate) == pair.year &&
                                cal.component(.month, from: $0.startDate) == pair.month
                            }.count
                            let shortYr = pair.year % 100
                            let isSel = (selectedYear == pair.year && selectedMonth == pair.month)
                            yearMonthChip(
                                title: String(format: "%02d年%d月 (%d)", shortYr, pair.month, count),
                                selected: isSel,
                                compact: true
                            ) {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    if isSel {
                                        selectedMonth = nil
                                    } else {
                                        selectedYear = pair.year
                                        selectedMonth = pair.month
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func yearMonthChip(title: String, selected: Bool, compact: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: compact ? 11.5 : 12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(selected ? Color.white : TetePalette.textSecondary)
                .padding(.horizontal, compact ? 10 : 12)
                .padding(.vertical, compact ? 5.5 : 7)
                .background(
                    selected ? TetePalette.accent : TetePalette.card,
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .stroke(selected ? Color.clear : TetePalette.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private var periodSummaryCard: some View {
        let totalKm = filteredDrives.map(\.distanceKm).reduce(0, +)
        let totalMin = filteredDrives.map { max(0, $0.durationMin) }.reduce(0, +)
        let trackedInView = filteredDrives.filter { $0.fsdKm != nil }
        let fsdKm = trackedInView.compactMap(\.fsdKm).reduce(0, +)
        let trackedBaseKm = trackedInView.map(\.distanceKm).reduce(0, +)
        let fsdPct: Double? = trackedBaseKm > 0.05 ? min(100.0, max(0.0, (fsdKm / trackedBaseKm) * 100.0)) : nil

        return HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(summaryPeriodTitle)
                    .font(.system(size: 12))
                    .foregroundStyle(TetePalette.textSecondary)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: "%.1f", totalKm))
                        .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(TetePalette.textPrimary)
                    Text("km")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(TetePalette.textSecondary)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 5) {
                Text("共 \(filteredDrives.count) 段 · \(TodayBoardAggregator.formatMinutesChinese(totalMin))")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineLimit(1)

                if let fsdPct {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(String(format: "遥测 FSD %.1f km", fsdKm))
                            .font(.system(size: 14.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.accent)
                        Text(String(format: "(%.1f%%)", fsdPct))
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.accent)
                    }
                } else {
                    Text("按年/月自由切换筛选")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(TetePalette.textTertiary)
                }
            }
        }
        .surfaceCard(padding: 16)
    }

    private var filterBar: some View {
        HStack(spacing: 4) {
            filterSegment(title: "全部 (\(dateFilteredDrives.count))", selected: filterMode == .all) {
                withAnimation(.easeOut(duration: 0.2)) { filterMode = .all }
            }
            if store.fsdActivatedAt != nil {
                filterSegment(title: "开通FSD后 (\(postActivationDrives.count))", selected: filterMode == .postActivation) {
                    withAnimation(.easeOut(duration: 0.2)) { filterMode = .postActivation }
                }
            }
            filterSegment(title: "含单程遥测 (\(trackedDrives.count))", selected: filterMode == .telemetryOnly) {
                withAnimation(.easeOut(duration: 0.2)) { filterMode = .telemetryOnly }
            }
        }
        .padding(4)
        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private var eraLegendStrip: some View {
        let actDate = store.fsdActivatedDateString ?? "启用日"
        let telTime = store.telemetryEnabledDisplayText ?? "开启遥测"
        return VStack(alignment: .leading, spacing: 7) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showEraExplanation.toggle()
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TetePalette.accent)
                    Text("FSD 记录统计口径说明")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(TetePalette.textSecondary)
                    Spacer()
                    Text(showEraExplanation ? "收起" : "展开")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TetePalette.accent)
                    Image(systemName: showEraExplanation ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(TetePalette.accent)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showEraExplanation {
                Text("\(actDate) 前标为「未开通 FSD」不计入占比；\(actDate) 至 \(telTime) 前无官方单程明细，已按车机总表计入总览；\(telTime) 起每段新行程独立计算 FSD%。")
                    .font(.system(size: 11))
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineSpacing(2.5)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func filterSegment(title: String, selected: Bool, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(selected ? TetePalette.textPrimary : TetePalette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    Group {
                        if selected {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(TetePalette.card)
                        }
                    }
                )
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Text(
                store.drives.isEmpty
                    ? "暂无行程数据"
                    : (filterMode == .telemetryOnly && selectedYear == nil && selectedMonth == nil
                        ? "等待开启遥测后的首段新行程"
                        : "该筛选时段暂无行程记录")
            )
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(TetePalette.textPrimary)

            Text(
                store.drives.isEmpty
                    ? "下拉刷新即可从 Grafana 同步历史行程。"
                    : (filterMode == .telemetryOnly && selectedYear == nil && selectedMonth == nil
                        ? "车端 FSD 实时遥测已就绪！从你下一段开车行程结束起，这里将逐段记录每次行程的精确 FSD 里程与占比（历史累计 FSD 里程已在总览页按总表呈现）。"
                        : "当前所选年份/月份或阶段条件下没有匹配的行程。")
            )
            .font(.system(size: 13))
            .foregroundStyle(TetePalette.textSecondary)
            .multilineTextAlignment(.center)
            .lineSpacing(3)

            if !store.drives.isEmpty && hasActiveDateOrStageFilter {
                Button("查看全部行程") {
                    withAnimation(.easeOut(duration: 0.2)) {
                        selectedYear = nil
                        selectedMonth = nil
                        filterMode = .all
                    }
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(TetePalette.accent)
                .padding(.top, 2)
            }
        }
        .padding(26)
        .frame(maxWidth: .infinity)
        .surfaceCard(padding: 16)
        .padding(.top, 6)
    }
}

struct DriveRowCard: View {
    @EnvironmentObject var store: AppStore
    let drive: DriveRecord
    var rendersCardChrome: Bool = true

    private var era: DriveFSDEra {
        drive.fsdEra(activatedAt: store.fsdActivatedAt, telemetryEnabledAt: store.telemetryEnabledAt)
    }

    var body: some View {
        if rendersCardChrome {
            cardContent
                .surfaceCard(padding: 16)
        } else {
            cardContent
        }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center) {
                Text("\(drive.startDate.formatted(.dateTime.month().day().hour().minute())) · \(drive.durationMin) 分钟")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(TetePalette.textSecondary)
                Spacer()
                eraBadge
            }

            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle()
                            .fill(TetePalette.emerald)
                            .frame(width: 6.5, height: 6.5)
                            .offset(y: -1)
                        Text(drive.startAddress)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(TetePalette.textPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle()
                            .fill(era == .telemetryTracked ? TetePalette.accent : (era == .fsdBeforeTelemetry ? TetePalette.emerald : TetePalette.textTertiary))
                            .frame(width: 6.5, height: 6.5)
                            .offset(y: -1)
                        Text(drive.endAddress)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(TetePalette.textPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 4) {
                    if let fsdKm = drive.fsdKm {
                        HStack(alignment: .firstTextBaseline, spacing: 2.5) {
                            Text(String(format: "FSD %.1f", fsdKm))
                                .font(.system(size: 15.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(TetePalette.accent)
                            Text(String(format: "/ %.1f km", drive.distanceKm))
                                .font(.system(size: 12.5, weight: .medium, design: .rounded).monospacedDigit())
                                .foregroundStyle(TetePalette.textSecondary)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(String(format: "%.1f", drive.distanceKm))
                                .font(.system(size: 17.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(TetePalette.textPrimary)
                            Text("km")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(TetePalette.textSecondary)
                        }
                    }

                    if let s = drive.startSoc, let e = drive.endSoc {
                        Text("\(s)% → \(e)%")
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(TetePalette.textTertiary)
                    }
                }
            }

            if let pct = drive.fsdPercentage {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(TetePalette.subtle)
                        Capsule()
                            .fill(TetePalette.accent)
                            .frame(width: geo.size.width * CGFloat(min(100, max(0, pct))) / 100.0)
                    }
                }
                .frame(height: 4.5)
            }
        }
    }

    @ViewBuilder
    private var eraBadge: some View {
        if let pct = drive.fsdPercentage {
            Text(String(format: "FSD %.1f%%", pct))
                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                .padding(.horizontal, 9.5)
                .padding(.vertical, 3.5)
                .background(TetePalette.accentSoft, in: Capsule())
                .foregroundStyle(TetePalette.accent)
        } else if era == .preFSD {
            Text("未开通 FSD")
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(TetePalette.subtle, in: Capsule())
                .foregroundStyle(TetePalette.textTertiary)
        } else if era == .postTelemetryPendingThreshold {
            Text("短途待累计 · 计入总表")
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(TetePalette.accentSoft, in: Capsule())
                .foregroundStyle(TetePalette.accent)
        } else {
            Text("未开遥测 · 计入总表")
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(TetePalette.emerald.opacity(0.13), in: Capsule())
                .foregroundStyle(TetePalette.emerald)
        }
    }
}
