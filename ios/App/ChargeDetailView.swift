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
    @State private var showCostEditor = false

    private var peakPowerKw: Double {
        let m = max(charge.maxPowerKw ?? 0, curve.map(\.powerKw).max() ?? 0)
        if m > 0.1 { return m }
        let hrs = Double(max(1, charge.durationMin)) / 60.0
        return charge.energyAddedKwh / hrs
    }

    private var resolvedTier: ChargerTier {
        if peakPowerKw >= 110.0 { return .supercharger }
        if charge.detectedChargerTier != .homeAC { return charge.detectedChargerTier }
        if peakPowerKw >= 22.0 { return .fastDC }
        if curve.contains(where: {
            guard let t = $0.fastChargerType?.lowercased(), !t.isEmpty, t != "<invalid>" else { return false }
            return !t.contains("ac")
        }) {
            return .fastDC
        }
        return .homeAC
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
        resolvedTier != .homeAC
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
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    #if os(iOS)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    #endif
                    showCostEditor = true
                } label: {
                    let resolved = store.resolvedCost(for: charge)
                    HStack(spacing: 4) {
                        Image(systemName: "yensign.circle.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(resolved.map { String(format: "¥%.2f", $0.totalCost) } ?? "编辑费用")
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    }
                    .foregroundStyle(TetePalette.price)
                }
            }
        }
        .sheet(isPresented: $showCostEditor) {
            ChargeCostEditorSheet(charge: charge)
        }
        .task {
            isLoadingCurve = true
            curve = (try? await store.grafana.fetchChargeCurve(config: store.config, chargeID: charge.id)) ?? []
            isLoadingCurve = false
        }
    }

    private func stationMapCard(lat: Double, lon: Double) -> some View {
        let gcj = CoordinateTransform.wgs84ToGCJ02(latitude: lat, longitude: lon)
        let coord = CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude)
        let tier = resolvedTier
        let tierColor: Color = (tier == .supercharger) ? .red : (tier == .fastDC ? TetePalette.accent : TetePalette.emerald)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: isFastCharger ? "bolt.circle.fill" : "powerplug.fill")
                    .foregroundStyle(tierColor)
                    .padding(.top, 2)
                Text(charge.address)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TetePalette.textPrimary)
                    .lineLimit(2)
                Spacer(minLength: 6)
                Text(tier.fullTitle)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tierColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(tierColor.opacity(0.14), in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)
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
        var subtitle: String? = nil
        var isEditableCost: Bool = false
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
        let costInfo = store.resolvedCost(for: charge)
        let costText = costInfo.map { String(format: "¥%.2f", $0.totalCost) } ?? "点击设置"
        let costSub = costInfo.map { String(format: "¥%.2f/度 · %@", $0.unitPricePerKwh, $0.rateDetailLabel) } ?? "未配置单价"

        let cells: [ChargeBentoItem] = [
            ChargeBentoItem(id: 0, icon: "clock.fill", tint: TetePalette.accent, label: "充电时长", value: "\(charge.durationMin) 分钟"),
            ChargeBentoItem(id: 1, icon: "bolt.fill", tint: TetePalette.emerald, label: "峰值功率", value: String(format: "%.1f kW", peakPowerKw)),
            ChargeBentoItem(id: 2, icon: "gauge.with.dots.needle.50percent", tint: TetePalette.emerald, label: "平均功率", value: String(format: "%.1f kW", avgPowerKw)),
            ChargeBentoItem(id: 3, icon: "poweroutlet.type.c.fill", tint: Color.orange, label: "桩端耗电", value: usedText),
            ChargeBentoItem(id: 4, icon: "waveform.path.ecg", tint: Color.purple, label: "最高电压", value: voltText),
            ChargeBentoItem(id: 5, icon: "alternatingcurrent", tint: TetePalette.accent, label: "最大电流", value: currText),
            ChargeBentoItem(id: 6, icon: "road.lanes", tint: TetePalette.emerald, label: "表显续航", value: rangeText),
            ChargeBentoItem(id: 7, icon: "thermometer.medium", tint: Color.cyan, label: "环境温度", value: tempText),
            ChargeBentoItem(id: 8, icon: "yensign.circle.fill", tint: TetePalette.price, label: "充电费用", value: costText, subtitle: costSub, isEditableCost: true)
        ]

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("充电数据明细")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TetePalette.textPrimary)
                Spacer()
                Button {
                    #if os(iOS)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    #endif
                    showCostEditor = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 11, weight: .semibold))
                        Text("点击费用可改单价/总价")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(TetePalette.price)
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                spacing: 8
            ) {
                ForEach(cells) { item in
                    if item.isEditableCost {
                        Button {
                            #if os(iOS)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            #endif
                            showCostEditor = true
                        } label: {
                            bentoStatCell(
                                icon: item.icon,
                                tint: item.tint,
                                label: item.label,
                                value: item.value,
                                subtitle: item.subtitle,
                                isEditable: true
                            )
                        }
                        .buttonStyle(PressableScaleStyle())
                    } else {
                        bentoStatCell(icon: item.icon, tint: item.tint, label: item.label, value: item.value)
                    }
                }
            }
        }
        .surfaceCard(padding: 16)
    }

    private func bentoStatCell(
        icon: String,
        tint: Color,
        label: String,
        value: String,
        subtitle: String? = nil,
        isEditable: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineLimit(1)
                if isEditable {
                    Spacer(minLength: 2)
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(tint)
                }
            }
            Text(value)
                .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                .foregroundStyle(isEditable ? tint : TetePalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 9.2, weight: .medium).monospacedDigit())
                    .foregroundStyle(TetePalette.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            isEditable ? tint.opacity(0.10) : TetePalette.subtle,
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay(
            Group {
                if isEditable {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(tint.opacity(0.35), lineWidth: 1)
                }
            }
        )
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

/// Interactive 2-Way Charging Cost & Unit-Price Editor Sheet (edit unit price -> auto-calculates total cost; edit total cost -> auto-calculates unit price!)
struct ChargeCostEditorSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let charge: ChargeRecord

    @State private var unitPriceText: String = ""
    @State private var totalCostText: String = ""
    @State private var alsoSetAsDefaultPrice: Bool = false
    @State private var didBootstrap = false

    private var billableKwh: Double {
        charge.billableEnergyKwh(basis: store.chargeBillingBasis)
    }

    private var unitPriceBinding: Binding<String> {
        Binding(
            get: { unitPriceText },
            set: { newVal in
                unitPriceText = newVal
                if let unit = ChargePricingResolver.parseDecimalInput(newVal) {
                    let total = ChargePricingResolver.computeTotalCost(unitPrice: unit, energyKwh: billableKwh)
                    totalCostText = String(format: "%.2f", total)
                } else if newVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    totalCostText = ""
                }
            }
        )
    }

    private var totalCostBinding: Binding<String> {
        Binding(
            get: { totalCostText },
            set: { newVal in
                totalCostText = newVal
                if let total = ChargePricingResolver.parseDecimalInput(newVal), billableKwh > 0.0001 {
                    let unit = ChargePricingResolver.computeUnitPrice(totalCost: total, energyKwh: billableKwh)
                    unitPriceText = ChargePricingResolver.formatUnitPriceInput(unit)
                } else if newVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    unitPriceText = ""
                }
            }
        )
    }

    private let unitPresets: [(label: String, value: String)] = [
        ("谷段 0.43", "0.43"),
        ("平段 0.58", "0.58"),
        ("峰段 0.68", "0.68"),
        ("尖段 0.78", "0.78"),
        ("快充 1.00", "1.00"),
        ("超充 1.50", "1.50")
    ]

    private var autoResolvedWithoutOverride: ResolvedChargeCost? {
        ChargePricingResolver.resolve(
            for: charge,
            overrides: [:],
            defaultUnitPrice: store.defaultChargeUnitPrice,
            billingBasis: store.chargeBillingBasis,
            tariffSchedule: store.chargeTariffSchedule
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 1. Charge Record Summary Banner + Automatic TOU / Tier Pricing Explanation
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 8) {
                            Text(charge.address.isEmpty ? "充电记录" : charge.address)
                                .font(.system(size: 14.5, weight: .bold))
                                .foregroundStyle(TetePalette.textPrimary)
                                .lineLimit(2)
                            Spacer(minLength: 6)
                            Text("\(charge.startSoc)% → \(charge.endSoc)%")
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(TetePalette.emerald)
                                .fixedSize(horizontal: true, vertical: false)
                        }

                        HStack {
                            Text(charge.startDate.formatted(.dateTime.year().month().day().hour().minute()))
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(TetePalette.textSecondary)
                            Spacer()
                            Text(String(format: "计费电量 %.2f kWh（%@）", billableKwh, store.chargeBillingBasis.shortTitle))
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(TetePalette.accent)
                        }

                        if let autoInfo = autoResolvedWithoutOverride {
                            HStack(spacing: 6) {
                                Image(systemName: "clock.badge.checkmark.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(TetePalette.emerald)
                                Text(autoPricingHintText(autoInfo))
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundStyle(TetePalette.textSecondary)
                                    .lineLimit(2)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                    .surfaceCard(padding: 15)

                    // 2. Two-Way Linked Unit Price <-> Total Cost Inputs
                    VStack(alignment: .leading, spacing: 14) {
                        Text("双向自动换算（修改任意一项，另一项自动计算）")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(TetePalette.textSecondary)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("充电单价（元 / kWh）")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(TetePalette.textSecondary)
                            HStack(spacing: 8) {
                                Text("¥")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(TetePalette.accent)
                                TextField("输入每度电单价，如 0.56", text: unitPriceBinding)
                                    #if os(iOS)
                                    .keyboardType(.decimalPad)
                                    #endif
                                    .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(TetePalette.textPrimary)
                                Text("/ kWh")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(TetePalette.textSecondary)
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 11)
                            .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(unitPresets, id: \.value) { item in
                                        Button {
                                            #if os(iOS)
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                            #endif
                                            unitPriceBinding.wrappedValue = item.value
                                        } label: {
                                            Text(item.label)
                                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                                .foregroundStyle(TetePalette.accent)
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 5)
                                                .background(TetePalette.accentSoft, in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        HStack {
                            Spacer()
                            Image(systemName: "arrow.up.arrow.down.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(TetePalette.accent)
                            Text(String(format: "× %.2f kWh 实时联动", billableKwh))
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(TetePalette.textSecondary)
                            Spacer()
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("本次总费用（元）")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(TetePalette.textSecondary)
                            HStack(spacing: 8) {
                                Text("¥")
                                    .font(.system(size: 17, weight: .bold))
                                    .foregroundStyle(Color.orange)
                                TextField("输入本次总费用，自动反算单价", text: totalCostBinding)
                                    #if os(iOS)
                                    .keyboardType(.decimalPad)
                                    #endif
                                    .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(TetePalette.textPrimary)
                                Text("元")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(TetePalette.textSecondary)
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 11)
                            .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }

                        Toggle(isOn: $alsoSetAsDefaultPrice) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("同时将该单价设为全局默认单价")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(TetePalette.textPrimary)
                                Text("开启后，其余未单独改价的充电记录也会按此单价计算默认费用")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(TetePalette.textSecondary)
                            }
                        }
                        .tint(TetePalette.accent)
                    }
                    .surfaceCard(padding: 16)

                    // 3. Save & Reset Buttons
                    Button {
                        saveAction()
                    } label: {
                        Text("保存充电费用")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(TetePalette.primaryBtnBG, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressableScaleStyle())

                    if store.chargeCostOverrides[charge.id] != nil {
                        Button {
                            store.clearCustomChargeCost(chargeID: charge.id)
                            store.showToast("已恢复按自动分时 / 默认电价计算")
                            dismiss()
                        } label: {
                            Text("清除本次单独改价（恢复自动分时/默认电价）")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Color.orange)
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            .background(TetePalette.canvas.ignoresSafeArea())
            .navigationTitle("编辑充电费用")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") {
                        saveAction()
                    }
                    .font(.system(size: 15, weight: .semibold))
                }
            }
            .onAppear {
                guard !didBootstrap else { return }
                didBootstrap = true
                alsoSetAsDefaultPrice = false
                if let resolved = store.resolvedCost(for: charge) {
                    unitPriceText = ChargePricingResolver.formatUnitPriceInput(resolved.unitPricePerKwh)
                    totalCostText = String(format: "%.2f", resolved.totalCost)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func autoPricingHintText(_ info: ResolvedChargeCost) -> String {
        if let tou = info.touBreakdown {
            var parts: [String] = []
            if tou.valleyFraction > 0.005 { parts.append(String(format: "谷%.0f%%", tou.valleyFraction * 100)) }
            if tou.flatFraction > 0.005 { parts.append(String(format: "平%.0f%%", tou.flatFraction * 100)) }
            if tou.peakFraction > 0.005 { parts.append(String(format: "峰%.0f%%", tou.peakFraction * 100)) }
            if tou.sharpPeakFraction > 0.005 { parts.append(String(format: "尖%.0f%%", tou.sharpPeakFraction * 100)) }
            let detail = parts.joined(separator: " + ")
            return String(format: "自动匹配：%@（%@）· 折合 ¥%.2f/度 → ¥%.2f", info.rateDetailLabel, detail, info.unitPricePerKwh, info.totalCost)
        }
        return String(format: "自动匹配：%@ · ¥%.2f/度 → ¥%.2f", info.rateDetailLabel, info.unitPricePerKwh, info.totalCost)
    }

    private func saveAction() {
        let parsedTotal = ChargePricingResolver.parseDecimalInput(totalCostText)
        let parsedUnit = ChargePricingResolver.parseDecimalInput(unitPriceText)

        let finalTotal: Double
        let finalUnit: Double
        if let t = parsedTotal, let u = parsedUnit {
            finalTotal = t
            finalUnit = u
        } else if let u = parsedUnit {
            finalUnit = u
            finalTotal = ChargePricingResolver.computeTotalCost(unitPrice: u, energyKwh: billableKwh)
        } else if let t = parsedTotal {
            finalTotal = t
            finalUnit = ChargePricingResolver.computeUnitPrice(totalCost: t, energyKwh: billableKwh)
        } else {
            store.showToast("请输入有效的单价或总费用", isError: true)
            return
        }

        if alsoSetAsDefaultPrice {
            store.defaultChargeUnitPriceText = ChargePricingResolver.formatUnitPriceInput(finalUnit)
        }
        store.setCustomChargeCost(chargeID: charge.id, totalCost: finalTotal, unitPricePerKwh: finalUnit)
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
        store.showToast(String(format: "已更新充电费用 ¥%.2f（折合 ¥%.2f/度）", finalTotal, finalUnit))
        dismiss()
    }
}
