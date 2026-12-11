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

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                routeMapSection
                fsdBreakdownCard
                driveMetricsCard
                if !track.isEmpty {
                    speedChartCard
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(TetePalette.canvas.ignoresSafeArea())
        .navigationTitle("行程详情")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            isLoadingTrack = true
            track = (try? await store.grafana.fetchDriveTrack(config: store.config, driveID: drive.id)) ?? []
            isLoadingTrack = false
        }
    }

    private var routeMapSection: some View {
        let coords: [CLLocationCoordinate2D] = track.map { pt in
            let gcj = CoordinateTransform.wgs84ToGCJ02(latitude: pt.latitude, longitude: pt.longitude)
            return CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude)
        }

        return ZStack {
            if coords.count >= 2 {
                RoutePolylineMapView(coordinates: coords, isDark: colorScheme == .dark)
            } else if isLoadingTrack {
                ProgressView("加载路线中...")
                    .font(.system(size: 13))
            } else {
                Text("暂无轨迹点")
                    .font(.system(size: 13))
                    .foregroundStyle(TetePalette.textSecondary)
            }
        }
        .frame(height: 240)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(TetePalette.hairline, lineWidth: 1)
        )
    }

    private var fsdBreakdownCard: some View {
        let era = drive.fsdEra(activatedAt: store.fsdActivatedAt, telemetryEnabledAt: store.telemetryEnabledAt)
        let actDate = store.fsdActivatedDateString ?? "启用日"
        let telTime = store.telemetryEnabledDisplayText ?? "开启实时遥测"

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("FSD 智驾统计")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TetePalette.textPrimary)
                Spacer()
                if era == .telemetryTracked {
                    Text(drive.formattedFSDVersionBadge ?? "实时遥测已记录")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(TetePalette.accentSoft, in: Capsule())
                        .foregroundStyle(TetePalette.accent)
                } else if era == .preFSD {
                    Text("未开通 FSD 期")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(TetePalette.subtle, in: Capsule())
                        .foregroundStyle(TetePalette.textTertiary)
                } else if era == .postTelemetryPendingThreshold {
                    Text("短途待累计 · 计入总表")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(TetePalette.accentSoft, in: Capsule())
                        .foregroundStyle(TetePalette.accent)
                } else {
                    Text("未开遥测 · 计入总表")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(TetePalette.emerald.opacity(0.13), in: Capsule())
                        .foregroundStyle(TetePalette.emerald)
                }
            }

            if let pct = drive.fsdPercentage, let fsdKm = drive.fsdKm {
                let rawPct = drive.rawFsdPercentage ?? pct
                let rawKm = drive.rawFsdKm ?? fsdKm

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: "%.1f%%", pct))
                            .font(.system(size: 38, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(TetePalette.accent)
                        Text("主口径 · 成对增量比校准")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(String(format: "FSD 实际里程 %.2f km", fsdKm))
                            .font(.system(size: 14, weight: .semibold).monospacedDigit())
                            .foregroundStyle(TetePalette.textPrimary)
                        Text(String(format: "人工驾驶 %.2f km", drive.manualKm ?? 0))
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(TetePalette.subtle)
                        Capsule()
                            .fill(TetePalette.accent)
                            .frame(width: geo.size.width * CGFloat(min(100, max(0, pct))) / 100.0)
                    }
                }
                .frame(height: 8)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        HStack(spacing: 5) {
                            Circle().fill(TetePalette.accent).frame(width: 6, height: 6)
                            Text("成对增量比校准（主采用）")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(TetePalette.textPrimary)
                        }
                        Spacer()
                        Text(String(format: "%.1f%% · %.2f km", pct, fsdKm))
                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                            .foregroundStyle(TetePalette.accent)
                    }

                    HStack {
                        HStack(spacing: 5) {
                            Circle().fill(TetePalette.emerald).frame(width: 6, height: 6)
                            Text("车机原始增量直算（对照）")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(TetePalette.textSecondary)
                        }
                        Spacer()
                        Text(String(format: "%.1f%% · %.2f km", rawPct, rawKm))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(TetePalette.textPrimary)
                    }

                    if let sampledKm = drive.sampledTotalKm, sampledKm > 0 {
                        HStack {
                            Text("本段车机表显采样覆盖")
                                .font(.system(size: 11))
                                .foregroundStyle(TetePalette.textTertiary)
                            Spacer()
                            Text(String(format: "%.2f / %.2f km", min(drive.distanceKm, sampledKm), drive.distanceKm))
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(TetePalette.textSecondary)
                        }
                    }

                    Divider().overlay(TetePalette.hairline)

                    Text("口径说明：两种方法均通过车机硬件累计表「结束值 − 出发值」相减求增量。① 主口径用同一遥测包成对上报的 ΔFSD累计表 ÷ Δ车机行驶总表 对齐分子分母，避免地库无信号未刷出末尾 <1.61 km 尾数时被假性拉低；② 对照口径直接用已落盘 ΔFSD累计表 ÷ GPS 全程（地面正常驻车自动刷出完整尾数后，两种结果完全一致）。")
                        .font(.system(size: 11))
                        .foregroundStyle(TetePalette.textSecondary)
                        .lineSpacing(2.8)
                }
                .padding(12)
                .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            } else if era == .preFSD {
                Text("该行程发生于你设定的 FSD 启用日期（\(actDate)）之前，系统已自动将其从 FSD 智驾总里程与占比分母中剔除，不会拉低你的 FSD 表现统计。")
                    .font(.system(size: 13))
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineSpacing(3.5)
            } else if era == .postTelemetryPendingThreshold {
                Text("该短途行程（< 1.61 km）停车时处于离线环境，暂未跨过特斯拉官方 1 英里遥测发包阈值；其里程已保存在车机硬件累加器中并自动计入总览累计表。")
                    .font(.system(size: 13))
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineSpacing(3.5)
            } else {
                Text("该行程发生于开通 FSD（\(actDate)）之后、\(telTime) 开启实时遥测之前。特斯拉官方接口仅提供车机累计 FSD 总里程，无法回溯历史单次行程明细；本段里程已通过车机硬件总表显自动纳入「FSD 启用以来」总占比。")
                    .font(.system(size: 13))
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineSpacing(3.5)
            }
        }
        .surfaceCard(padding: 18)
    }

    private var driveMetricsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\(drive.startAddress) → \(drive.endAddress)")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TetePalette.textPrimary)
            Divider().overlay(TetePalette.hairline)
            HStack {
                metricColumn(label: "总里程", value: String(format: "%.2f km", drive.distanceKm))
                Spacer()
                metricColumn(label: "时长", value: "\(drive.durationMin) 分钟")
                Spacer()
                metricColumn(label: "最高车速", value: drive.speedMaxKmh.map { "\($0) km/h" } ?? "--")
                Spacer()
                metricColumn(
                    label: "电量",
                    value: (drive.startSoc != nil && drive.endSoc != nil) ? "\(drive.startSoc!)%→\(drive.endSoc!)%" : "--"
                )
            }
        }
        .surfaceCard(padding: 18)
    }

    private var speedChartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("车速变化 (km/h)")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TetePalette.textPrimary)
            Chart(track) { pt in
                LineMark(
                    x: .value("时间", pt.date),
                    y: .value("车速", pt.speedKmh)
                )
                .foregroundStyle(TetePalette.accent)
                AreaMark(
                    x: .value("时间", pt.date),
                    y: .value("车速", pt.speedKmh)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [TetePalette.accent.opacity(0.22), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .frame(height: 156)
        }
        .surfaceCard(padding: 18)
    }

    private func metricColumn(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(TetePalette.textSecondary)
            Text(value)
                .font(.system(size: 14, weight: .bold).monospacedDigit())
                .foregroundStyle(TetePalette.textPrimary)
        }
    }
}

