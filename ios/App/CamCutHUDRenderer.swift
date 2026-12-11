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
        trajectoryTargetRect: CGRect?,
        slotBadges: [CamCutSlotBadgeInfo],
        frame: DashcamSEIFrame?,
        position: DashcamStatusBarPosition,
        barOpacity: Double,
        showTrajectory: Bool,
        timeSeriesSlice: DashcamTimeSeriesSlice?,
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

        // 1. Multi-cam grid seams & subtle camera angle tags when >= 2 cameras are merged
        if slotBadges.count > 1 {
            drawMultiCamAnnotations(in: ctx, slotBadges: slotBadges, scale: s)
        }

        // 2. 3D Projected Driving Trajectory Ribbon (clipped strictly to whichever slot shows Front camera)
        if showTrajectory, let trajRect = trajectoryTargetRect, trajRect.width > 30, trajRect.height > 30 {
            ctx.saveGState()
            ctx.clip(to: trajRect)
            drawTrajectoryRibbon(in: ctx, viewportRect: trajRect, frame: activeFrame)
            ctx.restoreGState()
        }

        // 3. CamCut Time-Series Line Chart (Speed / G-Force / Steering with synced glowing cursor)
        if let slice = timeSeriesSlice, !slice.points.isEmpty {
            drawTimeSeriesChart(
                in: ctx,
                videoStageRect: videoStageRect,
                slice: slice,
                position: position,
                layout: layout,
                barOpacity: barOpacity,
                scale: s
            )
        }

        // 4. CamCut Telemetry Status Bar (Outside-Bottom extended footer OR Inside-Video floating with custom opacity)
        drawStatusBar(
            in: ctx,
            totalCanvasSize: totalCanvasSize,
            videoStageRect: videoStageRect,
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

    // MARK: - 2. 3D Projected Driving Trajectory Ribbon

    private static func drawTrajectoryRibbon(
        in ctx: CGContext,
        viewportRect: CGRect,
        frame: DashcamSEIFrame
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

        let poly = CGMutablePath()
        poly.move(to: pt(ribbon.leftEdge[0]))
        for i in 1..<ribbon.leftEdge.count {
            poly.addLine(to: pt(ribbon.leftEdge[i]))
        }
        for i in stride(from: ribbon.rightEdge.count - 1, through: 0, by: -1) {
            poly.addLine(to: pt(ribbon.rightEdge[i]))
        }
        poly.closeSubpath()

        let nearPt = pt(ribbon.centerLine[0])
        let farPt = pt(ribbon.centerLine[ribbon.centerLine.count - 1])
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        ctx.saveGState()
        ctx.addPath(poly)
        ctx.clip()

        let baseColors: [CGColor]
        if ribbon.isAutonomous {
            baseColors = [
                UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 0.42).cgColor,
                UIColor(red: 96/255, green: 165/255, blue: 250/255, alpha: 0.20).cgColor,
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
            let brakeColors = [
                UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 0.44).cgColor,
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
        ctx.restoreGState()

        let railCount = Int(Double(ribbon.leftEdge.count) * 0.85)
        guard railCount >= 2 else { return }
        let railColor = ribbon.isAutonomous
            ? UIColor(red: 96/255, green: 165/255, blue: 250/255, alpha: 0.72)
            : UIColor(white: 0.94, alpha: 0.45)

        for edge in [ribbon.leftEdge, ribbon.rightEdge] {
            let railPath = CGMutablePath()
            railPath.move(to: pt(edge[0]))
            for i in 1..<railCount {
                railPath.addLine(to: pt(edge[i]))
            }
            ctx.saveGState()
            ctx.addPath(railPath)
            ctx.setStrokeColor(railColor.cgColor)
            ctx.setLineWidth(1.8 * s)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    // MARK: - 3. CamCut Time-Series Line Chart (Speed / G-Force / Steering)

    private static func drawTimeSeriesChart(
        in ctx: CGContext,
        videoStageRect: CGRect,
        slice: DashcamTimeSeriesSlice,
        position: DashcamStatusBarPosition,
        layout: DashcamMultiCamLayout,
        barOpacity: Double,
        scale s: CGFloat
    ) {
        let cardW = min(videoStageRect.width * 0.38, 154.0 * s)
        let cardH = 62.0 * s
        let margin = 12.0 * s

        // Auto-place chart so it never overlaps PiP windows or the active status bar
        let chartOrigin: CGPoint
        if layout == .tripleBlindSpot {
            if position == .topCenter {
                chartOrigin = CGPoint(x: videoStageRect.minX + margin, y: videoStageRect.maxY - cardH - margin)
            } else {
                chartOrigin = CGPoint(x: videoStageRect.midX - cardW / 2.0, y: videoStageRect.minY + margin)
            }
        } else if layout == .pipTopLeft {
            if position == .topCenter {
                chartOrigin = CGPoint(x: videoStageRect.minX + margin, y: videoStageRect.maxY - cardH - margin)
            } else {
                chartOrigin = CGPoint(x: videoStageRect.maxX - cardW - margin, y: videoStageRect.minY + margin)
            }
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

        // Header: metric label + live value
        let padX = 9.0 * s
        let headerY = cardRect.minY + 6.0 * s
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 9.0 * s, weight: .semibold),
            .foregroundColor: UIColor(white: 0.72, alpha: 1.0)
        ]
        let valColor = slice.playheadIsAutonomous
            ? UIColor(red: 96/255, green: 165/255, blue: 250/255, alpha: 1.0)
            : UIColor.white
        let valAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 10.0 * s, weight: .bold),
            .foregroundColor: valColor
        ]
        (slice.metric.shortHeader as NSString).draw(at: CGPoint(x: cardRect.minX + padX, y: headerY), withAttributes: titleAttrs)
        let valStr = slice.currentValueText as NSString
        let valSz = valStr.size(withAttributes: valAttrs)
        valStr.draw(at: CGPoint(x: cardRect.maxX - padX - valSz.width, y: headerY - 0.5 * s), withAttributes: valAttrs)

        // Plot box
        let plotRect = CGRect(
            x: cardRect.minX + padX,
            y: cardRect.minY + 21.0 * s,
            width: cardRect.width - padX * 2,
            height: cardRect.height - 28.0 * s
        )
        guard plotRect.width > 10, plotRect.height > 8 else { return }

        // Optional 0-reference dashed line for signed metrics (G-Force / Steering)
        if let zeroYNorm = slice.zeroLineYNorm {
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

        // Draw FSD vs Manual color-coded polyline segments
        if slice.points.count >= 2 {
            let fsdStroke = UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 0.95).cgColor
            let manualStroke = UIColor(red: 245/255, green: 158/255, blue: 11/255, alpha: 0.92).cgColor

            ctx.saveGState()
            ctx.setLineWidth(1.8 * s)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            for i in 1..<slice.points.count {
                let p0 = slice.points[i - 1]
                let p1 = slice.points[i]
                let pt0 = CGPoint(x: plotRect.minX + CGFloat(p0.xNorm) * plotRect.width, y: plotRect.minY + CGFloat(p0.yNorm) * plotRect.height)
                let pt1 = CGPoint(x: plotRect.minX + CGFloat(p1.xNorm) * plotRect.width, y: plotRect.minY + CGFloat(p1.yNorm) * plotRect.height)
                ctx.setStrokeColor(p1.isAutonomous ? fsdStroke : manualStroke)
                ctx.move(to: pt0)
                ctx.addLine(to: pt1)
                ctx.strokePath()
            }
            ctx.restoreGState()
        }

        // Vertical playhead hairline + glowing cursor dot
        let curX = plotRect.minX + CGFloat(slice.playheadXNorm) * plotRect.width
        let curY = plotRect.minY + CGFloat(slice.playheadYNorm) * plotRect.height

        ctx.saveGState()
        ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.25).cgColor)
        ctx.setLineWidth(1.0 * s)
        ctx.move(to: CGPoint(x: curX, y: plotRect.minY))
        ctx.addLine(to: CGPoint(x: curX, y: plotRect.maxY))
        ctx.strokePath()

        let dotGlow = slice.playheadIsAutonomous
            ? UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 1.0)
            : UIColor(red: 245/255, green: 158/255, blue: 11/255, alpha: 1.0)
        let dotR = 3.2 * s
        ctx.setShadow(offset: .zero, blur: 5 * s, color: dotGlow.cgColor)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: curX - dotR, y: curY - dotR, width: dotR * 2, height: dotR * 2))
        ctx.restoreGState()
    }

    // MARK: - 4. CamCut Telemetry Status Bar (Outside-Bottom Footer + Inside Floating + Opacity)

    private static func drawStatusBar(
        in ctx: CGContext,
        totalCanvasSize: CGSize,
        videoStageRect: CGRect,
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
            let footerH = max(36.0 * s, totalCanvasSize.height - videoStageRect.maxY)
            barRect = CGRect(
                x: 0,
                y: totalCanvasSize.height - footerH,
                width: totalCanvasSize.width,
                height: footerH
            )

            // Outside video area: solid deep cinema black base + adjustable slate surface tint controlled by barOpacity
            ctx.saveGState()
            ctx.setFillColor(UIColor(red: 7/255, green: 8/255, blue: 11/255, alpha: 1.0).cgColor)
            ctx.fill(barRect)
            if alpha > 0.01 {
                ctx.setFillColor(UIColor(red: 22/255, green: 26/255, blue: 35/255, alpha: alpha * 0.85).cgColor)
                ctx.fill(barRect)
            }
            ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.08 + 0.14 * alpha).cgColor)
            ctx.setLineWidth(1.0 * s)
            ctx.move(to: CGPoint(x: 0, y: barRect.minY))
            ctx.addLine(to: CGPoint(x: totalCanvasSize.width, y: barRect.minY))
            ctx.strokePath()
            ctx.restoreGState()
        } else {
            let barH: CGFloat = (isCorner ? 38.0 : 42.0) * s
            let pillW: CGFloat = min(videoStageRect.width - 24 * s, (isCorner ? 276.0 : 326.0) * s)
            let margin: CGFloat = 14.0 * s

            switch position {
            case .bottomCenter, .outsideBottom:
                barRect = CGRect(
                    x: videoStageRect.midX - pillW / 2.0,
                    y: videoStageRect.maxY - barH - margin,
                    width: pillW,
                    height: barH
                )
            case .topCenter:
                barRect = CGRect(
                    x: videoStageRect.midX - pillW / 2.0,
                    y: videoStageRect.minY + margin,
                    width: pillW,
                    height: barH
                )
            case .bottomLeft:
                barRect = CGRect(
                    x: videoStageRect.minX + margin,
                    y: videoStageRect.maxY - barH - margin,
                    width: pillW,
                    height: barH
                )
            case .bottomRight:
                barRect = CGRect(
                    x: videoStageRect.maxX - pillW - margin,
                    y: videoStageRect.maxY - barH - margin,
                    width: pillW,
                    height: barH
                )
            }

            if alpha > 0.01 {
                ctx.saveGState()
                let pillPath = UIBezierPath(roundedRect: barRect, cornerRadius: barH / 2.0)
                ctx.setShadow(
                    offset: CGSize(width: 0, height: 4 * s),
                    blur: 12 * s,
                    color: UIColor.black.withAlphaComponent(0.32 * alpha).cgColor
                )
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

        // Subtle legibility drop shadow when background is highly transparent (< 35%)
        let needsTextShadow = !isOutside && (alpha < 0.35)
        ctx.saveGState()
        if needsTextShadow {
            ctx.setShadow(offset: CGSize(width: 0, height: 1.5 * s), blur: 4 * s, color: UIColor.black.withAlphaComponent(0.75).cgColor)
        }

        let contentW = min(barRect.width - 24 * s, (isCorner ? 252.0 : (isOutside ? 336.0 : 298.0)) * s)
        let contentX = barRect.midX - contentW / 2.0
        let midY = barRect.midY

        // 1. Gear badge (P / R / N / D)
        let gearSize = 21.0 * s
        let gearRect = CGRect(x: contentX, y: midY - gearSize / 2.0, width: gearSize, height: gearSize)
        let gearPath = UIBezierPath(roundedRect: gearRect, cornerRadius: 6.0 * s)
        ctx.setFillColor(UIColor(white: 1.0, alpha: max(0.14, 0.16 * alpha)).cgColor)
        ctx.addPath(gearPath.cgPath)
        ctx.fillPath()
        drawCenteredText(
            frame.gear.label,
            in: gearRect,
            font: .monospacedDigitSystemFont(ofSize: 11.5 * s, weight: .bold),
            color: UIColor(white: 0.96, alpha: 1.0)
        )

        // 2. Left Turn Signal Arrow
        let leftArrowCenter = CGPoint(x: gearRect.maxX + 14.0 * s, y: midY)
        drawTurnArrow(in: ctx, center: leftArrowCenter, scale: s, pointingLeft: true, active: frame.blinkerLeft)

        // 3. Speed Readout ("68 km/h")
        let speedInt = Int(frame.speedKmh.rounded())
        let speedFont = UIFont.monospacedDigitSystemFont(ofSize: (isCorner ? 17.5 : 19.5) * s, weight: .bold)
        let unitFont = UIFont.systemFont(ofSize: 10.0 * s, weight: .semibold)
        let speedStr = "\(speedInt)" as NSString
        let unitStr = "km/h" as NSString

        let speedAttrs: [NSAttributedString.Key: Any] = [.font: speedFont, .foregroundColor: UIColor.white]
        let unitAttrs: [NSAttributedString.Key: Any] = [.font: unitFont, .foregroundColor: UIColor(white: 0.72, alpha: 1.0)]
        let speedSz = speedStr.size(withAttributes: speedAttrs)
        let unitSz = unitStr.size(withAttributes: unitAttrs)

        let speedX = leftArrowCenter.x + 12.0 * s
        speedStr.draw(at: CGPoint(x: speedX, y: midY - speedSz.height / 2.0), withAttributes: speedAttrs)
        let unitX = speedX + speedSz.width + 3.0 * s
        unitStr.draw(at: CGPoint(x: unitX, y: midY - unitSz.height / 2.0 + 2.0 * s), withAttributes: unitAttrs)

        // 4. Throttle / Brake Dual-State Bar
        let barTrackW = (isCorner ? 30.0 : 44.0) * s
        let barTrackH = 5.5 * s
        let barTrackX = unitX + unitSz.width + (isCorner ? 8.0 : 12.0) * s
        let barTrackRect = CGRect(x: barTrackX, y: midY - barTrackH / 2.0, width: barTrackW, height: barTrackH)
        let trackPath = UIBezierPath(roundedRect: barTrackRect, cornerRadius: barTrackH / 2.0)
        ctx.setFillColor(UIColor(white: 1.0, alpha: 0.18).cgColor)
        ctx.addPath(trackPath.cgPath)
        ctx.fillPath()

        if frame.brakeApplied {
            ctx.setFillColor(UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 1.0).cgColor)
            ctx.addPath(trackPath.cgPath)
            ctx.fillPath()
        } else if frame.acceleratorPedal > 0.01 {
            let fillW = max(barTrackH, barTrackW * CGFloat(min(1.0, frame.acceleratorPedal)))
            let fillRect = CGRect(x: barTrackX, y: barTrackRect.minY, width: fillW, height: barTrackH)
            let fillPath = UIBezierPath(roundedRect: fillRect, cornerRadius: barTrackH / 2.0)
            ctx.setFillColor(UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 1.0).cgColor)
            ctx.addPath(fillPath.cgPath)
            ctx.fillPath()
        }

        // 5. Right Turn Signal Arrow
        let rightEdgeX = contentX + contentW
        let rightArrowCenter = CGPoint(x: rightEdgeX - 7.0 * s, y: midY)
        drawTurnArrow(in: ctx, center: rightArrowCenter, scale: s, pointingLeft: false, active: frame.blinkerRight)

        // 6. FSD / Autopilot Status Pill + Live-Rotating Steering Wheel
        let badgeText = frame.autopilotState.badgeText
        let badgeFont = UIFont.systemFont(ofSize: 11.0 * s, weight: .bold)
        let badgeTextSz = (badgeText as NSString).size(withAttributes: [.font: badgeFont])
        let badgeW = badgeTextSz.width + 15.0 * s
        let badgeH = 21.0 * s
        let badgeRect = CGRect(
            x: rightArrowCenter.x - 13.0 * s - badgeW,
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
            badgeBG = UIColor(white: 1.0, alpha: 0.16)
            badgeFG = UIColor(white: 0.90, alpha: 1.0)
        }

        let badgePath = UIBezierPath(roundedRect: badgeRect, cornerRadius: badgeH / 2.0)
        ctx.setFillColor(badgeBG.cgColor)
        ctx.addPath(badgePath.cgPath)
        ctx.fillPath()
        drawCenteredText(badgeText, in: badgeRect, font: badgeFont, color: badgeFG)

        let wheelCenter = CGPoint(x: badgeRect.minX - 13.5 * s, y: midY)
        if wheelCenter.x - 10 * s > barTrackRect.maxX + 4 * s {
            let wheelTint = frame.autopilotState.isAutonomous
                ? UIColor(red: 79/255, green: 140/255, blue: 255/255, alpha: 1.0)
                : UIColor(white: 0.86, alpha: 0.95)
            drawSteeringWheel(
                in: ctx,
                center: wheelCenter,
                radius: 8.5 * s,
                angleDeg: frame.steeringAngleDeg,
                color: wheelTint,
                scale: s
            )
        }

        ctx.restoreGState()
    }

    // MARK: - Vector Primitives

    private static func drawTurnArrow(
        in ctx: CGContext,
        center: CGPoint,
        scale s: CGFloat,
        pointingLeft: Bool,
        active: Bool
    ) {
        let dir: CGFloat = pointingLeft ? -1.0 : 1.0
        let w: CGFloat = 5.5 * s
        let h: CGFloat = 5.2 * s

        let path = CGMutablePath()
        path.move(to: CGPoint(x: center.x + dir * w * 0.55, y: center.y))
        path.addLine(to: CGPoint(x: center.x - dir * w * 0.45, y: center.y - h))
        path.addLine(to: CGPoint(x: center.x - dir * w * 0.45, y: center.y + h))
        path.closeSubpath()

        ctx.saveGState()
        if active {
            let emerald = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 1.0)
            ctx.setShadow(offset: .zero, blur: 6 * s, color: emerald.cgColor)
            ctx.setFillColor(emerald.cgColor)
        } else {
            ctx.setFillColor(UIColor(white: 1.0, alpha: 0.22).cgColor)
        }
        ctx.addPath(path)
        ctx.fillPath()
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
