import Foundation

public enum DashcamGear: Int, Codable, Equatable, Sendable {
    case park = 0
    case drive = 1
    case reverse = 2
    case neutral = 3

    /// Driving status bar shows only D and R (active gear highlighted, no P/N clutter while driving)
    public static let drivingStripOrder: [DashcamGear] = [.drive, .reverse]
    public static let displayStripOrder: [DashcamGear] = [.drive, .reverse]

    public var label: String {
        switch self {
        case .park: return "P"
        case .drive: return "D"
        case .reverse: return "R"
        case .neutral: return "N"
        }
    }
}

public enum DashcamAutopilotState: Int, Codable, Equatable, Sendable {
    case none = 0
    case selfDriving = 1
    case autosteer = 2
    case tacc = 3

    public var badgeText: String {
        switch self {
        case .none: return "手动"
        case .selfDriving: return "FSD"
        case .autosteer: return "AP"
        case .tacc: return "ACC"
        }
    }

    public var isAutonomous: Bool {
        self == .selfDriving || self == .autosteer
    }
}

public struct DashcamSEIFrame: Equatable, Sendable {
    public var timestampSec: Double
    public var frameSeqNo: UInt64
    public var gear: DashcamGear
    public var speedMps: Double
    public var acceleratorPedal: Double
    public var steeringAngleDeg: Double
    public var blinkerLeft: Bool
    public var blinkerRight: Bool
    public var brakeApplied: Bool
    public var autopilotState: DashcamAutopilotState
    public var latitude: Double
    public var longitude: Double
    public var headingDeg: Double
    public var accelXMps2: Double
    public var accelYMps2: Double
    public var accelZMps2: Double
    public var longitudinalMotionMps2: Double?

    public init(
        timestampSec: Double,
        frameSeqNo: UInt64,
        gear: DashcamGear,
        speedMps: Double,
        acceleratorPedal: Double,
        steeringAngleDeg: Double,
        blinkerLeft: Bool,
        blinkerRight: Bool,
        brakeApplied: Bool,
        autopilotState: DashcamAutopilotState,
        latitude: Double,
        longitude: Double,
        headingDeg: Double,
        accelXMps2: Double,
        accelYMps2: Double,
        accelZMps2: Double,
        longitudinalMotionMps2: Double? = nil
    ) {
        self.timestampSec = timestampSec
        self.frameSeqNo = frameSeqNo
        self.gear = gear
        self.speedMps = speedMps
        self.acceleratorPedal = acceleratorPedal
        self.steeringAngleDeg = steeringAngleDeg
        self.blinkerLeft = blinkerLeft
        self.blinkerRight = blinkerRight
        self.brakeApplied = brakeApplied
        self.autopilotState = autopilotState
        self.latitude = latitude
        self.longitude = longitude
        self.headingDeg = headingDeg
        self.accelXMps2 = accelXMps2
        self.accelYMps2 = accelYMps2
        self.accelZMps2 = accelZMps2
        self.longitudinalMotionMps2 = longitudinalMotionMps2
    }

    public var speedKmh: Double {
        speedMps.isFinite ? abs(speedMps) * 3.6 : 0
    }
}

public enum DashcamStatusBarPosition: String, CaseIterable, Identifiable, Sendable {
    case outsideBottom = "outsideBottom"
    case bottomCenter = "bottomCenter"
    case topCenter = "topCenter"
    case bottomLeft = "bottomLeft"
    case bottomRight = "bottomRight"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .outsideBottom: return "最底下(视频外)"
        case .bottomCenter: return "画面内底中"
        case .topCenter: return "画面内顶中"
        case .bottomLeft: return "左下悬浮"
        case .bottomRight: return "右下悬浮"
        }
    }

    public var isOutsideVideo: Bool {
        self == .outsideBottom
    }
}

public enum DashcamTrajectoryStyle: String, CaseIterable, Identifiable, Sendable {
    case classicBlue = "classicBlue"
    case rainbowRoad = "rainbowRoad"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .classicBlue: return "经典电光蓝"
        case .rainbowRoad: return "FSD 彩虹之路"
        }
    }
}

public enum DashcamChartPlacement: String, CaseIterable, Identifiable, Sendable {
    case bottomDocked = "bottomDocked"
    case floatingOverlay = "floatingOverlay"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .bottomDocked: return "最下方独立走势图"
        case .floatingOverlay: return "画面内左上悬浮"
        }
    }
}

public enum DashcamBottomChartMode: String, CaseIterable, Identifiable, Sendable {
    case stackedLanes = "stackedLanes"
    case overlaidSingle = "overlaidSingle"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .stackedLanes: return "上下分栏(仿CamCut)"
        case .overlaidSingle: return "单图多线叠加"
        }
    }
}

public enum DashcamAspectMode: String, CaseIterable, Identifiable, Sendable {
    case autoMobile = "autoMobile"
    case portrait9x16 = "portrait9x16"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .autoMobile: return "智能手机比例"
        case .portrait9x16: return "固定 9:16 竖屏"
        }
    }
}

public enum DashcamWatermarkPosition: String, CaseIterable, Identifiable, Sendable {
    case outsideTop = "outsideTop"
    case statusBarIntegrated = "statusBarIntegrated"
    case topCenter = "topCenter"
    case topRight = "topRight"
    case topLeft = "topLeft"
    case bottomRight = "bottomRight"
    case bottomLeft = "bottomLeft"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .outsideTop: return "画面外最上方"
        case .statusBarIntegrated: return "底栏一体化"
        case .topCenter: return "画面顶中"
        case .topRight: return "右上角"
        case .topLeft: return "左上角"
        case .bottomRight: return "右下角"
        case .bottomLeft: return "左下角"
        }
    }

    public var isOutsideTop: Bool {
        self == .outsideTop
    }

    public var isIntegratedInStatusBar: Bool {
        self == .statusBarIntegrated
    }
}

public enum DashcamWatermarkStyle: String, CaseIterable, Identifiable, Sendable {
    case frostedCapsule = "frostedCapsule"
    case transparentText = "transparentText"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .frostedCapsule: return "磨砂胶囊底"
        case .transparentText: return "透明纯文字"
        }
    }
}