#if os(iOS)
struct SinglePinMapView: UIViewRepresentable {
    let coordinate: CLLocationCoordinate2D
    let title: String
    let isDark: Bool

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.isRotateEnabled = false
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        map.overrideUserInterfaceStyle = isDark ? .dark : .light
        map.removeAnnotations(map.annotations)
        let ann = MKPointAnnotation()
        ann.coordinate = coordinate
        ann.title = title
        map.addAnnotation(ann)
        let region = MKCoordinateRegion(center: coordinate, span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012))
        map.setRegion(region, animated: false)
    }
}

struct RoutePolylineMapView: UIViewRepresentable {
    let coordinates: [CLLocationCoordinate2D]
    let isDark: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        map.overrideUserInterfaceStyle = isDark ? .dark : .light
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
        guard coordinates.count >= 2 else { return }

        let poly = MKPolyline(coordinates: coordinates, count: coordinates.count)
        map.addOverlay(poly)

        let startAnn = MKPointAnnotation()
        startAnn.coordinate = coordinates.first!
        startAnn.title = "起点"
        let endAnn = MKPointAnnotation()
        endAnn.coordinate = coordinates.last!
        endAnn.title = "终点"
        map.addAnnotations([startAnn, endAnn])

        map.setVisibleMapRect(poly.boundingMapRect, edgePadding: UIEdgeInsets(top: 36, left: 36, bottom: 36, right: 36), animated: false)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let poly = overlay as? MKPolyline {
                let r = MKPolylineRenderer(polyline: poly)
                r.strokeColor = UIColor(red: 62/255, green: 106/255, blue: 225/255, alpha: 1.0)
                r.lineWidth = 4
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }
    }
}
#endif
