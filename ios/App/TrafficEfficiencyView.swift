import SwiftUI
import MapKit
import CoreLocation
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

@MainActor
final class StopAddressGeocoder: ObservableObject {
    static let shared = StopAddressGeocoder()
    @Published private(set) var resolvedNames: [String: String] = [:]
    private var inFlightKeys: Set<String> = []
    private var queueTask: Task<Void, Never>?

    private func cacheKey(lat: Double, lon: Double) -> String {
        String(format: "%.4f,%.4f", lat, lon)
    }

    func address(for stop: TrafficStopEvent) -> String? {
        let gcj = CoordinateTransform.wgs84ToGCJ02(latitude: stop.latitude, longitude: stop.longitude)
        return resolvedNames[cacheKey(lat: gcj.latitude, lon: gcj.longitude)]
    }

    func enqueueResolve(stops: [TrafficStopEvent]) {
        guard queueTask == nil else { return }
        let pending = stops.filter { st in
            let gcj = CoordinateTransform.wgs84ToGCJ02(latitude: st.latitude, longitude: st.longitude)
            let k = cacheKey(lat: gcj.latitude, lon: gcj.longitude)
            return resolvedNames[k] == nil && !inFlightKeys.contains(k)
        }
        guard !pending.isEmpty else { return }

        queueTask = Task {
            let geocoder = CLGeocoder()
            for st in pending.prefix(25) {
                if Task.isCancelled { break }
                let gcj = CoordinateTransform.wgs84ToGCJ02(latitude: st.latitude, longitude: st.longitude)
                let key = cacheKey(lat: gcj.latitude, lon: gcj.longitude)
                if resolvedNames[key] != nil { continue }
                inFlightKeys.insert(key)

                let loc = CLLocation(latitude: gcj.latitude, longitude: gcj.longitude)
                if let placemarks = try? await geocoder.reverseGeocodeLocation(loc),
                   let pm = placemarks.first {
                    var parts: [String] = []
                    if let city = pm.locality { parts.append(city) }
                    if let sub = pm.subLocality { parts.append(sub) }
                    if let road = pm.thoroughfare {
                        parts.append(road)
                    } else if let name = pm.name {
                        parts.append(name)
                    }
                    let formatted = parts.joined()
                    if !formatted.isEmpty {
                        resolvedNames[key] = formatted
                    }
                }
                inFlightKeys.remove(key)
                // Respect Apple CLGeocoder rate limits
                try? await Task.sleep(nanoseconds: 320_000_000)
            }
            queueTask = nil
        }
    }
}