public enum DashcamExportContainer: String, CaseIterable, Identifiable, Sendable {
    case mp4 = "mp4"
    case mov = "mov"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mp4: return "MP4 (.mp4)"
        case .mov: return "MOV (.mov)"
        }
    }

    public var shortBadge: String {
        switch self {
        case .mp4: return "MP4"
        case .mov: return "MOV"
        }
    }

    public var fileExtension: String { rawValue }

    public var subtitle: String {
        switch self {
        case .mp4: return "全平台通用标准封装（微信 / 抖音 / 小红书 / Windows / Mac 直发推荐）"
        case .mov: return "Apple QuickTime 原生封装（iOS 系统相册 / 剪映 / Final Cut Pro）"
        }
    }
}

public enum DashcamExportCodec: String, CaseIterable, Identifiable, Sendable {
    case h264 = "h264"
    case hevc = "hevc"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .h264: return "H.264 (AVC)"
        case .hevc: return "H.265 (HEVC)"
        }
    }

    public var shortBadge: String {
        switch self {
        case .h264: return "H.264"
        case .hevc: return "HEVC"
        }
    }

    public var subtitle: String {
        switch self {
        case .h264: return "最高跨平台兼容性，所有社交软件、网页与车载播放器 100% 秒播"
        case .hevc: return "Apple 硬件高压缩编码，相同画质下视频体积减小约 40%，支持更高分辨率"
        }
    }
}

public enum DashcamExportResolution: String, CaseIterable, Identifiable, Sendable {
    case hd720p = "720p"
    case hd1080p = "1080p"
    case qhd2k = "2k"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .hd720p: return "720p 极速"
        case .hd1080p: return "1080p 高清"
        case .qhd2k: return "2K 超清"
        }
    }

    public var maxPixelEdge: Double {
        switch self {
        case .hd720p: return 1280.0
        case .hd1080p: return 1920.0
        case .qhd2k: return 2560.0
        }
    }

    public var subtitle: String {
        switch self {
        case .hd720p: return "最长边 1280px · 合成速度最快、文件最小，适合聊天群秒发"
        case .hd1080p: return "最长边 1920px · 画质清晰度与合成速度最佳平衡（默认推荐）"
        case .qhd2k: return "最长边 2560px · 适合多机位四宫格拼接，保留更多路牌与车牌细节"
        }
    }
}

public struct DashcamExportFormatSpec: Equatable, Sendable {
    public static let containerStorageKey = "tetefsd.camcut.exportContainer"
    public static let codecStorageKey = "tetefsd.camcut.exportCodec"
    public static let resolutionStorageKey = "tetefsd.camcut.exportResolution"

    public var container: DashcamExportContainer
    public var codec: DashcamExportCodec
    public var resolution: DashcamExportResolution

    public init(
        container: DashcamExportContainer = .mp4,
        codec: DashcamExportCodec = .h264,
        resolution: DashcamExportResolution = .hd1080p
    ) {
        self.container = container
        self.codec = codec
        self.resolution = resolution
    }

    public var summaryBadge: String {
        "\(container.shortBadge) · \(codec.shortBadge) · \(resolution.rawValue.uppercased())"
    }

    public var detailDescription: String {
        "\(container.title) · \(codec.title) · \(resolution.title)（最长边 \(Int(resolution.maxPixelEdge))px）"
    }
}

public struct DashcamCanvasLayout: Equatable, Sendable {
    public let topHeaderHeight: Int
    public let videoWidth: Int
    public let videoHeight: Int
    public let statusBarHeight: Int
    public let bottomChartHeight: Int

    public init(
        topHeaderHeight: Int = 0,
        videoWidth: Int,
        videoHeight: Int,
        statusBarHeight: Int,
        bottomChartHeight: Int
    ) {
        self.topHeaderHeight = topHeaderHeight
        self.videoWidth = videoWidth
        self.videoHeight = videoHeight
        self.statusBarHeight = statusBarHeight
        self.bottomChartHeight = bottomChartHeight
    }

    public var footerHeight: Int { statusBarHeight + bottomChartHeight }
    public var canvasWidth: Int { videoWidth }
    public var canvasHeight: Int { topHeaderHeight + videoHeight + statusBarHeight + bottomChartHeight }

    public static func compute(
        videoWidth rawW: Int,
        videoHeight rawH: Int,
        position: DashcamStatusBarPosition,
        bottomChartLaneCount: Int = 0,
        bottomChartMode: DashcamBottomChartMode = .stackedLanes,
        layout: DashcamMultiCamLayout = .single,
        aspectMode: DashcamAspectMode = .autoMobile,
        hasIntegratedMetadataStrip: Bool = false,
        hasOutsideTopHeader: Bool = false
    ) -> DashcamCanvasLayout {
        let evenW = max(320, rawW & ~1)
        let scale = max(0.55, Double(evenW) / 460.0)

        let evenTopH: Int
        if hasOutsideTopHeader {
            let rawTop = Int((26.0 * scale).rounded())
            evenTopH = max(22, (rawTop + 1) & ~1)
        } else {
            evenTopH = 0
        }

        let evenBarH: Int
        if position.isOutsideVideo {
            let rawMainBar = Int((44.0 * scale).rounded())
            let evenMainBar = max(38, (rawMainBar + 1) & ~1)
            if hasIntegratedMetadataStrip {
                let rawMeta = Int((20.0 * scale).rounded())
                let evenMeta = max(18, (rawMeta + 1) & ~1)
                evenBarH = evenMainBar + evenMeta
            } else {
                evenBarH = evenMainBar
            }
        } else {
            evenBarH = 0
        }

        // Always preserve 100% of the uncropped camera stage height (actual camera frame aspect ratio never changes!)
        let baseEvenH = max(240, rawH & ~1)

        let effectiveLanes = (bottomChartLaneCount <= 0)
            ? 0
            : ((bottomChartMode == .overlaidSingle) ? 1 : bottomChartLaneCount)

        // Normal case without bottom-docked chart: keep exact original video stage height + optional outside top/bottom bars
        guard effectiveLanes > 0 else {
            return DashcamCanvasLayout(
                topHeaderHeight: evenTopH,
                videoWidth: evenW,
                videoHeight: baseEvenH,
                statusBarHeight: evenBarH,
                bottomChartHeight: 0
            )
        }

        // Bottom-docked chart active (or combined with vertical multi-cam split):
        // Keep baseEvenH (actual video aspect ratio) untouched, and size bottomChartHeight so the total canvas
        // forms an authentic smartphone portrait ratio (9:16 for >=2 lanes / vertical split / portrait9x16, or 3:4 for 1 lane).
        let useFullPhone9x16 =
            (aspectMode == .portrait9x16) ||
            layout.isVerticalSplit ||
            (effectiveLanes >= 2)

        let targetAspect: Double = useFullPhone9x16 ? (9.0 / 16.0) : (3.0 / 4.0)
        let desiredTotalH = (Int((Double(evenW) / targetAspect).rounded()) + 1) & ~1
        let minPerLane = Int((88.0 * scale).rounded())
        let minChartH = max(84, (effectiveLanes * minPerLane + 1) & ~1)
        let rawChartH = max(minChartH, desiredTotalH - evenTopH - baseEvenH - evenBarH)
        let evenChartH = (rawChartH + 1) & ~1

        return DashcamCanvasLayout(
            topHeaderHeight: evenTopH,
            videoWidth: evenW,
            videoHeight: baseEvenH,
            statusBarHeight: evenBarH,
            bottomChartHeight: evenChartH
        )
    }
}

