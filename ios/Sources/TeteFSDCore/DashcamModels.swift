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
        accelZMps2: Double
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
    }

    public var speedKmh: Double {
        max(0, speedMps * 3.6)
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
    case topRight = "topRight"
    case topLeft = "topLeft"
    case bottomRight = "bottomRight"
    case bottomLeft = "bottomLeft"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .topRight: return "右上角"
        case .topLeft: return "左上角"
        case .bottomRight: return "右下角"
        case .bottomLeft: return "左下角"
        }
    }
}

public struct DashcamCanvasLayout: Equatable, Sendable {
    public let videoWidth: Int
    public let videoHeight: Int
    public let statusBarHeight: Int
    public let bottomChartHeight: Int

    public var footerHeight: Int { statusBarHeight + bottomChartHeight }
    public var canvasWidth: Int { videoWidth }
    public var canvasHeight: Int { videoHeight + statusBarHeight + bottomChartHeight }

    public static func compute(
        videoWidth rawW: Int,
        videoHeight rawH: Int,
        position: DashcamStatusBarPosition,
        bottomChartLaneCount: Int = 0,
        bottomChartMode: DashcamBottomChartMode = .stackedLanes,
        layout: DashcamMultiCamLayout = .single,
        aspectMode: DashcamAspectMode = .autoMobile
    ) -> DashcamCanvasLayout {
        let evenW = max(320, rawW & ~1)
        let scale = max(0.55, Double(evenW) / 460.0)

        let evenBarH: Int
        if position.isOutsideVideo {
            let rawBar = Int((44.0 * scale).rounded())
            evenBarH = max(38, (rawBar + 1) & ~1)
        } else {
            evenBarH = 0
        }

        // Always preserve 100% of the uncropped camera stage height (actual camera frame aspect ratio never changes!)
        let baseEvenH = max(240, rawH & ~1)

        let effectiveLanes = (bottomChartLaneCount <= 0)
            ? 0
            : ((bottomChartMode == .overlaidSingle) ? 1 : bottomChartLaneCount)

        // Normal case without bottom-docked chart: keep exact original video stage height + optional outside status bar
        guard effectiveLanes > 0 else {
            return DashcamCanvasLayout(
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
        let rawChartH = max(minChartH, desiredTotalH - baseEvenH - evenBarH)
        let evenChartH = (rawChartH + 1) & ~1

        return DashcamCanvasLayout(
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
                return f.accelXMps2 / 9.80665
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

public struct DashcamEventClipGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayTitle: String
    public let cameraURLs: [DashcamCameraAngle: URL]

    public init(id: String, displayTitle: String, cameraURLs: [DashcamCameraAngle: URL]) {
        self.id = id
        self.displayTitle = displayTitle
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

public struct DashcamEventMarker: Identifiable, Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case takeover = "takeover"
        case hardBrake = "hardBrake"

        public var label: String {
            switch self {
            case .takeover: return "⚡ FSD 接管"
            case .hardBrake: return "⚠ 急刹博弈"
            }
        }
    }

    public let id: String
    public let timestampSec: Double
    public let kind: Kind
    public let summary: String

    public init(id: String, timestampSec: Double, kind: Kind, summary: String) {
        self.id = id
        self.timestampSec = timestampSec
        self.kind = kind
        self.summary = summary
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

public struct TrajectoryRibbon2D: Equatable, Sendable {
    public let leftEdge: [TrajectoryPoint2D]
    public let rightEdge: [TrajectoryPoint2D]
    public let centerLine: [TrajectoryPoint2D]
    public let isAutonomous: Bool
    public let isBraking: Bool

    public init(
        leftEdge: [TrajectoryPoint2D],
        rightEdge: [TrajectoryPoint2D],
        centerLine: [TrajectoryPoint2D],
        isAutonomous: Bool,
        isBraking: Bool
    ) {
        self.leftEdge = leftEdge
        self.rightEdge = rightEdge
        self.centerLine = centerLine
        self.isAutonomous = isAutonomous
        self.isBraking = isBraking
    }
}

public enum DashcamTrajectoryProjector {
    /// Projects a compact, constant-width, fixed-arc-length steering direction ribbon onto normalized [0, 1] front-camera coordinates.
    /// - Starts strictly flush at yNorm = 1.0 (bottom edge of video frame, zero gap).
    /// - Keeps 100% constant visual pixel width from start to finish (never narrows into a cone or pinches thin on sharp turns).
    /// - Keeps a short, constant arc length (~22% of video height) that curves smoothly to show vehicle turning direction without stretching across the screen.
    public static func projectRibbon(
        for frame: DashcamSEIFrame,
        style: DashcamTrajectoryStyle = .classicBlue
    ) -> TrajectoryRibbon2D {
        let steps = 48
        let cameraAspect = 1.5437 // Standard 1448x938 Tesla front camera aspect ratio for isotropic normal offsets
        let halfWidthXNorm = 0.120 // Constant 24% of video width from bottom to top
        let halfWidthIso = halfWidthXNorm * cameraAspect

        // Normal straight driving keeps generous ~33.5% height; extreme turns gently damp arc length to ~27.5% so turns never over-extend sideways
        let turnIntensity = abs(tanh(frame.steeringAngleDeg / 92.0))
        let maxBendRad = 0.66 * tanh(frame.steeringAngleDeg / 86.0)
        let totalArcLen = 0.335 - 0.060 * turnIntensity
        let ds = totalArcLen / Double(steps - 1)

        var leftPts: [TrajectoryPoint2D] = []
        var rightPts: [TrajectoryPoint2D] = []
        var centerPts: [TrajectoryPoint2D] = []
        leftPts.reserveCapacity(steps)
        rightPts.reserveCapacity(steps)
        centerPts.reserveCapacity(steps)

        var cxIso = 0.5 * cameraAspect
        var cyIso = 1.0

        for i in 0..<steps {
            let u = Double(i) / Double(steps - 1)
            let phi = maxBendRad * u

            if i > 0 {
                let prevU = Double(i - 1) / Double(steps - 1)
                let midPhi = maxBendRad * (0.5 * (prevU + u))
                cxIso += sin(midPhi) * ds
                cyIso -= cos(midPhi) * ds
            }

            // Unit normal perpendicular to unit tangent (sin(phi), -cos(phi)) in isotropic pixel space is (cos(phi), sin(phi))
            let nxIso = cos(phi)
            let nyIso = sin(phi)

            let cXNorm = cxIso / cameraAspect
            let cYNorm = (i == 0) ? 1.0 : cyIso

            let lXNorm = (cxIso - halfWidthIso * nxIso) / cameraAspect
            let lYNorm = (i == 0) ? 1.0 : min(1.0, cyIso - halfWidthIso * nyIso)

            let rXNorm = (cxIso + halfWidthIso * nxIso) / cameraAspect
            let rYNorm = (i == 0) ? 1.0 : min(1.0, cyIso + halfWidthIso * nyIso)

            centerPts.append(TrajectoryPoint2D(xNorm: cXNorm, yNorm: cYNorm))
            leftPts.append(TrajectoryPoint2D(xNorm: lXNorm, yNorm: lYNorm))
            rightPts.append(TrajectoryPoint2D(xNorm: rXNorm, yNorm: rYNorm))
        }

        let braking = frame.brakeApplied || frame.accelXMps2 <= -2.2
        return TrajectoryRibbon2D(
            leftEdge: leftPts,
            rightEdge: rightPts,
            centerLine: centerPts,
            isAutonomous: frame.autopilotState.isAutonomous,
            isBraking: braking
        )
    }
}
