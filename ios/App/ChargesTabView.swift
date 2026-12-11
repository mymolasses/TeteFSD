import SwiftUI
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

struct ChargesTabView: View {
    @EnvironmentObject var store: AppStore

    private var totalEnergyKwh: Double {
        store.charges.map(\.energyAddedKwh).reduce(0, +)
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
            .refreshable {
                await store.refreshAll()
            }
        }
    }

    private var summaryCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Text("累计补充能量")
                    .font(.system(size: 12))
                    .foregroundStyle(TetePalette.textSecondary)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: "%.1f", totalEnergyKwh))
                        .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(TetePalette.emerald)
                    Text("kWh")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TetePalette.emerald)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Text("记录次数")
                    .font(.system(size: 12))
                    .foregroundStyle(TetePalette.textSecondary)
                Text("\(store.charges.count) 次")
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
                    .foregroundStyle(TetePalette.textPrimary)
            }
        }
        .surfaceCard(padding: 20)
    }

    private func chargeCard(_ chg: ChargeRecord) -> some View {
        VStack(alignment: .leading, spacing: 9) {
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
                    .layoutPriority(2)

                Spacer(minLength: 6)

                HStack(spacing: 6) {
                    if let addedKm = chg.addedRangeKm, addedKm >= 1 {
                        Text(String(format: "+%.0f km", addedKm))
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(TetePalette.emerald.opacity(0.14), in: Capsule())
                            .foregroundStyle(TetePalette.emerald)
                    }
                    Text("\(chg.startSoc)% → \(chg.endSoc)%")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)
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
