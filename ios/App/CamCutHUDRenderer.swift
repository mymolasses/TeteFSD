import Foundation
#if os(iOS)
import UIKit
import CoreGraphics
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

struct CamCutSlotBadgeInfo {
    let rect: CGRect
    let title: String
    let isOverlayPiP: Bool
}

enum CamCutHUDRenderer {

    /// Resolves the pixel/point frame of a layout slot inside `videoStageRect`, shifting top PiPs down if `.topCenter` status bar is active.
    static func resolveSlotRect(
        for slot: DashcamLayoutSlot,
        in videoStageRect: CGRect,
        avoiding position: DashcamStatusBarPosition
    ) -> CGRect {
        let w = CGFloat(slot.widthNorm) * videoStageRect.width
        let h = CGFloat(slot.heightNorm) * videoStageRect.height
        let x = videoStageRect.minX + CGFloat(slot.xNorm) * videoStageRect.width
        var y = videoStageRect.minY + CGFloat(slot.yNorm) * videoStageRect.height

        if slot.isOverlayPiP && position == .topCenter && slot.yNorm < 0.2 {
            y = videoStageRect.maxY - h - 0.035 * videoStageRect.height
        }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Shared top-left coordinate CoreGraphics renderer used identically by live preview and AVVideoCompositing offline export.
    static func drawOverlays(
        in ctx: CGContext,
        totalCanvasSize: CGSize,
        videoStageRect: CGRect,
        statusBarFooterRect: CGRect,
        bottomChartRect: CGRect,
        trajectoryTargetRect: CGRect?,
        slotBadges: [CamCutSlotBadgeInfo],
        frame: DashcamSEIFrame?,
        position: DashcamStatusBarPosition,
        barOpacity: Double,
        showTrajectory: Bool,
        trajectoryStyle: DashcamTrajectoryStyle,
        timeSeriesSlices: [DashcamTimeSeriesSlice],
        chartPlacement: DashcamChartPlacement,
        bottomChartMode: DashcamBottomChartMode,
        layout: DashcamMultiCamLayout
    ) {
        guard totalCanvasSize.width > 20, totalCanvasSize.height > 20 else { return }

        let pushedLocally: Bool
        if UIGraphicsGetCurrentContext() !== ctx {
            UIGraphicsPushContext(ctx)
            pushedLocally = true
        } else {
            pushedLocally = false
        }
        defer {
            if pushedLocally { UIGraphicsPopContext() }
        }

        let activeFrame = frame ?? DashcamSEIFrame(
            timestampSec: 0, frameSeqNo: 0, gear: .drive, speedMps: 0,
            acceleratorPedal: 0, steeringAngleDeg: 0, blinkerLeft: false, blinkerRight: false,
            brakeApplied: false, autopilotState: .none, latitude: 0, longitude: 0,
            headingDeg: 0, accelXMps2: 0, accelYMps2: 0, accelZMps2: 0
        )

        let s = max(0.35, totalCanvasSize.width / 460.0)
        let validSlices = timeSeriesSlices.filter { !$0.points.isEmpty }

        // 1. Multi-cam grid seams & subtle camera angle tags when >= 2 cameras are merged
        if slotBadges.count > 1 {
            drawMultiCamAnnotations(in: ctx, slotBadges: slotBadges, scale: s)
        }

        // 2. 3D Projected Driving Trajectory Ribbon (clipped strictly to whichever non-PiP slot shows Front camera)
        if showTrajectory, let trajRect = trajectoryTargetRect, trajRect.width > 30, trajRect.height > 30 {
            ctx.saveGState()
            ctx.clip(to: trajRect)
            drawTrajectoryRibbon(
                in: ctx,
                viewportRect: trajRect,
                frame: activeFrame,
                style: trajectoryStyle
            )
            ctx.restoreGState()
        }

        // 3. Telemetry Charts: Either Floating inside video OR Full-Width Docked at the very bottom (CamCut style)
        if !validSlices.isEmpty {
            if chartPlacement == .bottomDocked && bottomChartRect.height > 20 {
                drawBottomDockedCharts(
                    in: ctx,
                    chartAreaRect: bottomChartRect,
                    slices: validSlices,
                    mode: bottomChartMode,
                    scale: s
                )
            } else {
                drawFloatingOverlayChart(
                    in: ctx,
                    videoStageRect: videoStageRect,
                    slices: validSlices,
                    position: position,
                    layout: layout,
                    barOpacity: barOpacity,
                    scale: s
                )
            }
        }

        // 4. Exact CamCut Status Bar (D/R left | ⬅ Speed  🛞(center)  自动驾驶 ➡ | Brake Pedal & Throttle Bar right)
        drawStatusBar(
            in: ctx,
            totalCanvasSize: totalCanvasSize,
            videoStageRect: videoStageRect,
            statusBarFooterRect: statusBarFooterRect,
            frame: activeFrame,
            position: position,
            barOpacity: min(1.0, max(0.0, barOpacity))
        )
    }

    // MARK: - 1. Multi-Cam Seams & Angle Badges

    private static func drawMultiCamAnnotations(
        in ctx: CGContext,
        slotBadges: [CamCutSlotBadgeInfo],
        scale s: CGFloat
    ) {
        let font = UIFont.systemFont(ofSize: 9.5 * s, weight: .semibold)
        for info in slotBadges {
            if !info.isOverlayPiP {
                ctx.saveGState()
                ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.14).cgColor)
                ctx.setLineWidth(1.0 * s)
                ctx.stroke(info.rect)
                ctx.restoreGState()
            }

            let text = info.title as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: UIColor(white: 0.95, alpha: 0.92)
            ]
            let sz = text.size(withAttributes: attrs)
            let padX = 6.5 * s
            let padY = 3.0 * s
            let pillRect = CGRect(
                x: info.rect.minX + 8.0 * s,
                y: info.rect.maxY - sz.height - padY * 2 - 7.0 * s,
                width: sz.width + padX * 2,
                height: sz.height + padY * 2
            )
            let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: pillRect.height / 2.0)
            ctx.saveGState()
            ctx.setFillColor(UIColor(white: 0.05, alpha: 0.58).cgColor)
            ctx.addPath(pillPath.cgPath)
            ctx.fillPath()
            ctx.restoreGState()
            text.draw(at: CGPoint(x: pillRect.minX + padX, y: pillRect.minY + padY), withAttributes: attrs)
        }
    }

    // MARK: - 2. 3D Projected Driving Trajectory Ribbon (Classic Blue + Authentic In-Car FSD Luminous Rainbow Road)

    private static let teslaRainbowStops: [(r: CGFloat, g: CGFloat, b: CGFloat)] = [
        (1.000, 0.255, 0.330), // Ruby Neon Red
        (1.000, 0.565, 0.120), // Sunset Orange
        (1.000, 0.865, 0.180), // Luminous Solar Gold
        (0.180, 0.915, 0.455), // Neon Mint Emerald
        (0.145, 0.855, 1.000), // Electric Ice Cyan
        (0.245, 0.535, 1.000), // Tesla FSD Royal Blue
        (0.715, 0.365, 1.000)  // Holographic Violet
    ]

    private static func rainbowSpectrumColor(at phase: Double, alpha: CGFloat = 1.0) -> UIColor {
        let wrapped = ((phase.truncatingRemainder(dividingBy: 1.0)) + 1.0).truncatingRemainder(dividingBy: 1.0)
        let scaled = wrapped * Double(teslaRainbowStops.count)
        let idx0 = Int(floor(scaled)) % teslaRainbowStops.count
        let idx1 = (idx0 + 1) % teslaRainbowStops.count
        let rawT = CGFloat(scaled - floor(scaled))
        // Smoothstep interpolation avoids harsh band kinks while keeping colors vivid and luminous
        let t = rawT * rawT * (3.0 - 2.0 * rawT)
        let c0 = teslaRainbowStops[idx0]
        let c1 = teslaRainbowStops[idx1]
        return UIColor(
            red: c0.r + (c1.r - c0.r) * t,
            green: c0.g + (c1.g - c0.g) * t,
            blue: c0.b + (c1.b - c0.b) * t,
            alpha: alpha
        )
    }

    private static func drawTrajectoryRibbon(
        in ctx: CGContext,
        viewportRect: CGRect,
        frame: DashcamSEIFrame,
        style: DashcamTrajectoryStyle
    ) {
        let ribbon = DashcamTrajectoryProjector.projectRibbon(for: frame)
        let count = ribbon.leftEdge.count
        guard count >= 3, ribbon.rightEdge.count == count, ribbon.centerLine.count == count else { return }

        let s = max(0.35, viewportRect.width / 460.0)
        func pt(_ p: TrajectoryPoint2D) -> CGPoint {
            CGPoint(
                x: viewportRect.minX + CGFloat(p.xNorm) * viewportRect.width,
                y: viewportRect.minY + CGFloat(p.yNorm) * viewportRect.height
            )
        }

        let nearPt = pt(ribbon.centerLine[0])
        let farPt = pt(ribbon.centerLine[count - 1])
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let fullPoly = buildFullRibbonPath(ribbon: ribbon, project: pt)

        if ribbon.isAutonomous && style == .rainbowRoad {
            // Authentic Tesla In-Car FSD Rainbow Road:
            // Starts flush at yNorm = 1.0 (bottom edge of video frame, zero blank gap),
            // displays all 7 luminous Tesla rainbow stops across the perspective-correct 1/z road carpet,
            // adds a 3D holographic center sheen, and flows smoothly toward the vehicle!
            let scrollRate = (frame.gear == .reverse) ? -0.58 : 0.58
            let scrollOffset = frame.timestampSec * scrollRate

            ctx.saveGState()
            ctx.addPath(fullPoly)
            ctx.clip()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)

            for i in 0..<(count - 1) {
                let u0 = Double(i) / Double(count - 1)
                let u1 = Double(i + 1) / Double(count - 1)

                let backIdx = max(0, i - 1)
                let l0: CGPoint
                let r0: CGPoint
                if i > 0 {
                    let prevL = pt(ribbon.leftEdge[backIdx])
                    let currL = pt(ribbon.leftEdge[i])
                    let prevR = pt(ribbon.rightEdge[backIdx])
                    let currR = pt(ribbon.rightEdge[i])
                    l0 = CGPoint(x: currL.x + (prevL.x - currL.x) * 0.22, y: currL.y + (prevL.y - currL.y) * 0.22)
                    r0 = CGPoint(x: currR.x + (prevR.x - currR.x) * 0.22, y: currR.y + (prevR.y - currR.y) * 0.22)
                } else {
                    l0 = pt(ribbon.leftEdge[0])
                    r0 = pt(ribbon.rightEdge[0])
                }
                let l1 = pt(ribbon.leftEdge[i + 1])
                let r1 = pt(ribbon.rightEdge[i + 1])

                let quad = CGMutablePath()
                quad.move(to: l0)
                quad.addLine(to: l1)
                quad.addLine(to: r1)
                quad.addLine(to: r0)
                quad.closeSubpath()

                let phase0 = pow(u0, 1.14) * 1.48 + scrollOffset
                let phase1 = pow(u1, 1.14) * 1.48 + scrollOffset
                let c0 = rainbowSpectrumColor(at: phase0, alpha: 1.0).cgColor
                let c1 = rainbowSpectrumColor(at: phase1, alpha: 1.0).cgColor
                let pStart = pt(ribbon.centerLine[i])
                let pEnd = pt(ribbon.centerLine[i + 1])

                ctx.saveGState()
                ctx.addPath(quad)
                ctx.clip()
                if hypot(pEnd.x - pStart.x, pEnd.y - pStart.y) > 0.15,
                   let segGrad = CGGradient(colorsSpace: colorSpace, colors: [c0, c1] as CFArray, locations: [0.0, 1.0]) {
                    ctx.drawLinearGradient(segGrad, start: pStart, end: pEnd, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                } else {
                    ctx.setFillColor(c0)
                    ctx.fill(viewportRect)
                }
                ctx.restoreGState()
            }

            // Subtle 3D holographic inner luminous spine down the center of the FSD Rainbow Road
            let spinePath = CGMutablePath()
            for i in 0..<count {
                let l = ribbon.leftEdge[i]
                let c = ribbon.centerLine[i]
                let p = TrajectoryPoint2D(xNorm: c.xNorm + (l.xNorm - c.xNorm) * 0.42, yNorm: c.yNorm)
                if i == 0 { spinePath.move(to: pt(p)) } else { spinePath.addLine(to: pt(p)) }
            }
            for i in stride(from: count - 1, through: 0, by: -1) {
                let r = ribbon.rightEdge[i]
                let c = ribbon.centerLine[i]
                let p = TrajectoryPoint2D(xNorm: c.xNorm + (r.xNorm - c.xNorm) * 0.42, yNorm: c.yNorm)
                spinePath.addLine(to: pt(p))
            }
            spinePath.closeSubpath()
            ctx.saveGState()
            ctx.setBlendMode(.plusLighter)
            ctx.setFillColor(UIColor(white: 1.0, alpha: 0.14).cgColor)
            ctx.addPath(spinePath)
            ctx.fillPath()
            ctx.restoreGState()

            // Smooth distance alpha fade into road surface (rich near bottom -> dissolves softly at top edge)
            let maskColors: [CGColor] = [
                UIColor(white: 1.0, alpha: 0.72).cgColor,
                UIColor(white: 1.0, alpha: 0.56).cgColor,
                UIColor(white: 1.0, alpha: 0.24).cgColor,
                UIColor(white: 1.0, alpha: 0.0).cgColor
            ]
            ctx.saveGState()
            ctx.setBlendMode(.destinationIn)
            if let maskGrad = CGGradient(colorsSpace: colorSpace, colors: maskColors as CFArray, locations: [0.0, 0.52, 0.84, 1.0]) {
                ctx.drawLinearGradient(maskGrad, start: nearPt, end: farPt, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            ctx.restoreGState()

            ctx.endTransparencyLayer()

            if ribbon.isBraking {
                drawBrakeNearGlow(in: ctx, nearPt: nearPt, farPt: farPt, colorSpace: colorSpace)
            }
            ctx.restoreGState()

            // Soft luminous rainbow outer edge glow (no harsh solid outline)
            let railCount = Int(Double(count) * 0.92)
            if railCount >= 2 {
                ctx.saveGState()
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                ctx.setLineWidth(1.8 * s)
                ctx.setLineCap(.round)
                for edge in [ribbon.leftEdge, ribbon.rightEdge] {
                    for i in 0..<(railCount - 1) {
                        let uMid = (Double(i) + 0.5) / Double(count - 1)
                        let segCol = rainbowSpectrumColor(at: pow(uMid, 1.14) * 1.48 + scrollOffset, alpha: 1.0)
                        ctx.setStrokeColor(segCol.cgColor)
                        ctx.move(to: pt(edge[i]))
                        ctx.addLine(to: pt(edge[i + 1]))
                        ctx.strokePath()
                    }
                }
                let railMask: [CGColor] = [
                    UIColor(white: 1.0, alpha: 0.58).cgColor,
                    UIColor(white: 1.0, alpha: 0.28).cgColor,
                    UIColor(white: 1.0, alpha: 0.0).cgColor
                ]
                ctx.setBlendMode(.destinationIn)
                if let rGrad = CGGradient(colorsSpace: colorSpace, colors: railMask as CFArray, locations: [0.0, 0.60, 1.0]) {
                    ctx.drawLinearGradient(rGrad, start: nearPt, end: farPt, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            }
            return
        }

        // Classic Electric Blue (FSD/AP) or Translucent Silver-White (Manual) — flush at bottom yNorm=1.0, soft CamCut glow
        ctx.saveGState()
        ctx.addPath(fullPoly)
        ctx.clip()

        let baseColors: [CGColor]
        if ribbon.isAutonomous {
            baseColors = [
                UIColor(red: 48/255, green: 124/255, blue: 248/255, alpha: 0.58).cgColor,
                UIColor(red: 68/255, green: 144/255, blue: 252/255, alpha: 0.42).cgColor,
                UIColor(red: 96/255, green: 165/255, blue: 250/255, alpha: 0.16).cgColor,
                UIColor(red: 147/255, green: 197/255, blue: 253/255, alpha: 0.0).cgColor
            ]
        } else {
            baseColors = [
                UIColor(red: 226/255, green: 232/255, blue: 240/255, alpha: 0.34).cgColor,
                UIColor(red: 226/255, green: 232/255, blue: 240/255, alpha: 0.20).cgColor,
                UIColor(red: 226/255, green: 232/255, blue: 240/255, alpha: 0.08).cgColor,
                UIColor(red: 226/255, green: 232/255, blue: 240/255, alpha: 0.0).cgColor
            ]
        }

        if let grad = CGGradient(colorsSpace: colorSpace, colors: baseColors as CFArray, locations: [0.0, 0.52, 0.84, 1.0]) {
            ctx.drawLinearGradient(grad, start: nearPt, end: farPt, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }

        if ribbon.isBraking {
            drawBrakeNearGlow(in: ctx, nearPt: nearPt, farPt: farPt, colorSpace: colorSpace)
        }
        ctx.restoreGState()

        let railCount = Int(Double(count) * 0.85)
        guard railCount >= 2 else { return }
        let railColor = ribbon.isAutonomous
            ? UIColor(red: 96/255, green: 165/255, blue: 250/255, alpha: 0.34)
            : UIColor(white: 0.94, alpha: 0.24)

        strokeRibbonEdge(in: ctx, edge: ribbon.leftEdge, count: railCount, project: pt, color: railColor, width: 1.4 * s)
        strokeRibbonEdge(in: ctx, edge: ribbon.rightEdge, count: railCount, project: pt, color: railColor, width: 1.4 * s)
    }

    private static func buildFullRibbonPath(
        ribbon: TrajectoryRibbon2D,
        project: (TrajectoryPoint2D) -> CGPoint
    ) -> CGPath {
        let poly = CGMutablePath()
        poly.move(to: project(ribbon.leftEdge[0]))
        for i in 1..<ribbon.leftEdge.count {
            poly.addLine(to: project(ribbon.leftEdge[i]))
        }
        for i in stride(from: ribbon.rightEdge.count - 1, through: 0, by: -1) {
            poly.addLine(to: project(ribbon.rightEdge[i]))
        }
        poly.closeSubpath()
        return poly
    }

    private static func drawBrakeNearGlow(
        in ctx: CGContext,
        nearPt: CGPoint,
        farPt: CGPoint,
        colorSpace: CGColorSpace
    ) {
        let brakeColors = [
            UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 0.46).cgColor,
            UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 0.0).cgColor
        ]
        let midBrakeEnd = CGPoint(
            x: nearPt.x + (farPt.x - nearPt.x) * 0.36,
            y: nearPt.y + (farPt.y - nearPt.y) * 0.36
        )
        if let bGrad = CGGradient(colorsSpace: colorSpace, colors: brakeColors as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(bGrad, start: nearPt, end: midBrakeEnd, options: [])
        }
    }

    private static func strokeRibbonEdge(
        in ctx: CGContext,
        edge: [TrajectoryPoint2D],
        count: Int,
        project: (TrajectoryPoint2D) -> CGPoint,
        color: UIColor,
        width: CGFloat
    ) {
        let railPath = CGMutablePath()
        railPath.move(to: project(edge[0]))
        for i in 1..<count {
            railPath.addLine(to: project(edge[i]))
        }
        ctx.saveGState()
        ctx.addPath(railPath)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // MARK: - 3A. CamCut Full-Width Bottom-Docked Telemetry Charts (Stacked Lanes & Multi-Curve Overlay)

    private static func metricColors(for metric: DashcamChartMetric) -> (stroke: UIColor, fillTop: UIColor, fillBottom: UIColor) {
        switch metric {
        case .gForce:
            return (
                UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 0.96),
                UIColor(red: 220/255, green: 38/255, blue: 38/255, alpha: 0.36),
                UIColor(red: 220/255, green: 38/255, blue: 38/255, alpha: 0.06)
            )
        case .speed:
            return (
                UIColor(red: 168/255, green: 85/255, blue: 247/255, alpha: 0.96),
                UIColor(red: 124/255, green: 58/255, blue: 237/255, alpha: 0.40),
                UIColor(red: 124/255, green: 58/255, blue: 237/255, alpha: 0.08)
            )
        case .steering:
            return (
                UIColor(red: 34/255, green: 211/255, blue: 238/255, alpha: 0.95),
                UIColor(red: 6/255, green: 182/255, blue: 212/255, alpha: 0.34),
                UIColor(red: 6/255, green: 182/255, blue: 212/255, alpha: 0.06)
            )
        case .throttle:
            return (
                UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 0.96),
                UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 0.36),
                UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 0.06)
            )
        }
    }

    private static func drawBottomDockedCharts(
        in ctx: CGContext,
        chartAreaRect: CGRect,
        slices: [DashcamTimeSeriesSlice],
        mode: DashcamBottomChartMode,
        scale s: CGFloat
    ) {
        guard !slices.isEmpty else { return }

        ctx.saveGState()
        ctx.setFillColor(UIColor(red: 6/255, green: 7/255, blue: 10/255, alpha: 1.0).cgColor)
        ctx.fill(chartAreaRect)
        ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.12).cgColor)
        ctx.setLineWidth(1.0 * s)
        ctx.move(to: CGPoint(x: chartAreaRect.minX, y: chartAreaRect.minY))
        ctx.addLine(to: CGPoint(x: chartAreaRect.maxX, y: chartAreaRect.minY))
        ctx.strokePath()
        ctx.restoreGState()

        if mode == .overlaidSingle && slices.count > 1 {
            drawBottomOverlaidCombinedChart(in: ctx, rect: chartAreaRect, slices: slices, scale: s)
            return
        }

        let laneCount = slices.count
        let laneH = chartAreaRect.height / CGFloat(laneCount)

        for (idx, slice) in slices.enumerated() {
            let laneRect = CGRect(
                x: chartAreaRect.minX,
                y: chartAreaRect.minY + CGFloat(idx) * laneH,
                width: chartAreaRect.width,
                height: laneH
            )
            if idx > 0 {
                ctx.saveGState()
                ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.10).cgColor)
                ctx.setLineWidth(0.9 * s)
                ctx.move(to: CGPoint(x: laneRect.minX + 10 * s, y: laneRect.minY))
                ctx.addLine(to: CGPoint(x: laneRect.maxX - 10 * s, y: laneRect.minY))
                ctx.strokePath()
                ctx.restoreGState()
            }
            drawSingleCamCutLane(in: ctx, laneRect: laneRect, slice: slice, scale: s)
        }
    }

    private static func drawSingleCamCutLane(
        in ctx: CGContext,
        laneRect: CGRect,
        slice: DashcamTimeSeriesSlice,
        scale s: CGFloat
    ) {
        let padX = 14.0 * s
        let topPad = 6.0 * s
        let bottomPad = 6.0 * s
        let plotRect = CGRect(
            x: laneRect.minX + padX,
            y: laneRect.minY + topPad + 12.0 * s,
            width: laneRect.width - padX * 2,
            height: max(18.0 * s, laneRect.height - topPad - bottomPad - 14.0 * s)
        )

        let colors = metricColors(for: slice.metric)

        let scaleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 8.0 * s, weight: .medium),
            .foregroundColor: UIColor(white: 0.48, alpha: 0.85)
        ]
        for (frac, label) in [(0.33, slice.upperScaleText), (0.67, slice.lowerScaleText)] {
            let gy = plotRect.minY + plotRect.height * CGFloat(frac)
            ctx.saveGState()
            ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.07).cgColor)
            ctx.setLineWidth(0.8 * s)
            ctx.move(to: CGPoint(x: plotRect.minX, y: gy))
            ctx.addLine(to: CGPoint(x: plotRect.maxX, y: gy))
            ctx.strokePath()
            ctx.restoreGState()

            if !label.isEmpty {
                let ns = label as NSString
                let sz = ns.size(withAttributes: scaleAttrs)
                ns.draw(at: CGPoint(x: plotRect.maxX - sz.width - 2 * s, y: gy - sz.height - 1 * s), withAttributes: scaleAttrs)
            }
        }

        let baselineY: CGFloat
        if let zeroNorm = slice.zeroLineYNorm {
            baselineY = plotRect.minY + CGFloat(zeroNorm) * plotRect.height
            ctx.saveGState()
            ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.22).cgColor)
            ctx.setLineWidth(0.9 * s)
            ctx.move(to: CGPoint(x: plotRect.minX, y: baselineY))
            ctx.addLine(to: CGPoint(x: plotRect.maxX, y: baselineY))
            ctx.strokePath()
            ctx.restoreGState()

            if slice.metric == .gForce {
                let hintAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 7.2 * s, weight: .bold),
                    .foregroundColor: UIColor(white: 0.50, alpha: 0.80)
                ]
                ("ACCEL" as NSString).draw(at: CGPoint(x: plotRect.minX + 2 * s, y: max(plotRect.minY, baselineY - 10 * s)), withAttributes: hintAttrs)
                ("BRAKE" as NSString).draw(at: CGPoint(x: plotRect.minX + 2 * s, y: min(plotRect.maxY - 9 * s, baselineY + 2 * s)), withAttributes: hintAttrs)
            }
        } else {
            baselineY = plotRect.maxY
        }

        if slice.points.count >= 2 {
            let areaPath = CGMutablePath()
            let firstPt = CGPoint(
                x: plotRect.minX + CGFloat(slice.points[0].xNorm) * plotRect.width,
                y: plotRect.minY + CGFloat(slice.points[0].yNorm) * plotRect.height
            )
            areaPath.move(to: CGPoint(x: firstPt.x, y: baselineY))
            areaPath.addLine(to: firstPt)

            let linePath = CGMutablePath()
            linePath.move(to: firstPt)

            for i in 1..<slice.points.count {
                let p = slice.points[i]
                let pt = CGPoint(
                    x: plotRect.minX + CGFloat(p.xNorm) * plotRect.width,
                    y: plotRect.minY + CGFloat(p.yNorm) * plotRect.height
                )
                areaPath.addLine(to: pt)
                linePath.addLine(to: pt)
            }
            let lastX = plotRect.minX + CGFloat(slice.points[slice.points.count - 1].xNorm) * plotRect.width
            areaPath.addLine(to: CGPoint(x: lastX, y: baselineY))
            areaPath.closeSubpath()

            ctx.saveGState()
            ctx.addPath(areaPath)
            ctx.clip()
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            if let grad = CGGradient(
                colorsSpace: colorSpace,
                colors: [colors.fillTop.cgColor, colors.fillBottom.cgColor] as CFArray,
                locations: [0.0, 1.0]
            ) {
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: plotRect.midX, y: plotRect.minY),
                    end: CGPoint(x: plotRect.midX, y: plotRect.maxY),
                    options: []
                )
            }
            ctx.restoreGState()

            ctx.saveGState()
            ctx.addPath(linePath)
            ctx.setStrokeColor(colors.stroke.cgColor)
            ctx.setLineWidth(1.75 * s)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
            ctx.restoreGState()
        }

        let valAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 10.5 * s, weight: .bold),
            .foregroundColor: UIColor(white: 0.96, alpha: 1.0)
        ]
        (slice.currentValueText as NSString).draw(at: CGPoint(x: plotRect.minX, y: laneRect.minY + 4.5 * s), withAttributes: valAttrs)

        let wmAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 8.0 * s, weight: .semibold),
            .foregroundColor: UIColor(white: 0.46, alpha: 0.90)
        ]
        let wm = slice.metric.camCutWatermark as NSString
        let wmSz = wm.size(withAttributes: wmAttrs)
        wm.draw(at: CGPoint(x: plotRect.minX + 2 * s, y: plotRect.maxY - wmSz.height - 1 * s), withAttributes: wmAttrs)

        let curX = plotRect.minX + CGFloat(slice.playheadXNorm) * plotRect.width
        let curY = plotRect.minY + CGFloat(slice.playheadYNorm) * plotRect.height

        ctx.saveGState()
        ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.68).cgColor)
        ctx.setLineWidth(1.1 * s)
        ctx.move(to: CGPoint(x: curX, y: laneRect.minY + 3 * s))
        ctx.addLine(to: CGPoint(x: curX, y: laneRect.maxY - 3 * s))
        ctx.strokePath()

        let dotR = 3.0 * s
        ctx.setShadow(offset: .zero, blur: 5 * s, color: colors.stroke.cgColor)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: curX - dotR, y: curY - dotR, width: dotR * 2, height: dotR * 2))
        ctx.restoreGState()
    }

    private static func drawBottomOverlaidCombinedChart(
        in ctx: CGContext,
        rect: CGRect,
        slices: [DashcamTimeSeriesSlice],
        scale s: CGFloat
    ) {
        let padX = 14.0 * s
        let legendY = rect.minY + 6.0 * s

        var cursorX = rect.minX + padX
        let labelFont = UIFont.monospacedDigitSystemFont(ofSize: 9.5 * s, weight: .bold)
        for slice in slices {
            let col = metricColors(for: slice.metric).stroke
            let dotR = 3.2 * s
            ctx.saveGState()
            ctx.setFillColor(col.cgColor)
            ctx.fillEllipse(in: CGRect(x: cursorX, y: legendY + 3.0 * s, width: dotR * 2, height: dotR * 2))
            ctx.restoreGState()
            cursorX += dotR * 2 + 4.0 * s

            let txt = "\(slice.metric.shortHeader) \(slice.currentValueText)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: UIColor(white: 0.93, alpha: 1.0)]
            let sz = txt.size(withAttributes: attrs)
            txt.draw(at: CGPoint(x: cursorX, y: legendY), withAttributes: attrs)
            cursorX += sz.width + 12.0 * s
        }

        let plotRect = CGRect(
            x: rect.minX + padX,
            y: rect.minY + 23.0 * s,
            width: rect.width - padX * 2,
            height: max(24.0 * s, rect.height - 30.0 * s)
        )

        for frac: CGFloat in [0.25, 0.5, 0.75] {
            let gy = plotRect.minY + plotRect.height * frac
            ctx.saveGState()
            ctx.setStrokeColor(UIColor(white: 1.0, alpha: frac == 0.5 ? 0.16 : 0.07).cgColor)
            ctx.setLineWidth(0.85 * s)
            if frac == 0.5 { ctx.setLineDash(phase: 0, lengths: [3 * s, 3 * s]) }
            ctx.move(to: CGPoint(x: plotRect.minX, y: gy))
            ctx.addLine(to: CGPoint(x: plotRect.maxX, y: gy))
            ctx.strokePath()
            ctx.restoreGState()
        }

        for slice in slices where slice.points.count >= 2 {
            let col = metricColors(for: slice.metric)
            let linePath = CGMutablePath()
            for (i, p) in slice.points.enumerated() {
                let pt = CGPoint(
                    x: plotRect.minX + CGFloat(p.xNorm) * plotRect.width,
                    y: plotRect.minY + CGFloat(p.yNorm) * plotRect.height
                )
                if i == 0 { linePath.move(to: pt) } else { linePath.addLine(to: pt) }
            }
            ctx.saveGState()
            ctx.addPath(linePath)
            ctx.setStrokeColor(col.stroke.cgColor)
            ctx.setLineWidth(1.9 * s)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
            ctx.restoreGState()
        }

        let playX = plotRect.minX + CGFloat(slices[0].playheadXNorm) * plotRect.width
        ctx.saveGState()
        ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.72).cgColor)
        ctx.setLineWidth(1.1 * s)
        ctx.move(to: CGPoint(x: playX, y: plotRect.minY))
        ctx.addLine(to: CGPoint(x: playX, y: plotRect.maxY))
        ctx.strokePath()

        for slice in slices {
            let col = metricColors(for: slice.metric).stroke
            let curY = plotRect.minY + CGFloat(slice.playheadYNorm) * plotRect.height
            let dotR = 3.0 * s
            ctx.setFillColor(col.cgColor)
            ctx.fillEllipse(in: CGRect(x: playX - dotR, y: curY - dotR, width: dotR * 2, height: dotR * 2))
            ctx.setStrokeColor(UIColor.white.cgColor)
            ctx.setLineWidth(1.0 * s)
            ctx.strokeEllipse(in: CGRect(x: playX - dotR, y: curY - dotR, width: dotR * 2, height: dotR * 2))
        }
        ctx.restoreGState()
    }

    // MARK: - 3B. Floating Inside-Video Compact Overlay Chart

    private static func drawFloatingOverlayChart(
        in ctx: CGContext,
        videoStageRect: CGRect,
        slices: [DashcamTimeSeriesSlice],
        position: DashcamStatusBarPosition,
        layout: DashcamMultiCamLayout,
        barOpacity: Double,
        scale s: CGFloat
    ) {
        guard let primary = slices.first else { return }
        let cardW = min(videoStageRect.width * 0.44, (slices.count > 1 ? 184.0 : 156.0) * s)
        let cardH = 64.0 * s
        let margin = 12.0 * s

        let chartOrigin: CGPoint
        if layout == .tripleBlindSpot {
            chartOrigin = position == .topCenter
                ? CGPoint(x: videoStageRect.minX + margin, y: videoStageRect.maxY - cardH - margin)
                : CGPoint(x: videoStageRect.midX - cardW / 2.0, y: videoStageRect.minY + margin)
        } else if layout == .pipTopLeft {
            chartOrigin = position == .topCenter
                ? CGPoint(x: videoStageRect.minX + margin, y: videoStageRect.maxY - cardH - margin)
                : CGPoint(x: videoStageRect.maxX - cardW - margin, y: videoStageRect.minY + margin)
        } else if position == .topCenter {
            chartOrigin = CGPoint(x: videoStageRect.minX + margin, y: videoStageRect.maxY - cardH - margin)
        } else {
            chartOrigin = CGPoint(x: videoStageRect.minX + margin, y: videoStageRect.minY + margin)
        }

        let cardRect = CGRect(origin: chartOrigin, size: CGSize(width: cardW, height: cardH))
        let bgAlpha = CGFloat(max(0.18, min(0.92, barOpacity * 0.88)))
        let cardPath = UIBezierPath(roundedRect: cardRect, cornerRadius: 11.0 * s)

        ctx.saveGState()
        ctx.setFillColor(UIColor(red: 13/255, green: 15/255, blue: 21/255, alpha: bgAlpha).cgColor)
        ctx.addPath(cardPath.cgPath)
        ctx.fillPath()
        ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.14 * max(0.3, bgAlpha)).cgColor)
        ctx.setLineWidth(1.0 * s)
        ctx.addPath(cardPath.cgPath)
        ctx.strokePath()
        ctx.restoreGState()

        let padX = 9.0 * s
        let headerY = cardRect.minY + 6.0 * s
        if slices.count == 1 {
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 9.0 * s, weight: .semibold),
                .foregroundColor: UIColor(white: 0.72, alpha: 1.0)
            ]
            let valAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 10.0 * s, weight: .bold),
                .foregroundColor: metricColors(for: primary.metric).stroke
            ]
            (primary.metric.shortHeader as NSString).draw(at: CGPoint(x: cardRect.minX + padX, y: headerY), withAttributes: titleAttrs)
            let valStr = primary.currentValueText as NSString
            let valSz = valStr.size(withAttributes: valAttrs)
            valStr.draw(at: CGPoint(x: cardRect.maxX - padX - valSz.width, y: headerY - 0.5 * s), withAttributes: valAttrs)
        } else {
            var hx = cardRect.minX + padX
            for sl in slices.prefix(3) {
                let col = metricColors(for: sl.metric).stroke
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: 8.5 * s, weight: .bold),
                    .foregroundColor: col
                ]
                let ns = sl.currentValueText as NSString
                let sz = ns.size(withAttributes: attrs)
                if hx + sz.width <= cardRect.maxX - 4 * s {
                    ns.draw(at: CGPoint(x: hx, y: headerY), withAttributes: attrs)
                    hx += sz.width + 6.0 * s
                }
            }
        }

        let plotRect = CGRect(
            x: cardRect.minX + padX,
            y: cardRect.minY + 21.0 * s,
            width: cardRect.width - padX * 2,
            height: cardRect.height - 28.0 * s
        )
        guard plotRect.width > 10, plotRect.height > 8 else { return }

        if let zeroYNorm = primary.zeroLineYNorm {
            let zY = plotRect.minY + CGFloat(zeroYNorm) * plotRect.height
            ctx.saveGState()
            ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.16).cgColor)
            ctx.setLineWidth(0.9 * s)
            ctx.setLineDash(phase: 0, lengths: [3 * s, 3 * s])
            ctx.move(to: CGPoint(x: plotRect.minX, y: zY))
            ctx.addLine(to: CGPoint(x: plotRect.maxX, y: zY))
            ctx.strokePath()
            ctx.restoreGState()
        }

        for sl in slices where sl.points.count >= 2 {
            let strokeCol = metricColors(for: sl.metric).stroke
            let path = CGMutablePath()
            for (i, p) in sl.points.enumerated() {
                let pt = CGPoint(x: plotRect.minX + CGFloat(p.xNorm) * plotRect.width, y: plotRect.minY + CGFloat(p.yNorm) * plotRect.height)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setStrokeColor(strokeCol.cgColor)
            ctx.setLineWidth(1.7 * s)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
            ctx.restoreGState()
        }

        let curX = plotRect.minX + CGFloat(primary.playheadXNorm) * plotRect.width
        ctx.saveGState()
        ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.35).cgColor)
        ctx.setLineWidth(1.0 * s)
        ctx.move(to: CGPoint(x: curX, y: plotRect.minY))
        ctx.addLine(to: CGPoint(x: curX, y: plotRect.maxY))
        ctx.strokePath()

        for sl in slices {
            let curY = plotRect.minY + CGFloat(sl.playheadYNorm) * plotRect.height
            let dotR = 2.8 * s
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillEllipse(in: CGRect(x: curX - dotR, y: curY - dotR, width: dotR * 2, height: dotR * 2))
        }
        ctx.restoreGState()
    }

    // MARK: - 4. Exact 1:1 CamCut Status Bar
    // Layout: [D R] (far-left)  ......  ⬅  47 KM/H   🛞(DEAD CENTER)   自动驾驶  ➡  ......  [BrakePedal][ThrottleBar] (far-right)

    private static func drawStatusBar(
        in ctx: CGContext,
        totalCanvasSize: CGSize,
        videoStageRect: CGRect,
        statusBarFooterRect: CGRect,
        frame: DashcamSEIFrame,
        position: DashcamStatusBarPosition,
        barOpacity: Double
    ) {
        let s = max(0.35, totalCanvasSize.width / 460.0)
        let isOutside = position.isOutsideVideo
        let isCorner = (position == .bottomLeft || position == .bottomRight)
        let alpha = CGFloat(barOpacity)

        let barRect: CGRect
        if isOutside {
            barRect = statusBarFooterRect.height > 10
                ? statusBarFooterRect
                : CGRect(x: 0, y: videoStageRect.maxY, width: totalCanvasSize.width, height: max(34.0 * s, 40.0 * s))

            ctx.saveGState()
            ctx.setFillColor(UIColor(red: 8/255, green: 9/255, blue: 12/255, alpha: 1.0).cgColor)
            ctx.fill(barRect)
            if alpha > 0.01 {
                ctx.setFillColor(UIColor(red: 17/255, green: 20/255, blue: 26/255, alpha: alpha * 0.72).cgColor)
                ctx.fill(barRect)
            }
            ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.08 + 0.10 * alpha).cgColor)
            ctx.setLineWidth(0.9 * s)
            ctx.move(to: CGPoint(x: 0, y: barRect.minY))
            ctx.addLine(to: CGPoint(x: totalCanvasSize.width, y: barRect.minY))
            ctx.strokePath()
            ctx.restoreGState()
        } else {
            let barH: CGFloat = (isCorner ? 40.0 : 44.0) * s
            let pillW: CGFloat = min(videoStageRect.width - 16 * s, (isCorner ? 332.0 : 396.0) * s)
            let margin: CGFloat = 12.0 * s

            switch position {
            case .bottomCenter, .outsideBottom:
                barRect = CGRect(x: videoStageRect.midX - pillW / 2.0, y: videoStageRect.maxY - barH - margin, width: pillW, height: barH)
            case .topCenter:
                barRect = CGRect(x: videoStageRect.midX - pillW / 2.0, y: videoStageRect.minY + margin, width: pillW, height: barH)
            case .bottomLeft:
                barRect = CGRect(x: videoStageRect.minX + margin, y: videoStageRect.maxY - barH - margin, width: pillW, height: barH)
            case .bottomRight:
                barRect = CGRect(x: videoStageRect.maxX - pillW - margin, y: videoStageRect.maxY - barH - margin, width: pillW, height: barH)
            }

            if alpha > 0.01 {
                ctx.saveGState()
                let pillPath = UIBezierPath(roundedRect: barRect, cornerRadius: barH / 2.0)
                ctx.setShadow(offset: CGSize(width: 0, height: 4 * s), blur: 12 * s, color: UIColor.black.withAlphaComponent(0.32 * alpha).cgColor)
                ctx.setFillColor(UIColor(red: 12/255, green: 14/255, blue: 18/255, alpha: alpha).cgColor)
                ctx.addPath(pillPath.cgPath)
                ctx.fillPath()
                ctx.setShadow(offset: .zero, blur: 0, color: nil)

                ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.16 * alpha).cgColor)
                ctx.setLineWidth(0.9 * s)
                ctx.addPath(pillPath.cgPath)
                ctx.strokePath()
                ctx.restoreGState()
            }
        }

        let needsTextShadow = !isOutside && (alpha < 0.35)
        ctx.saveGState()
        if needsTextShadow {
            ctx.setShadow(offset: CGSize(width: 0, height: 1.5 * s), blur: 4 * s, color: UIColor.black.withAlphaComponent(0.75).cgColor)
        }

        let cScale = isCorner ? (s * 0.86) : s
        let padH: CGFloat = (isOutside ? 12.0 : 11.0) * cScale
        let leftX = barRect.minX + padH
        let rightX = barRect.maxX - padH
        let midX = barRect.midX
        let midY = barRect.midY

        // 1. Far Left: ONLY D and R Gears (CamCut bordered translucent badge for active gear, muted dim for inactive)
        let cellW = 15.0 * cScale
        let cellH = 19.5 * cScale
        let cellGap = 3.5 * cScale
        var gx = leftX

        for g in DashcamGear.drivingStripOrder {
            let isActive = (g == frame.gear) || (g == .drive && frame.gear != .reverse && frame.speedKmh > 0.3)
            let cellRect = CGRect(x: gx, y: midY - cellH / 2.0, width: cellW, height: cellH)
            let badgePath = UIBezierPath(roundedRect: cellRect, cornerRadius: 3.6 * cScale)

            if isActive {
                let fillCol: UIColor
                let borderCol: UIColor
                let textCol: UIColor
                if g == .reverse {
                    fillCol = UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 0.24)
                    borderCol = UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 0.88)
                    textCol = UIColor(red: 252/255, green: 129/255, blue: 129/255, alpha: 1.0)
                } else {
                    fillCol = UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 0.24)
                    borderCol = UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 0.88)
                    textCol = UIColor(red: 96/255, green: 165/255, blue: 250/255, alpha: 1.0)
                }
                ctx.saveGState()
                ctx.setFillColor(fillCol.cgColor)
                ctx.addPath(badgePath.cgPath)
                ctx.fillPath()
                ctx.setStrokeColor(borderCol.cgColor)
                ctx.setLineWidth(1.1 * cScale)
                ctx.addPath(badgePath.cgPath)
                ctx.strokePath()
                ctx.restoreGState()

                drawCenteredText(
                    g.label,
                    in: cellRect,
                    font: .systemFont(ofSize: 11.0 * cScale, weight: .bold),
                    color: textCol
                )
            } else {
                drawCenteredText(
                    g.label,
                    in: cellRect,
                    font: .systemFont(ofSize: 10.5 * cScale, weight: .semibold),
                    color: UIColor(white: 0.48, alpha: 0.68)
                )
            }
            gx += cellW + cellGap
        }

        // 2. Far Right: 1:1 Tesla Sample Ribbed Brake Pedal + Generous Gap + Ribbed Vertical Accelerator Pedal
        let pedalBoxH = 20.5 * cScale
        let accelW = 8.6 * cScale
        let accelRect = CGRect(x: rightX - accelW, y: midY - pedalBoxH / 2.0, width: accelW, height: pedalBoxH)
        drawCamCutAcceleratorBar(in: ctx, rect: accelRect, throttle: frame.acceleratorPedal, scale: cScale)

        let pedalGap = 8.6 * cScale
        let brakeW = 17.6 * cScale
        let brakeRect = CGRect(x: accelRect.minX - pedalGap - brakeW, y: midY - pedalBoxH / 2.0, width: brakeW, height: pedalBoxH)
        drawCamCutBrakePedal(in: ctx, rect: brakeRect, pressed: frame.brakeApplied, scale: cScale)

        // 3. DEAD-CENTER Steering Wheel (exact barRect.midX!)
        let wheelCenter = CGPoint(x: midX, y: midY)
        let wheelR = 8.6 * cScale
        drawCamCutSteeringWheel(
            in: ctx,
            center: wheelCenter,
            radius: wheelR,
            angleDeg: frame.steeringAngleDeg,
            isAutonomous: frame.autopilotState.isAutonomous,
            scale: cScale
        )

        // 4. Tightly Grouped Symmetric Speed (Left of Wheel) & Autopilot Text (Right of Wheel) + Close Turn-Signal Arrows
        let speedInt = Int(frame.speedKmh.rounded())
        let speedText = "\(speedInt) KM/H" as NSString
        let speedFont = UIFont.monospacedDigitSystemFont(ofSize: 12.2 * cScale, weight: .medium)
        let speedAttrs: [NSAttributedString.Key: Any] = [
            .font: speedFont,
            .foregroundColor: UIColor(white: 0.96, alpha: 1.0)
        ]
        let speedSz = speedText.size(withAttributes: speedAttrs)

        let modeString: String
        let modeColor: UIColor
        switch frame.autopilotState {
        case .selfDriving, .autosteer:
            modeString = "自动驾驶"
            modeColor = UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 1.0)
        case .tacc:
            modeString = "定速巡航"
            modeColor = UIColor(red: 96/255, green: 165/255, blue: 250/255, alpha: 0.95)
        case .none:
            modeString = "手动驾驶"
            modeColor = UIColor(white: 0.56, alpha: 0.90)
        }
        let modeText = modeString as NSString
        let modeFont = UIFont.systemFont(ofSize: 12.0 * cScale, weight: .semibold)
        let modeAttrs: [NSAttributedString.Key: Any] = [
            .font: modeFont,
            .foregroundColor: modeColor
        ]
        let modeSz = modeText.size(withAttributes: modeAttrs)

        // Fixed symmetric turn-arrow span around the center steering wheel (matches CamCut Screenshot 2 & never jitters on 1->2->3 digit speeds!)
        let innerGap = 15.5 * cScale
        let arrowOffset = max(62.0 * cScale, min(98.0 * cScale, (brakeRect.minX - midX) - 16.0 * cScale))

        let leftSlotRight = midX - wheelR - innerGap
        let speedDrawX = leftSlotRight - speedSz.width
        speedText.draw(at: CGPoint(x: speedDrawX, y: midY - speedSz.height / 2.0), withAttributes: speedAttrs)

        let rightSlotLeft = midX + wheelR + innerGap
        modeText.draw(at: CGPoint(x: rightSlotLeft, y: midY - modeSz.height / 2.0), withAttributes: modeAttrs)

        // Symmetric CamCut Turn-Signal Arrows closely framing the center cluster
        let leftArrowCenter = CGPoint(x: midX - arrowOffset, y: midY)
        let rightArrowCenter = CGPoint(x: midX + arrowOffset, y: midY)
        drawCamCutTurnArrow(in: ctx, center: leftArrowCenter, scale: cScale, pointingLeft: true, active: frame.blinkerLeft)
        drawCamCutTurnArrow(in: ctx, center: rightArrowCenter, scale: cScale, pointingLeft: false, active: frame.blinkerRight)

        ctx.restoreGState()
    }

    // MARK: - Exact CamCut Vector Icons (Turn Arrow, Curved-Arm Brake Pedal, Vertical Throttle Bar, Sculpted Steering Wheel)

    private static func drawCamCutTurnArrow(
        in ctx: CGContext,
        center: CGPoint,
        scale s: CGFloat,
        pointingLeft: Bool,
        active: Bool
    ) {
        let dir: CGFloat = pointingLeft ? -1.0 : 1.0
        let halfW: CGFloat = 6.4 * s
        let headH: CGFloat = 5.5 * s
        let shaftH: CGFloat = 2.65 * s
        let neckX = center.x + dir * 0.2 * s
        let tipX = center.x + dir * halfW
        let tailX = center.x - dir * halfW

        let path = CGMutablePath()
        path.move(to: CGPoint(x: tipX, y: center.y))
        path.addLine(to: CGPoint(x: neckX, y: center.y - headH))
        path.addLine(to: CGPoint(x: neckX, y: center.y - shaftH))
        path.addLine(to: CGPoint(x: tailX, y: center.y - shaftH))
        path.addLine(to: CGPoint(x: tailX, y: center.y + shaftH))
        path.addLine(to: CGPoint(x: neckX, y: center.y + shaftH))
        path.addLine(to: CGPoint(x: neckX, y: center.y + headH))
        path.closeSubpath()

        ctx.saveGState()
        let fillCol: UIColor
        if active {
            fillCol = UIColor(red: 34/255, green: 197/255, blue: 94/255, alpha: 1.0)
            ctx.setShadow(offset: .zero, blur: 6 * s, color: fillCol.cgColor)
        } else {
            fillCol = UIColor(red: 100/255, green: 108/255, blue: 122/255, alpha: 0.72)
        }
        ctx.setFillColor(fillCol.cgColor)
        ctx.setStrokeColor(fillCol.cgColor)
        ctx.setLineWidth(1.0 * s)
        ctx.setLineJoin(.round)
        ctx.addPath(path)
        ctx.drawPath(using: .fillStroke)
        ctx.restoreGState()
    }

    private static func drawCamCutBrakePedal(
        in ctx: CGContext,
        rect: CGRect,
        pressed: Bool,
        scale s: CGFloat
    ) {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let padW = 16.2 * s
        let padH = 11.8 * s
        let padRect = CGRect(
            x: rect.minX,
            y: rect.maxY - padH - 0.6 * s,
            width: padW,
            height: padH
        )

        // 1. Diagonal top-right lever stalk fading upward into darkness (exact match to Tesla pedal graphic!)
        let stalkStart = CGPoint(x: padRect.minX + padW * 0.62, y: padRect.minY + 0.8 * s)
        let stalkEnd = CGPoint(x: rect.maxX - 0.6 * s, y: rect.minY + 0.6 * s)
        let stalkBaseCol = pressed
            ? UIColor(red: 235/255, green: 64/255, blue: 64/255, alpha: 0.90)
            : UIColor(red: 108/255, green: 116/255, blue: 132/255, alpha: 0.85)
        let stalkTipCol = stalkBaseCol.withAlphaComponent(0.05)

        let stalkLine = CGMutablePath()
        stalkLine.move(to: stalkStart)
        stalkLine.addQuadCurve(
            to: stalkEnd,
            control: CGPoint(x: (stalkStart.x + stalkEnd.x) * 0.52, y: (stalkStart.y + stalkEnd.y) * 0.52)
        )
        let strokedStalk = stalkLine.copy(
            strokingWithWidth: 2.35 * s,
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 4
        )
        ctx.saveGState()
        ctx.addPath(strokedStalk)
        ctx.clip()
        if let sGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: [stalkBaseCol.cgColor, stalkTipCol.cgColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(sGrad, start: stalkStart, end: stalkEnd, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.restoreGState()

        // 2. Wide automotive rounded-bottom D-trapezoid foot pad
        let topR = 2.2 * s
        let botR = 3.9 * s
        let taper = 1.15 * s
        let tl = CGPoint(x: padRect.minX, y: padRect.minY)
        let tr = CGPoint(x: padRect.maxX, y: padRect.minY)
        let br = CGPoint(x: padRect.maxX - taper, y: padRect.maxY)
        let bl = CGPoint(x: padRect.minX + taper, y: padRect.maxY)

        let padPath = CGMutablePath()
        padPath.move(to: CGPoint(x: padRect.midX, y: padRect.minY))
        padPath.addArc(tangent1End: tr, tangent2End: br, radius: topR)
        padPath.addArc(tangent1End: br, tangent2End: bl, radius: botR)
        padPath.addArc(tangent1End: bl, tangent2End: tl, radius: botR)
        padPath.addArc(tangent1End: tl, tangent2End: tr, radius: topR)
        padPath.closeSubpath()

        let topFill: UIColor
        let botFill: UIColor
        let rimColor: UIColor
        let ribColor: UIColor

        if pressed {
            topFill = UIColor(red: 232/255, green: 56/255, blue: 56/255, alpha: 0.94)
            botFill = UIColor(red: 185/255, green: 28/255, blue: 28/255, alpha: 0.94)
            rimColor = UIColor(red: 255/255, green: 118/255, blue: 118/255, alpha: 1.0)
            ribColor = UIColor(red: 112/255, green: 16/255, blue: 16/255, alpha: 0.85)
        } else {
            topFill = UIColor(red: 82/255, green: 88/255, blue: 102/255, alpha: 0.92)
            botFill = UIColor(red: 60/255, green: 65/255, blue: 76/255, alpha: 0.92)
            rimColor = UIColor(red: 120/255, green: 128/255, blue: 144/255, alpha: 0.95)
            ribColor = UIColor(red: 40/255, green: 44/255, blue: 52/255, alpha: 0.88)
        }

        ctx.saveGState()
        if pressed {
            ctx.setShadow(offset: .zero, blur: 6.5 * s, color: UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 0.85).cgColor)
        }
        ctx.setFillColor(topFill.cgColor)
        ctx.addPath(padPath)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(padPath)
        ctx.clip()
        if let pGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: [topFill.cgColor, botFill.cgColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                pGrad,
                start: CGPoint(x: padRect.midX, y: padRect.minY),
                end: CGPoint(x: padRect.midX, y: padRect.maxY),
                options: []
            )
        }

        // 4 vertical anti-slip tread grooves inside the brake pad
        ctx.setStrokeColor(ribColor.cgColor)
        ctx.setLineWidth(1.05 * s)
        ctx.setLineCap(.round)
        let ribFractions: [CGFloat] = [0.22, 0.41, 0.59, 0.78]
        for frac in ribFractions {
            let rx = padRect.minX + padRect.width * frac
            ctx.move(to: CGPoint(x: rx, y: padRect.minY + 2.0 * s))
            ctx.addLine(to: CGPoint(x: rx, y: padRect.maxY - 2.1 * s))
        }
        ctx.strokePath()
        ctx.restoreGState()

        // Crisp outer rim stroke
        ctx.saveGState()
        ctx.setStrokeColor(rimColor.cgColor)
        ctx.setLineWidth(1.25 * s)
        ctx.addPath(padPath)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawCamCutAcceleratorBar(
        in ctx: CGContext,
        rect: CGRect,
        throttle: Double,
        scale s: CGFloat
    ) {
        let clamped = min(1.0, max(0.0, throttle))
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        let padH = 14.2 * s
        let padRect = CGRect(
            x: rect.minX,
            y: rect.maxY - padH - 0.6 * s,
            width: rect.width,
            height: padH
        )
        let cornerR = 2.35 * s
        let padPath = UIBezierPath(roundedRect: padRect, cornerRadius: cornerR).cgPath

        // 1. Subtle fading upper accelerator stalk (matches top stalk above right pedal in Tesla graphic)
        let stalkStart = CGPoint(x: padRect.midX, y: padRect.minY + 0.6 * s)
        let stalkEnd = CGPoint(x: padRect.midX - 0.45 * s, y: rect.minY + 1.0 * s)
        let stalkLine = CGMutablePath()
        stalkLine.move(to: stalkStart)
        stalkLine.addQuadCurve(
            to: stalkEnd,
            control: CGPoint(x: padRect.midX - 0.1 * s, y: (stalkStart.y + stalkEnd.y) * 0.5)
        )
        let strokedStalk = stalkLine.copy(
            strokingWithWidth: 2.15 * s,
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 4
        )
        let stalkCol = (clamped > 0.04)
            ? UIColor(red: 52/255, green: 211/255, blue: 153/255, alpha: 0.78)
            : UIColor(red: 100/255, green: 108/255, blue: 124/255, alpha: 0.72)
        ctx.saveGState()
        ctx.addPath(strokedStalk)
        ctx.clip()
        if let sGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: [stalkCol.cgColor, stalkCol.withAlphaComponent(0.04).cgColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(sGrad, start: stalkStart, end: stalkEnd, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.restoreGState()

        // 2. Vertical rounded-rectangle accelerator pedal pad with progressive emerald fill & 3 vertical tread grooves
        let idleTop = UIColor(red: 84/255, green: 90/255, blue: 104/255, alpha: 0.92)
        let idleBot = UIColor(red: 62/255, green: 67/255, blue: 78/255, alpha: 0.92)

        ctx.saveGState()
        if clamped > 0.05 {
            ctx.setShadow(
                offset: .zero,
                blur: 5.5 * s,
                color: UIColor(red: 34/255, green: 197/255, blue: 94/255, alpha: CGFloat(0.35 + 0.5 * clamped)).cgColor
            )
        }
        ctx.setFillColor(idleTop.cgColor)
        ctx.addPath(padPath)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(padPath)
        ctx.clip()
        if let pGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: [idleTop.cgColor, idleBot.cgColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                pGrad,
                start: CGPoint(x: padRect.midX, y: padRect.minY),
                end: CGPoint(x: padRect.midX, y: padRect.maxY),
                options: []
            )
        }

        if clamped > 0.015 {
            let fillH = max(2.4 * s, padRect.height * CGFloat(clamped))
            let fillRect = CGRect(
                x: padRect.minX,
                y: padRect.maxY - fillH,
                width: padRect.width,
                height: fillH
            )
            let activeTop = UIColor(red: 52/255, green: 211/255, blue: 153/255, alpha: 0.95)
            let activeBot = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 0.95)
            if let aGrad = CGGradient(
                colorsSpace: colorSpace,
                colors: [activeTop.cgColor, activeBot.cgColor] as CFArray,
                locations: [0.0, 1.0]
            ) {
                ctx.drawLinearGradient(
                    aGrad,
                    start: CGPoint(x: fillRect.midX, y: fillRect.minY),
                    end: CGPoint(x: fillRect.midX, y: fillRect.maxY),
                    options: []
                )
            }
        }

        // 3 vertical anti-slip tread grooves inside the accelerator pedal
        ctx.setStrokeColor(UIColor(red: 34/255, green: 38/255, blue: 46/255, alpha: 0.76).cgColor)
        ctx.setLineWidth(0.95 * s)
        ctx.setLineCap(.round)
        for frac: CGFloat in [0.27, 0.50, 0.73] {
            let rx = padRect.minX + padRect.width * frac
            ctx.move(to: CGPoint(x: rx, y: padRect.minY + 1.9 * s))
            ctx.addLine(to: CGPoint(x: rx, y: padRect.maxY - 1.9 * s))
        }
        ctx.strokePath()
        ctx.restoreGState()

        // Outer metallic / active emerald rim
        let rimColor = (clamped > 0.08)
            ? UIColor(red: 110/255, green: 231/255, blue: 183/255, alpha: 0.96)
            : UIColor(red: 120/255, green: 128/255, blue: 144/255, alpha: 0.95)
        ctx.saveGState()
        ctx.setStrokeColor(rimColor.cgColor)
        ctx.setLineWidth(1.2 * s)
        ctx.addPath(padPath)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawCamCutSteeringWheel(
        in ctx: CGContext,
        center: CGPoint,
        radius r: CGFloat,
        angleDeg: Double,
        isAutonomous: Bool,
        scale s: CGFloat
    ) {
        let wheelColor = isAutonomous
            ? UIColor.white
            : UIColor(white: 0.80, alpha: 0.92)

        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: CGFloat(angleDeg * Double.pi / 180.0))

        if isAutonomous {
            ctx.setShadow(
                offset: .zero,
                blur: 4.5 * s,
                color: UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 0.65).cgColor
            )
        }

        ctx.setStrokeColor(wheelColor.cgColor)
        ctx.setFillColor(wheelColor.cgColor)
        ctx.setLineWidth(1.85 * s)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // Outer steering wheel rim
        ctx.strokeEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))

        // Sculpted Tesla 3-spoke airbag hub + side & bottom spokes
        let hubPath = CGMutablePath()
        hubPath.move(to: CGPoint(x: -r * 0.88, y: -r * 0.08))
        hubPath.addQuadCurve(to: CGPoint(x: r * 0.88, y: -r * 0.08), control: CGPoint(x: 0, y: -r * 0.22))
        hubPath.addLine(to: CGPoint(x: r * 0.88, y: r * 0.14))
        hubPath.addQuadCurve(to: CGPoint(x: r * 0.17, y: r * 0.26), control: CGPoint(x: r * 0.42, y: r * 0.16))
        hubPath.addLine(to: CGPoint(x: r * 0.14, y: r * 0.88))
        hubPath.addLine(to: CGPoint(x: -r * 0.14, y: r * 0.88))
        hubPath.addLine(to: CGPoint(x: -r * 0.17, y: r * 0.26))
        hubPath.addQuadCurve(to: CGPoint(x: -r * 0.88, y: r * 0.14), control: CGPoint(x: -r * 0.42, y: r * 0.16))
        hubPath.closeSubpath()

        ctx.addPath(hubPath)
        ctx.fillPath()

        ctx.restoreGState()
    }

    private static func drawCenteredText(
        _ text: String,
        in rect: CGRect,
        font: UIFont,
        color: UIColor
    ) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let str = text as NSString
        let sz = str.size(withAttributes: attrs)
        str.draw(
            at: CGPoint(x: rect.midX - sz.width / 2.0, y: rect.midY - sz.height / 2.0),
            withAttributes: attrs
        )
    }
}
#endif
