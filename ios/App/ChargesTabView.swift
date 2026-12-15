import SwiftUI
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

struct ChargesTabView: View {
    @EnvironmentObject var store: AppStore
    @State private var editingChargeForCost: ChargeRecord?
    @State private var showTariffSettingsSheet = false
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
        let years = Set(store.charges.map { cal.component(.year, from: $0.startDate) })
        return years.sorted(by: >)
    }

    private var availableMonthsInSelectedYear: [Int] {
        let cal = shanghaiCalendar
        let targetYear = selectedYear ?? availableYears.first
        guard let yr = targetYear else { return [] }
        let months = Set(
            store.charges
                .filter { cal.component(.year, from: $0.startDate) == yr }
                .map { cal.component(.month, from: $0.startDate) }
        )
        return months.sorted(by: >)
    }

    private var availableYearMonthPairs: [YearMonthPair] {
        let cal = shanghaiCalendar
        var seen = Set<YearMonthPair>()
        var ordered: [YearMonthPair] = []
        for chg in store.charges {
            let p = YearMonthPair(
                year: cal.component(.year, from: chg.startDate),
                month: cal.component(.month, from: chg.startDate)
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

    private var filteredCharges: [ChargeRecord] {
        let cal = shanghaiCalendar
        return store.charges.filter { chg in
            if let yr = selectedYear, cal.component(.year, from: chg.startDate) != yr {
                return false
            }
            if let mo = selectedMonth, cal.component(.month, from: chg.startDate) != mo {
                return false
            }
            return true
        }
    }

    private var totalEnergyKwh: Double {
        filteredCharges.map(\.energyAddedKwh).reduce(0, +)
    }

    private var resolvedTotalCost: Double? {
        var sum = 0.0
        var hasAny = false
        for chg in filteredCharges {
            if let c = store.resolvedCost(for: chg) {
                sum += c.totalCost
                hasAny = true
            }
        }
        return hasAny ? sum : nil
    }

    private var summaryPeriodTitle: String {
        if let yr = selectedYear, let mo = selectedMonth {
            return "\(yr)年\(mo)月 补充能量"
        } else if let yr = selectedYear {
            return "\(yr)年全年 补充能量"
        } else if let mo = selectedMonth {
            return "\(mo)月 补充能量"
        }
        return "累计补充能量"
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                ScrollView {
                    VStack(spacing: 14) {
                        UnifiedTabHeaderRow(title: "充电记录") {
                            EmptyView()
                        } trailing: {
                            Button {
                                #if os(iOS)
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                #endif
                                showTariffSettingsSheet = true
                            } label: {
                                UnifiedHeaderCapsuleLabel(icon: "yensign.circle.fill", title: "电价设置")
                            }
                            .buttonStyle(PressableScaleStyle())
                        }

                        if !store.charges.isEmpty {
                            yearMonthFilterBar
                        }
                        summaryCard
                        if filteredCharges.isEmpty {
                            VStack(spacing: 8) {
                                Text("该时段暂无充电记录")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(TetePalette.textPrimary)
                                Button("查看全部记录") {
                                    withAnimation(.easeOut(duration: 0.2)) {
                                        selectedYear = nil
                                        selectedMonth = nil
                                    }
                                }
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(TetePalette.accent)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(24)
                            .surfaceCard(padding: 16)
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(filteredCharges) { chg in
                                    NavigationLink {
                                        ChargeDetailView(charge: chg)
                                    } label: {
                                        chargeCard(chg)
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

                PinnedCollapsedTabBar(title: "充电记录", scrolledDistance: scrolledDistance) {
                    Button {
                        #if os(iOS)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        #endif
                        showTariffSettingsSheet = true
                    } label: {
                        UnifiedHeaderCapsuleLabel(icon: "yensign.circle.fill", title: "电价设置", compact: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $editingChargeForCost) { target in
                ChargeCostEditorSheet(charge: target)
            }
            .sheet(isPresented: $showTariffSettingsSheet) {
                ChargingPriceSettingsSheet()
            }
        }
    }

    private var yearMonthFilterBar: some View {
        let cal = shanghaiCalendar
        let multiYear = availableYears.count > 1

        return VStack(alignment: .leading, spacing: 8) {
            // Row 1: Year Filter Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    filterChip(
                        title: "全部 (\(store.charges.count))",
                        selected: selectedYear == nil && selectedMonth == nil
                    ) {
                        withAnimation(.easeOut(duration: 0.2)) {
                            selectedYear = nil
                            selectedMonth = nil
                        }
                    }

                    ForEach(availableYears, id: \.self) { yr in
                        let count = store.charges.filter { cal.component(.year, from: $0.startDate) == yr }.count
                        let isSelected = (selectedYear == yr && selectedMonth == nil) || (selectedYear == yr && multiYear)
                        filterChip(
                            title: "\(yr)年 (\(count))",
                            selected: isSelected
                        ) {
                            withAnimation(.easeOut(duration: 0.2)) {
                                if selectedYear == yr && selectedMonth == nil {
                                    selectedYear = nil
                                } else {
                                    selectedYear = yr
                                    if let mo = selectedMonth {
                                        let hasMo = store.charges.contains {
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

            // Row 2: Month Filter Pills (works in 1 tap whether a year is selected or across all years!)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    filterChip(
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
                            let count = store.charges.filter {
                                cal.component(.year, from: $0.startDate) == yr &&
                                cal.component(.month, from: $0.startDate) == mo
                            }.count
                            filterChip(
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
                            let count = store.charges.filter {
                                cal.component(.year, from: $0.startDate) == onlyYear &&
                                cal.component(.month, from: $0.startDate) == mo
                            }.count
                            filterChip(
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
                            let count = store.charges.filter {
                                cal.component(.year, from: $0.startDate) == pair.year &&
                                cal.component(.month, from: $0.startDate) == pair.month
                            }.count
                            let shortYr = pair.year % 100
                            let isSel = (selectedYear == pair.year && selectedMonth == pair.month)
                            filterChip(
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

    private func filterChip(title: String, selected: Bool, compact: Bool = false, action: @escaping () -> Void) -> some View {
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

    private var summaryCard: some View {
        let avgUnitPrice: Double? = {
            guard let cost = resolvedTotalCost, totalEnergyKwh > 0.01 else { return nil }
            return cost / totalEnergyKwh
        }()

        // Tier breakdown for the active filter window
        var homeCount = 0; var homeCost = 0.0
        var fastCount = 0; var fastCost = 0.0
        var superCount = 0; var superCost = 0.0
        for chg in filteredCharges {
            let resolved = store.resolvedCost(for: chg)
            let tier = resolved?.chargerTier ?? chg.detectedChargerTier
            let c = resolved?.totalCost ?? 0
            switch tier {
            case .homeAC: homeCount += 1; homeCost += c
            case .fastDC: fastCount += 1; fastCost += c
            case .supercharger: superCount += 1; superCost += c
            }
        }

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(summaryPeriodTitle)
                        .font(.system(size: 12))
                        .foregroundStyle(TetePalette.textSecondary)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(String(format: "%.1f", totalEnergyKwh))
                            .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.emerald)
                        Text("kWh")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TetePalette.emerald)
                    }
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 5) {
                    if let avg = avgUnitPrice {
                        Text(String(format: "共 %d 次 · 均 ¥%.2f/度", filteredCharges.count, avg))
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(TetePalette.textSecondary)
                            .lineLimit(1)
                    } else {
                        Text("累计费用 · \(filteredCharges.count) 次")
                            .font(.system(size: 11.5))
                            .foregroundStyle(TetePalette.textSecondary)
                            .lineLimit(1)
                    }
                    if let totalCost = resolvedTotalCost {
                        Text(String(format: "¥%.2f", totalCost))
                            .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.price)
                    } else {
                        Text("\(filteredCharges.count) 次 · ¥--")
                            .font(.system(size: 19, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.textPrimary)
                    }
                }
            }

            if !filteredCharges.isEmpty && resolvedTotalCost != nil {
                FlowHStackLayout(hSpacing: 8, vSpacing: 6) {
                    if homeCount > 0 {
                        tierSummaryPill(
                            label: "家充 \(homeCount)次",
                            costText: String(format: "¥%.1f", homeCost),
                            tint: TetePalette.emerald
                        )
                    }
                    if fastCount > 0 {
                        tierSummaryPill(
                            label: "快充 \(fastCount)次",
                            costText: String(format: "¥%.1f", fastCost),
                            tint: TetePalette.accent
                        )
                    }
                    if superCount > 0 {
                        tierSummaryPill(
                            label: "超充 \(superCount)次",
                            costText: String(format: "¥%.1f", superCost),
                            tint: Color.red
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .surfaceCard(padding: 18)
    }

    private func tierSummaryPill(label: String, costText: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(tint).frame(width: 5.5, height: 5.5)
            Text("\(label) · \(costText)")
                .font(.system(size: 10.8, weight: .semibold).monospacedDigit())
                .foregroundStyle(TetePalette.textSecondary)
        }
        .padding(.horizontal, 8.5)
        .padding(.vertical, 4)
        .background(TetePalette.subtle, in: Capsule())
    }

    private func tierTint(for tier: ChargerTier) -> Color {
        switch tier {
        case .homeAC: return TetePalette.emerald
        case .fastDC: return TetePalette.accent
        case .supercharger: return Color.red
        }
    }

    private func chargeCard(_ chg: ChargeRecord) -> some View {
        let costInfo = store.resolvedCost(for: chg)
        let tier = costInfo?.chargerTier ?? chg.detectedChargerTier
        let badgeLabel: String = {
            if let info = costInfo, info.source == .homeTimeOfUse {
                return info.rateDetailLabel
            }
            return tier.shortTitle
        }()
        let tColor = tierTint(for: tier)

        let durationCaption: String = {
            let mins = max(0, chg.durationMin)
            guard mins > 0 else { return "" }
            if mins < 60 { return "\(mins)分钟" }
            let h = mins / 60
            let m = mins % 60
            return m > 0 ? "\(h)h\(m)m" : "\(h)小时"
        }()

        return VStack(alignment: .leading, spacing: 10) {
            // Tier 1: Matches DriveRowCard 1:1 — Left [起止充电时间] <-> Right [桩型分时彩色胶囊] (no awkward unit price in top-right!)
            HStack(alignment: .center, spacing: 8) {
                Text(formatChargeTimeRange(chg))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer(minLength: 6)

                Text(badgeLabel)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(tColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(tColor.opacity(0.14), in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)
            }

            // Tier 2: Left [1~2行详细地址 + SOC变化/时长/单价辅助信息] <-> Right [紧凑成对 +kWh > 与 ¥金额+居中编辑圆标]
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(chg.address)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(alignment: .center, spacing: 5) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(tColor)
                        Text("\(chg.startSoc)% → \(chg.endSoc)%")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(TetePalette.textSecondary)
                        if !durationCaption.isEmpty {
                            Text("· \(durationCaption)")
                                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(TetePalette.textTertiary)
                        }
                        if let costInfo {
                            Text(String(format: "· ¥%.2f/度", costInfo.unitPricePerKwh))
                                .font(.system(size: 11.2, weight: .medium).monospacedDigit())
                                .foregroundStyle(TetePalette.textTertiary)
                                .lineLimit(1)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 4.5) {
                    HStack(alignment: .center, spacing: 4) {
                        Text(String(format: "+%.2f kWh", chg.energyAddedKwh))
                            .font(.system(size: 16.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.emerald)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(TetePalette.textTertiary)
                    }

                    Button {
                        #if os(iOS)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        #endif
                        editingChargeForCost = chg
                    } label: {
                        HStack(alignment: .center, spacing: 5) {
                            Text(costInfo.map { String(format: "¥%.2f", $0.totalCost) } ?? "¥--")
                                .font(.system(size: 16.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(costInfo != nil ? TetePalette.price : TetePalette.textSecondary)

                            ZStack {
                                Circle()
                                    .fill(costInfo != nil ? TetePalette.priceSoft : TetePalette.subtle)
                                    .frame(width: 18, height: 18)
                                Image(systemName: "pencil")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(costInfo != nil ? TetePalette.price : TetePalette.textTertiary)
                            }
                        }
                        .padding(.vertical, 1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .contentShape(Rectangle())
        .surfaceCard(padding: 15)
    }

    private func formatChargeTimeRange(_ chg: ChargeRecord) -> String {
        let cal = Calendar.current
        let startFmt = DateFormatter()
        startFmt.locale = Locale(identifier: "zh_CN")
        startFmt.dateFormat = "yyyy/MM/dd HH:mm"
        let startStr = startFmt.string(from: chg.startDate)

        let resolvedEnd: Date? = chg.endDate ?? (chg.durationMin > 0 ? chg.startDate.addingTimeInterval(Double(chg.durationMin) * 60.0) : nil)
        guard let end = resolvedEnd else {
            return "\(startStr) ~ 充电中"
        }

        let endFmt = DateFormatter()
        endFmt.locale = Locale(identifier: "zh_CN")
        if cal.isDate(chg.startDate, inSameDayAs: end) {
            endFmt.dateFormat = "HH:mm"
        } else if cal.component(.year, from: chg.startDate) == cal.component(.year, from: end) {
            endFmt.dateFormat = "MM/dd HH:mm"
        } else {
            endFmt.dateFormat = "yyyy/MM/dd HH:mm"
        }
        return "\(startStr) - \(endFmt.string(from: end))"
    }
}