public enum DashcamChartMetric: String, CaseIterable, Identifiable, Sendable {
    case gForce = "gForce"
    case speed = "speed"
    case steering = "steering"
    case throttle = "throttle"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .gForce: return "纵向 G值"
        case .speed: return "车速 km/h"
        case .steering: return "方向盘转角"
        case .throttle: return "电门/刹车"
        }
    }

    public var shortHeader: String {
        switch self {
        case .gForce: return "纵向 G 值"
        case .speed: return "车速曲线"
        case .steering: return "转向角"
        case .throttle: return "电门/刹车"
        }
    }

    public var camCutWatermark: String {
        switch self {
        case .gForce: return "LONGITUDINAL G-FORCE"
        case .speed: return "SPEED"
        case .steering: return "STEERING ANGLE"
        case .throttle: return "THROTTLE / BRAKE"
        }
    }

    public static func parseCSV(_ csv: String) -> [DashcamChartMetric] {
        let tokens = Set(
            csv.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        )
        let matched = allCases.filter { tokens.contains($0.rawValue) }
        return matched.isEmpty ? [.gForce, .speed] : matched
    }

    public static func encodeCSV(_ metrics: [DashcamChartMetric]) -> String {
        let ordered = allCases.filter { metrics.contains($0) }
        let safe = ordered.isEmpty ? [DashcamChartMetric.speed] : ordered
        return safe.map(\.rawValue).joined(separator: ",")
    }
}

public struct DashcamTimeSeriesPoint: Equatable, Sendable {
    public let xNorm: Double
    public let yNorm: Double
    public let isAutonomous: Bool
    public let isBraking: Bool

    public init(xNorm: Double, yNorm: Double, isAutonomous: Bool, isBraking: Bool = false) {
        self.xNorm = xNorm
        self.yNorm = yNorm
        self.isAutonomous = isAutonomous
        self.isBraking = isBraking
    }
}

public struct DashcamTimeSeriesSlice: Equatable, Sendable {
    public let metric: DashcamChartMetric
    public let points: [DashcamTimeSeriesPoint]
    public let zeroLineYNorm: Double?
    public let playheadXNorm: Double
    public let playheadYNorm: Double
    public let playheadIsAutonomous: Bool
    public let playheadIsBraking: Bool
    public let currentValueText: String
    public let upperScaleText: String
    public let lowerScaleText: String
}

