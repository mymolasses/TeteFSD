import SwiftUI
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

struct ChargesTabView: View {
    @EnvironmentObject var store: AppStore
    @State private var editingChargeForCost: ChargeRecord?

    private var totalEnergyKwh: Double {
        store.charges.map(\.energyAddedKwh).reduce(0, +)
    }

    private var resolvedTotalCost: Double? {
        var sum = 0.0
        var hasAny = false
        for chg in store.charges {
            if let c = store.resolvedCost(for: chg) {
                sum += c.totalCost
                hasAny = true
            }
        }
        return hasAny ? sum : nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    summaryCard
                    LazyVStack(spacing: 12) {
                        ForEach(store.charges) { chg in
                            NavigationLink {
                                ChargeDetailView(charge: chg)
                            } label: {
                                chargeCard(chg)
                            }
                            .buttonStyle(PressableScaleStyle())
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(TetePalette.canvas.ignoresSafeArea())
            .navigationTitle("充电记录")
            .sheet(item: $editingChargeForCost) { target in
                ChargeCostEditorSheet(charge: target)
            }
            .refreshable {
                await store.refreshAll()
            }
        }
    }

    private var summaryCard: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text("累计补充能量")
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

            VStack(alignment: .trailing, spacing: 6) {
                Text(store.defaultChargeUnitPrice != nil ? "累计费用 · \(store.charges.count) 次" : "累计费用（可在设置配默认单价）")
                    .font(.system(size: 11.5))
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineLimit(1)
                if let totalCost = resolvedTotalCost {
                    Text(String(format: "¥%.2f", totalCost))
                        .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(TetePalette.textPrimary)
                } else {
                    Text("\(store.charges.count) 次 · ¥--")
                        .font(.system(size: 19, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(TetePalette.textPrimary)
                }
            }
        }
        .surfaceCard(padding: 18)
    }

    private func chargeCard(_ chg: ChargeRecord) -> some View {
        let costInfo = store.resolvedCost(for: chg)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 8) {
                Text(chg.address)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TetePalette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(String(format: "+%.2f kWh", chg.energyAddedKwh))
                    .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(TetePalette.emerald)
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(TetePalette.textTertiary)
            }

            HStack(alignment: .center, spacing: 8) {
                Text(formatChargeTimeRange(chg))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .layoutPriority(2)

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    Text("\(chg.startSoc)%→\(chg.endSoc)%")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)

                    // Directly tappable cost pill: opens 2-way unit-price / total-cost editor sheet!
                    Button {
                        #if os(iOS)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        #endif
                        editingChargeForCost = chg
                    } label: {
                        HStack(spacing: 3) {
                            Text(costInfo.map { String(format: "¥%.2f", $0.totalCost) } ?? "¥--")
                                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(
                            costInfo?.source == .customOverride
                                ? Color.orange
                                : (costInfo != nil ? TetePalette.accent : TetePalette.textSecondary)
                        )
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 2.5)
                        .background(
                            (costInfo?.source == .customOverride
                                ? Color.orange.opacity(0.14)
                                : (costInfo != nil ? TetePalette.accentSoft : TetePalette.subtle)),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .contentShape(Rectangle())
        .surfaceCard(padding: 16)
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
