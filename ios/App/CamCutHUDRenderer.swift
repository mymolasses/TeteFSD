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
            timestampSec: 0, frameSeqNo: 0, gear: .park, speedMps: 0,
            acceleratorPedal: 0, steeringAngleDeg: 0, blinkerLeft: false, blinkerRight: false,
            brakeApplied: false, autopilotState: .none, latitude: 0, longitude: 0,
            headingDeg: 0, accelXMps2: 0, accelYMps2: 0, accelZMps2: 0
        )

        let s = max(0.55, totalCanvasSize.width / 460.0)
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

        // 4. CamCut Telemetry Status Bar (PRND strip + Turn Signals + Speed + Steering/FSD + Brake & Accelerator Pedals)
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

    // MARK: - 2. 3D Projected Driving Trajectory Ribbon (Classic Blue + Tesla FSD Rainbow Road)

    private static func drawTrajectoryRibbon(
        in ctx: CGContext,
        viewportRect: CGRect,
        frame: DashcamSEIFrame,
        style: DashcamTrajectoryStyle
    ) {
        let ribbon = DashcamTrajectoryProjector.projectRibbon(for: frame)
        guard ribbon.leftEdge.count >= 2, ribbon.rightEdge.count == ribbon.leftEdge.count else { return }

        let s = max(0.45, viewportRect.width / 460.0)
        func pt(_ p: TrajectoryPoint2D) -> CGPoint {
            CGPoint(
                x: viewportRect.minX + CGFloat(p.xNorm) * viewportRect.width,
                y: viewportRect.minY + CGFloat(p.yNorm) * viewportRect.height
            )
        }

        let nearPt = pt(ribbon.centerLine[0])
        let farPt = pt(ribbon.centerLine[ribbon.centerLine.count - 1])
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        if ribbon.isAutonomous && style == .rainbowRoad {
            // Tesla FSD Easter-Egg "Rainbow Road (彩虹之路)": 7 curved perspective rainbow bands fading smoothly to horizon
            let rainbowRGB: [(CGFloat, CGFloat, CGFloat)] = [
                (255/255,  59/255,  48/255), // Red
                (255/255, 149/255,   0/255), // Orange
                (255/255, 214/255,  10/255), // Yellow
                ( 52/255, 199/255,  89/255), // Green
                ( 50/255, 173/255, 230/255), // Cyan
                ( 10/255, 132/255, 255/255), // Electric Blue
                (175/255,  82/255, 222/255)  // Violet
            ]
            let bandCount = rainbowRGB.count
            let stepCount = ribbon.leftEdge.count

            for b in 0..<bandCount {
                // Overlap adjacent bands by 0.8% to prevent sub-pixel seam hairlines
                let u0 = max(0.0, Double(b) / Double(bandCount) - 0.004)
                let u1 = min(1.0, Double(b + 1) / Double(bandCount) + 0.004)

                let bandPath = CGMutablePath()
                for i in 0..<stepCount {
                    let l = ribbon.leftEdge[i]
                    let r = ribbon.rightEdge[i]
                    let p = TrajectoryPoint2D(
                        xNorm: l.xNorm + (r.xNorm - l.xNorm) * u0,
                        yNorm: l.yNorm + (r.yNorm - l.yNorm) * u0
                    )
                    if i == 0 { bandPath.move(to: pt(p)) } else { bandPath.addLine(to: pt(p)) }
                }
                for i in stride(from: stepCount - 1, through: 0, by: -1) {
                    let l = ribbon.leftEdge[i]
                    let r = ribbon.rightEdge[i]
                    let p = TrajectoryPoint2D(
                        xNorm: l.xNorm + (r.xNorm - l.xNorm) * u1,
                        yNorm: l.yNorm + (r.yNorm - l.yNorm) * u1
                    )
                    bandPath.addLine(to: pt(p))
                }
                bandPath.closeSubpath()

                let (cr, cg, cb) = rainbowRGB[b]
                let bandColors: [CGColor] = [
                    UIColor(red: cr, green: cg, blue: cb, alpha: 0.64).cgColor,
                    UIColor(red: cr, green: cg, blue: cb, alpha: 0.34).cgColor,
                    UIColor(red: cr, green: cg, blue: cb, alpha: 0.0).cgColor
                ]
                ctx.saveGState()
                ctx.addPath(bandPath)
                ctx.clip()
                if let grad = CGGradient(colorsSpace: colorSpace, colors: bandColors as CFArray, locations: [0.0, 0.58, 1.0]) {
                    ctx.drawLinearGradient(grad, start: nearPt, end: farPt, options: [])
                }
                ctx.restoreGState()
            }

            if ribbon.isBraking {
                let poly = buildFullRibbonPath(ribbon: ribbon, project: pt)
                ctx.saveGState()
                ctx.addPath(poly)
                ctx.clip()
                drawBrakeNearGlow(in: ctx, nearPt: nearPt, farPt: farPt, colorSpace: colorSpace)
                ctx.restoreGState()
            }

            let railCount = Int(Double(ribbon.leftEdge.count) * 0.85)
            if railCount >= 2 {
                let leftRailColor = UIColor(red: 255/255, green: 110/255, blue: 100/255, alpha: 0.82)
                let rightRailColor = UIColor(red: 196/255, green: 120/255, blue: 255/255, alpha: 0.82)
                strokeRibbonEdge(in: ctx, edge: ribbon.leftEdge, count: railCount, project: pt, color: leftRailColor, width: 1.9 * s)
                strokeRibbonEdge(in: ctx, edge: ribbon.rightEdge, count: railCount, project: pt, color: rightRailColor, width: 1.9 * s)
            }
            return
        }

        // Classic Electric Blue (FSD/AP) or Translucent Silver-White (Manual)
        let poly = buildFullRibbonPath(ribbon: ribbon, project: pt)
        ctx.saveGState()
        ctx.addPath(poly)
        ctx.clip()

        let baseColors: [CGColor]
        if ribbon.isAutonomous {
            baseColors = [
                UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 0.46).cgColor,
                UIColor(red: 96/255, green: 165/255, blue: 250/255, alpha: 0.22).cgColor,
                UIColor(red: 147/255, green: 197/255, blue: 253/255, alpha: 0.0).cgColor
            ]
        } else {
            baseColors = [
                UIColor(red: 226/255, green: 232/255, blue: 240/255, alpha: 0.28).cgColor,
                UIColor(red: 226/255, green: 232/255, blue: 240/255, alpha: 0.12).cgColor,
                UIColor(red: 226/255, green: 232/255, blue: 240/255, alpha: 0.0).cgColor
            ]
        }

        if let grad = CGGradient(colorsSpace: colorSpace, colors: baseColors as CFArray, locations: [0.0, 0.55, 1.0]) {
            ctx.drawLinearGradient(grad, start: nearPt, end: farPt, options: [])
        }

        if ribbon.isBraking {
            drawBrakeNearGlow(in: ctx, nearPt: nearPt, farPt: farPt, colorSpace: colorSpace)
        }
        ctx.restoreGState()

        let railCount = Int(Double(ribbon.leftEdge.count) * 0.85)
        guard railCount >= 2 else { return }
        let railColor = ribbon.isAutonomous
            ? UIColor(red: 96/255, green: 165/255, blue: 250/255, alpha: 0.74)
            : UIColor(white: 0.94, alpha: 0.45)

        strokeRibbonEdge(in: ctx, edge: ribbon.leftEdge, count: railCount, project: pt, color: railColor, width: 1.8 * s)
        strokeRibbonEdge(in: ctx, edge: ribbon.rightEdge, count: railCount, project: pt, color: railColor, width: 1.8 * s)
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

        // Deep cinema black background matching CamCut full-width chart canvas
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

        // Stacked CamCut Lanes (1 lane per selected metric, e.g. LONGITUDINAL G-FORCE on top + SPEED below)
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

        // Subtle horizontal gridlines + right-edge scale numbers (like CamCut Screenshot 2)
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

        // Baseline Y (0-line for G-Force/Steering, bottom edge for Speed/Throttle)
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

        // Area fill to baseline + smooth curve stroke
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

        // Top-left live value readout + Bottom-left CamCut watermark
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

        // Vertical synchronized white playhead hairline + glowing cursor dot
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

        // Multi-metric colored legend header with live values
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

        // Gridlines + optional center dashed zero line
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

        // Draw all selected metric curves superimposed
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

        // Shared synchronized playhead line + colored cursor dots for each overlaid curve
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

    // MARK: - 3B. Floating Inside-Video Compact Overlay Chart (Supports 1 or Multiple Overlaid Curves)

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

    // MARK: - 4. CamCut Authentic Status Bar (P R N D Strip + Blinkers + Speed + Steering/FSD + Brake & Throttle Pedals)

    private static func drawStatusBar(
        in ctx: CGContext,
        totalCanvasSize: CGSize,
        videoStageRect: CGRect,
        statusBarFooterRect: CGRect,
        frame: DashcamSEIFrame,
        position: DashcamStatusBarPosition,
        barOpacity: Double
    ) {
        let s = max(0.55, totalCanvasSize.width / 460.0)
        let isOutside = position.isOutsideVideo
        let isCorner = (position == .bottomLeft || position == .bottomRight)
        let alpha = CGFloat(barOpacity)

        let barRect: CGRect
        if isOutside {
            barRect = statusBarFooterRect.height > 10
                ? statusBarFooterRect
                : CGRect(x: 0, y: videoStageRect.maxY, width: totalCanvasSize.width, height: max(36.0 * s, 42.0 * s))

            ctx.saveGState()
            ctx.setFillColor(UIColor(red: 7/255, green: 8/255, blue: 11/255, alpha: 1.0).cgColor)
            ctx.fill(barRect)
            if alpha > 0.01 {
                ctx.setFillColor(UIColor(red: 20/255, green: 24/255, blue: 32/255, alpha: alpha * 0.85).cgColor)
                ctx.fill(barRect)
            }
            ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.09 + 0.13 * alpha).cgColor)
            ctx.setLineWidth(1.0 * s)
            ctx.move(to: CGPoint(x: 0, y: barRect.minY))
            ctx.addLine(to: CGPoint(x: totalCanvasSize.width, y: barRect.minY))
            ctx.strokePath()
            ctx.restoreGState()
        } else {
            let barH: CGFloat = (isCorner ? 38.0 : 42.0) * s
            let pillW: CGFloat = min(videoStageRect.width - 16 * s, (isCorner ? 324.0 : 386.0) * s)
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
                ctx.setFillColor(UIColor(red: 13/255, green: 15/255, blue: 20/255, alpha: alpha).cgColor)
                ctx.addPath(pillPath.cgPath)
                ctx.fillPath()
                ctx.setShadow(offset: .zero, blur: 0, color: nil)

                ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.18 * alpha).cgColor)
                ctx.setLineWidth(1.0 * s)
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

        let cScale = isCorner ? (s * 0.88) : s
        let padH: CGFloat = (isOutside ? 14.0 : 12.0) * cScale
        let leftX = barRect.minX + padH
        let rightX = barRect.maxX - padH
        let midY = barRect.midY

        // 1. Left: Full P R N D Gear Strip (all gears shown, active gear highlighted!)
        let cellW = 16.5 * cScale
        let cellH = 20.5 * cScale
        let cellGap = 2.5 * cScale
        let gears = DashcamGear.displayStripOrder
        var gx = leftX

        for g in gears {
            let isActive = (g == frame.gear)
            let cellRect = CGRect(x: gx, y: midY - cellH / 2.0, width: cellW, height: cellH)
            if isActive {
                let bg: UIColor
                switch g {
                case .drive:
                    bg = UIColor(red: 37/255, green: 99/255, blue: 235/255, alpha: 0.96)
                case .reverse:
                    bg = UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 0.95)
                case .neutral:
                    bg = UIColor(red: 245/255, green: 158/255, blue: 11/255, alpha: 0.92)
                case .park:
                    bg = UIColor(white: 1.0, alpha: 0.28)
                }
                let p = UIBezierPath(roundedRect: cellRect, cornerRadius: 5.0 * cScale)
                ctx.saveGState()
                if g == .drive || g == .reverse {
                    ctx.setShadow(offset: .zero, blur: 5 * cScale, color: bg.withAlphaComponent(0.6).cgColor)
                }
                ctx.setFillColor(bg.cgColor)
                ctx.addPath(p.cgPath)
                ctx.fillPath()
                ctx.restoreGState()
            }
            drawCenteredText(
                g.label,
                in: cellRect,
                font: .monospacedDigitSystemFont(ofSize: (isActive ? 11.5 : 10.5) * cScale, weight: isActive ? .heavy : .semibold),
                color: isActive ? .white : UIColor(white: 1.0, alpha: 0.30)
            )
            gx += cellW + cellGap
        }
        let gearStripMaxX = gx - cellGap

        // 2. Far Right: Dedicated Brake Pedal + Accelerator Pedal Visuals (CamCut Screenshot 2 style)
        let accelW = 6.8 * cScale
        let accelH = 19.0 * cScale
        let accelRect = CGRect(x: rightX - accelW, y: midY - accelH / 2.0, width: accelW, height: accelH)
        drawAcceleratorPedal(in: ctx, rect: accelRect, throttle: frame.acceleratorPedal, scale: cScale)

        let brakeW = 13.0 * cScale
        let brakeH = 18.0 * cScale
        let brakeRect = CGRect(x: accelRect.minX - 6.0 * cScale - brakeW, y: midY - brakeH / 2.0, width: brakeW, height: brakeH)
        drawBrakePedal(in: ctx, rect: brakeRect, pressed: frame.brakeApplied, scale: cScale)

        // 3. Symmetric Left & Right Turn-Signal Block Arrows + Center Telemetry Cluster
        let innerLeft = gearStripMaxX + 10.0 * cScale
        let innerRight = brakeRect.minX - 10.0 * cScale
        let leftArrowCenter = CGPoint(x: innerLeft + 6.5 * cScale, y: midY)
        let rightArrowCenter = CGPoint(x: innerRight - 6.5 * cScale, y: midY)

        drawTurnSignalBlockArrow(in: ctx, center: leftArrowCenter, scale: cScale, pointingLeft: true, active: frame.blinkerLeft)
        drawTurnSignalBlockArrow(in: ctx, center: rightArrowCenter, scale: cScale, pointingLeft: false, active: frame.blinkerRight)

        // 4. Center Cluster between Left & Right Turn Arrows: Speed ("47 KM/H") + Steering Wheel + FSD Status
        let centerSpanLeft = leftArrowCenter.x + 11.0 * cScale
        let centerSpanRight = rightArrowCenter.x - 11.0 * cScale
        let centerMidX = (centerSpanLeft + centerSpanRight) / 2.0

        let speedInt = Int(frame.speedKmh.rounded())
        let speedFont = UIFont.monospacedDigitSystemFont(ofSize: 16.0 * cScale, weight: .bold)
        let unitFont = UIFont.systemFont(ofSize: 9.5 * cScale, weight: .semibold)
        let speedStr = "\(speedInt)" as NSString
        let unitStr = "KM/H" as NSString

        let speedAttrs: [NSAttributedString.Key: Any] = [.font: speedFont, .foregroundColor: UIColor.white]
        let unitAttrs: [NSAttributedString.Key: Any] = [.font: unitFont, .foregroundColor: UIColor(white: 0.72, alpha: 1.0)]
        let speedSz = speedStr.size(withAttributes: speedAttrs)
        let unitSz = unitStr.size(withAttributes: unitAttrs)

        let badgeText: String = {
            switch frame.autopilotState {
            case .selfDriving: return isCorner ? "FSD" : "FSD 智驾"
            case .autosteer: return "AP 辅助"
            case .tacc: return "ACC"
            case .none: return "手动"
            }
        }()
        let badgeFont = UIFont.systemFont(ofSize: 10.5 * cScale, weight: .bold)
        let badgeSz = (badgeText as NSString).size(withAttributes: [.font: badgeFont])
        let badgeW = badgeSz.width + 12.0 * cScale
        let badgeH = 19.5 * cScale
        let wheelR = 8.2 * cScale

        let totalClusterW = speedSz.width + 3.0 * cScale + unitSz.width + 13.0 * cScale + wheelR * 2 + 6.5 * cScale + badgeW
        let startClusterX = max(centerSpanLeft, centerMidX - totalClusterW / 2.0)

        speedStr.draw(at: CGPoint(x: startClusterX, y: midY - speedSz.height / 2.0), withAttributes: speedAttrs)
        let unitX = startClusterX + speedSz.width + 3.0 * cScale
        unitStr.draw(at: CGPoint(x: unitX, y: midY - unitSz.height / 2.0 + 1.2 * cScale), withAttributes: unitAttrs)

        let wheelCenter = CGPoint(x: unitX + unitSz.width + 13.0 * cScale + wheelR, y: midY)
        let wheelTint = frame.autopilotState.isAutonomous
            ? UIColor(red: 79/255, green: 148/255, blue: 255/255, alpha: 1.0)
            : UIColor(white: 0.88, alpha: 0.95)
        drawSteeringWheel(in: ctx, center: wheelCenter, radius: wheelR, angleDeg: frame.steeringAngleDeg, color: wheelTint, scale: cScale)

        let badgeRect = CGRect(
            x: wheelCenter.x + wheelR + 6.5 * cScale,
            y: midY - badgeH / 2.0,
            width: badgeW,
            height: badgeH
        )
        let badgeBG: UIColor
        let badgeFG: UIColor
        switch frame.autopilotState {
        case .selfDriving:
            badgeBG = UIColor(red: 37/255, green: 99/255, blue: 235/255, alpha: 0.95)
            badgeFG = .white
        case .autosteer:
            badgeBG = UIColor(red: 14/255, green: 165/255, blue: 233/255, alpha: 0.92)
            badgeFG = .white
        case .tacc:
            badgeBG = UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 0.35)
            badgeFG = UIColor(red: 147/255, green: 197/255, blue: 253/255, alpha: 1.0)
        case .none:
            badgeBG = UIColor(white: 1.0, alpha: 0.14)
            badgeFG = UIColor(white: 0.84, alpha: 1.0)
        }
        let bPath = UIBezierPath(roundedRect: badgeRect, cornerRadius: badgeH / 2.0)
        ctx.setFillColor(badgeBG.cgColor)
        ctx.addPath(bPath.cgPath)
        ctx.fillPath()
        drawCenteredText(badgeText, in: badgeRect, font: badgeFont, color: badgeFG)

        ctx.restoreGState()
    }

    // MARK: - Automotive Vector Primitives (Turn Signal Block Arrows, Brake & Accelerator Pedals, Steering Wheel)

    private static func drawTurnSignalBlockArrow(
        in ctx: CGContext,
        center: CGPoint,
        scale s: CGFloat,
        pointingLeft: Bool,
        active: Bool
    ) {
        let dir: CGFloat = pointingLeft ? -1.0 : 1.0
        let halfW: CGFloat = 6.2 * s
        let headH: CGFloat = 5.6 * s
        let stemH: CGFloat = 2.6 * s
        let neckX = center.x + dir * 0.4 * s
        let tipX = center.x + dir * halfW
        let tailX = center.x - dir * halfW

        let path = CGMutablePath()
        path.move(to: CGPoint(x: tipX, y: center.y))
        path.addLine(to: CGPoint(x: neckX, y: center.y - headH))
        path.addLine(to: CGPoint(x: neckX, y: center.y - stemH))
        path.addLine(to: CGPoint(x: tailX, y: center.y - stemH))
        path.addLine(to: CGPoint(x: tailX, y: center.y + stemH))
        path.addLine(to: CGPoint(x: neckX, y: center.y + stemH))
        path.addLine(to: CGPoint(x: neckX, y: center.y + headH))
        path.closeSubpath()

        ctx.saveGState()
        if active {
            let green = UIColor(red: 34/255, green: 197/255, blue: 94/255, alpha: 1.0)
            ctx.setShadow(offset: .zero, blur: 7 * s, color: green.cgColor)
            ctx.setFillColor(green.cgColor)
        } else {
            ctx.setFillColor(UIColor(white: 1.0, alpha: 0.22).cgColor)
        }
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private static func drawBrakePedal(
        in ctx: CGContext,
        rect: CGRect,
        pressed: Bool,
        scale s: CGFloat
    ) {
        let brakeRed = UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 1.0)
        let idleGray = UIColor(white: 1.0, alpha: 0.24)
        let activeColor = pressed ? brakeRed : idleGray

        ctx.saveGState()
        if pressed {
            ctx.setShadow(offset: .zero, blur: 7 * s, color: brakeRed.cgColor)
        }

        // Upper angled pedal lever arm
        let armPath = CGMutablePath()
        armPath.move(to: CGPoint(x: rect.midX + 1.5 * s, y: rect.minY))
        armPath.addLine(to: CGPoint(x: rect.midX - 0.5 * s, y: rect.minY + 6.5 * s))
        ctx.addPath(armPath)
        ctx.setStrokeColor(activeColor.cgColor)
        ctx.setLineWidth(2.4 * s)
        ctx.setLineCap(.round)
        ctx.strokePath()

        // Wide automotive brake pedal pad (slightly tapered rounded trapezoid)
        let padRect = CGRect(
            x: rect.minX,
            y: rect.minY + 6.0 * s,
            width: rect.width,
            height: rect.height - 6.0 * s
        )
        let padPath = UIBezierPath(roundedRect: padRect, cornerRadius: 3.0 * s)
        ctx.setFillColor(activeColor.cgColor)
        ctx.addPath(padPath.cgPath)
        ctx.fillPath()

        // Subtle horizontal pedal grip grooves
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setStrokeColor(UIColor(white: 0.0, alpha: pressed ? 0.32 : 0.40).cgColor)
        ctx.setLineWidth(1.0 * s)
        for frac: CGFloat in [0.36, 0.68] {
            let gy = padRect.minY + padRect.height * frac
            ctx.move(to: CGPoint(x: padRect.minX + 2.4 * s, y: gy))
            ctx.addLine(to: CGPoint(x: padRect.maxX - 2.4 * s, y: gy))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawAcceleratorPedal(
        in ctx: CGContext,
        rect: CGRect,
        throttle: Double,
        scale s: CGFloat
    ) {
        let clamped = min(1.0, max(0.0, throttle))
        let pedalPath = UIBezierPath(roundedRect: rect, cornerRadius: rect.width * 0.42)

        ctx.saveGState()
        // Base metallic pedal housing
        ctx.setFillColor(UIColor(white: 1.0, alpha: 0.18).cgColor)
        ctx.addPath(pedalPath.cgPath)
        ctx.fillPath()

        // Progressive bottom-to-top emerald/cyan fill proportional to accelerator pedal travel
        if clamped > 0.015 {
            let fillColor = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 1.0)
            let fillH = max(rect.width * 0.6, rect.height * CGFloat(clamped))
            let fillRect = CGRect(
                x: rect.minX,
                y: rect.maxY - fillH,
                width: rect.width,
                height: fillH
            )
            ctx.saveGState()
            ctx.addPath(pedalPath.cgPath)
            ctx.clip()
            ctx.setFillColor(fillColor.cgColor)
            ctx.fill(fillRect)
            ctx.restoreGState()

            // Outer glow ring when throttle is pressed
            ctx.setShadow(offset: .zero, blur: 5 * s, color: fillColor.withAlphaComponent(0.75).cgColor)
            ctx.setStrokeColor(fillColor.cgColor)
            ctx.setLineWidth(1.1 * s)
            ctx.addPath(pedalPath.cgPath)
            ctx.strokePath()
        } else {
            ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.28).cgColor)
            ctx.setLineWidth(0.9 * s)
            ctx.addPath(pedalPath.cgPath)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private static func drawSteeringWheel(
        in ctx: CGContext,
        center: CGPoint,
        radius r: CGFloat,
        angleDeg: Double,
        color: UIColor,
        scale s: CGFloat
    ) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: CGFloat(angleDeg * Double.pi / 180.0))

        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(1.8 * s)
        ctx.setLineCap(.round)

        ctx.strokeEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        let hubR = r * 0.24
        ctx.fillEllipse(in: CGRect(x: -hubR, y: -hubR, width: hubR * 2, height: hubR * 2))
        ctx.move(to: CGPoint(x: -r * 0.92, y: 0))
        ctx.addLine(to: CGPoint(x: r * 0.92, y: 0))
        ctx.move(to: CGPoint(x: 0, y: 0))
        ctx.addLine(to: CGPoint(x: 0, y: r * 0.92))
        ctx.strokePath()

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