public enum DashcamTimeSeriesSampler {
    public static func sample(
        frames: [DashcamSEIFrame],
        trimStart: Double,
        trimEnd: Double,
        currentTime: Double,
        metric: DashcamChartMetric,
        maxPoints: Int = 96
    ) -> DashcamTimeSeriesSlice {
        let span = max(0.1, trimEnd - trimStart)
        let clampedNow = min(trimEnd, max(trimStart, currentTime))
        let playX = min(1.0, max(0.0, (clampedNow - trimStart) / span))
        let isSignedMetric = (metric == .gForce || metric == .steering)

        let windowFrames = frames.filter { $0.timestampSec >= trimStart - 0.05 && $0.timestampSec <= trimEnd + 0.05 }
        guard !windowFrames.isEmpty else {
            return DashcamTimeSeriesSlice(
                metric: metric,
                points: [],
                zeroLineYNorm: isSignedMetric ? 0.5 : nil,
                playheadXNorm: playX,
                playheadYNorm: 0.5,
                playheadIsAutonomous: false,
                playheadIsBraking: false,
                currentValueText: "--",
                upperScaleText: "",
                lowerScaleText: ""
            )
        }

        func rawValue(_ f: DashcamSEIFrame) -> Double {
            switch metric {
            case .speed:
                return f.speedKmh
            case .gForce:
                return (f.longitudinalMotionMps2 ?? f.accelXMps2) / 9.80665
            case .steering:
                return f.steeringAngleDeg
            case .throttle:
                return min(100.0, max(0.0, f.acceleratorPedal * 100.0))
            }
        }

        func formatValue(_ v: Double, braking: Bool) -> String {
            switch metric {
            case .speed:
                return String(format: "%.1f km/h", max(0, v))
            case .gForce:
                return String(format: "%+.2fG", v)
            case .steering:
                return String(format: "%+.0f°", v)
            case .throttle:
                if braking && v < 1.0 { return "制动中" }
                return String(format: "%.0f%%", max(0, v))
            }
        }

        // Exact even-spaced downsampling capped strictly at maxPoints
        let cap = max(2, maxPoints)
        var sampled: [DashcamSEIFrame] = []
        if windowFrames.count <= cap {
            sampled = windowFrames
        } else {
            sampled.reserveCapacity(cap)
            for k in 0..<cap {
                let ratio = Double(k) / Double(cap - 1)
                let idx = min(windowFrames.count - 1, Int((ratio * Double(windowFrames.count - 1)).rounded()))
                sampled.append(windowFrames[idx])
            }
        }

        let values = sampled.map(rawValue)
        let minVal: Double
        let maxVal: Double
        let upperScale: String
        let lowerScale: String

        switch metric {
        case .speed:
            minVal = 0.0
            maxVal = max(30.0, ceil(((values.max() ?? 60.0) * 1.15) / 10.0) * 10.0)
            upperScale = String(format: "%.0f", maxVal * 0.66)
            lowerScale = String(format: "%.0f", maxVal * 0.33)
        case .gForce:
            let peak = max(0.40, (values.map { abs($0) }.max() ?? 0.5) * 1.18)
            minVal = -peak
            maxVal = peak
            upperScale = String(format: "+%.1f", peak * 0.5)
            lowerScale = String(format: "-%.1f", peak * 0.5)
        case .steering:
            let peak = max(20.0, ceil(((values.map { abs($0) }.max() ?? 30.0) * 1.15) / 10.0) * 10.0)
            minVal = -peak
            maxVal = peak
            upperScale = String(format: "+%.0f°", peak * 0.5)
            lowerScale = String(format: "-%.0f°", peak * 0.5)
        case .throttle:
            minVal = 0.0
            maxVal = 100.0
            upperScale = "66%"
            lowerScale = "33%"
        }

        let range = max(0.001, maxVal - minVal)
        func normY(_ v: Double) -> Double {
            let ratio = min(1.0, max(0.0, (v - minVal) / range))
            return 1.0 - ratio // 0.0 = top, 1.0 = bottom
        }

        let pts: [DashcamTimeSeriesPoint] = sampled.map { f in
            let x = min(1.0, max(0.0, (f.timestampSec - trimStart) / span))
            return DashcamTimeSeriesPoint(
                xNorm: x,
                yNorm: normY(rawValue(f)),
                isAutonomous: f.autopilotState.isAutonomous,
                isBraking: f.brakeApplied
            )
        }

        let currentFrame = DashcamSEIParser.nearestFrame(in: windowFrames, at: clampedNow) ?? sampled[0]
        let currVal = rawValue(currentFrame)

        return DashcamTimeSeriesSlice(
            metric: metric,
            points: pts,
            zeroLineYNorm: isSignedMetric ? normY(0.0) : nil,
            playheadXNorm: playX,
            playheadYNorm: normY(currVal),
            playheadIsAutonomous: currentFrame.autopilotState.isAutonomous,
            playheadIsBraking: currentFrame.brakeApplied,
            currentValueText: formatValue(currVal, braking: currentFrame.brakeApplied),
            upperScaleText: upperScale,
            lowerScaleText: lowerScale
        )
    }

    public static func sampleMultiple(
        frames: [DashcamSEIFrame],
        trimStart: Double,
        trimEnd: Double,
        currentTime: Double,
        metrics: [DashcamChartMetric],
        maxPoints: Int = 96
    ) -> [DashcamTimeSeriesSlice] {
        metrics.map {
            sample(
                frames: frames,
                trimStart: trimStart,
                trimEnd: trimEnd,
                currentTime: currentTime,
                metric: $0,
                maxPoints: maxPoints
            )
        }
    }
}

public struct DashcamLayoutSlot: Identifiable, Equatable, Sendable {
    public let index: Int
    public let positionTitle: String
    public let xNorm: Double
    public let yNorm: Double
    public let widthNorm: Double
    public let heightNorm: Double
    public let isOverlayPiP: Bool
    public let preferredAngles: [DashcamCameraAngle]

    public var id: Int { index }
}