struct TrafficEfficiencyView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    let drive: DriveRecord
    let report: TrafficEfficiencyReport

    @StateObject private var geocoder = StopAddressGeocoder.shared
    @State private var showScoreBreakdown = false
    @State private var hideAddresses = false
    @State private var expandedStopID: Int?

    private var scoreTint: Color {
        if report.score >= 85 { return TetePalette.emerald }
        if report.score >= 72 { return TetePalette.accent }
        if report.score >= 60 { return Color.orange }
        return Color(red: 239/255, green: 68/255, blue: 68/255)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    scoreHeroCard
                    tierDistributionCard
                    waitSummaryCard
                    redLightListSection
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 32)
            }
            .background(TetePalette.canvas.ignoresSafeArea())
            .navigationTitle("通行效率")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(TetePalette.accent)
                    }
                }
            }
            .onAppear {
                geocoder.enqueueResolve(stops: report.stops)
            }
        }
    }

    private var scoreHeroCard: some View {
        let ratio = CGFloat(min(100, max(0, report.score))) / 100.0
        return VStack(alignment: .leading, spacing: 14) {
            Button {
                withAnimation(.easeInOut(duration: 0.22)) {
                    showScoreBreakdown.toggle()
                }
            } label: {
                HStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .stroke(TetePalette.subtle, lineWidth: 7.5)
                        Circle()
                            .trim(from: 0, to: ratio)
                            .stroke(
                                scoreTint,
                                style: StrokeStyle(lineWidth: 7.5, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 0) {
                            Text("\(report.score)")
                                .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(scoreTint)
                            Text("分")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(TetePalette.textTertiary)
                        }
                    }
                    .frame(width: 72, height: 72)

                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("通行效率评分")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(TetePalette.textPrimary)
                            Spacer()
                            Image(systemName: showScoreBreakdown ? "chevron.up" : "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(TetePalette.textTertiary)
                        }

                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 13))
                            Text(report.ratingLabel)
                                .font(.system(size: 13.5, weight: .bold))
                        }
                        .foregroundStyle(scoreTint)

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(TetePalette.subtle)
                                Capsule()
                                    .fill(scoreTint)
                                    .frame(width: geo.size.width * ratio)
                            }
                        }
                        .frame(height: 6)

                        Text(showScoreBreakdown ? "收起详细评分构成" : "点击查看详细评分")
                            .font(.system(size: 11))
                            .foregroundStyle(TetePalette.textTertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showScoreBreakdown {
                Divider().overlay(TetePalette.hairline)
                VStack(spacing: 8) {
                    breakdownRow(label: "行程均速效率得分", valueText: "\(report.speedScorePart) / 40 分")
                    breakdownRow(label: "有效行驶时长占比 (\(String(format: "%.1f%%", report.movingRatioPct)))", valueText: "\(report.waitScorePart) / 38 分")
                    breakdownRow(label: "路口绿波顺畅度得分", valueText: "\(report.flowScorePart) / 22 分")
                }
            }
        }
        .surfaceCard(padding: 18)
    }

    private func breakdownRow(label: String, valueText: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(TetePalette.textSecondary)
            Spacer()
            Text(valueText)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(TetePalette.textPrimary)
        }
    }

    private var tierDistributionCard: some View {
        VStack(spacing: 8) {
            HStack {
                tierCountItem(severity: .smooth, count: report.smoothCount)
                Spacer()
                tierCountItem(severity: .normal, count: report.normalCount)
                Spacer()
                tierCountItem(severity: .congested, count: report.congestedCount)
                Spacer()
                tierCountItem(severity: .severe, count: report.severeCount)
            }
            HStack(spacing: 14) {
                ForEach(TrafficStopSeverity.allCases, id: \.rawValue) { sev in
                    Text(sev.rangeLegend)
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(severityColor(sev))
                }
            }
        }
        .surfaceCard(padding: 14)
    }

    private func tierCountItem(severity: TrafficStopSeverity, count: Int) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "star.fill")
                .font(.system(size: 11))
                .foregroundStyle(severityColor(severity))
            Text("\(count)")
                .font(.system(size: 15, weight: .bold).monospacedDigit())
                .foregroundStyle(TetePalette.textPrimary)
            Text(severity.shortTitle)
                .font(.system(size: 12))
                .foregroundStyle(TetePalette.textSecondary)
        }
    }

    private var waitSummaryCard: some View {
        HStack {
            waitMetricCol(
                icon: "clock.fill",
                tint: Color.orange,
                value: Self.formatWaitDuration(report.totalWaitSeconds),
                label: "总等待"
            )
            Spacer()
            waitMetricCol(
                icon: "timer",
                tint: TetePalette.accent,
                value: String(format: "%.1f秒", report.avgWaitSeconds),
                label: "平均等待"
            )
            Spacer()
            waitMetricCol(
                icon: "exclamationmark.clock.fill",
                tint: Color(red: 239/255, green: 68/255, blue: 68/255),
                value: String(format: "%.1f秒", report.maxWaitSeconds),
                label: "最长等待"
            )
            Spacer()
            waitMetricCol(
                icon: "hand.raised.slash.fill",
                tint: Color.purple,
                value: "\(report.stopCount)",
                label: "停车次数"
            )
        }
        .surfaceCard(padding: 16)
    }

    private func waitMetricCol(icon: String, tint: Color, value: String, label: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(.system(size: 15, weight: .bold).monospacedDigit())
                .foregroundStyle(TetePalette.textPrimary)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(TetePalette.textTertiary)
        }
    }

    private var redLightListSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("红绿灯与驻车详情")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(TetePalette.textPrimary)
                Spacer()
                Button {
                    hideAddresses.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: hideAddresses ? "eye" : "eye.slash")
                            .font(.system(size: 11, weight: .semibold))
                        Text(hideAddresses ? "显示地址" : "隐藏地址")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(TetePalette.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 4)

            if report.stops.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 18))
                        .foregroundStyle(TetePalette.emerald)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("全程零红绿灯等待")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TetePalette.textPrimary)
                        Text("本段行程一路绿波畅通，未检出超过 5 秒的途中停车等待。")
                            .font(.system(size: 12))
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .surfaceCard(padding: 16)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(report.stops) { stop in
                        stopRowCard(stop)
                    }
                }
            }
        }
    }

    private func stopRowCard(_ stop: TrafficStopEvent) -> some View {
        let tint = severityColor(stop.severity)
        let isExpanded = (expandedStopID == stop.id)
        let resolvedAddr = geocoder.address(for: stop)
        let gcj = CoordinateTransform.wgs84ToGCJ02(latitude: stop.latitude, longitude: stop.longitude)
        let coordText = String(format: "%.4f, %.4f", gcj.latitude, gcj.longitude)
        let displayAddr = hideAddresses ? "已隐藏详细道路地址" : (resolvedAddr ?? "路口位置 (\(coordText))")
        let timeStr = stop.startTime.formatted(.dateTime.hour().minute().second())

        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    expandedStopID = isExpanded ? nil : stop.id
                }
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(tint.opacity(0.15))
                            .frame(width: 40, height: 40)
                        Image(systemName: "car.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(tint)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text(stop.severity.badgeTitle)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(tint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))

                            HStack(spacing: 3) {
                                Image(systemName: "clock")
                                    .font(.system(size: 10.5))
                                Text(String(format: "%.1fs", stop.waitSeconds))
                                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            }
                            .foregroundStyle(Color.orange)

                            HStack(spacing: 3) {
                                Image(systemName: "location.north.circle")
                                    .font(.system(size: 10.5))
                                Text(String(format: "%.1fkm", stop.distanceFromStartKm))
                                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            }
                            .foregroundStyle(TetePalette.accent)

                            Text(timeStr)
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundStyle(TetePalette.textTertiary)
                        }

                        HStack(spacing: 4) {
                            Image(systemName: "location.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(TetePalette.accent)
                            Text(displayAddr)
                                .font(.system(size: 12))
                                .foregroundStyle(TetePalette.textSecondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TetePalette.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded && !hideAddresses {
                #if os(iOS)
                SinglePinMapView(
                    coordinate: CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude),
                    title: "\(stop.severity.badgeTitle) · 等待 \(String(format: "%.1f秒", stop.waitSeconds))",
                    isDark: colorScheme == .dark
                )
                .frame(height: 136)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                #endif
            }
        }
        .surfaceCard(padding: 13)
    }

    private func severityColor(_ severity: TrafficStopSeverity) -> Color {
        switch severity {
        case .smooth: return TetePalette.emerald
        case .normal: return Color(red: 234/255, green: 179/255, blue: 8/255)
        case .congested: return Color.orange
        case .severe: return Color(red: 239/255, green: 68/255, blue: 68/255)
        }
    }

    static func formatWaitDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total)秒" }
        let m = total / 60
        let s = total % 60
        return "\(m)分\(s)秒"
    }
}
