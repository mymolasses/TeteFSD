import SwiftUI
import MapKit
import Charts
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

enum DriveMapColorMode: String, CaseIterable, Identifiable {
    case fsdHighlight = "fsdHighlight"
    case speedGradient = "speedGradient"

    var id: String { rawValue }
}

struct DriveDetailView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    let drive: DriveRecord

    @AppStorage("tetefsd.map.showTakeoverTextLabels") private var showTakeoverTextLabels: Bool = true
    @State private var track: [DriveTrackPoint] = []
    @State private var fsdSamples: [FSDTelemetrySamplePoint] = []
    @State private var isLoadingTrack = true
    @State private var showEraNote = false
    @State private var isMapExpanded = false
    @State private var mapColorMode: DriveMapColorMode
    @State private var focusedTakeoverID: Int? = nil
    @State private var isTakeoverListExpanded = false
    @State private var mapRecenterSeed: Int = 0
    @State private var isStatsExpanded = true
    @State private var showTrafficSheet = false
    @State private var selectedCurveTab: Int = 0 // 0: 三线同屏, 1: 速度, 2: 功率, 3: 电量

    init(drive: DriveRecord) {
        self.drive = drive
        _mapColorMode = State(initialValue: drive.fsdPercentage != nil ? .fsdHighlight : .speedGradient)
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

    private var takeoverSegments: [ManualTakeoverSegment] {
        ManualTakeoverLocator.locate(drive: drive, track: track, samples: fsdSamples)
    }

    var body: some View {
        let stats = deepStats
        let traffic = trafficReport
        let takeovers = takeoverSegments

        return GeometryReader { viewportGeo in
            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(spacing: 16) {
                        routeMapSection(
                            stats: stats,
                            takeovers: takeovers,
                            viewportHeight: viewportGeo.size.height,
                            scrollProxy: scrollProxy
                        )
                        .id("driveDetailMapTop")
                        fsdBreakdownCard(takeovers: takeovers, scrollProxy: scrollProxy)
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
            let sampleFrom = drive.startDate.addingTimeInterval(-21600)
            let sampleTo = (drive.endDate ?? drive.startDate.addingTimeInterval(Double(max(1, drive.durationMin)) * 60.0)).addingTimeInterval(1800)
            async let fetchedTrack = store.grafana.fetchDriveTrack(config: store.config, driveID: drive.id)
            async let fetchedSamples = store.grafana.fetchFSDSamples(config: store.config, from: sampleFrom, to: sampleTo)
            track = (try? await fetchedTrack) ?? []
            fsdSamples = (try? await fetchedSamples) ?? []
            isLoadingTrack = false
        }
    }

    // MARK: - 1. FSD / Speed Dual-Mode Route Map with High-Salience Manual Takeover Highlights & Duration Callouts

    private func routeMapSection(
        stats: DriveDeepStats,
        takeovers: [ManualTakeoverSegment],
        viewportHeight: CGFloat,
        scrollProxy: ScrollViewProxy
    ) -> some View {
        let expandedMapH = max(455, viewportHeight - 196)
        let mapH: CGFloat = isMapExpanded ? expandedMapH : 268
        let focusedTakeover = takeovers.first { $0.id == focusedTakeoverID }

        return ZStack(alignment: .bottomLeading) {
            if track.count >= 2 {
                #if os(iOS)
                SpeedGradientRouteMapView(
                    track: track,
                    takeovers: takeovers,
                    hasFSDTelemetry: drive.fsdPercentage != nil,
                    colorMode: mapColorMode,
                    showTakeoverTextLabels: showTakeoverTextLabels,
                    focusedTakeover: focusedTakeover,
                    recenterSeed: mapRecenterSeed,
                    peakPoint: stats.maxSpeedPoint,
                    maxSpeedKmh: stats.maxSpeedKmh,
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

            if track.count >= 2 {
                // Bottom-left adaptive legend pill
                HStack(spacing: 8) {
                    if mapColorMode == .fsdHighlight {
                        if drive.fsdPercentage != nil {
                            speedLegendDot(color: Color(red: 37/255, green: 99/255, blue: 235/255), text: "FSD智驾")
                            speedLegendDot(
                                color: Color(red: 249/255, green: 115/255, blue: 22/255),
                                text: takeovers.isEmpty ? "全程零接管" : "手动接管(\(takeovers.count)处高亮)",
                                hasWhiteRing: !takeovers.isEmpty
                            )
                        } else {
                            speedLegendDot(color: Color(red: 16/255, green: 185/255, blue: 129/255), text: "未开单程遥测轨迹")
                        }
                    } else {
                        speedLegendDot(color: Color(red: 239/255, green: 68/255, blue: 68/255), text: "<25")
                        speedLegendDot(color: Color(red: 245/255, green: 158/255, blue: 11/255), text: "25-50")
                        speedLegendDot(color: Color(red: 34/255, green: 197/255, blue: 94/255), text: "50-80")
                        speedLegendDot(color: Color(red: 14/255, green: 165/255, blue: 233/255), text: "80+")
                        Text("km/h")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.78))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.64), in: Capsule())
                .padding(10)
            }
        }
        .overlay(alignment: .topLeading) {
            if track.count >= 2 {
                HStack(spacing: 6) {
                    HStack(spacing: 4.5) {
                        Image(systemName: mapColorMode == .fsdHighlight ? "steeringwheel" : "speedometer")
                            .font(.system(size: 11, weight: .bold))
                        Text(mapColorMode == .fsdHighlight ? "FSD着色" : "车速着色")
                            .font(.system(size: 11.5, weight: .semibold))
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.system(size: 8.8, weight: .bold))
                            .opacity(0.76)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .frame(height: 34)
                    .background(Color.black.opacity(0.68), in: Capsule())
                    .contentShape(Capsule())
                    .highPriorityGesture(
                        TapGesture().onEnded {
                            #if os(iOS)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            #endif
                            mapColorMode = (mapColorMode == .fsdHighlight) ? .speedGradient : .fsdHighlight
                        }
                    )

                    if mapColorMode == .fsdHighlight && !takeovers.isEmpty {
                        HStack(spacing: 4) {
                            if showTakeoverTextLabels {
                                Image(systemName: "text.bubble.fill")
                                    .font(.system(size: 10.5, weight: .bold))
                                Text("接管提示")
                                    .font(.system(size: 11.2, weight: .semibold))
                            } else {
                                Circle()
                                    .fill(Color(red: 249/255, green: 115/255, blue: 22/255))
                                    .frame(width: 7.5, height: 7.5)
                                    .overlay(Circle().stroke(Color.white, lineWidth: 1.3))
                                Text("仅标点")
                                    .font(.system(size: 11.2, weight: .semibold))
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(
                            showTakeoverTextLabels
                                ? Color(red: 234/255, green: 88/255, blue: 12/255).opacity(0.90)
                                : Color.black.opacity(0.68),
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                        .highPriorityGesture(
                            TapGesture().onEnded {
                                #if os(iOS)
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                #endif
                                showTakeoverTextLabels.toggle()
                            }
                        )
                    }
                }
                .padding(10)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if track.count >= 2 && focusedTakeoverID != nil {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("全览路线")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(red: 234/255, green: 88/255, blue: 12/255).opacity(0.94), in: Capsule())
                .contentShape(Capsule())
                .highPriorityGesture(
                    TapGesture().onEnded {
                        #if os(iOS)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        #endif
                        focusedTakeoverID = nil
                        mapRecenterSeed += 1
                    }
                )
                .padding(10)
            }
        }
        .overlay(alignment: .topTrailing) {
            if track.count >= 2 {
                HStack(spacing: 6) {
                    Image(systemName: "location.viewfinder")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.black.opacity(0.66), in: Circle())
                        .contentShape(Circle())
                        .highPriorityGesture(
                            TapGesture().onEnded {
                                #if os(iOS)
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                #endif
                                focusedTakeoverID = nil
                                mapRecenterSeed += 1
                            }
                        )

                    HStack(spacing: 4) {
                        Image(systemName: isMapExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .bold))
                        Text(isMapExpanded ? "收起" : "大图")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .frame(height: 34)
                    .background(Color.black.opacity(0.66), in: Capsule())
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

    private func speedLegendDot(color: Color, text: String, hasWhiteRing: Bool = false) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .overlay(
                    Group {
                        if hasWhiteRing {
                            Circle().stroke(Color.white, lineWidth: 1.3)
                        }
                    }
                )
            Text(text)
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
        }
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

    private func fsdBreakdownCard(
        takeovers: [ManualTakeoverSegment],
        scrollProxy: ScrollViewProxy
    ) -> some View {
        let era = drive.fsdEra(activatedAt: store.fsdActivatedAt, telemetryEnabledAt: store.telemetryEnabledAt)
        let actDate = store.fsdActivatedDateString ?? "启用日"
        let telTime = store.telemetryEnabledDisplayText ?? "开启实时遥测"
        let socSummary: String? = {
            guard let s = drive.startSoc, let e = drive.endSoc else { return nil }
            return "\(s)%→\(e)%"
        }()
        let takeoverTint = Color(red: 234/255, green: 88/255, blue: 12/255)
        let takeoverBarTint = Color(red: 249/255, green: 115/255, blue: 22/255)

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
                let rawManualVal = max(0.0, drive.manualKm ?? (drive.distanceKm - fsdKm))
                let confirmedTakeoverKm = takeovers.reduce(0.0) { $0 + $1.distanceKm }
                let hasConfirmedTakeover = !takeovers.isEmpty || (isLoadingTrack && rawManualVal >= ManualTakeoverLocator.minimumTakeoverKm)
                let displayedManualKm = hasConfirmedTakeover ? max(rawManualVal, confirmedTakeoverKm) : 0.0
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
                                caption: "手动接管",
                                value: formatBalancedKm(displayedManualKm),
                                valueTint: hasConfirmedTakeover ? takeoverTint : TetePalette.emerald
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

                // Row 3: Dual-Color FSD vs Manual Takeover Progress Bar (guarantees >=8pt visible orange tip when confirmed takeover > 0)
                GeometryReader { geo in
                    let totalW = geo.size.width
                    let clampedPct = min(100.0, max(0.0, pct))
                    let manW: CGFloat = hasConfirmedTakeover
                        ? max(8.0, totalW * CGFloat(100.0 - clampedPct) / 100.0)
                        : 0.0
                    let spacing: CGFloat = (hasConfirmedTakeover && clampedPct > 0.5) ? 2.0 : 0.0
                    let fsdW = max(0.0, min(totalW - manW - spacing, totalW * CGFloat(clampedPct) / 100.0))

                    ZStack(alignment: .leading) {
                        Capsule().fill(TetePalette.subtle)
                        HStack(spacing: spacing) {
                            if fsdW > 0.5 {
                                Rectangle()
                                    .fill(TetePalette.accent)
                                    .frame(width: fsdW)
                            }
                            if manW > 0.5 {
                                Rectangle()
                                    .fill(takeoverBarTint)
                                    .frame(width: manW)
                            }
                        }
                        .clipShape(Capsule())
                    }
                }
                .frame(height: 8)

                // Row 4: Collapsible / Expandable Manual Takeover Summary & Details ("总共几处接管和接管详情，可以收起和展开")
                takeoverExplanationBanner(
                    takeovers: takeovers,
                    manualKm: displayedManualKm,
                    hasManual: hasConfirmedTakeover,
                    takeoverTint: takeoverTint,
                    scrollProxy: scrollProxy
                )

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
                .minimumScaleFactor(0.85)
            Text(value)
                .font(.system(size: 12.8, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(valueTint)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func takeoverExplanationBanner(
        takeovers: [ManualTakeoverSegment],
        manualKm: Double,
        hasManual: Bool,
        takeoverTint: Color,
        scrollProxy: ScrollViewProxy
    ) -> some View {
        if !hasManual {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(TetePalette.emerald)
                Text("全程 FSD 零手动接管 · 智驾连续完成全部行程")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .background(TetePalette.emerald.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else if takeovers.isEmpty {
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(takeoverTint)
                Text(
                    isLoadingTrack
                        ? "正在分析手动接管路段与持续时长（\(formatBalancedKm(manualKm))）..."
                        : "本程含手动控制 \(formatBalancedKm(manualKm))（暂无 GPS 轨迹点定位具体路段）"
                )
                .font(.system(size: 11.3, weight: .medium).monospacedDigit())
                .foregroundStyle(TetePalette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.80)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(takeoverTint.opacity(0.09), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(takeoverTint.opacity(0.24), lineWidth: 1)
            )
        } else {
            let totalSec = takeovers.reduce(0) { $0 + $1.durationSeconds }
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    #if os(iOS)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    #endif
                    withAnimation(.easeInOut(duration: 0.22)) {
                        isTakeoverListExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(takeoverTint)
                        Text("共 \(takeovers.count) 处手动接管 · 累计 \(ManualTakeoverSegment.formatDuration(seconds: totalSec)) (\(formatBalancedKm(manualKm)))")
                            .font(.system(size: 11.8, weight: .bold).monospacedDigit())
                            .foregroundStyle(TetePalette.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.76)
                        Spacer(minLength: 4)
                        HStack(spacing: 3) {
                            Text(isTakeoverListExpanded ? "收起" : "展开")
                                .font(.system(size: 11, weight: .bold))
                            Image(systemName: isTakeoverListExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9.5, weight: .bold))
                        }
                        .foregroundStyle(takeoverTint)
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isTakeoverListExpanded {
                    Rectangle()
                        .fill(takeoverTint.opacity(0.18))
                        .frame(height: 1)

                    ForEach(takeovers) { seg in
                        let isFocused = (focusedTakeoverID == seg.id)
                        Button {
                            #if os(iOS)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            #endif
                            mapColorMode = .fsdHighlight
                            focusedTakeoverID = isFocused ? nil : seg.id
                            mapRecenterSeed += 1
                            withAnimation(.easeInOut(duration: 0.24)) {
                                scrollProxy.scrollTo("driveDetailMapTop", anchor: .top)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text("#\(seg.id)")
                                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(takeoverTint, in: Capsule())
                                    .fixedSize()

                                Text("\(seg.formattedClockTime()) \(seg.phase.shortTitle) · \(seg.formattedDuration) · \(seg.formattedDistanceKmTwoDecimals)")
                                    .font(.system(size: 11.2, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(TetePalette.textPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)

                                Spacer(minLength: 4)

                                Text(isFocused ? "聚焦中" : "定位 ›")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(isFocused ? Color.white : takeoverTint)
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 2.5)
                                    .background(isFocused ? takeoverTint : takeoverTint.opacity(0.14), in: Capsule())
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8.5)
            .background(takeoverTint.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(takeoverTint.opacity(0.24), lineWidth: 1)
            )
        }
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

    final class Coordinator {
        var lastLat: Double?
        var lastLon: Double?
        var lastTrigger: Int = 0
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
        map.overrideUserInterfaceStyle = isDark ? .dark : .light
        let coord = context.coordinator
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
    struct Segment {
        let start: MKMapPoint
        let end: MKMapPoint
        let speedKmh: Int
    }

    struct TakeoverHighlight {
        let startSegIndex: Int
        let endSegIndex: Int
        let anchorMapPoint: MKMapPoint
        let isFullManual: Bool
    }

    let coordinate: CLLocationCoordinate2D
    let boundingMapRect: MKMapRect
    let segments: [Segment]
    let takeovers: [TakeoverHighlight]
    let hasFSDTelemetry: Bool

    init(
        points: [(coord: CLLocationCoordinate2D, speed: Int)],
        takeovers: [ManualTakeoverSegment] = [],
        hasFSDTelemetry: Bool = false
    ) {
        guard points.count >= 2 else {
            self.coordinate = points.first?.coord ?? CLLocationCoordinate2D(latitude: 30.58, longitude: 114.27)
            self.boundingMapRect = .world
            self.segments = []
            self.takeovers = []
            self.hasFSDTelemetry = hasFSDTelemetry
            super.init()
            return
        }

        var segs: [Segment] = []
        segs.reserveCapacity(points.count - 1)
        var minX = Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude

        for i in 0..<(points.count - 1) {
            let mp0 = MKMapPoint(points[i].coord)
            let mp1 = MKMapPoint(points[i + 1].coord)
            let avgSpd = (points[i].speed + points[i + 1].speed) / 2
            segs.append(Segment(start: mp0, end: mp1, speedKmh: avgSpd))
            minX = min(minX, mp0.x, mp1.x)
            minY = min(minY, mp0.y, mp1.y)
            maxX = max(maxX, mp0.x, mp1.x)
            maxY = max(maxY, mp0.y, mp1.y)
        }

        let maxSegIdx = max(0, segs.count - 1)
        let mappedTakeovers: [TakeoverHighlight] = takeovers.compactMap { seg in
            guard !segs.isEmpty else { return nil }
            let sIdx = max(0, min(maxSegIdx, seg.startIndex))
            let eIdx = max(sIdx, min(maxSegIdx, seg.endIndex - 1))
            let gcj = CoordinateTransform.wgs84ToGCJ02(latitude: seg.anchorLatitude, longitude: seg.anchorLongitude)
            let mp = MKMapPoint(CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude))
            return TakeoverHighlight(
                startSegIndex: sIdx,
                endSegIndex: eIdx,
                anchorMapPoint: mp,
                isFullManual: seg.phase == .fullManual
            )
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
        self.takeovers = mappedTakeovers
        self.hasFSDTelemetry = hasFSDTelemetry
        super.init()
    }
}

final class SpeedRouteOverlayRenderer: MKOverlayRenderer {
    private let routeOverlay: SpeedRouteOverlay
    var colorMode: DriveMapColorMode

    init(routeOverlay: SpeedRouteOverlay, colorMode: DriveMapColorMode) {
        self.routeOverlay = routeOverlay
        self.colorMode = colorMode
        super.init(overlay: routeOverlay)
    }

    private static let fsdBlue = UIColor(red: 37/255, green: 99/255, blue: 235/255, alpha: 0.96)
    private static let untrackedEmerald = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 0.94)
    private static let manualFlameOrange = UIColor(red: 249/255, green: 115/255, blue: 22/255, alpha: 1.0)
    private static let manualCoreDeep = UIColor(red: 234/255, green: 88/255, blue: 12/255, alpha: 1.0)

    private static func color(forSpeed speed: Int) -> UIColor {
        if speed < 20 {
            return UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 0.96)   // Congestion Red
        } else if speed < 38 {
            return UIColor(red: 249/255, green: 115/255, blue: 22/255, alpha: 0.96)  // Slow Orange
        } else if speed < 55 {
            return UIColor(red: 234/255, green: 179/255, blue: 8/255, alpha: 0.96)   // Urban Amber-Lime
        } else if speed < 80 {
            return UIColor(red: 34/255, green: 197/255, blue: 94/255, alpha: 0.96)   // Smooth Green
        } else {
            return UIColor(red: 14/255, green: 165/255, blue: 233/255, alpha: 0.96)  // Highway Electric Cyan
        }
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard !routeOverlay.segments.isEmpty else { return }
        let coreWidth = max(2.0, 5.2 / zoomScale)
        let casingWidth = coreWidth * 1.38

        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)

        // Base dark outer casing so route colors pop against both light & dark road maps
        let fullPath = CGMutablePath()
        for (idx, seg) in routeOverlay.segments.enumerated() {
            let p0 = point(for: seg.start)
            let p1 = point(for: seg.end)
            if idx == 0 { fullPath.move(to: p0) }
            fullPath.addLine(to: p1)
        }
        context.setStrokeColor(UIColor(white: 0.08, alpha: 0.32).cgColor)
        context.setLineWidth(casingWidth)
        context.addPath(fullPath)
        context.strokePath()

        switch colorMode {
        case .speedGradient:
            context.setLineWidth(coreWidth)
            for seg in routeOverlay.segments {
                let p0 = point(for: seg.start)
                let p1 = point(for: seg.end)
                context.setStrokeColor(Self.color(forSpeed: seg.speedKmh).cgColor)
                context.move(to: p0)
                context.addLine(to: p1)
                context.strokePath()
            }

        case .fsdHighlight:
            // 1. Base FSD route (Electric Blue for FSD telemetry trips; Emerald for historical pre-telemetry trips)
            let isAllManual = routeOverlay.takeovers.count == 1 && routeOverlay.takeovers[0].isFullManual
            let baseColor: UIColor = isAllManual
                ? Self.manualFlameOrange
                : (routeOverlay.hasFSDTelemetry ? Self.fsdBlue : Self.untrackedEmerald)
            context.setStrokeColor(baseColor.cgColor)
            context.setLineWidth(coreWidth)
            context.addPath(fullPath)
            context.strokePath()

            // 2. High-salience Manual Takeover Sub-segment Overlay + Bullseye Radar Beacon (impossible to miss even for 20-30m takeovers!)
            for tk in routeOverlay.takeovers where !tk.isFullManual {
                let tkPath = CGMutablePath()
                for idx in tk.startSegIndex...tk.endSegIndex {
                    let seg = routeOverlay.segments[idx]
                    let p0 = point(for: seg.start)
                    let p1 = point(for: seg.end)
                    if idx == tk.startSegIndex { tkPath.move(to: p0) }
                    tkPath.addLine(to: p1)
                }

                // Pure-white separation halo cutting cleanly across the blue FSD stroke
                context.setStrokeColor(UIColor.white.withAlphaComponent(0.96).cgColor)
                context.setLineWidth(coreWidth * 2.25)
                context.addPath(tkPath)
                context.strokePath()

                // Vivid Flame-Orange core stroke
                context.setStrokeColor(Self.manualFlameOrange.cgColor)
                context.setLineWidth(coreWidth * 1.48)
                context.addPath(tkPath)
                context.strokePath()

                // Screen-space bullseye beacon at takeover anchor so sub-50m manual segments stay prominent at whole-city zoom
                let center = point(for: tk.anchorMapPoint)
                let outerR = 11.5 / zoomScale
                let whiteR = 6.2 / zoomScale
                let coreR = 4.2 / zoomScale

                context.setFillColor(Self.manualFlameOrange.withAlphaComponent(0.28).cgColor)
                context.fillEllipse(in: CGRect(x: center.x - outerR, y: center.y - outerR, width: outerR * 2, height: outerR * 2))

                context.setFillColor(UIColor.white.cgColor)
                context.fillEllipse(in: CGRect(x: center.x - whiteR, y: center.y - whiteR, width: whiteR * 2, height: whiteR * 2))

                context.setFillColor(Self.manualCoreDeep.cgColor)
                context.fillEllipse(in: CGRect(x: center.x - coreR, y: center.y - coreR, width: coreR * 2, height: coreR * 2))
            }
        }

        context.restoreGState()
    }
}

final class RouteBadgeAnnotation: NSObject, MKAnnotation {
    enum BadgeKind {
        case start
        case end
        case peakSpeed(Int)
        case takeover(label: String, showLabel: Bool, avoidEndpointPin: Bool)
    }

    dynamic var coordinate: CLLocationCoordinate2D
    let kind: BadgeKind
    let title: String?
    let subtitle: String?
    let takeoverKey: String?

    init(
        coordinate: CLLocationCoordinate2D,
        kind: BadgeKind,
        title: String? = nil,
        subtitle: String? = nil,
        takeoverKey: String? = nil
    ) {
        self.coordinate = coordinate
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.takeoverKey = takeoverKey
        super.init()
    }

    /// Crisp 32×32pt thumb-friendly tap canvas rendering a centered 14pt white-ringed flame-orange dot for dot-only mode.
    static func renderTakeoverDot() -> UIImage {
        let canvasSz = CGSize(width: 32, height: 32)
        let fill = UIColor(red: 234/255, green: 88/255, blue: 12/255, alpha: 1.0)
        return UIGraphicsImageRenderer(size: canvasSz).image { ctx in
            let cg = ctx.cgContext
            let center = CGPoint(x: 16, y: 16)
            cg.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 3.5, color: UIColor.black.withAlphaComponent(0.32).cgColor)
            let whiteR: CGFloat = 7.2
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(x: center.x - whiteR, y: center.y - whiteR, width: whiteR * 2, height: whiteR * 2)).fill()

            cg.setShadow(offset: .zero, blur: 0, color: nil)
            let coreR: CGFloat = 4.9
            fill.setFill()
            UIBezierPath(ovalIn: CGRect(x: center.x - coreR, y: center.y - coreR, width: coreR * 2, height: coreR * 2)).fill()
        }
    }

    static func renderTakeoverPill(label: String) -> UIImage {
        let displayText = "⚠ \(label)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 11.2, weight: .bold),
            .foregroundColor: UIColor.white
        ]
        let tSz = displayText.size(withAttributes: attrs)
        let pillW = tSz.width + 18
        let pillH: CGFloat = 24
        let canvasSz = CGSize(width: pillW + 8, height: pillH + 10)
        let fill = UIColor(red: 234/255, green: 88/255, blue: 12/255, alpha: 1.0)

        return UIGraphicsImageRenderer(size: canvasSz).image { ctx in
            let cg = ctx.cgContext
            cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 5, color: UIColor.black.withAlphaComponent(0.30).cgColor)

            let pillRect = CGRect(x: 4, y: 2, width: pillW, height: pillH)
            let outerPath = UIBezierPath(roundedRect: pillRect.insetBy(dx: -1.3, dy: -1.3), cornerRadius: (pillH + 2.6) / 2.0)

            let outerPointer = UIBezierPath()
            outerPointer.move(to: CGPoint(x: canvasSz.width / 2.0 - 5.2, y: pillRect.maxY - 0.5))
            outerPointer.addLine(to: CGPoint(x: canvasSz.width / 2.0, y: pillRect.maxY + 6.2))
            outerPointer.addLine(to: CGPoint(x: canvasSz.width / 2.0 + 5.2, y: pillRect.maxY - 0.5))
            outerPointer.close()

            UIColor.white.setFill()
            outerPointer.fill()
            outerPath.fill()

            cg.setShadow(offset: .zero, blur: 0, color: nil)

            let innerPath = UIBezierPath(roundedRect: pillRect, cornerRadius: pillH / 2.0)
            let innerPointer = UIBezierPath()
            innerPointer.move(to: CGPoint(x: canvasSz.width / 2.0 - 3.8, y: pillRect.maxY - 1.2))
            innerPointer.addLine(to: CGPoint(x: canvasSz.width / 2.0, y: pillRect.maxY + 4.4))
            innerPointer.addLine(to: CGPoint(x: canvasSz.width / 2.0 + 3.8, y: pillRect.maxY - 1.2))
            innerPointer.close()

            fill.setFill()
            innerPointer.fill()
            innerPath.fill()

            displayText.draw(
                at: CGPoint(x: pillRect.midX - tSz.width / 2.0, y: pillRect.midY - tSz.height / 2.0),
                withAttributes: attrs
            )
        }
    }
}

struct SpeedGradientRouteMapView: UIViewRepresentable {
    let track: [DriveTrackPoint]
    let takeovers: [ManualTakeoverSegment]
    let hasFSDTelemetry: Bool
    let colorMode: DriveMapColorMode
    let showTakeoverTextLabels: Bool
    let focusedTakeover: ManualTakeoverSegment?
    let recenterSeed: Int
    let peakPoint: DriveTrackPoint?
    let maxSpeedKmh: Int
    let isDark: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.isRotateEnabled = false
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        map.overrideUserInterfaceStyle = isDark ? .dark : .light
        guard track.count >= 2 else { return }

        let takeoverKey = takeovers.map { "\($0.startIndex)-\($0.endIndex)-\($0.durationSeconds)" }.joined(separator: "|")
        let geometrySig = "\(track.first?.id ?? 0)-\(track.last?.id ?? 0)-\(track.count)-\(hasFSDTelemetry)-\(takeoverKey)"
        let annotationSig = "\(geometrySig)-\(colorMode.rawValue)-\(showTakeoverTextLabels)-\(maxSpeedKmh)"

        let needsGeometryRebuild = (context.coordinator.lastGeometrySignature != geometrySig)
        let needsAnnotationRebuild = needsGeometryRebuild || (context.coordinator.lastAnnotationSignature != annotationSig)
        let needsStyleRepaint = (context.coordinator.colorMode != colorMode)
        let needsViewportUpdate = (context.coordinator.lastRecenterSeed != recenterSeed)
            || (context.coordinator.lastFocusedTakeoverID != focusedTakeover?.id)
            || (context.coordinator.lastInitialFitKey != "\(track.first?.id ?? 0)-\(track.count)")

        context.coordinator.colorMode = colorMode

        if needsGeometryRebuild {
            context.coordinator.lastGeometrySignature = geometrySig
            map.removeOverlays(map.overlays)
            let gcjPoints: [(coord: CLLocationCoordinate2D, speed: Int)] = track.map { pt in
                let gcj = CoordinateTransform.wgs84ToGCJ02(latitude: pt.latitude, longitude: pt.longitude)
                return (CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude), pt.speedKmh)
            }
            let overlay = SpeedRouteOverlay(
                points: gcjPoints,
                takeovers: takeovers,
                hasFSDTelemetry: hasFSDTelemetry
            )
            context.coordinator.currentOverlay = overlay
            context.coordinator.cachedGCJCoords = gcjPoints.map(\.coord)
            map.addOverlay(overlay)
        } else if needsStyleRepaint {
            if let overlay = context.coordinator.currentOverlay,
               let renderer = (map.renderer(for: overlay) as? SpeedRouteOverlayRenderer) ?? context.coordinator.activeRenderer {
                renderer.colorMode = colorMode
                renderer.setNeedsDisplay()
                renderer.setNeedsDisplay(overlay.boundingMapRect)
            } else if let overlay = context.coordinator.currentOverlay {
                map.removeOverlay(overlay)
                map.addOverlay(overlay)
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

            if colorMode == .fsdHighlight {
                for seg in takeovers {
                    let gcj = CoordinateTransform.wgs84ToGCJ02(latitude: seg.anchorLatitude, longitude: seg.anchorLongitude)
                    let label = takeovers.count <= 2
                        ? "\(seg.mapCalloutLabel) · \(seg.formattedDistanceKmTwoDecimals)"
                        : seg.mapCalloutLabel
                    let nearEndpoint = (seg.phase == .departure || seg.phase == .arrival)
                    anns.append(
                        RouteBadgeAnnotation(
                            coordinate: CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude),
                            kind: .takeover(label: label, showLabel: showTakeoverTextLabels, avoidEndpointPin: nearEndpoint),
                            title: seg.calloutBubbleTitle,
                            subtitle: seg.calloutBubbleSubtitle(),
                            takeoverKey: "\(seg.id)"
                        )
                    )
                }
            } else if maxSpeedKmh > 0, let pk = peakPoint {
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
            context.coordinator.lastInitialFitKey = "\(track.first?.id ?? 0)-\(track.count)"
            context.coordinator.lastRecenterSeed = recenterSeed
            context.coordinator.lastFocusedTakeoverID = focusedTakeover?.id

            if let focused = focusedTakeover {
                let gcj = CoordinateTransform.wgs84ToGCJ02(latitude: focused.anchorLatitude, longitude: focused.anchorLongitude)
                let spanDeg = max(0.0042, min(0.045, focused.distanceKm * 0.016))
                let region = MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude),
                    span: MKCoordinateSpan(latitudeDelta: spanDeg, longitudeDelta: spanDeg)
                )
                map.setRegion(region, animated: !isFirstFit)
                if let matched = map.annotations.compactMap({ $0 as? RouteBadgeAnnotation }).first(where: { $0.takeoverKey == "\(focused.id)" }) {
                    map.selectAnnotation(matched, animated: true)
                }
            } else {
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
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var lastGeometrySignature: String?
        var lastAnnotationSignature: String?
        var lastInitialFitKey: String?
        var lastRecenterSeed: Int = -1
        var lastFocusedTakeoverID: Int? = nil
        var colorMode: DriveMapColorMode = .fsdHighlight
        var currentOverlay: SpeedRouteOverlay?
        var cachedGCJCoords: [CLLocationCoordinate2D] = []
        weak var activeRenderer: SpeedRouteOverlayRenderer?

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let speedOverlay = overlay as? SpeedRouteOverlay {
                let r = SpeedRouteOverlayRenderer(routeOverlay: speedOverlay, colorMode: colorMode)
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
                view.canShowCallout = false
                view.image = Self.renderPinCircle(text: "起", fill: UIColor(red: 22/255, green: 163/255, blue: 74/255, alpha: 1.0))
                view.centerOffset = CGPoint(x: 0, y: -14)
                view.zPriority = .defaultSelected
            case .end:
                view.canShowCallout = false
                view.image = Self.renderPinCircle(text: "终", fill: UIColor(red: 21/255, green: 128/255, blue: 61/255, alpha: 1.0))
                view.centerOffset = CGPoint(x: 0, y: -14)
                view.zPriority = .defaultSelected
            case .peakSpeed(let kmh):
                view.canShowCallout = false
                view.image = Self.renderPeakSpeedPill(kmh: kmh)
                view.centerOffset = CGPoint(x: 0, y: -18)
                view.zPriority = .max
            case .takeover(let label, let showLabel, let avoidEndpointPin):
                view.canShowCallout = true
                if showLabel {
                    view.image = RouteBadgeAnnotation.renderTakeoverPill(label: label)
                    view.centerOffset = CGPoint(x: 0, y: avoidEndpointPin ? -42 : -18)
                } else {
                    view.image = RouteBadgeAnnotation.renderTakeoverDot()
                    view.centerOffset = .zero
                }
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
