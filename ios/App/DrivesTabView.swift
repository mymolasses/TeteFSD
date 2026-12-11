import SwiftUI
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

struct DrivesTabView: View {
    @EnvironmentObject var store: AppStore
    @State private var onlyFSD = false

    private var filteredDrives: [DriveRecord] {
        onlyFSD ? store.drives.filter { $0.fsdPercentage != nil } : store.drives
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    filterBar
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
            .refreshable {
                await store.refreshAll()
            }
        }
    }

    private var filterBar: some View {
        HStack(spacing: 4) {
            filterSegment(title: "全部行程 (\(store.drives.count))", selected: !onlyFSD) {
                withAnimation(.easeOut(duration: 0.2)) { onlyFSD = false }
            }
            filterSegment(title: "仅看 FSD", selected: onlyFSD) {
                withAnimation(.easeOut(duration: 0.2)) { onlyFSD = true }
            }
        }
        .padding(4)
        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private func filterSegment(title: String, selected: Bool, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selected ? TetePalette.textPrimary : TetePalette.textSecondary)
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
            Text(onlyFSD ? "暂无 FSD 遥测行程" : "暂无行程数据")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(TetePalette.textPrimary)
            Text(onlyFSD ? "完成车内虚拟钥匙配对并开启遥测后，每次新行程会自动统计 FSD 实际里程与占比。" : "下拉刷新即可从 Grafana 同步历史行程。")
                .font(.system(size: 13))
                .foregroundStyle(TetePalette.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .surfaceCard(padding: 16)
        .padding(.top, 20)
    }
}

struct DriveRowCard: View {
    let drive: DriveRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("\(drive.startDate.formatted(.dateTime.month().day().hour().minute())) · \(drive.durationMin) 分钟")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(TetePalette.textSecondary)
                Spacer()
                if let pct = drive.fsdPercentage, let fsdKm = drive.fsdKm {
                    Text(String(format: "FSD %.1f%% · %.1f km", pct, fsdKm))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(TetePalette.accentSoft, in: Capsule())
                        .foregroundStyle(TetePalette.accent)
                }
            }

            HStack(spacing: 12) {
                VStack(spacing: 3) {
                    Circle()
                        .stroke(TetePalette.textSecondary, lineWidth: 1.8)
                        .frame(width: 7, height: 7)
                    Rectangle()
                        .fill(TetePalette.hairline)
                        .frame(width: 1, height: 14)
                    Circle()
                        .fill(drive.fsdPercentage != nil ? TetePalette.accent : TetePalette.textPrimary)
                        .frame(width: 7, height: 7)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(drive.startAddress)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(TetePalette.textPrimary)
                        .lineLimit(1)
                    Text(drive.endAddress)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(TetePalette.textPrimary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(String(format: "%.2f", drive.distanceKm))
                            .font(.system(size: 18, weight: .bold).monospacedDigit())
                            .foregroundStyle(TetePalette.textPrimary)
                        Text("km")
                            .font(.system(size: 12))
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                    if let s = drive.startSoc, let e = drive.endSoc {
                        Text("\(s)% → \(e)%")
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(TetePalette.textSecondary)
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
                .frame(height: 5)
            }
        }
        .surfaceCard(padding: 16)
    }
}