public enum DashcamMultiCamLayout: String, CaseIterable, Identifiable, Sendable {
    case single = "single"
    case pipTopRight = "pipTopRight"
    case pipTopLeft = "pipTopLeft"
    case tripleBlindSpot = "tripleBlindSpot"
    case splitTopBottom = "splitTopBottom"
    case topMainBottomPair = "topMainBottomPair"
    case quadGrid = "quadGrid"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .single: return "单主画面"
        case .pipTopRight: return "右上画中画"
        case .pipTopLeft: return "左上画中画"
        case .tripleBlindSpot: return "主视+双盲区"
        case .splitTopBottom: return "上下双分屏"
        case .topMainBottomPair: return "上主下双三拼"
        case .quadGrid: return "2×2 四宫格"
        }
    }

    public var slots: [DashcamLayoutSlot] {
        switch self {
        case .single:
            return [
                DashcamLayoutSlot(index: 0, positionTitle: "全幅主画面", xNorm: 0, yNorm: 0, widthNorm: 1, heightNorm: 1, isOverlayPiP: false, preferredAngles: [.front])
            ]
        case .pipTopRight:
            return [
                DashcamLayoutSlot(index: 0, positionTitle: "全幅主画面", xNorm: 0, yNorm: 0, widthNorm: 1, heightNorm: 1, isOverlayPiP: false, preferredAngles: [.front]),
                DashcamLayoutSlot(index: 1, positionTitle: "右上小窗", xNorm: 0.68, yNorm: 0.035, widthNorm: 0.29, heightNorm: 0.29, isOverlayPiP: true, preferredAngles: [.back, .rightRepeater, .leftRepeater])
            ]
        case .pipTopLeft:
            return [
                DashcamLayoutSlot(index: 0, positionTitle: "全幅主画面", xNorm: 0, yNorm: 0, widthNorm: 1, heightNorm: 1, isOverlayPiP: false, preferredAngles: [.front]),
                DashcamLayoutSlot(index: 1, positionTitle: "左上小窗", xNorm: 0.03, yNorm: 0.035, widthNorm: 0.29, heightNorm: 0.29, isOverlayPiP: true, preferredAngles: [.leftRepeater, .back, .leftPillar])
            ]
        case .tripleBlindSpot:
            return [
                DashcamLayoutSlot(index: 0, positionTitle: "全幅主画面", xNorm: 0, yNorm: 0, widthNorm: 1, heightNorm: 1, isOverlayPiP: false, preferredAngles: [.front]),
                DashcamLayoutSlot(index: 1, positionTitle: "左上左盲区", xNorm: 0.025, yNorm: 0.035, widthNorm: 0.27, heightNorm: 0.27, isOverlayPiP: true, preferredAngles: [.leftRepeater, .leftPillar, .back]),
                DashcamLayoutSlot(index: 2, positionTitle: "右上右盲区", xNorm: 0.705, yNorm: 0.035, widthNorm: 0.27, heightNorm: 0.27, isOverlayPiP: true, preferredAngles: [.rightRepeater, .rightPillar, .back])
            ]
        case .splitTopBottom:
            return [
                DashcamLayoutSlot(index: 0, positionTitle: "上方画面", xNorm: 0, yNorm: 0, widthNorm: 1, heightNorm: 0.5, isOverlayPiP: false, preferredAngles: [.front]),
                DashcamLayoutSlot(index: 1, positionTitle: "下方画面", xNorm: 0, yNorm: 0.5, widthNorm: 1, heightNorm: 0.5, isOverlayPiP: false, preferredAngles: [.back, .leftRepeater, .rightRepeater])
            ]
        case .topMainBottomPair:
            return [
                DashcamLayoutSlot(index: 0, positionTitle: "上方主画面", xNorm: 0, yNorm: 0, widthNorm: 1.0, heightNorm: 2.0 / 3.0, isOverlayPiP: false, preferredAngles: [.front]),
                DashcamLayoutSlot(index: 1, positionTitle: "左下分屏", xNorm: 0, yNorm: 2.0 / 3.0, widthNorm: 0.5, heightNorm: 1.0 / 3.0, isOverlayPiP: false, preferredAngles: [.leftRepeater, .leftPillar, .back]),
                DashcamLayoutSlot(index: 2, positionTitle: "右下分屏", xNorm: 0.5, yNorm: 2.0 / 3.0, widthNorm: 0.5, heightNorm: 1.0 / 3.0, isOverlayPiP: false, preferredAngles: [.rightRepeater, .rightPillar, .back])
            ]
        case .quadGrid:
            return [
                DashcamLayoutSlot(index: 0, positionTitle: "左上画面", xNorm: 0, yNorm: 0, widthNorm: 0.5, heightNorm: 0.5, isOverlayPiP: false, preferredAngles: [.front]),
                DashcamLayoutSlot(index: 1, positionTitle: "右上画面", xNorm: 0.5, yNorm: 0, widthNorm: 0.5, heightNorm: 0.5, isOverlayPiP: false, preferredAngles: [.back, .rightPillar]),
                DashcamLayoutSlot(index: 2, positionTitle: "左下画面", xNorm: 0, yNorm: 0.5, widthNorm: 0.5, heightNorm: 0.5, isOverlayPiP: false, preferredAngles: [.leftRepeater, .leftPillar]),
                DashcamLayoutSlot(index: 3, positionTitle: "右下画面", xNorm: 0.5, yNorm: 0.5, widthNorm: 0.5, heightNorm: 0.5, isOverlayPiP: false, preferredAngles: [.rightRepeater, .rightPillar])
            ]
        }
    }

    public var isVerticalSplit: Bool {
        self == .splitTopBottom || self == .topMainBottomPair
    }

    public func stageAspectRatio(singleCameraAspect: Double) -> Double {
        let a = max(0.5, singleCameraAspect)
        switch self {
        case .single, .pipTopRight, .pipTopLeft, .tripleBlindSpot, .quadGrid:
            return a
        case .splitTopBottom:
            // Two full-width uncropped cameras stacked vertically: W / (2 * W / a) = a / 2
            return a / 2.0
        case .topMainBottomPair:
            // Full-width top main (W / a) + two half-width bottom cameras (0.5 * W / a): W / (1.5 * W / a) = a / 1.5
            return a / 1.5
        }
    }

    public func defaultAssignments(availableAngles: [DashcamCameraAngle]) -> [DashcamCameraAngle] {
        let pool = availableAngles.isEmpty ? [.front] : availableAngles
        var used: Set<DashcamCameraAngle> = []
        var result: [DashcamCameraAngle] = []

        for slot in slots {
            if let preferred = slot.preferredAngles.first(where: { pool.contains($0) && !used.contains($0) }) {
                result.append(preferred)
                used.insert(preferred)
            } else if let anyUnused = pool.first(where: { !used.contains($0) }) {
                result.append(anyUnused)
                used.insert(anyUnused)
            } else if let fallback = slot.preferredAngles.first(where: { pool.contains($0) }) {
                result.append(fallback)
            } else {
                result.append(pool[0])
            }
        }
        return result
    }
}

public enum DashcamCameraAngle: String, CaseIterable, Identifiable, Sendable {
    case front = "front"
    case leftRepeater = "left_repeater"
    case rightRepeater = "right_repeater"
    case back = "back"
    case leftPillar = "left_pillar"
    case rightPillar = "right_pillar"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .front: return "前视"
        case .leftRepeater: return "左翼子板"
        case .rightRepeater: return "右翼子板"
        case .back: return "后视"
        case .leftPillar: return "左B柱"
        case .rightPillar: return "右B柱"
        }
    }
}

public enum DashcamClipCategory: String, CaseIterable, Identifiable, Sendable {
    case saved = "saved"
    case sentry = "sentry"
    case recent = "recent"
    case custom = "custom"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .saved: return "手动保存"
        case .sentry: return "哨兵模式"
        case .recent: return "最近记录"
        case .custom: return "其他片段"
        }
    }

    public var shortBadge: String {
        switch self {
        case .saved: return "保存"
        case .sentry: return "哨兵"
        case .recent: return "最近"
        case .custom: return "片段"
        }
    }

    public var iconName: String {
        switch self {
        case .saved: return "bookmark.fill"
        case .sentry: return "shield.lefthalf.filled"
        case .recent: return "clock.arrow.circlepath"
        case .custom: return "film"
        }
    }
}

public struct DashcamEventMetadata: Equatable, Sendable {
    public let timestampRaw: String?
    public let triggerDate: Date?
    public let city: String?
    public let street: String?
    public let reasonRaw: String?
    public let latitude: Double?
    public let longitude: Double?

