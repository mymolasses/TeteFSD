import SwiftUI
import MapKit
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

struct OverviewTabView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("tetefsd.themeMode") private var themeModeRaw: String = AppThemeMode.system.rawValue
    @State private var showFSDBreakdownNote = false
    @State private var mapRecenterTrigger: Int = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    headerBar
                    vehicleHeroCard
                    fsdOverviewSection
                    if !store.drives.isEmpty {
                        todayAndLatestDriveCard
                    }
                    telemetryGridCard
                    vehicleMapCard
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(TetePalette.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .refreshable {
                await store.refreshAll()
            }
        }
    }

    private var headerBar: some View {
        let ov = store.overview
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 8) {
                    Text(store.displayCarName)
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(TetePalette.textPrimary)
                    if let sw = ov?.softwareVersion, !sw.isEmpty {
                        let shortVer = sw.split(separator: " ").first.map(String.init) ?? sw
                        Text("固件 \(shortVer)")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(TetePalette.subtle, in: Capsule())
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                }
                Text(subtitleText)
                    .font(.system(size: 13))
                    .foregroundStyle(TetePalette.textSecondary)
            }
            Spacer()
            HStack(spacing: 8) {
                Button {
                    toggleDayNight()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: colorScheme == .dark ? "moon.fill" : "sun.max.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text(colorScheme == .dark ? "暗夜" : "白昼")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(TetePalette.textPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(TetePalette.subtle, in: Capsule())
                }
                .buttonStyle(PressableScaleStyle())

                Button {
                    Task { await store.refreshAll() }
                } label: {
                    Group {
                        if store.isLoading {
                            ProgressView().scaleEffect(0.8)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 13, weight: .semibold))
                        }
                    }
                    .foregroundStyle(TetePalette.textPrimary)
                    .frame(width: 34, height: 34)
                    .background(TetePalette.subtle, in: Circle())
                }
                .buttonStyle(PressableScaleStyle())
            }
        }
        .padding(.top, 6)
    }

    private var subtitleText: String {
        if let dt = store.overview?.updatedAt {
            let t = dt.formatted(date: .omitted, time: .shortened)
            return store.isLoading ? "正在同步最新车况 · 上次更新 \(t)" : "数据更新于 \(t)"
        }
        return store.isLoading ? "正在同步实时车况..." : "下拉刷新同步实时车况"
    }

    private var vehicleHeroCard: some View {
        let ov = store.overview
        let soc = min(100, max(0, ov?.batteryLevel ?? 0))
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(soc)")
                            .font(.system(size: 48, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.textPrimary)
                        Text("%")
                            .font(.system(size: 22, weight: .semibold, design: .rounded))
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                    Text(String(format: "%.0f km 续航", ov?.ratedRangeKm ?? 0))
                        .font(.system(size: 15, weight: .medium).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusDotColor(ov?.state))
                        .frame(width: 7, height: 7)
                    Text(stateWithDurationText(ov))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(statusDotColor(ov?.state).opacity(0.14), in: Capsule())
                .foregroundStyle(statusDotColor(ov?.state))
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(TetePalette.subtle)
                    Capsule()
                        .fill(TetePalette.emerald)
                        .frame(width: geo.size.width * CGFloat(soc) / 100.0)
                        .animation(.easeOut(duration: 0.3), value: soc)
                }
            }
            .frame(height: 8)

            HStack {
                Text(String(format: "总里程 %.1f km", ov?.odometerKm ?? 0))
                Spacer()
                if let eff = ov?.efficiencyWhPerKm {
                    Text(String(format: "基准能耗 %.0f Wh/km", eff))
                }
            }
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(TetePalette.textSecondary)
        }
        .surfaceCard(padding: 20)
    }

    private var fsdOverviewSection: some View {
        let sum = store.fsdSummary
        let pct = sum?.fsdPercentage ?? computedLocalFSDPercentage
        let fsdKm = sum?.fsdKm ?? computedLocalFSDKm
        let totalKm = sum?.totalKm ?? computedLocalTrackedTotalKm
        let manualKm = max(0, totalKm - fsdKm)
        let count = sum?.trackedDrives ?? store.drives.filter { $0.fsdPercentage != nil }.count
        let actDate = store.fsdActivatedDateString
        let telTime = store.telemetryEnabledDisplayText
        let trackedTotal = sum?.trackedTotalKm ?? 0
        let trackedFsd = sum?.trackedFsdKm ?? 0
        let untrackedTotal = sum?.untrackedTotalKm ?? max(0, totalKm - trackedTotal)
        let untrackedFsd = sum?.untrackedFsdKm ?? max(0, fsdKm - trackedFsd)
        let preExcluded = sum?.preFsdExcludedKm ?? 0

        return VStack(alignment: .leading, spacing: 14) {
            NavigationLink {
                FSDAnalyticsView()
            } label: {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("FSD 智驾表现")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(TetePalette.textPrimary)
                            if let actDate {
                                Text("自 \(actDate) 启用以来 · 已剔除开通前里程")
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundStyle(TetePalette.textSecondary)
                            }
                        }
                        Spacer()
                        if let ver = sum?.fsdVersion, !ver.isEmpty {
                            let label = ver.hasPrefix("202") ? "固件 \(ver)" : (ver.lowercased().hasPrefix("v") ? "FSD \(ver)" : "FSD v\(ver)")
                            Text(label)
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(TetePalette.accentSoft, in: Capsule())
                                .foregroundStyle(TetePalette.accent)
                        }
                        HStack(spacing: 3) {
                            Text("日/月/年/全量")
                                .font(.system(size: 12, weight: .medium))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(TetePalette.textSecondary)
                    }

                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 2) {
                                Text(String(format: "%.1f", pct))
                                    .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                                Text("%")
                                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                            }
                            .foregroundStyle(TetePalette.accent)
                            Text(actDate != nil ? "FSD 启用以来真实总占比" : "累计智驾里程占比")
                                .font(.system(size: 12))
                                .foregroundStyle(TetePalette.textSecondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text(String(format: "FSD %.1f km", fsdKm))
                                    .font(.system(size: 16.5, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(TetePalette.accent)
                                Text(String(format: "/ %.1f km", totalKm))
                                    .font(.system(size: 13.5, weight: .medium, design: .rounded).monospacedDigit())
                                    .foregroundStyle(TetePalette.textSecondary)
                            }
                            Text(
                                actDate != nil
                                    ? "智驾里程 / 启用后总行驶"
                                    : String(format: "已记录 %d 段智驾行程", count)
                            )
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(TetePalette.textTertiary)
                        }
                    }

                    VStack(spacing: 8) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(TetePalette.subtle)
                                Capsule()
                                    .fill(TetePalette.accent)
                                    .frame(width: geo.size.width * CGFloat(min(100, max(0, pct))) / 100.0)
                            }
                        }
                        .frame(height: 8)

                        HStack {
                            Text(String(format: "FSD 智驾 %.1f km", fsdKm))
                            Spacer()
                            Text(String(format: "人工驾驶 %.1f km", manualKm))
                        }
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)

                        HStack {
                            Text(String(format: "开启遥测后总里程 %.1f km", trackedTotal > 0 ? trackedTotal : computedLocalTrackedTotalKm))
                            Spacer()
                            Text(String(format: "启用后实际总里程 %.1f km", totalKm))
                        }
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(TetePalette.textTertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableScaleStyle())

            // 三阶段数据口径说明（默认折叠隐藏，点击展开全部）
            if sum != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showFSDBreakdownNote.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(TetePalette.accent)
                            Text("FSD 统计口径与阶段明细")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(TetePalette.textSecondary)
                            Spacer()
                            Text(showFSDBreakdownNote ? "收起" : "展开")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(TetePalette.accent)
                            Image(systemName: showFSDBreakdownNote ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(TetePalette.accent)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showFSDBreakdownNote {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Circle().fill(TetePalette.accent).frame(width: 6, height: 6)
                                Text("已开遥测单程" + (telTime.map { " (\($0)起)" } ?? ""))
                                    .foregroundStyle(TetePalette.textSecondary)
                                Spacer()
                                Text(
                                    count > 0
                                        ? String(format: "%d段 · FSD %.1f / %.1f km", count, trackedFsd, trackedTotal)
                                        : "新行程停车自动逐段记录"
                                )
                                .foregroundStyle(TetePalette.textPrimary)
                            }
                            if untrackedTotal > 0.05 {
                                HStack {
                                    Circle().fill(TetePalette.emerald).frame(width: 6, height: 6)
                                    Text("未开遥测期累计" + (actDate.map { " (\($0)起)" } ?? ""))
                                        .foregroundStyle(TetePalette.textSecondary)
                                    Spacer()
                                    Text(String(format: "FSD %.1f / %.1f km", untrackedFsd, untrackedTotal))
                                        .foregroundStyle(TetePalette.textPrimary)
                                }
                            }
                            if let actDate {
                                HStack {
                                    Circle().fill(TetePalette.textTertiary).frame(width: 6, height: 6)
                                    Text("未开通 FSD 期 (\(actDate)前)")
                                        .foregroundStyle(TetePalette.textSecondary)
                                    Spacer()
                                    Text(
                                        preExcluded > 0.5
                                            ? String(format: "已剔除 %.0f km 不计入分母", preExcluded)
                                            : "已自动剔除不计入分母"
                                    )
                                    .foregroundStyle(TetePalette.textTertiary)
                                }
                            }
                        }
                        .font(.system(size: 11).monospacedDigit())
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if !(store.fleetStatus?.telemetryConfigured ?? false) && count == 0 && fsdKm < 0.1 {
                Text("前往「设置」完成车内虚拟钥匙配对并开启实时遥测后，每次停车将自动计算并推送本次 FSD 占比。")
                    .font(.system(size: 12))
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineSpacing(3)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .surfaceCard(padding: 20)
    }

    private var todayAndLatestDriveCard: some View {
        let cal = Calendar.current
        let todayDrives = store.drives.filter { cal.isDateInToday($0.startDate) }
        let todayKm = todayDrives.map(\.distanceKm).reduce(0, +)
        let todayTracked = todayDrives.filter { $0.fsdKm != nil }
        let todayTrackedTotal = todayTracked.map(\.distanceKm).reduce(0, +)
        let todayTrackedFsd = todayTracked.compactMap(\.fsdKm).reduce(0, +)
        let todayFsdPct: Double? = todayTrackedTotal > 0.05 ? min(100, (todayTrackedFsd / todayTrackedTotal) * 100.0) : nil

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "point.topleft.down.curvedto.point.bottomright.up.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(TetePalette.accent)
                    Text("今日出行与最近行程")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                }
                Spacer()
                if !todayDrives.isEmpty {
                    HStack(spacing: 4) {
                        Text(String(format: "今日 %d 段 · %.1f km", todayDrives.count, todayKm))
                        if let todayFsdPct {
                            Text(String(format: "· FSD %.0f%%", todayFsdPct))
                                .foregroundStyle(TetePalette.accent)
                        }
                    }
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(TetePalette.subtle, in: Capsule())
                    .foregroundStyle(TetePalette.textSecondary)
                } else {
                    Text("今日暂无新行程")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(TetePalette.textTertiary)
                }
            }

            if let latest = store.drives.first {
                NavigationLink {
                    DriveDetailView(drive: latest)
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(TetePalette.accentSoft)
                                .frame(width: 38, height: 38)
                            Image(systemName: "location.north.line.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(TetePalette.accent)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(latest.startAddress) → \(latest.endAddress)")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(TetePalette.textPrimary)
                                .lineLimit(1)
                            Text("\(latest.startDate.formatted(.dateTime.month().day().hour().minute())) · \(String(format: "%.1f km", latest.distanceKm)) · \(latest.durationMin) 分钟")
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundStyle(TetePalette.textSecondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 6)

                        if let pct = latest.fsdPercentage {
                            Text(String(format: "FSD %.0f%%", pct))
                                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(TetePalette.accentSoft, in: Capsule())
                                .foregroundStyle(TetePalette.accent)
                        } else if let s = latest.startSoc, let e = latest.endSoc {
                            Text("\(s)%→\(e)%")
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(TetePalette.textSecondary)
                        }

                        Image(systemName: "chevron.right")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(TetePalette.textTertiary)
                    }
                    .padding(12)
                    .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableScaleStyle())

                NavigationLink {
                    MultiDriveSummaryView(initialPreset: todayDrives.isEmpty ? .last7Days : .daily)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "map.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("多段行程合并路线与区间 FSD 汇总（每日 / 近七天 / 近一月 / 当月）")
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    .foregroundStyle(TetePalette.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8.5)
                    .background(TetePalette.accentSoft, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .surfaceCard(padding: 16)
    }

    private var telemetryGridCard: some View {
        let ov = store.overview
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            metricTile(title: "车内 / 车外温度", value: tempText(inside: ov?.insideTemp, outside: ov?.outsideTemp))
            metricTile(title: "当前海拔 / 历史行程", value: elevationAndDrivesText(ov))
            metricTile(title: "前轮胎压 (左 / 右)", value: tpmsPair(ov?.tpmsFL, ov?.tpmsFR))
            metricTile(title: "后轮胎压 (左 / 右)", value: tpmsPair(ov?.tpmsRL, ov?.tpmsRR))
            metricTile(title: "基准能耗 / 额定续航", value: efficiencyAndRangeText(ov))
            if let latestCharge = store.charges.first {
                NavigationLink {
                    ChargeDetailView(charge: latestCharge)
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 4) {
                            Text("最近一次补能")
                                .font(.system(size: 12))
                                .foregroundStyle(TetePalette.textSecondary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(TetePalette.textTertiary)
                        }
                        Text(String(format: "+%.1f kWh · %d%%→%d%%", latestCharge.energyAddedKwh, latestCharge.startSoc, latestCharge.endSoc))
                            .font(.system(size: 15.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(TetePalette.emerald)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .surfaceCard(padding: 16)
                }
                .buttonStyle(PressableScaleStyle())
            } else {
                metricTile(title: "最近一次补能", value: "暂无记录")
            }
        }
    }

    private var vehicleMapCard: some View {
        let rawLat = store.overview?.latitude ?? 30.579902
        let rawLon = store.overview?.longitude ?? 114.269986
        let gcj = CoordinateTransform.wgs84ToGCJ02(latitude: rawLat, longitude: rawLon)
        let coord = CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("车辆位置")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TetePalette.textPrimary)
                Spacer()
                if let vin = store.overview?.vin, !vin.isEmpty {
                    Text(String(vin.suffix(6)))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(TetePalette.textTertiary)
                }
            }
            ZStack(alignment: .bottomTrailing) {
                SinglePinMapView(
                    coordinate: coord,
                    title: store.displayCarName,
                    isDark: colorScheme == .dark,
                    recenterTrigger: mapRecenterTrigger
                )
                .frame(height: 186)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                Button {
                    #if os(iOS)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    #endif
                    mapRecenterTrigger &+= 1
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "location.fill")
                            .font(.system(size: 11.5, weight: .bold))
                        Text("定位车辆")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(TetePalette.accent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(TetePalette.card.opacity(0.94), in: Capsule())
                    .overlay(Capsule().stroke(TetePalette.hairline, lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.14), radius: 6, x: 0, y: 2)
                }
                .buttonStyle(PressableScaleStyle())
                .padding(10)
            }
        }
        .surfaceCard(padding: 16)
    }

    private func toggleDayNight() {
        themeModeRaw = (colorScheme == .dark) ? AppThemeMode.light.rawValue : AppThemeMode.dark.rawValue
    }

    private var computedLocalFSDKm: Double {
        store.drives.compactMap(\.fsdKm).reduce(0, +)
    }

    private var computedLocalTrackedTotalKm: Double {
        store.drives.filter { $0.fsdKm != nil }.map(\.distanceKm).reduce(0, +)
    }

    private var computedLocalFSDPercentage: Double {
        let t = computedLocalTrackedTotalKm
        return t > 0 ? (computedLocalFSDKm / t * 100.0) : 0
    }

    private func metricTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(TetePalette.textSecondary)
            Text(value)
                .font(.system(size: 16, weight: .bold).monospacedDigit())
                .foregroundStyle(TetePalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(padding: 16)
    }

    private func tempText(inside: Double?, outside: Double?) -> String {
        let iStr = inside.map { String(format: "%.1f°", $0) } ?? "--"
        let oStr = outside.map { String(format: "%.1f°C", $0) } ?? "--"
        return "\(iStr) / \(oStr)"
    }

    private func tpmsPair(_ a: Double?, _ b: Double?) -> String {
        let s1 = a.map { String(format: "%.2f", $0) } ?? "--"
        let s2 = b.map { String(format: "%.2f", $0) } ?? "--"
        return "\(s1) / \(s2) bar"
    }

    private func stateWithDurationText(_ ov: VehicleOverview?) -> String {
        let base = ov?.stateLabelChinese ?? "离线"
        guard let since = ov?.stateSince else { return base }
        let secs = max(0, Int(Date().timeIntervalSince(since)))
        if secs < 60 { return base }
        let mins = secs / 60
        if mins < 60 { return "\(base) · \(mins)分" }
        let hrs = mins / 60
        if hrs < 24 { return "\(base) · \(hrs)小时" }
        return "\(base) · \(hrs / 24)天"
    }

    private func elevationAndDrivesText(_ ov: VehicleOverview?) -> String {
        let elev = ov?.elevationMeters.map { "\($0) m" } ?? "-- m"
        return "\(elev) · \(store.drives.count) 段"
    }

    private func efficiencyAndRangeText(_ ov: VehicleOverview?) -> String {
        let eff = ov?.efficiencyWhPerKm.map { String(format: "%.0f Wh", $0) } ?? "-- Wh"
        let rng = ov.map { String(format: "%.0f km", $0.ratedRangeKm) } ?? "-- km"
        return "\(eff) · \(rng)"
    }

    private func statusDotColor(_ state: String?) -> Color {
        switch (state ?? "").lowercased() {
        case "driving": return TetePalette.accent
        case "charging", "online": return TetePalette.emerald
        default: return TetePalette.textSecondary
        }
    }
}
