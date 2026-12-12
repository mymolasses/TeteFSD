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

    private var postActivationDrives: [DriveRecord] {
        FSDAnalyticsAggregator.filterPostActivationDrives(store.drives, activatedAt: store.fsdActivatedAt).active
    }

    private var trackedDrives: [DriveRecord] {
        store.drives.filter { $0.fsdPercentage != nil }
    }

    private var filteredDrives: [DriveRecord] {
        switch filterMode {
        case .all:
            return store.drives
        case .postActivation:
            return postActivationDrives
        case .telemetryOnly:
            return trackedDrives
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    multiDriveCollectionEntryCard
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
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(TetePalette.canvas.ignoresSafeArea())
            .navigationTitle("行程记录")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink {
                        MultiDriveSummaryView(initialPreset: .last7Days)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "map.fill")
                                .font(.system(size: 12, weight: .semibold))
                            Text("多段汇总")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(TetePalette.accent)
                    }
                }
            }
            .refreshable {
                await store.refreshAll()
            }
        }
    }

    private var multiDriveCollectionEntryCard: some View {
        NavigationLink {
            MultiDriveSummaryView(initialPreset: .last7Days)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(TetePalette.accentSoft)
                        .frame(width: 40, height: 40)
                    Image(systemName: "point.topleft.down.curvedto.point.bottomright.up.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(TetePalette.accent)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("多段行程路线与 FSD 区间汇总")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(TetePalette.textPrimary)
                        Text("每日/七天/近一月/当月")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(TetePalette.accentSoft, in: Capsule())
                            .foregroundStyle(TetePalette.accent)
                    }
                    Text("自定义起止日期与精确时间 · 合并绘制路线轨迹、FSD 占比与能耗集合")
                        .font(.system(size: 11.5))
                        .foregroundStyle(TetePalette.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(TetePalette.textTertiary)
            }
            .surfaceCard(padding: 14)
        }
        .buttonStyle(PressableScaleStyle())
    }

    private var filterBar: some View {
        HStack(spacing: 4) {
            filterSegment(title: "全部 (\(store.drives.count))", selected: filterMode == .all) {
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
            Text(filterMode == .telemetryOnly ? "等待开启遥测后的首段新行程" : "暂无行程数据")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(TetePalette.textPrimary)
            Text(
                filterMode == .telemetryOnly
                    ? "车端 FSD 实时遥测已就绪！从你下一段开车行程结束起，这里将逐段记录每次行程的精确 FSD 里程与占比（历史累计 FSD 里程已在总览页按总表呈现）。"
                    : "下拉刷新即可从 Grafana 同步历史行程。"
            )
            .font(.system(size: 13))
            .foregroundStyle(TetePalette.textSecondary)
            .multilineTextAlignment(.center)
            .lineSpacing(3)
        }
        .padding(26)
        .frame(maxWidth: .infinity)
        .surfaceCard(padding: 16)
        .padding(.top, 12)
    }
}

struct DriveRowCard: View {
    @EnvironmentObject var store: AppStore
    let drive: DriveRecord

    private var era: DriveFSDEra {
        drive.fsdEra(activatedAt: store.fsdActivatedAt, telemetryEnabledAt: store.telemetryEnabledAt)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center) {
                Text("\(drive.startDate.formatted(.dateTime.month().day().hour().minute())) · \(drive.durationMin) 分钟")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(TetePalette.textSecondary)
                Spacer()
                eraBadge
            }

            HStack(spacing: 12) {
                VStack(spacing: 3) {
                    Circle()
                        .fill(TetePalette.emerald)
                        .frame(width: 6.5, height: 6.5)
                    Rectangle()
                        .fill(TetePalette.hairline)
                        .frame(width: 1, height: 15)
                    Circle()
                        .fill(era == .telemetryTracked ? TetePalette.accent : (era == .fsdBeforeTelemetry ? TetePalette.emerald : TetePalette.textTertiary))
                        .frame(width: 6.5, height: 6.5)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(drive.startAddress)
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(TetePalette.textPrimary)
                        .lineLimit(1)
                    Text(drive.endAddress)
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(TetePalette.textPrimary)
                        .lineLimit(1)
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
        .surfaceCard(padding: 16)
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