    public init(
        timestampRaw: String? = nil,
        triggerDate: Date? = nil,
        city: String? = nil,
        street: String? = nil,
        reasonRaw: String? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil
    ) {
        self.timestampRaw = timestampRaw
        self.triggerDate = triggerDate
        self.city = city
        self.street = street
        self.reasonRaw = reasonRaw
        self.latitude = latitude
        self.longitude = longitude
    }

    public var reasonChineseLabel: String? {
        guard let r = reasonRaw?.lowercased(), !r.isEmpty else { return nil }
        if r.contains("honk") { return "鸣笛触发保存" }
        if r.contains("dashcam_icon") || r.contains("dashcam_panel") || r.contains("launcher_action") || r.contains("user_interaction") {
            return "手动点击保存"
        }
        if r.contains("sentry_aware_accel") || r.contains("panic") || r.contains("intrusion") {
            return "哨兵震动警报"
        }
        if r.contains("sentry") {
            return "哨兵移动目标"
        }
        if r.contains("aeb") || r.contains("fcw") || r.contains("emergency") || r.contains("collision") {
            return "紧急制动保存"
        }
        return nil
    }

    public var locationSummary: String? {
        let c = city?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let s = street?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !c.isEmpty && !s.isEmpty { return "\(c)·\(s)" }
        if !s.isEmpty { return s }
        if !c.isEmpty { return c }
        return nil
    }
}

public struct DashcamEventClipGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let timestampKey: String
    public let displayTitle: String
    public let shortTimeLabel: String
    public let cameraURLs: [DashcamCameraAngle: URL]

    public init(
        id: String,
        timestampKey: String? = nil,
        displayTitle: String,
        shortTimeLabel: String? = nil,
        cameraURLs: [DashcamCameraAngle: URL]
    ) {
        self.id = id
        let ts = timestampKey ?? id
        self.timestampKey = ts
        self.displayTitle = displayTitle
        if let shortTimeLabel {
            self.shortTimeLabel = shortTimeLabel
        } else if let spaceIdx = displayTitle.lastIndex(of: " ") {
            self.shortTimeLabel = String(displayTitle[displayTitle.index(after: spaceIdx)...])
        } else {
            self.shortTimeLabel = displayTitle
        }
        self.cameraURLs = cameraURLs
    }

    public var primaryAngle: DashcamCameraAngle {
        if cameraURLs[.front] != nil { return .front }
        for angle in DashcamCameraAngle.allCases where cameraURLs[angle] != nil {
            return angle
        }
        return .front
    }

    public var primaryURL: URL? {
        cameraURLs[primaryAngle]
    }

    public var availableAngles: [DashcamCameraAngle] {
        DashcamCameraAngle.allCases.filter { cameraURLs[$0] != nil }
    }
}

public struct DashcamUSBEvent: Identifiable, Equatable, Sendable {
    public let id: String
    public let category: DashcamClipCategory
    public let displayTitle: String
    public let subtitle: String
    public let sortKey: String
    /// Chronologically ordered (oldest -> newest) 1-minute multi-cam clip segments inside this event.
    public let segments: [DashcamEventClipGroup]
    /// Segment ID containing the trigger moment (for Saved/Sentry events) or newest segment (for Recent sessions).
    public let defaultSegmentID: String
    public let metadata: DashcamEventMetadata?

    public init(
        id: String,
        category: DashcamClipCategory,
        displayTitle: String,
        subtitle: String,
        sortKey: String,
        segments: [DashcamEventClipGroup],
        defaultSegmentID: String,
        metadata: DashcamEventMetadata? = nil
    ) {
        self.id = id
        self.category = category
        self.displayTitle = displayTitle
        self.subtitle = subtitle
        self.sortKey = sortKey
        self.segments = segments
        self.defaultSegmentID = defaultSegmentID
        self.metadata = metadata
    }

    public var maxCameraCount: Int {
        segments.map { $0.availableAngles.count }.max() ?? 1
    }

    public var defaultSegment: DashcamEventClipGroup? {
        segments.first(where: { $0.id == defaultSegmentID }) ?? segments.last
    }
}

public struct DashcamEventMarker: Identifiable, Equatable, Sendable {
    public enum Kind: String, Equatable, CaseIterable, Sendable {
        case takeover = "takeover"
        case fsdEngage = "fsdEngage"
        case reverseGear = "reverseGear"
        case turnLeft = "turnLeft"
        case turnRight = "turnRight"
        case brakePedal = "brakePedal"
        case accelPedal = "accelPedal"
        case hardBrake = "hardBrake"

        public var label: String {
            switch self {
            case .takeover: return "⚡ FSD 接管"
            case .fsdEngage: return "◉ 开启智驾"
            case .reverseGear: return "R 倒车档"
            case .turnLeft: return "← 左转向"
            case .turnRight: return "→ 右转向"
            case .brakePedal: return "● 踩刹车"
            case .accelPedal: return "▲ 踩加速"
            case .hardBrake: return "⚠ 急刹博弈"
            }
        }

        public var shortCoordinateTag: String {
            switch self {
            case .takeover: return "⚡接管"
            case .fsdEngage: return "◉智驾"
            case .reverseGear: return "R倒车"
            case .turnLeft: return "←左转"
            case .turnRight: return "→右转"
            case .brakePedal: return "刹车"
            case .accelPedal: return "加速"
            case .hardBrake: return "⚠急刹"
            }
        }

        public var isCriticalHighlight: Bool {
            self == .takeover || self == .hardBrake
        }
    }

    public let id: String
    public let timestampSec: Double
    public let endTimestampSec: Double?
    public let kind: Kind
    public let summary: String

    public init(
        id: String,
        timestampSec: Double,
        endTimestampSec: Double? = nil,
        kind: Kind,
        summary: String
    ) {
        self.id = id
        self.timestampSec = timestampSec
        self.endTimestampSec = endTimestampSec
        self.kind = kind
        self.summary = summary
    }

    public var effectiveEndTimestampSec: Double {
        max(timestampSec, endTimestampSec ?? timestampSec)
    }
}

public struct TrajectoryPoint2D: Equatable, Sendable {
    public let xNorm: Double
    public let yNorm: Double

