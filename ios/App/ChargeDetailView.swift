import SwiftUI
import MapKit
import Charts
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

struct ChargeDetailView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    let charge: ChargeRecord

    @State private var curve: [ChargeCurvePoint] = []
    @State private var isLoadingCurve = true
    @State private var selectedCurveTab: Int = 0 // 0: Power+SOC, 1: Power kW, 2: Voltage V / Current A

    private var peakPowerKw: Double {
        let m = curve.map(\.powerKw).max() ?? 0
        if m > 0.1 { return m }
        let hrs = Double(max(1, charge.durationMin)) / 60.0
        return charge.energyAddedKwh / hrs
    }

    private var avgPowerKw: Double {
        let hrs = Double(max(1, charge.durationMin)) / 60.0
        return charge.energyAddedKwh / hrs
    }

    private var maxVoltageV: Int {
        curve.map(\.voltageV).max() ?? 0
    }

    private var maxCurrentA: Int {
        curve.map(\.currentA).max() ?? 0
    }

    private var isFastCharger: Bool {
        if peakPowerKw >= 22.0 { return true }
        return curve.contains { ($0.fastChargerType?.isEmpty == false) && $0.fastChargerType != "<invalid>" }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let lat = charge.latitude, let lon = charge.longitude {
                    stationMapCard(lat: lat, lon: lon)
                }
                heroEnergyCard
                metricsBentoCard
                if !curve.isEmpty {
                    chargingCurveCard
                } else if isLoadingCurve {
                    ProgressView("正在加载充电功率与电压曲线...")
                        .font(.system(size: 13))
                        .padding(24)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(TetePalette.canvas.ignoresSafeArea())
        .navigationTitle("充电详情")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            isLoadingCurve = true
            curve = (try? await store.grafana.fetchChargeCurve(config: store.config, chargeID: charge.id)) ?? []
            isLoadingCurve = false
        }
    }

    private func stationMapCard(lat: Double, lon: Double) -> some View {
        let gcj = CoordinateTransform.wgs84ToGCJ02(latitude: lat, longitude: lon)
        let coord = CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: isFastCharger ? "bolt.circle.fill" : "powerplug.fill")
                    .foregroundStyle(TetePalette.emerald)
                Text(charge.address)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TetePalette.textPrimary)
                    .lineLimit(1)
                Spacer()
                Text(isFastCharger ? "直流超充/快充" : "交流慢充")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(TetePalette.emerald)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(TetePalette.emerald.opacity(0.14), in: Capsule())
            }
            #if os(iOS)
            SinglePinMapView(coordinate: coord, title: charge.address, isDark: colorScheme == .dark)
                .frame(height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            #endif
        }
        .surfaceCard(padding: 16)
    }

    private var heroEnergyCard: some View {
        let startFrac = CGFloat(min(100, max(0, charge.startSoc))) / 100.0
        let endFrac = CGFloat(min(100, max(charge.startSoc, charge.endSoc))) / 100.0
        let timeSpanText: String = {
            let s = charge.startDate.formatted(.dateTime.year().month().day().hour().minute())
            if let end = charge.endDate {
                return "\(s) → \(end.formatted(.dateTime.hour().minute()))"
            }
            return s
        }()

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(timeSpanText)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(TetePalette.textSecondary)
                Spacer()
                if let eff = charge.chargingEfficiencyPct {
                    Text(String(format: "充电效率 %.1f%%", eff))
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(TetePalette.emerald)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(TetePalette.emerald.opacity(0.14), in: Capsule())
                }
            }

            HStack(alignment: .bottom) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(String(format: "+%.2f", charge.energyAddedKwh))
                        .font(.system(size: 38, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(TetePalette.emerald)
                    Text("kWh")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(TetePalette.emerald)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("\(charge.startSoc)% → \(charge.endSoc)%")
                        .font(.system(size: 17, weight: .bold).monospacedDigit())
                        .foregroundStyle(TetePalette.textPrimary)
                    if let addedKm = charge.addedRangeKm {
                        Text(String(format: "补充续航 +%.0f km", addedKm))
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(TetePalette.subtle)
                    Capsule()
                        .fill(TetePalette.textTertiary.opacity(0.32))
                        .frame(width: geo.size.width * startFrac)
                    Capsule()
                        .fill(TetePalette.emerald)
                        .frame(width: max(6, geo.size.width * (endFrac - startFrac)))
                        .offset(x: geo.size.width * startFrac)
                }
            }
            .frame(height: 9)
        }
        .surfaceCard(padding: 18)
    }

    private struct ChargeBentoItem: Identifiable {
        let id: Int
        let icon: String
        let tint: Color
        let label: String
        let value: String
    }

    private var metricsBentoCard: some View {
        let rangeText: String = {
            if let s = charge.startRatedRangeKm, let e = charge.endRatedRangeKm {
                return String(format: "%.0f → %.0f km", s, e)
            }
            return "--"
        }()
        let usedText = charge.energyUsedKwh.map { String(format: "%.2f kWh", $0) } ?? "--"
        let tempText = charge.outsideTempAvg.map { String(format: "%.1f°C", $0) } ?? "--"
        let voltText = maxVoltageV > 0 ? "\(maxVoltageV) V" : "--"
        let currText = maxCurrentA > 0 ? "\(maxCurrentA) A" : "--"
        let costText = charge.cost.map { String(format: "¥%.2f", $0) } ?? "--"
        let cells: [ChargeBentoItem] = [
            ChargeBentoItem(id: 0, icon: "clock.fill", tint: TetePalette.accent, label: "充电时长", value: "\(charge.durationMin) 分钟"),
            ChargeBentoItem(id: 1, icon: "bolt.fill", tint: TetePalette.emerald, label: "峰值功率", value: String(format: "%.1f kW", peakPowerKw)),
            ChargeBentoItem(id: 2, icon: "gauge.with.dots.needle.50percent", tint: TetePalette.emerald, label: "平均功率", value: String(format: "%.1f kW", avgPowerKw)),
            ChargeBentoItem(id: 3, icon: "poweroutlet.type.c.fill", tint: Color.orange, label: "桩端耗电", value: usedText),
            ChargeBentoItem(id: 4, icon: "waveform.path.ecg", tint: Color.purple, label: "最高电压", value: voltText),
            ChargeBentoItem(id: 5, icon: "alternatingcurrent", tint: TetePalette.accent, label: "最大电流", value: currText),
            ChargeBentoItem(id: 6, icon: "road.lanes", tint: TetePalette.emerald, label: "表显续航", value: rangeText),
            ChargeBentoItem(id: 7, icon: "thermometer.medium", tint: Color.cyan, label: "环境温度", value: tempText),
            ChargeBentoItem(id: 8, icon: "yensign.circle.fill", tint: Color.orange, label: "记录费用", value: costText)
        ]

        return VStack(alignment: .leading, spacing: 12) {
            Text("充电数据明细")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TetePalette.textPrimary)

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                spacing: 8
            ) {
                ForEach(cells) { item in
                    bentoStatCell(icon: item.icon, tint: item.tint, label: item.label, value: item.value)
                }
            }
        }
        .surfaceCard(padding: 16)
    }

    private func bentoStatCell(icon: String, tint: Color, label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                .foregroundStyle(TetePalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var chargingCurveCard: some View {
        let maxP = max(1.0, curve.map(\.powerKw).max() ?? 10.0)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("充电过程曲线")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TetePalette.textPrimary)
                Spacer()
                HStack(spacing: 4) {
                    curveModeChip(title: "功率+电量", tag: 0)
                    curveModeChip(title: "功率 kW", tag: 1)
                    curveModeChip(title: "电压/电流", tag: 2)
                }
            }

            if selectedCurveTab == 0 {
                HStack(spacing: 12) {
                    legendDot(color: TetePalette.emerald, text: "功率 (峰值 \(String(format: "%.0f", maxP)) kW)")
                    legendDot(color: TetePalette.accent, text: "电量 SOC (%)")
                }
                Chart {
                    ForEach(curve) { pt in
                        let normP: Double = (pt.powerKw / maxP) * 100.0
                        let normSoc: Double = Double(pt.batteryLevel)
                        LineMark(
                            x: .value("时间", pt.date),
                            y: .value("归一化", normP),
                            series: .value("指标", "功率")
                        )
                        .foregroundStyle(TetePalette.emerald)
                        AreaMark(
                            x: .value("时间", pt.date),
                            y: .value("归一化", normP),
                            series: .value("指标", "功率面")
                        )
                        .foregroundStyle(
                            LinearGradient(colors: [TetePalette.emerald.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom)
                        )
                        LineMark(
                            x: .value("时间", pt.date),
                            y: .value("归一化", normSoc),
                            series: .value("指标", "SOC")
                        )
                        .foregroundStyle(TetePalette.accent)
                    }
                }
                .chartYScale(domain: 0...105)
                .frame(height: 175)
            } else if selectedCurveTab == 1 {
                Chart(curve) { pt in
                    LineMark(x: .value("时间", pt.date), y: .value("功率 kW", pt.powerKw))
                        .foregroundStyle(TetePalette.emerald)
                    AreaMark(x: .value("时间", pt.date), y: .value("功率 kW", pt.powerKw))
                        .foregroundStyle(
                            LinearGradient(colors: [TetePalette.emerald.opacity(0.24), .clear], startPoint: .top, endPoint: .bottom)
                        )
                }
                .frame(height: 175)
            } else {
                HStack(spacing: 12) {
                    legendDot(color: Color.purple, text: "电压 (V)")
                    legendDot(color: Color.orange, text: "电流 (A)")
                }
                Chart {
                    ForEach(curve) { pt in
                        LineMark(
                            x: .value("时间", pt.date),
                            y: .value("数值", pt.voltageV),
                            series: .value("电气", "电压")
                        )
                        .foregroundStyle(Color.purple)
                        LineMark(
                            x: .value("时间", pt.date),
                            y: .value("数值", pt.currentA),
                            series: .value("电气", "电流")
                        )
                        .foregroundStyle(Color.orange)
                    }
                }
                .frame(height: 175)
            }
        }
        .surfaceCard(padding: 18)
    }

    private func curveModeChip(title: String, tag: Int) -> some View {
        let selected = (selectedCurveTab == tag)
        return Button {
            selectedCurveTab = tag
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(selected ? Color.white : TetePalette.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(selected ? TetePalette.accent : TetePalette.subtle, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func legendDot(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(TetePalette.textSecondary)
        }
    }
}
