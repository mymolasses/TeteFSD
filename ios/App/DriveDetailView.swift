import SwiftUI
import MapKit
import Charts
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

struct DriveDetailView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    let drive: DriveRecord

    @State private var track: [DriveTrackPoint] = []
    @State private var isLoadingTrack = true
    @State private var showEraNote = false
    @State private var isMapExpanded = false
    @State private var mapRecenterSeed: Int = 0
    @State private var isStatsExpanded = true
    @State private var showTrafficSheet = false
    @State private var selectedCurveTab: Int = 0 // 0: 三线同屏, 1: 速度, 2: 功率, 3: 电量
    @AppStorage(TeteMapStyle.storageKey) private var mapStyleRaw: String = TeteMapStyle.muted.rawValue

    init(drive: DriveRecord) {
        self.drive = drive
    }

    private var deepStats: DriveDeepStats {
        DriveDeepStatsCalculator.compute(
            drive: drive,
            track: track,
            baselineEfficiencyWhPerKm: store.overview?.efficiencyWhPerKm
        )
    }

    private var trafficReport: TrafficEfficiencyReport {
        TrafficEfficiencyAnalyzer.analyze(drive: drive, track: track)
    }

    var body: some View {
        let stats = deepStats
        let traffic = trafficReport

        return GeometryReader { viewportGeo in
            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(spacing: 16) {
                        routeMapSection(
                            stats: stats,
                            viewportHeight: viewportGeo.size.height,
                            scrollProxy: scrollProxy
                        )
                        .id("driveDetailMapTop")
                        fsdBreakdownCard
                        if !track.isEmpty {
                            trafficEfficiencyEntryCard(report: traffic)
                        }
                        driveStatsBentoCard(stats: stats)
                        if !track.isEmpty {
                            multiTelemetryChartCard(stats: stats)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                }
            }
        }
        .background(TetePalette.canvas.ignoresSafeArea())
        .toolbar(.visible, for: .navigationBar)
        .navigationTitle("行程详情")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showTrafficSheet) {
            TrafficEfficiencyView(drive: drive, report: traffic)
        }
        .task {
            isLoadingTrack = true
            track = (try? await store.grafana.fetchDriveTrack(config: store.config, driveID: drive.id)) ?? []
            isLoadingTrack = false
        }
    }

    // MARK: - 1. Real-Time Speed Gradient Route Map

    private func routeMapSection(
        stats: DriveDeepStats,
        viewportHeight: CGFloat,
        scrollProxy: ScrollViewProxy
    ) -> some View {
        let expandedMapH = max(435, viewportHeight - 208)
        let mapH: CGFloat = isMapExpanded ? expandedMapH : 268
        let mapStyle = TeteMapStyle.resolve(mapStyleRaw)
        let useDarkLegend = mapStyle.usesDarkTrajectoryPalette(appIsDark: colorScheme == .dark)

        return ZStack(alignment: .bottomLeading) {
            if track.count >= 2 {
                #if os(iOS)
                SpeedGradientRouteMapView(
                    track: track,
                    recenterSeed: mapRecenterSeed,
                    peakPoint: stats.maxSpeedPoint,
                    maxSpeedKmh: stats.maxSpeedKmh,
                    mapStyle: mapStyle,
                    isDark: colorScheme == .dark
                )
                #endif
            } else if isLoadingTrack {
                ProgressView("正在加载轨迹地图...")
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(TetePalette.card)
            } else {
                Text("暂无轨迹点")
                    .font(.system(size: 13))
                    .foregroundStyle(TetePalette.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(TetePalette.card)
            }
        }
        .overlay(alignment: .top) {
            if track.count >= 2 {
                HStack(spacing: 4) {
                    if isMapExpanded {
                        HStack(spacing: 3.5) {
                            Image(systemName: "clock")
                                .font(.system(size: 9.5, weight: .bold))
                                .opacity(0.86)
                            Text(formattedDriveTimeRange)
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
                                        scrollProxy.scrollTo("driveDetailMapTop", anchor: .top)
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
            if track.count >= 2 {
                HStack(spacing: 6) {
                    SpeedRainbowLegendCapsule(isDarkMap: useDarkLegend)
                    Spacer(minLength: 6)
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

    // MARK: - 2. Balanced Architectural FSD Breakdown Card + Interactive Takeover Duration Explanation

    private var formattedDriveTimeRange: String {
        let cal = Calendar.current
        let now = Date()
        let end = drive.endDate ?? drive.startDate.addingTimeInterval(Double(max(0, drive.durationMin)) * 60.0)

        let startFmt = DateFormatter()
        startFmt.locale = Locale(identifier: "zh_CN")
        let sameYear = cal.component(.year, from: drive.startDate) == cal.component(.year, from: now)
        startFmt.dateFormat = sameYear ? "MM/dd HH:mm" : "yy/MM/dd HH:mm"

        let sameDay = cal.isDate(drive.startDate, inSameDayAs: end)
        let isNextDay: Bool = {
            guard !sameDay, let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: drive.startDate)) else {
                return false
            }
            return cal.isDate(end, inSameDayAs: tomorrow)
        }()

        let endFmt = DateFormatter()
        endFmt.locale = Locale(identifier: "zh_CN")
        endFmt.dateFormat = (sameDay || isNextDay) ? "HH:mm" : "MM/dd HH:mm"

        if sameDay {
            return "\(startFmt.string(from: drive.startDate)) - \(endFmt.string(from: end))"
        } else if isNextDay {
            return "\(startFmt.string(from: drive.startDate))~次日\(endFmt.string(from: end))"
        } else {
            return "\(startFmt.string(from: drive.startDate))~\(endFmt.string(from: end))"
        }
    }

    private func formatBalancedKm(_ km: Double) -> String {
        String(format: "%.2f km", max(0.0, km))
    }

    private var compactDurationAndSocValue: (caption: String, value: String) {
        let durStr: String = {
            let m = max(0, drive.durationMin)
            if m < 100 {
                return "\(m)分"
            }
            let h = m / 60
            let rem = m % 60
            return rem > 0 ? "\(h)h\(rem)m" : "\(h)小时"
        }()
        if let s = drive.startSoc, let e = drive.endSoc {
            let diff = e - s
            let socToken = diff <= 0 ? "\(diff)%" : "+\(diff)%"
            return ("耗时 · 电量", "\(durStr) · \(socToken)")
        }
        return ("行驶耗时", drive.durationMin < 100 ? "\(drive.durationMin) 分钟" : durStr)
    }

    private var fsdBreakdownCard: some View {
        let era = drive.fsdEra(activatedAt: store.fsdActivatedAt, telemetryEnabledAt: store.telemetryEnabledAt)
        let actDate = store.fsdActivatedDateString ?? "启用日"
        let telTime = store.telemetryEnabledDisplayText ?? "开启实时遥测"
        let socSummary: String? = {
            guard let s = drive.startSoc, let e = drive.endSoc else { return nil }
            return "\(s)%→\(e)%"
        }()

        return VStack(alignment: .leading, spacing: 12) {
            // Row 1: Pure 2-Column Header — [🛞 FSD 智驾统计] on Left <-> [🕒 MM/dd HH:mm - HH:mm] on Right
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    TeslaFSDSteeringWheelIcon(size: 16.5)
                    Text("FSD 智驾统计")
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
                    Text(formattedDriveTimeRange)
                        .font(.system(size: 11.2, weight: .semibold).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(TetePalette.subtle, in: Capsule())
            }

            if let pct = drive.fsdPercentage, let fsdKm = drive.fsdKm {
                let manualVal = max(0.0, drive.manualKm ?? (drive.distanceKm - fsdKm))
                let durSoc = compactDurationAndSocValue

                // Row 2: Visually Balanced 1:1 Height Split — Left Hero (Caption + Percentage + Version) <-> Right 2×2 Recessed Matrix
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("本程智驾占比")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(TetePalette.textSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        HStack(alignment: .firstTextBaseline, spacing: 1.5) {
                            Text(String(format: "%.1f", pct))
                                .font(.system(size: 35, weight: .bold, design: .rounded).monospacedDigit())
                            Text("%")
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(TetePalette.accent)
                        .fixedSize(horizontal: true, vertical: false)

                        HStack(spacing: 4) {
                            Circle()
                                .fill(TetePalette.accent)
                                .frame(width: 5, height: 5)
                            Text(drive.formattedFSDVersionBadge ?? "实时遥测")
                                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(TetePalette.accentSoft, in: Capsule())
                        .foregroundStyle(TetePalette.accent)
                        .fixedSize(horizontal: true, vertical: false)
                    }

                    // Right 2×2 Recessed Telemetry Matrix (all km accurate to 2 decimal places: 0.01 km)
                    VStack(spacing: 5.5) {
                        HStack(spacing: 8) {
                            fsdRightMatrixCell(
                                caption: "智驾里程",
                                value: formatBalancedKm(fsdKm),
                                valueTint: TetePalette.accent
                            )
                            Rectangle()
                                .fill(TetePalette.hairline)
                                .frame(width: 1, height: 25)
                            fsdRightMatrixCell(
                                caption: "全程总计",
                                value: formatBalancedKm(drive.distanceKm),
                                valueTint: TetePalette.textPrimary
                            )
                        }

                        Rectangle()
                            .fill(TetePalette.hairline)
                            .frame(height: 1)

                        HStack(spacing: 8) {
                            fsdRightMatrixCell(
                                caption: "人工驾驶",
                                value: formatBalancedKm(manualVal),
                                valueTint: manualVal < 0.005 ? TetePalette.emerald : TetePalette.textPrimary
                            )
                            Rectangle()
                                .fill(TetePalette.hairline)
                                .frame(width: 1, height: 25)
                            fsdRightMatrixCell(
                                caption: durSoc.caption,
                                value: durSoc.value,
                                valueTint: TetePalette.textPrimary
                            )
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
                    let clampedPct = min(100.0, max(0.0, pct))
                    ZStack(alignment: .leading) {
                        Capsule().fill(TetePalette.subtle)
                        Capsule()
                            .fill(TetePalette.accent)
                            .frame(width: geo.size.width * CGFloat(clampedPct) / 100.0)
                    }
                }
                .frame(height: 7.5)

                if let sampledKm = drive.sampledTotalKm, sampledKm > 0, drive.distanceKm - sampledKm > 0.15 {
                    collapsibleDriveNote(
                        title: "驻车尾数校准说明",
                        detail: String(format: "驻车时处于弱网/地库环境，末尾 %.2f km 尾数暂存车机缓存，已按已采样 %.2f km 区间自动校准。", drive.distanceKm - sampledKm, sampledKm)
                    )
                }
            } else {
                HStack(alignment: .center, spacing: 6) {
                    Text(String(format: "全程 %.2f km · %d分", drive.distanceKm, drive.durationMin))
                        .font(.system(size: 13.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(TetePalette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    if let socSummary {
                        Text("· \(socSummary)")
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(TetePalette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if era == .preFSD {
                        Text("未开通 FSD")
                            .font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 2.5)
                            .background(TetePalette.subtle, in: Capsule())
                            .foregroundStyle(TetePalette.textTertiary)
                            .fixedSize(horizontal: true, vertical: false)
                    } else if era == .postTelemetryPendingThreshold {
                        Text("短途待累计")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 2.5)
                            .background(TetePalette.accentSoft, in: Capsule())
                            .foregroundStyle(TetePalette.accent)
                            .fixedSize(horizontal: true, vertical: false)
                    } else {
                        Text("未开遥测 · 计入总表")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 2.5)
                            .background(TetePalette.emerald.opacity(0.13), in: Capsule())
                            .foregroundStyle(TetePalette.emerald)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }

                if era == .preFSD {
                    collapsibleDriveNote(
                        title: "未开通 FSD 期（不计入占比分母）",
                        detail: "该行程发生于你设定的 FSD 启用日期（\(actDate)）之前，系统已自动将其从 FSD 智驾总里程与占比分母中剔除，不会拉低你的 FSD 表现统计。"
                    )
                } else if era == .postTelemetryPendingThreshold {
                    collapsibleDriveNote(
                        title: "短途离线缓存 · 自动计入总表",
                        detail: "该短途行程（< 1.61 km）停车时处于离线环境，暂未跨过特斯拉官方 1 英里遥测发包阈值；其里程已保存在车机硬件累加器中并自动计入总览累计表。"
                    )
                } else {
                    collapsibleDriveNote(
                        title: "开启实时遥测前行程 · 已计入全量总表",
                        detail: "该行程发生于开通 FSD（\(actDate)）之后、\(telTime) 开启实时遥测之前。特斯拉官方接口仅提供车机累计 FSD 总里程，无法回溯历史单次行程明细；本段里程已通过车机硬件总表显自动纳入「FSD 启用以来」总占比。"
                    )
                }
            }
        }
        .surfaceCard(padding: 16)
    }

    private func fsdRightMatrixCell(caption: String, value: String, valueTint: Color) -> some View {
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

    private func collapsibleDriveNote(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showEraNote.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TetePalette.accent)
                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(TetePalette.textSecondary)
                    Spacer()
                    Text(showEraNote ? "收起" : "展开")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TetePalette.accent)
                    Image(systemName: showEraNote ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(TetePalette.accent)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showEraNote {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineSpacing(3)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    // MARK: - 3. Traffic Efficiency & Red-Light Stops Entry Card (通行效率)

    private func trafficEfficiencyEntryCard(report: TrafficEfficiencyReport) -> some View {
        let tint: Color = {
            if report.score >= 85 { return TetePalette.emerald }
            if report.score >= 72 { return TetePalette.accent }
            if report.score >= 60 { return Color.orange }
            return Color(red: 239/255, green: 68/255, blue: 68/255)
        }()
        let ratio = CGFloat(min(100, max(0, report.score))) / 100.0
        let waitStr = TrafficEfficiencyView.formatWaitDuration(report.totalWaitSeconds)

        return Button {
            showTrafficSheet = true
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .stroke(TetePalette.subtle, lineWidth: 5.5)
                    Circle()
                        .trim(from: 0, to: ratio)
                        .stroke(tint, style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(report.score)")
                        .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(tint)
                }
                .frame(width: 50, height: 50)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text("通行效率评分")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(TetePalette.textPrimary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Text(report.ratingLabel)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(tint.opacity(0.14), in: Capsule())
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    Text(
                        report.stopCount > 0
                            ? "停车 \(report.stopCount)次 · 等待 \(waitStr) · 最长 \(String(format: "%.0f秒", report.maxWaitSeconds))"
                            : "全程零途中等待 · 一路绿波顺畅通行"
                    )
                    .font(.system(size: 11.2).monospacedDigit())
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.80)
                }

                Spacer(minLength: 4)
                HStack(spacing: 2.5) {
                    Text("详情")
                        .font(.system(size: 11.5, weight: .semibold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(TetePalette.accent)
                .fixedSize(horizontal: true, vertical: false)
            }
            .surfaceCard(padding: 16)
        }
        .buttonStyle(PressableScaleStyle())
    }

    // MARK: - 4. Rich 18-Metric Trip Telemetry Bento Card (行程数据统计)

    private struct BentoItemData: Identifiable {
        let id: Int
        let icon: String
        let tint: Color
        let label: String
        let value: String
    }

    private func driveBentoItems(
        stats: DriveDeepStats,
        socText: String,
        tempText: String,
        elevText: String,
        rangeChangeText: String,
        consumedRangeText: String,
        rangePctText: String
    ) -> [BentoItemData] {
        [
            BentoItemData(id: 0, icon: "clock.fill", tint: TetePalette.accent, label: "行驶时间", value: "\(drive.durationMin) 分钟"),
            BentoItemData(id: 1, icon: "location.fill", tint: TetePalette.emerald, label: "行驶距离", value: String(format: "%.2f km", drive.distanceKm)),
            BentoItemData(id: 2, icon: "speedometer", tint: Color.orange, label: "平均速度", value: String(format: "%.1f km/h", stats.avgSpeedKmh)),
            BentoItemData(id: 3, icon: "gauge.with.dots.needle.67percent", tint: Color.red, label: "最高速度", value: "\(stats.maxSpeedKmh) km/h"),
            BentoItemData(id: 4, icon: "battery.75percent", tint: Color.purple, label: "电池电量", value: socText),
            BentoItemData(id: 5, icon: "bolt.fill", tint: Color.yellow, label: "消耗电量", value: String(format: "%.2f kWh", stats.energyConsumedKwh)),
            BentoItemData(id: 6, icon: "leaf.fill", tint: TetePalette.emerald, label: "计算能耗", value: String(format: "%.1f Wh/km", stats.netWhPerKm)),
            BentoItemData(id: 7, icon: "thermometer.medium", tint: Color.cyan, label: "室外温度", value: tempText),
            BentoItemData(id: 8, icon: "bolt.circle.fill", tint: Color.indigo, label: "最大功率", value: "\(stats.maxPowerKw) kW"),
            BentoItemData(id: 9, icon: "arrow.triangle.2.circlepath", tint: TetePalette.emerald, label: "动能回收", value: String(format: "%.2f kWh", stats.energyRegenKwh)),
            BentoItemData(id: 10, icon: "exclamationmark.triangle.fill", tint: Color.purple, label: "急加/急减", value: "↑\(stats.hardAccelCount) ↓\(stats.hardBrakeCount)"),
            BentoItemData(id: 12, icon: "mountain.2.fill", tint: Color.brown, label: "海拔变化", value: elevText),
            BentoItemData(id: 13, icon: "road.lanes", tint: Color.orange, label: "续航变化", value: rangeChangeText),
            BentoItemData(id: 14, icon: "minus.circle.fill", tint: Color.red, label: "消耗里程", value: consumedRangeText),
            BentoItemData(id: 15, icon: "percent", tint: TetePalette.emerald, label: "续航达成", value: rangePctText)
        ]
    }

    private func driveStatsBentoCard(stats: DriveDeepStats) -> some View {
        let socText = (drive.startSoc != nil && drive.endSoc != nil) ? "\(drive.startSoc!)% → \(drive.endSoc!)%" : "--"
        let tempText = stats.outsideTempC.map { String(format: "%.1f°C", $0) } ?? "--"
        let elevText = "↑\(stats.ascentMeters) ↓\(stats.descentMeters)"
        let rangeChangeText: String = {
            if let s = stats.startRatedRangeKm, let e = stats.endRatedRangeKm {
                return String(format: "%.0f → %.0f km", s, e)
            }
            return "--"
        }()
        let consumedRangeText = stats.consumedRangeKm.map { String(format: "%.2f km", $0) } ?? "--"
        let rangePctText = stats.rangeAchievementPct.map { String(format: "%.1f%%", $0) } ?? "--"
        let cells = driveBentoItems(
            stats: stats,
            socText: socText,
            tempText: tempText,
            elevText: elevText,
            rangeChangeText: rangeChangeText,
            consumedRangeText: consumedRangeText,
            rangePctText: rangePctText
        )

        return VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center, spacing: 7) {
                Text("行程起止与数据")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(TetePalette.textPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                HStack(spacing: 3.5) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("驾驶 \(stats.drivingScore)分")
                        .font(.system(size: 10.8, weight: .bold).monospacedDigit())
                }
                .foregroundStyle(TetePalette.emerald)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 2.5)
                .background(TetePalette.emerald.opacity(0.13), in: Capsule())
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 4)

                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        isStatsExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(isStatsExpanded ? "精简摘要" : "全部 15 项")
                            .font(.system(size: 11.5, weight: .semibold))
                        Image(systemName: isStatsExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    .foregroundStyle(TetePalette.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(TetePalette.accentSoft, in: Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
            }

            // Clean Minimalist Origin -> Destination Timeline Strip at the Top (eliminates duplicate cramped grid address cells!)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .fill(TetePalette.emerald)
                        .frame(width: 7, height: 7)
                        .offset(y: -1)
                    Text(drive.startAddress.isEmpty ? "出发地点" : drive.startAddress)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .fill(TetePalette.accent)
                        .frame(width: 7, height: 7)
                        .offset(y: -1)
                    Text(drive.endAddress.isEmpty ? "到达地点" : drive.endAddress)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            if isStatsExpanded {
                // Symmetric 5 × 3 (15-item) numeric telemetry matrix with zero orphan slots
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8)
                    ],
                    spacing: 8
                ) {
                    ForEach(cells) { item in
                        bentoCell(
                            icon: item.icon,
                            tint: item.tint,
                            label: item.label,
                            value: item.value
                        )
                    }
                }
            } else {
                HStack {
                    compactColumn(label: "时长", value: "\(drive.durationMin) 分钟")
                    Spacer()
                    compactColumn(label: "里程", value: String(format: "%.2f km", drive.distanceKm))
                    Spacer()
                    compactColumn(label: "均速", value: String(format: "%.0f km/h", stats.avgSpeedKmh))
                    Spacer()
                    compactColumn(label: "电量", value: socText)
                }
                .padding(12)
                .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .surfaceCard(padding: 16)
    }

    private func bentoCell(icon: String, tint: Color, label: String, value: String, isAddress: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 10.5))
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.80)
            }
            Text(value)
                .font(.system(size: isAddress ? 11.5 : 13.5, weight: .bold).monospacedDigit())
                .foregroundStyle(TetePalette.textPrimary)
                .lineLimit(isAddress ? 2 : 1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func compactColumn(label: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(TetePalette.textTertiary)
            Text(value)
                .font(.system(size: 14, weight: .bold).monospacedDigit())
                .foregroundStyle(TetePalette.textPrimary)
        }
    }

    // MARK: - 5. Multi-Curve Data Chart (速度 + 功率 + 电量)

    private func multiTelemetryChartCard(stats: DriveDeepStats) -> some View {
        // Downsample cleanly to <= 160 points for silky Swift Charts rendering
        let sampled: [DriveTrackPoint] = {
            guard track.count > 160 else { return track }
            let step = Double(track.count - 1) / 159.0
            return (0..<160).map { track[min(track.count - 1, Int((Double($0) * step).rounded()))] }
        }()
        let maxSpd = Double(max(40, stats.maxSpeedKmh))
        let minP = Double(min(-20, stats.minPowerKw))
        let maxP = Double(max(40, stats.maxPowerKw))
        let pSpan = max(10.0, maxP - minP)

        let socValues = sampled.map(\.batteryLevel)
        let minSoc = Double(max(0, (socValues.min() ?? 50) - 2))
        let maxSoc = Double(min(100, (socValues.max() ?? 80) + 2))
        let socSpan = max(4.0, maxSoc - minSoc)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Text("数据曲线")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(TetePalette.textPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 6)
                HStack(spacing: 4) {
                    chartTabChip(title: "三线同屏", tag: 0)
                    chartTabChip(title: "速度", tag: 1)
                    chartTabChip(title: "功率", tag: 2)
                    chartTabChip(title: "电量", tag: 3)
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            if selectedCurveTab == 0 {
                HStack(spacing: 14) {
                    curveLegendItem(color: TetePalette.accent, title: "速度")
                    curveLegendItem(color: TetePalette.emerald, title: "功率")
                    curveLegendItem(color: Color.orange, title: "电量")
                }

                Chart {
                    ForEach(sampled) { pt in
                        let ySpd: Double = (Double(pt.speedKmh) / maxSpd) * 70.0
                        let yPwr: Double = 35.0 + ((Double(pt.powerKw) - minP) / pSpan) * 58.0
                        let ySoc: Double = 12.0 + ((Double(pt.batteryLevel) - minSoc) / socSpan) * 80.0

                        LineMark(
                            x: .value("时间", pt.date),
                            y: .value("归一化", ySpd),
                            series: .value("类型", "速度")
                        )
                        .foregroundStyle(TetePalette.accent)

                        LineMark(
                            x: .value("时间", pt.date),
                            y: .value("归一化", yPwr),
                            series: .value("类型", "功率")
                        )
                        .foregroundStyle(TetePalette.emerald)

                        LineMark(
                            x: .value("时间", pt.date),
                            y: .value("归一化", ySoc),
                            series: .value("类型", "电量")
                        )
                        .foregroundStyle(Color.orange)
                    }
                }
                .chartYAxis(.hidden)
                .chartYScale(domain: 0...100)
                .frame(height: 175)
            } else if selectedCurveTab == 1 {
                Chart(sampled) { pt in
                    LineMark(x: .value("时间", pt.date), y: .value("车速 km/h", pt.speedKmh))
                        .foregroundStyle(TetePalette.accent)
                    AreaMark(x: .value("时间", pt.date), y: .value("车速 km/h", pt.speedKmh))
                        .foregroundStyle(
                            LinearGradient(colors: [TetePalette.accent.opacity(0.24), .clear], startPoint: .top, endPoint: .bottom)
                        )
                }
                .frame(height: 175)
            } else if selectedCurveTab == 2 {
                Chart(sampled) { pt in
                    RuleMark(y: .value("零线", 0))
                        .foregroundStyle(TetePalette.hairline)
                    LineMark(x: .value("时间", pt.date), y: .value("功率 kW", pt.powerKw))
                        .foregroundStyle(TetePalette.emerald)
                }
                .frame(height: 175)
            } else {
                Chart(sampled) { pt in
                    LineMark(x: .value("时间", pt.date), y: .value("电量 %", pt.batteryLevel))
                        .foregroundStyle(Color.orange)
                }
                .chartYScale(domain: minSoc...maxSoc)
                .frame(height: 175)
            }
        }
        .surfaceCard(padding: 18)
    }

    private func chartTabChip(title: String, tag: Int) -> some View {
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

    private func curveLegendItem(color: Color, title: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(TetePalette.textSecondary)
        }
    }
}

// MARK: - iOS MapKit Bridges (Single Pin + Multi-Color Speed Gradient Route Map)

#if os(iOS)
struct SinglePinMapView: UIViewRepresentable {
    let coordinate: CLLocationCoordinate2D
    let title: String
    let isDark: Bool
    var recenterTrigger: Int = 0
    @AppStorage(TeteMapStyle.storageKey) private var mapStyleRaw: String = TeteMapStyle.muted.rawValue

    final class Coordinator {
        var lastLat: Double?
        var lastLon: Double?
        var lastTrigger: Int = 0
        var lastStyleSignature: String?
        let annotation = MKPointAnnotation()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.isRotateEnabled = false
        map.addAnnotation(context.coordinator.annotation)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coord = context.coordinator
        let mapStyle = TeteMapStyle.resolve(mapStyleRaw)
        let styleSig = "\(mapStyle.rawValue)-\(isDark)"
        if coord.lastStyleSignature != styleSig {
            coord.lastStyleSignature = styleSig
            mapStyle.apply(to: map, appIsDark: isDark)
        }

        coord.annotation.coordinate = coordinate
        coord.annotation.title = title

        let coordChanged: Bool = {
            guard let lat = coord.lastLat, let lon = coord.lastLon else { return true }
            return abs(lat - coordinate.latitude) > 0.00005 || abs(lon - coordinate.longitude) > 0.00005
        }()
        let triggerFired = (recenterTrigger != coord.lastTrigger)

        if coordChanged || triggerFired {
            let isFirstLoad = (coord.lastLat == nil)
            coord.lastLat = coordinate.latitude
            coord.lastLon = coordinate.longitude
            coord.lastTrigger = recenterTrigger
            let region = MKCoordinateRegion(
                center: coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.010, longitudeDelta: 0.010)
            )
            map.setRegion(region, animated: !isFirstLoad)
            if triggerFired {
                map.selectAnnotation(coord.annotation, animated: true)
            }
        }
    }
}

final class SpeedRouteOverlay: NSObject, MKOverlay {
    let coordinate: CLLocationCoordinate2D
    let boundingMapRect: MKMapRect
    let segments: [TeteRouteDrawing.RawMapSegment]
    let startMapPoint: MKMapPoint?
    let endMapPoint: MKMapPoint?

    init(points: [(coord: CLLocationCoordinate2D, speed: Int)]) {
        guard points.count >= 2 else {
            self.coordinate = points.first?.coord ?? CLLocationCoordinate2D(latitude: 30.58, longitude: 114.27)
            self.boundingMapRect = .world
            self.segments = []
            self.startMapPoint = nil
            self.endMapPoint = nil
            super.init()
            return
        }

        var segs: [TeteRouteDrawing.RawMapSegment] = []
        segs.reserveCapacity(points.count - 1)
        var minX = Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude

        for i in 0..<(points.count - 1) {
            let mp0 = MKMapPoint(points[i].coord)
            let mp1 = MKMapPoint(points[i + 1].coord)
            let avgSpd = (points[i].speed + points[i + 1].speed) / 2
            segs.append(TeteRouteDrawing.RawMapSegment(start: mp0, end: mp1, speedKmh: avgSpd))
            minX = min(minX, mp0.x, mp1.x)
            minY = min(minY, mp0.y, mp1.y)
            maxX = max(maxX, mp0.x, mp1.x)
            maxY = max(maxY, mp0.y, mp1.y)
        }

        let pad = 2500.0
        let rect = MKMapRect(
            x: minX - pad,
            y: minY - pad,
            width: max(400, (maxX - minX) + pad * 2),
            height: max(400, (maxY - minY) + pad * 2)
        )
        self.boundingMapRect = rect
        self.coordinate = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
        self.segments = segs
        self.startMapPoint = segs.first?.start
        self.endMapPoint = segs.last?.end
        super.init()
    }
}

final class SpeedRouteOverlayRenderer: MKOverlayRenderer {
    private let routeOverlay: SpeedRouteOverlay
    var mapStyle: TeteMapStyle
    var appIsDark: Bool

    init(routeOverlay: SpeedRouteOverlay, mapStyle: TeteMapStyle, appIsDark: Bool) {
        self.routeOverlay = routeOverlay
        self.mapStyle = mapStyle
        self.appIsDark = appIsDark
        super.init(overlay: routeOverlay)
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard !routeOverlay.segments.isEmpty else { return }
        let safeZoom = max(zoomScale, 0.0000001)
        let coreWidth = max(2.0, 5.2 / safeZoom)

        context.saveGState()
        let screenSegs = TeteRouteDrawing.decimateToScreenSegments(
            segments: routeOverlay.segments,
            zoomScale: safeZoom,
            pointConverter: { self.point(for: $0) }
        )

        var avoidPts: [CGPoint] = []
        if let s = routeOverlay.startMapPoint { avoidPts.append(point(for: s)) }
        if let e = routeOverlay.endMapPoint { avoidPts.append(point(for: e)) }
        var placedChevrons: [CGPoint] = []

        TeteRouteDrawing.drawTrail(
            screenSegments: screenSegs,
            in: context,
            zoomScale: safeZoom,
            coreWidth: coreWidth,
            mapStyle: mapStyle,
            appIsDark: appIsDark,
            isDimmed: false,
            avoidPoints: avoidPts,
            placedChevrons: &placedChevrons
        )
        context.restoreGState()
    }
}

final class RouteBadgeAnnotation: NSObject, MKAnnotation {
    enum BadgeKind {
        case start
        case end
        case peakSpeed(Int)
    }

    dynamic var coordinate: CLLocationCoordinate2D
    let kind: BadgeKind

    init(coordinate: CLLocationCoordinate2D, kind: BadgeKind) {
        self.coordinate = coordinate
        self.kind = kind
        super.init()
    }
}

struct SpeedGradientRouteMapView: UIViewRepresentable {
    let track: [DriveTrackPoint]
    let recenterSeed: Int
    let peakPoint: DriveTrackPoint?
    let maxSpeedKmh: Int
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

        guard track.count >= 2 else { return }

        let geometrySig = "\(track.first?.id ?? 0)-\(track.last?.id ?? 0)-\(track.count)"
        let annotationSig = "\(geometrySig)-\(maxSpeedKmh)"

        let needsGeometryRebuild = (context.coordinator.lastGeometrySignature != geometrySig)
        let needsAnnotationRebuild = needsGeometryRebuild || (context.coordinator.lastAnnotationSignature != annotationSig)
        let needsViewportUpdate = (context.coordinator.lastRecenterSeed != recenterSeed)
            || (context.coordinator.lastInitialFitKey != geometrySig)

        if needsGeometryRebuild {
            context.coordinator.lastGeometrySignature = geometrySig
            map.removeOverlays(map.overlays)
            let gcjPoints: [(coord: CLLocationCoordinate2D, speed: Int)] = track.map { pt in
                let gcj = CoordinateTransform.wgs84ToGCJ02(latitude: pt.latitude, longitude: pt.longitude)
                return (CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude), pt.speedKmh)
            }
            let overlay = SpeedRouteOverlay(points: gcjPoints)
            context.coordinator.currentOverlay = overlay
            context.coordinator.cachedGCJCoords = gcjPoints.map(\.coord)
            map.addOverlay(overlay)
        } else if styleChanged, let overlay = context.coordinator.currentOverlay {
            if let renderer = (map.renderer(for: overlay) as? SpeedRouteOverlayRenderer) ?? context.coordinator.activeRenderer {
                renderer.mapStyle = mapStyle
                renderer.appIsDark = isDark
                renderer.setNeedsDisplay()
                renderer.setNeedsDisplay(overlay.boundingMapRect)
            }
        }

        if needsAnnotationRebuild {
            context.coordinator.lastAnnotationSignature = annotationSig
            map.removeAnnotations(map.annotations)

            let coords = context.coordinator.cachedGCJCoords
            var anns: [RouteBadgeAnnotation] = []
            if let first = coords.first {
                anns.append(RouteBadgeAnnotation(coordinate: first, kind: .start))
            }
            if let last = coords.last {
                anns.append(RouteBadgeAnnotation(coordinate: last, kind: .end))
            }
            if maxSpeedKmh > 0, let pk = peakPoint {
                let pkGCJ = CoordinateTransform.wgs84ToGCJ02(latitude: pk.latitude, longitude: pk.longitude)
                anns.append(
                    RouteBadgeAnnotation(
                        coordinate: CLLocationCoordinate2D(latitude: pkGCJ.latitude, longitude: pkGCJ.longitude),
                        kind: .peakSpeed(maxSpeedKmh)
                    )
                )
            }
            map.addAnnotations(anns)
        }

        if needsViewportUpdate {
            let isFirstFit = (context.coordinator.lastInitialFitKey == nil)
            context.coordinator.lastInitialFitKey = geometrySig
            context.coordinator.lastRecenterSeed = recenterSeed

            let coords = context.coordinator.cachedGCJCoords
            if !coords.isEmpty {
                let poly = MKPolyline(coordinates: coords, count: coords.count)
                map.setVisibleMapRect(
                    poly.boundingMapRect,
                    edgePadding: UIEdgeInsets(top: 46, left: 36, bottom: 46, right: 36),
                    animated: !isFirstFit
                )
            }
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var lastGeometrySignature: String?
        var lastAnnotationSignature: String?
        var lastInitialFitKey: String?
        var lastStyleSignature: String?
        var lastRecenterSeed: Int = -1
        var mapStyle: TeteMapStyle = .muted
        var appIsDark: Bool = false
        var cachedGCJCoords: [CLLocationCoordinate2D] = []
        var currentOverlay: SpeedRouteOverlay?
        weak var activeRenderer: SpeedRouteOverlayRenderer?

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let speedOverlay = overlay as? SpeedRouteOverlay {
                let r = SpeedRouteOverlayRenderer(
                    routeOverlay: speedOverlay,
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
            let reuseID = "RouteBadgeAnnotation"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: reuseID)
                ?? MKAnnotationView(annotation: badge, reuseIdentifier: reuseID)
            view.annotation = badge
            view.canShowCallout = false
            view.displayPriority = .required

            switch badge.kind {
            case .start:
                view.image = Self.renderPinCircle(text: "起", fill: UIColor(red: 22/255, green: 163/255, blue: 74/255, alpha: 1.0))
                view.centerOffset = CGPoint(x: 0, y: -14)
                view.zPriority = .defaultSelected
            case .end:
                view.image = Self.renderPinCircle(text: "终", fill: UIColor(red: 21/255, green: 128/255, blue: 61/255, alpha: 1.0))
                view.centerOffset = CGPoint(x: 0, y: -14)
                view.zPriority = .defaultSelected
            case .peakSpeed(let kmh):
                view.image = Self.renderPeakSpeedPill(kmh: kmh)
                view.centerOffset = CGPoint(x: 0, y: -18)
                view.zPriority = .max
            }
            return view
        }

        private static func renderPinCircle(text: String, fill: UIColor) -> UIImage {
            let sz = CGSize(width: 30, height: 34)
            return UIGraphicsImageRenderer(size: sz).image { ctx in
                let cg = ctx.cgContext
                cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 4, color: UIColor.black.withAlphaComponent(0.28).cgColor)

                // Pin pointer triangle + circle badge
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

        private static func renderPeakSpeedPill(kmh: Int) -> UIImage {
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
                let path = UIBezierPath(roundedRect: pillRect, cornerRadius: pillH / 2.0)
                UIColor.white.setFill()
                path.fill()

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