    public init(xNorm: Double, yNorm: Double) {
        self.xNorm = xNorm
        self.yNorm = yNorm
    }
}

public enum LongitudinalChevronMode: String, Equatable, Sendable {
    case none = "none"
    case decelerating = "decelerating" // Inverted downward V-chevrons (▼ / ⌄) flowing far -> near
    case accelerating = "accelerating" // Upright forward V-chevrons (▲ / ⌃) flowing near -> far
}

public struct TrajectoryRibbon2D: Equatable, Sendable {
    public let leftEdge: [TrajectoryPoint2D]
    public let rightEdge: [TrajectoryPoint2D]
    public let centerLine: [TrajectoryPoint2D]
    public let isAutonomous: Bool
    public let isBraking: Bool
    public let chevronMode: LongitudinalChevronMode
    public let chevronIntensity: Double

    public init(
        leftEdge: [TrajectoryPoint2D],
        rightEdge: [TrajectoryPoint2D],
        centerLine: [TrajectoryPoint2D],
        isAutonomous: Bool,
        isBraking: Bool,
        chevronMode: LongitudinalChevronMode = .none,
        chevronIntensity: Double = 0.0
    ) {
        self.leftEdge = leftEdge
        self.rightEdge = rightEdge
        self.centerLine = centerLine
        self.isAutonomous = isAutonomous
        self.isBraking = isBraking
        self.chevronMode = chevronMode
        self.chevronIntensity = chevronIntensity
    }
}

public enum DashcamTrajectoryTargetResolver {
    /// Resolves which active layout slot index should render the 3D driving trajectory ribbon:
    /// - Forward gears (D / P / N): targets `.front` camera (prefers non-PiP base slot first, then PiP slot).
    /// - Reverse gear (R): targets `.back` rear camera (prefers non-PiP base slot first, then PiP slot; returns `nil` if no rear camera is on screen so a forward path is never drawn on the front windshield while reversing).
    public static func targetSlotIndex(
        gear: DashcamGear,
        slots: [DashcamLayoutSlot],
        slotAngles: [DashcamCameraAngle]
    ) -> Int? {
        let desiredAngle: DashcamCameraAngle = (gear == .reverse) ? .back : .front
        func assignedAngle(for slot: DashcamLayoutSlot) -> DashcamCameraAngle {
            slot.index < slotAngles.count ? slotAngles[slot.index] : .front
        }
        if let baseMatch = slots.first(where: { !$0.isOverlayPiP && assignedAngle(for: $0) == desiredAngle }) {
            return baseMatch.index
        }
        if let pipMatch = slots.first(where: { $0.isOverlayPiP && assignedAngle(for: $0) == desiredAngle }) {
            return pipMatch.index
        }
        return nil
    }
}

