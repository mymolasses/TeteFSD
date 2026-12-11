import Foundation

public enum DashcamGear: Int, Codable, Equatable, Sendable {
    case park = 0
    case drive = 1
    case reverse = 2
    case neutral = 3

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

public struct DashcamCanvasLayout: Equatable, Sendable {
    public let videoWidth: Int
    public let videoHeight: Int
    public let footerHeight: Int

    public var canvasWidth: Int { videoWidth }
    public var canvasHeight: Int { videoHeight + footerHeight }

    public static func compute(
        videoWidth rawW: Int,
        videoHeight rawH: Int,
        position: DashcamStatusBarPosition
    ) -> DashcamCanvasLayout {
        let evenW = max(320, rawW & ~1)
        let evenH = max(240, rawH & ~1)
        guard position.isOutsideVideo else {
            return DashcamCanvasLayout(videoWidth: evenW, videoHeight: evenH, footerHeight: 0)
        }
        let scale = max(0.55, Double(evenW) / 460.0)
        let rawFooter = Int((42.0 * scale).rounded())
        let evenFooter = max(36, (rawFooter + 1) & ~1)
        return DashcamCanvasLayout(videoWidth: evenW, videoHeight: evenH, footerHeight: evenFooter)
    }
}

public enum DashcamChartMetric: String, CaseIterable, Identifiable, Sendable {
    case speed = "speed"
    case gForce = "gForce"
    case steering = "steering"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .speed: return "车速 km/h"
        case .gForce: return "加减速 G值"
        case .steering: return "方向盘转角"
        }
    }

    public var shortHeader: String {
        switch self {
        case .speed: return "车速曲线"
        case .gForce: return "纵向 G 值"
        case .steering: return "转向角"
        }
    }
}

public struct DashcamTimeSeriesPoint: Equatable, Sendable {
    public let xNorm: Double
    public let yNorm: Double
    public let isAutonomous: Bool

    public init(xNorm: Double, yNorm: Double, isAutonomous: Bool) {
        self.xNorm = xNorm
        self.yNorm = yNorm
        self.isAutonomous = isAutonomous
    }
}

public struct DashcamTimeSeriesSlice: Equatable, Sendable {
    public let metric: DashcamChartMetric
    public let points: [DashcamTimeSeriesPoint]
    public let zeroLineYNorm: Double?
    public let playheadXNorm: Double
    public let playheadYNorm: Double
    public let playheadIsAutonomous: Bool
    public let currentValueText: String
}

public enum DashcamTimeSeriesSampler {
    public static func sample(
        frames: [DashcamSEIFrame],
        trimStart: Double,
        trimEnd: Double,
        currentTime: Double,
        metric: DashcamChartMetric,
        maxPoints: Int = 80
    ) -> DashcamTimeSeriesSlice {
        let span = max(0.1, trimEnd - trimStart)
        let clampedNow = min(trimEnd, max(trimStart, currentTime))
        let playX = min(1.0, max(0.0, (clampedNow - trimStart) / span))

        let windowFrames = frames.filter { $0.timestampSec >= trimStart - 0.05 && $0.timestampSec <= trimEnd + 0.05 }
        guard !windowFrames.isEmpty else {
            return DashcamTimeSeriesSlice(
                metric: metric,
                points: [],
                zeroLineYNorm: metric == .speed ? nil : 0.5,
                playheadXNorm: playX,
                playheadYNorm: 0.5,
                playheadIsAutonomous: false,
                currentValueText: "--"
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
            }
        }

        func formatValue(_ v: Double) -> String {
            switch metric {
            case .speed:
                return String(format: "%.0f km/h", max(0, v))
            case .gForce:
                return String(format: "%+.2f G", v)
            case .steering:
                return String(format: "%+.0f°", v)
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

        switch metric {
        case .speed:
            minVal = 0.0
            maxVal = max(20.0, (values.max() ?? 60.0) * 1.12)
        case .gForce:
            let peak = max(0.35, values.map { abs($0) }.max() ?? 0.5) * 1.15
            minVal = -peak
            maxVal = peak
        case .steering:
            let peak = max(15.0, values.map { abs($0) }.max() ?? 30.0) * 1.15
            minVal = -peak
            maxVal = peak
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
                isAutonomous: f.autopilotState.isAutonomous
            )
        }

        let currentFrame = DashcamSEIParser.nearestFrame(in: windowFrames, at: clampedNow) ?? sampled[0]
        let currVal = rawValue(currentFrame)

        return DashcamTimeSeriesSlice(
            metric: metric,
            points: pts,
            zeroLineYNorm: metric == .speed ? nil : normY(0.0),
            playheadXNorm: playX,
            playheadYNorm: normY(currVal),
            playheadIsAutonomous: currentFrame.autopilotState.isAutonomous,
            currentValueText: formatValue(currVal)
        )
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

    public func stageAspectRatio(singleCameraAspect: Double) -> Double {
        let a = max(0.5, singleCameraAspect)
        switch self {
        case .single, .pipTopRight, .pipTopLeft, .tripleBlindSpot, .quadGrid:
            return a
        case .splitTopBottom:
            return a * 0.5
        case .topMainBottomPair:
            return a * (2.0 / 3.0)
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
    /// Projects the vehicle's instantaneous Ackermann bicycle path onto normalized [0, 1] front-camera coordinates.
    public static func projectRibbon(for frame: DashcamSEIFrame) -> TrajectoryRibbon2D {
        let steeringRatio = 11.2
        let wheelbaseMeters = 2.89
        let rawWheelRad = (frame.steeringAngleDeg / steeringRatio) * Double.pi / 180.0
        let wheelRad = min(0.65, max(-0.65, rawWheelRad))
        let curvature = tan(wheelRad) / wheelbaseMeters

        let lookaheadMeters = min(38.0, max(11.0, 10.0 + max(0, frame.speedMps) * 1.25))
        let nearMeters = 1.85
        let steps = 18

        let horizonY = 0.545
        let cameraHeight = 1.38
        let focalY = 0.56
        let focalX = 0.44
        let halfCarpetWidth = 0.84

        var leftPts: [TrajectoryPoint2D] = []
        var rightPts: [TrajectoryPoint2D] = []
        var centerPts: [TrajectoryPoint2D] = []
        leftPts.reserveCapacity(steps)
        rightPts.reserveCapacity(steps)
        centerPts.reserveCapacity(steps)

        for i in 0..<steps {
            let t = Double(i) / Double(steps - 1)
            let z = nearMeters + (lookaheadMeters - nearMeters) * t
            let centerX = 0.5 * curvature * z * z
            let leftX = centerX - halfCarpetWidth
            let rightX = centerX + halfCarpetWidth

            let yNorm = min(0.95, max(0.55, horizonY + focalY * (cameraHeight / z)))
            let cXNorm = min(0.98, max(0.02, 0.5 + focalX * (centerX / z)))
            let lXNorm = min(0.98, max(0.02, 0.5 + focalX * (leftX / z)))
            let rXNorm = min(0.98, max(0.02, 0.5 + focalX * (rightX / z)))

            centerPts.append(TrajectoryPoint2D(xNorm: cXNorm, yNorm: yNorm))
            leftPts.append(TrajectoryPoint2D(xNorm: lXNorm, yNorm: yNorm))
            rightPts.append(TrajectoryPoint2D(xNorm: rXNorm, yNorm: yNorm))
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