public enum DashcamTrajectoryProjector {
    /// Projects a true 1.92m Tesla Model Y body-width 3D ground-plane ribbon onto normalized [0, 1] front or rear camera coordinates.
    /// - Starts strictly flush at yNorm = 1.0 (bottom edge of video frame, zero blank gap) with full 39.6% physical car-body width (never pinched at start on any turn).
    /// - Automatically flips steering lateral projection in Reverse (`R`) gear to match Tesla's un-mirrored optical rear trunk camera (`back.mp4`).
    public static func projectRibbon(
        for frame: DashcamSEIFrame,
        style: DashcamTrajectoryStyle = .classicBlue
    ) -> TrajectoryRibbon2D {
        let steps = 48
        let isReverse = (frame.gear == .reverse)
        let cameraAspect = 1.5437 // Standard 1448x938 Tesla dashcam aspect ratio
        let yHorizon = isReverse ? 0.420 : 0.405
        let nearHalfWidthXNorm = 0.198 // 39.6% total width at y=1.0 (~1.92m Model Y body width on a 3.55m lane)

        // In un-mirrored rear camera (back.mp4), turning steering wheel left (<0) swings rear bumper toward driver's left = right side (+X) of rear image
        let effectiveSteeringDeg = isReverse ? -frame.steeringAngleDeg : frame.steeringAngleDeg

        // True Model Y Ackermann Kinematic Bicycle + Pinhole Ground-Plane Projection:
        // - Wheelbase L = 2.89m, steering ratio ~10.0:1 (up to ±39° road-wheel steer angle across full ±390° steering lock).
        // - Replaces the old tanh(angle/86) saturation that capped >=150° intersection/U-turn paths at only 5.2% screen deflection.
        let wheelbaseM = 2.89
        let steeringRatio = 10.0
        let maxRoadWheelDeg = 39.0
        let roadWheelRad = min(maxRoadWheelDeg, max(-maxRoadWheelDeg, effectiveSteeringDeg / steeringRatio)) * Double.pi / 180.0
        let curvatureKappa = tan(roadWheelRad) / wheelbaseM // m^-1

        let zNearM = isReverse ? 3.25 : 3.55
        let baseLookaheadM = isReverse ? 4.45 : 4.95
        // Cap total heading sweep at ~78° (1.36 rad) so forward Z depth always advances monotonically even at full steering lock
        let maxHeadingSweepRad = 1.36
        let entryLeadM = isReverse ? 1.05 : 1.35
        let psi0 = atan(curvatureKappa * entryLeadM) * 0.85

        let maxAllowedArc: Double = {
            let absK = abs(curvatureKappa)
            guard absK > 0.001 else { return baseLookaheadM }
            let remainingRad = max(0.35, maxHeadingSweepRad - abs(psi0))
            return min(baseLookaheadM, remainingRad / absK)
        }()
        let dsM = maxAllowedArc / Double(steps - 1)
        let carBodyWidthM = 1.92
        let metersToNearScreenX = (2.0 * nearHalfWidthXNorm) / carBodyWidthM

        var centerPts: [TrajectoryPoint2D] = []
        var perspScales: [Double] = []
        var headings: [Double] = []
        centerPts.reserveCapacity(steps)
        perspScales.reserveCapacity(steps)
        headings.reserveCapacity(steps)

        var worldXM = 0.0
        var worldZM = zNearM

        for i in 0..<steps {
            let sM = Double(i) * dsM
            let psi = psi0 + curvatureKappa * sM

            if i > 0 {
                let prevPsi = psi0 + curvatureKappa * (Double(i - 1) * dsM)
                let midPsi = 0.5 * (prevPsi + psi)
                worldXM += sin(midPsi) * dsM
                worldZM += max(0.08, cos(midPsi)) * dsM
            }

            let persp = (i == 0) ? 1.0 : min(1.0, max(0.42, zNearM / worldZM))
            let rowY = (i == 0) ? 1.0 : (yHorizon + (1.0 - yHorizon) * persp)
            let cXNorm = 0.5 + (worldXM * metersToNearScreenX) * persp

            centerPts.append(TrajectoryPoint2D(xNorm: cXNorm, yNorm: rowY))
            perspScales.append(persp)
            headings.append(psi)
        }

        var leftPts: [TrajectoryPoint2D] = []
        var rightPts: [TrajectoryPoint2D] = []
        leftPts.reserveCapacity(steps)
        rightPts.reserveCapacity(steps)

        for i in 0..<steps {
            let u = Double(i) / Double(steps - 1)
            let c = centerPts[i]
            let persp = perspScales[i]
            let psi = headings[i]

            if i == 0 {
                // Strictly flush along yNorm = 1.0 at full physical car-body width (zero bottom gap, zero start pinch)
                leftPts.append(TrajectoryPoint2D(xNorm: c.xNorm - nearHalfWidthXNorm, yNorm: 1.0))
                rightPts.append(TrajectoryPoint2D(xNorm: c.xNorm + nearHalfWidthXNorm, yNorm: 1.0))
                continue
            }

            // Compute screen-space curve tangent (accounting for cameraAspect so normal is visually orthogonal in pixel space)
            let prev = centerPts[max(0, i - 1)]
            let next = centerPts[min(steps - 1, i + 1)]
            let txPx = (next.xNorm - prev.xNorm) * cameraAspect
            let tyPx = next.yNorm - prev.yNorm
            let tLen = hypot(txPx, tyPx)

            // Forward travel moves upward (-Y), so right-hand perpendicular normal in pixel space is (-ty, +tx) when ty < 0 -> (+|ty|, +tx)
            var nxPx = 1.0
            var nyPx = 0.0
            if tLen > 1e-5 {
                nxPx = -tyPx / tLen
                nyPx = txPx / tLen
            }

            // Smoothly blend from horizontal bottom cut at u=0 into true curve-orthogonal 3D road width so sharp 90° turns never collapse thin
            let orthoBlend = min(1.0, u / 0.24)
            let bx = (1.0 - orthoBlend) * 1.0 + orthoBlend * nxPx
            let by = orthoBlend * nyPx
            let bLen = max(1e-5, hypot(bx, by))
            let ux = bx / bLen
            let uy = by / bLen

            let foreshorten = 1.0 + 0.26 * sin(min(1.3, abs(psi)))
            let halfWPx = nearHalfWidthXNorm * cameraAspect * persp * foreshorten
            let dxNorm = (ux * halfWPx) / cameraAspect
            let dyNorm = uy * halfWPx

            leftPts.append(TrajectoryPoint2D(xNorm: c.xNorm - dxNorm, yNorm: min(1.0, c.yNorm - dyNorm)))
            rightPts.append(TrajectoryPoint2D(xNorm: c.xNorm + dxNorm, yNorm: min(1.0, c.yNorm + dyNorm)))
        }

        let rawLong = frame.longitudinalMotionMps2 ?? frame.accelXMps2
        let travelAccel = isReverse ? -rawLong : rawLong
        let braking = frame.brakeApplied || travelAccel <= -2.0
        let (chevMode, chevIntensity) = resolveChevronState(for: frame)
        return TrajectoryRibbon2D(
            leftEdge: leftPts,
            rightEdge: rightPts,
            centerLine: centerPts,
            isAutonomous: frame.autopilotState.isAutonomous,
            isBraking: braking,
            chevronMode: chevMode,
            chevronIntensity: chevIntensity
        )
    }

    public static func resolveChevronState(for frame: DashcamSEIFrame) -> (mode: LongitudinalChevronMode, intensity: Double) {
        let speedAbs = abs(frame.speedMps)
        // Hide dynamic chevrons when stationary / sub-walking creep (< 0.55 m/s ~ 2.0 km/h) unless gently holding brake while rolling to a stop
        guard speedAbs >= 0.55 else {
            if frame.brakeApplied && speedAbs >= 0.25 {
                return (.decelerating, 0.16)
            }
            return (.none, 0.0)
        }

        let rawLong = frame.longitudinalMotionMps2 ?? frame.accelXMps2
        let travelAccel = (frame.gear == .reverse) ? -rawLong : rawLong

        // 1. Deceleration (▼): continuous proportional opacity from gentle regen (0.28 m/s² -> ~8%) up to hard braking (>= 3.35 m/s² -> 100%)
        var decelMps2 = travelAccel < 0 ? -travelAccel : 0.0
        if frame.brakeApplied {
            // Feather brake touch shows a subtle ~10% translucent hint rather than forcing high opacity
            decelMps2 = max(decelMps2, 0.34)
        }

        if decelMps2 >= 0.28 {
            let norm = min(1.0, max(0.0, (decelMps2 - 0.28) / (3.35 - 0.28)))
            let intensity = 0.08 + 0.92 * pow(norm, 0.88)
            return (.decelerating, min(1.0, max(0.06, intensity)))
        }

        // 2. Acceleration (▲): continuous proportional opacity from gentle throttle (0.28 m/s² -> ~8%) up to strong thrust (>= 3.00 m/s² -> 100%)
        if !frame.brakeApplied {
            let pedalHint = frame.acceleratorPedal >= 0.24 ? (frame.acceleratorPedal - 0.18) * 2.3 : 0.0
            let accelMps2 = max(travelAccel, pedalHint)
            if accelMps2 >= 0.28 {
                let norm = min(1.0, max(0.0, (accelMps2 - 0.28) / (3.00 - 0.28)))
                let intensity = 0.08 + 0.92 * pow(norm, 0.88)
                return (.accelerating, min(1.0, max(0.06, intensity)))
            }
        }

        return (.none, 0.0)
    }
}
