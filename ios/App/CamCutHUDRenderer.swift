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

    /// Resolves the target camera slot rect (Front camera in D/P/N, Rear camera in R gear) for 3D trajectory rendering.
    static func resolveTrajectoryTarget(
        gear: DashcamGear,
        slots: [DashcamLayoutSlot],
        slotAngles: [DashcamCameraAngle],
        in videoStageRect: CGRect,
        avoiding position: DashcamStatusBarPosition
    ) -> (rect: CGRect, isOverlayPiP: Bool)? {
        guard let targetIdx = DashcamTrajectoryTargetResolver.targetSlotIndex(
            gear: gear,
            slots: slots,
            slotAngles: slotAngles
        ),
        let matchedSlot = slots.first(where: { $0.index == targetIdx }) else {
            return nil
        }
        let rect = resolveSlotRect(for: matchedSlot, in: videoStageRect, avoiding: position)
        return (rect, matchedSlot.isOverlayPiP)
    }

    /// Shared top-left coordinate CoreGraphics renderer used identically by live preview and AVVideoCompositing offline export.
    static func drawOverlays(
        in ctx: CGContext,
        totalCanvasSize: CGSize,
        topHeaderRect: CGRect = .zero,
        videoStageRect: CGRect,
        statusBarFooterRect: CGRect,
        bottomChartRect: CGRect,
        trajectoryTargetRect: CGRect?,
        trajectoryIsOverlayPiP: Bool = false,
        slotBadges: [CamCutSlotBadgeInfo],
        frame: DashcamSEIFrame?,
        position: DashcamStatusBarPosition,
        barOpacity: Double,
        showTrajectory: Bool,
        trajectoryStyle: DashcamTrajectoryStyle,
        showAccelDecelChevrons: Bool = true,
        timeSeriesSlices: [DashcamTimeSeriesSlice],
        chartPlacement: DashcamChartPlacement,
        bottomChartMode: DashcamBottomChartMode,
        layout: DashcamMultiCamLayout,
        recordingTimestampText: String? = nil,
        watermarkText: String? = nil,
        watermarkPosition: DashcamWatermarkPosition = .statusBarIntegrated,
        watermarkStyle: DashcamWatermarkStyle = .frostedCapsule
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
        let hasTopLeftFloatingChart = !validSlices.isEmpty
            && chartPlacement == .floatingOverlay
            && layout != .tripleBlindSpot
            && layout != .pipTopLeft
            && position != .topCenter

        // 1. 3D Projected Driving Trajectory Ribbon (clipped strictly to Front camera in D, or Rear camera in R gear!)
        if showTrajectory, let trajRect = trajectoryTargetRect, trajRect.width > 30, trajRect.height > 30 {
            ctx.saveGState()
            if trajectoryIsOverlayPiP {
                let pipClip = UIBezierPath(roundedRect: trajRect, cornerRadius: 10.0 * s)
                ctx.addPath(pipClip.cgPath)
                ctx.clip()
            } else {
                ctx.clip(to: trajRect)
            }
            drawTrajectoryRibbon(
                in: ctx,
                viewportRect: trajRect,
                frame: activeFrame,
                style: trajectoryStyle,
                showAccelDecelChevrons: showAccelDecelChevrons
            )
            ctx.restoreGState()
        }

        // 2. Telemetry Charts: Either Floating inside video OR Full-Width Docked at the very bottom (CamCut style)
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

        let cleanTime = recordingTimestampText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanWM = watermarkText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasAnyMetadata = !cleanTime.isEmpty || !cleanWM.isEmpty
        let renderOutsideTop = watermarkPosition.isOutsideTop && topHeaderRect.height > 10 && hasAnyMetadata
        let renderIntegratedInFooter = !renderOutsideTop
            && position.isOutsideVideo
            && watermarkPosition.isIntegratedInStatusBar
            && hasAnyMetadata

        // 3. Recording Timestamp & Version Watermark FIRST:
        // When status bar is floating at top (.topCenter) AND time/version is displayed at top,
        // time/version hugs the very top edge of the video first, and the status bar renders cleanly right below it!
        var drawnWatermarkRect: CGRect? = nil
        if renderOutsideTop {
            drawOutsideTopHeader(
                in: ctx,
                headerRect: topHeaderRect,
                timeText: cleanTime.isEmpty ? nil : cleanTime,
                versionText: cleanWM.isEmpty ? nil : cleanWM,
                isAutonomous: activeFrame.autopilotState.isAutonomous,
                barOpacity: min(1.0, max(0.0, barOpacity)),
                scale: s
            )
        } else if hasAnyMetadata && !renderIntegratedInFooter {
            drawnWatermarkRect = drawVersionWatermark(
                in: ctx,
                videoStageRect: videoStageRect,
                timeText: cleanTime.isEmpty ? nil : cleanTime,
                versionText: cleanWM.isEmpty ? nil : cleanWM,
                watermarkPos: watermarkPosition,
                watermarkStyle: watermarkStyle,
                statusBarPos: position,
                hasFloatingTopLeftChart: (!validSlices.isEmpty && chartPlacement == .floatingOverlay),
                hasMultiCamBadges: slotBadges.count > 1,
                layout: layout,
                isAutonomous: activeFrame.autopilotState.isAutonomous,
                scale: s
            )
        }

        let topWatermarkBottomY: CGFloat? = {
            guard let wmRect = drawnWatermarkRect,
                  wmRect.minY < videoStageRect.minY + videoStageRect.height * 0.30 else {
                return nil
            }
            return wmRect.maxY
        }()

        // 4. Exact CamCut Status Bar (snug against bottom/top video edge, or right beneath top time watermark when .topCenter!)
        let drawnStatusBarRect = drawStatusBar(
            in: ctx,
            totalCanvasSize: totalCanvasSize,
            videoStageRect: videoStageRect,
            statusBarFooterRect: statusBarFooterRect,
            frame: activeFrame,
            position: position,
            barOpacity: min(1.0, max(0.0, barOpacity)),
            topMetadataMaxY: topWatermarkBottomY,
            integratedTimeText: renderIntegratedInFooter && !cleanTime.isEmpty ? cleanTime : nil,
            integratedWatermarkText: renderIntegratedInFooter && !cleanWM.isEmpty ? cleanWM : nil
        )

        // 5. Multi-cam grid seams & top-left camera angle tags (auto-clearing top status bar / top-left PiP / floating chart)
        if slotBadges.count > 1 {
            let topBarObstacleMaxY: CGFloat? = (position == .topCenter) ? drawnStatusBarRect.maxY : nil
            drawMultiCamAnnotations(
                in: ctx,
                slotBadges: slotBadges,
                videoStageRect: videoStageRect,
                topStatusBarMaxY: topBarObstacleMaxY,
                hasTopLeftFloatingChart: hasTopLeftFloatingChart,
                scale: s
            )
        }
    }

    // MARK: - 1. Multi-Cam Seams & Top-Left Angle Badges

    private static func drawMultiCamAnnotations(
        in ctx: CGContext,
        slotBadges: [CamCutSlotBadgeInfo],
        videoStageRect: CGRect,
        topStatusBarMaxY: CGFloat?,
        hasTopLeftFloatingChart: Bool,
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
            let pillX = info.rect.minX + (info.isOverlayPiP ? 7.0 : 8.0) * s
            var pillY = info.rect.minY + (info.isOverlayPiP ? 6.5 : 8.0) * s

            if !info.isOverlayPiP {
                let topLeftCornerProbe = CGRect(
                    x: info.rect.minX,
                    y: info.rect.minY,
                    width: info.rect.width * 0.36,
                    height: info.rect.height * 0.36
                )
                let isStageTopLeftTile = abs(info.rect.minX - videoStageRect.minX) < 2.0
                    && abs(info.rect.minY - videoStageRect.minY) < 2.0

                if let blockingPiP = slotBadges.first(where: { $0.isOverlayPiP && $0.rect.intersects(topLeftCornerProbe) }) {
                    // Top-left PiP exists (e.g. 左翼子板 in 主视+双盲区 or 左上画中画): place main slot's "前视" badge right below the left PiP
                    pillY = blockingPiP.rect.maxY + 6.5 * s
                } else if isStageTopLeftTile {
                    if let topBarMaxY = topStatusBarMaxY {
                        pillY = max(pillY, topBarMaxY + 5.5 * s)
                    } else if hasTopLeftFloatingChart {
                        pillY = max(pillY, videoStageRect.minY + 80.0 * s)
                    }
                }
            }

            let pillRect = CGRect(
                x: pillX,
                y: pillY,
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

    // MARK: - 1A. Outside-Top Dedicated Recording Clock & Version Header Bar (0% Video Occlusion)

    private static func drawOutsideTopHeader(
        in ctx: CGContext,
        headerRect: CGRect,
        timeText: String?,
        versionText: String?,
        isAutonomous: Bool,
        barOpacity: Double,
        scale s: CGFloat
    ) {
        let alpha = CGFloat(barOpacity)
        ctx.saveGState()
        ctx.setFillColor(UIColor(red: 8/255, green: 9/255, blue: 12/255, alpha: 1.0).cgColor)
        ctx.fill(headerRect)
        if alpha > 0.01 {
            ctx.setFillColor(UIColor(red: 17/255, green: 20/255, blue: 26/255, alpha: alpha * 0.72).cgColor)
            ctx.fill(headerRect)
        }
        ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.10 + 0.08 * alpha).cgColor)
        ctx.setLineWidth(0.9 * s)
        ctx.move(to: CGPoint(x: headerRect.minX, y: headerRect.maxY - 0.45 * s))
        ctx.addLine(to: CGPoint(x: headerRect.maxX, y: headerRect.maxY - 0.45 * s))
        ctx.strokePath()

        let padH = 16.0 * s
        let leftX = headerRect.minX + padH
        let rightX = headerRect.maxX - padH
        let midY = headerRect.midY

        let baseFontSize = 9.8 * s
        let timeFont = UIFont.monospacedDigitSystemFont(ofSize: baseFontSize, weight: .semibold)
        let wmFont = UIFont.monospacedDigitSystemFont(ofSize: 9.5 * s, weight: .medium)
        let timeColor = UIColor(red: 235/255, green: 241/255, blue: 248/255, alpha: 0.96)
        let wmColor = UIColor(red: 168/255, green: 180/255, blue: 198/255, alpha: 0.90)

        let dotD = 5.0 * s
        let dotCol = isAutonomous
            ? UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 0.98)
            : UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 0.88)

        if let tStr = timeText, let wStr = versionText {
            let dotRect = CGRect(x: leftX, y: midY - dotD / 2.0, width: dotD, height: dotD)
            if isAutonomous {
                ctx.setShadow(offset: .zero, blur: 4.0 * s, color: dotCol.cgColor)
            }
            ctx.setFillColor(dotCol.cgColor)
            ctx.fillEllipse(in: dotRect)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)

            let tNS = tStr as NSString
            let tAttrs: [NSAttributedString.Key: Any] = [.font: timeFont, .foregroundColor: timeColor]
            let tSz = tNS.size(withAttributes: tAttrs)
            let tDrawX = dotRect.maxX + 5.5 * s
            tNS.draw(at: CGPoint(x: tDrawX, y: midY - tSz.height / 2.0), withAttributes: tAttrs)

            let maxRightW = max(50.0, rightX - (tDrawX + tSz.width + 12.0 * s))
            let wNS = wStr as NSString
            var wAttrs: [NSAttributedString.Key: Any] = [.font: wmFont, .foregroundColor: wmColor]
            var wSz = wNS.size(withAttributes: wAttrs)
            if wSz.width > maxRightW {
                let shrink = max(0.58, (maxRightW - 1.5 * s) / wSz.width)
                wAttrs[.font] = UIFont.monospacedDigitSystemFont(ofSize: 9.5 * s * shrink, weight: .medium)
                wSz = wNS.size(withAttributes: wAttrs)
            }
            wNS.draw(at: CGPoint(x: rightX - wSz.width, y: midY - wSz.height / 2.0), withAttributes: wAttrs)
        } else if let onlyText = timeText ?? versionText {
            let isTimeOnly = (timeText != nil)
            let ns = onlyText as NSString
            var attrs: [NSAttributedString.Key: Any] = [
                .font: isTimeOnly ? timeFont : wmFont,
                .foregroundColor: isTimeOnly ? timeColor : wmColor
            ]
            let maxAvail = max(50.0, (rightX - leftX) - dotD - 6.0 * s)
            var sz = ns.size(withAttributes: attrs)
            if sz.width > maxAvail {
                let shrink = max(0.58, (maxAvail - 1.5 * s) / sz.width)
                attrs[.font] = UIFont.monospacedDigitSystemFont(ofSize: baseFontSize * shrink, weight: .medium)
                sz = ns.size(withAttributes: attrs)
            }
            let totalGroupW = dotD + 5.5 * s + sz.width
            let startX = headerRect.midX - totalGroupW / 2.0
            let dotRect = CGRect(x: startX, y: midY - dotD / 2.0, width: dotD, height: dotD)
            ctx.setFillColor(dotCol.cgColor)
            ctx.fillEllipse(in: dotRect)
            ns.draw(at: CGPoint(x: dotRect.maxX + 5.5 * s, y: midY - sz.height / 2.0), withAttributes: attrs)
        }

        ctx.restoreGState()
    }

    // MARK: - 1B. Smart PiP-Safe Recording Timestamp + Vehicle Firmware & FSD Version HUD Watermark

    @discardableResult
    private static func drawVersionWatermark(
        in ctx: CGContext,
        videoStageRect: CGRect,
        timeText: String?,
        versionText: String?,
        watermarkPos: DashcamWatermarkPosition,
        watermarkStyle: DashcamWatermarkStyle,
        statusBarPos: DashcamStatusBarPosition,
        hasFloatingTopLeftChart: Bool,
        hasMultiCamBadges: Bool,
        layout: DashcamMultiCamLayout,
        isAutonomous: Bool,
        scale s: CGFloat
    ) -> CGRect? {
        let singleLineText: String = {
            if let t = timeText, let v = versionText { return "\(t)  ·  \(v)" }
            return timeText ?? versionText ?? ""
        }()
        guard !singleLineText.isEmpty else { return nil }

        // Resolve effective in-video placement:
        // Always default to .topCenter (even when statusBarPos == .topCenter!) so time/version hugs the very top edge first and the status bar renders right below it!
        var effectivePos: DashcamWatermarkPosition = (watermarkPos.isIntegratedInStatusBar || watermarkPos.isOutsideTop)
            ? .topCenter
            : watermarkPos

        let hasTopLeftPiP = (layout == .pipTopLeft || layout == .tripleBlindSpot) && statusBarPos != .topCenter
        let hasTopRightPiP = (layout == .pipTopRight || layout == .tripleBlindSpot) && statusBarPos != .topCenter
        if hasTopLeftPiP && hasTopRightPiP && (effectivePos == .topRight || effectivePos == .topLeft) {
            effectivePos = .topCenter
        }

        let isPlainText = (watermarkStyle == .transparentText)
        let isTopPlacement = (effectivePos == .topCenter || effectivePos == .topLeft || effectivePos == .topRight)
        let isConstrainedCenterGap = isTopPlacement && hasTopLeftPiP && hasTopRightPiP

        // Compute exact PiP-safe & top-left-badge-safe horizontal sky corridor [topSafeMinX, topSafeMaxX]
        let edgeMarginX = 9.0 * s
        let topEdgePadY = (statusBarPos == .topCenter ? 3.8 : 5.2) * s
        let bottomEdgePadY = 5.5 * s
        var topSafeMinX = videoStageRect.minX + edgeMarginX
        var topSafeMaxX = videoStageRect.maxX - edgeMarginX
        if statusBarPos != .topCenter {
            if hasTopLeftPiP {
                let leftPiPRight = videoStageRect.minX + videoStageRect.width * (layout == .tripleBlindSpot ? 0.295 : 0.320)
                topSafeMinX = max(topSafeMinX, leftPiPRight + 6.0 * s)
            } else if hasMultiCamBadges && (effectivePos == .topCenter || effectivePos == .topRight) {
                // Keep clear of main slot's top-left camera angle badge ("前视")
                topSafeMinX = max(topSafeMinX, videoStageRect.minX + 48.0 * s)
            }
            if hasTopRightPiP {
                let rightPiPLeft = videoStageRect.minX + videoStageRect.width * (layout == .tripleBlindSpot ? 0.705 : 0.680)
                topSafeMaxX = min(topSafeMaxX, rightPiPLeft - 6.0 * s)
            }
        }
        let maxAllowedW = isTopPlacement
            ? max(76.0 * s, topSafeMaxX - topSafeMinX)
            : max(76.0 * s, videoStageRect.width - edgeMarginX * 2)

        let baseFontSize = (isPlainText ? 10.0 : 9.4) * s * (isConstrainedCenterGap ? 0.88 : 1.0)
        let font = UIFont.monospacedDigitSystemFont(
            ofSize: baseFontSize,
            weight: isPlainText ? .bold : .semibold
        )
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor(white: isPlainText ? 1.0 : 0.96, alpha: isPlainText ? 0.98 : 0.94)
        ]

        let dotD = 5.2 * s
        let padX = isPlainText ? (2.5 * s) : (8.0 * s)
        let padY = isPlainText ? (2.0 * s) : (4.2 * s)
        let gap = 5.2 * s
        let singleLineTextBudget = maxAllowedW - padX * 2 - (isPlainText ? 0 : (dotD + gap)) - 2.0 * s
        let multiLineTextBudget = maxAllowedW - padX * 2 - 2.0 * s

        // Greedy token-aware line wrapper: keeps single line whenever it fits, and cleanly wraps into 2-3 balanced lines
        // inside constrained corridors (e.g. 主视+双盲区 38% sky gap or 右上画中画 56% left sky) with ZERO `...` truncation!
        let singleNS = singleLineText as NSString
        let singleWidth = singleNS.size(withAttributes: attrs).width

        let wrappedStrings: [String] = {
            if !isConstrainedCenterGap && singleWidth <= singleLineTextBudget {
                return [singleLineText]
            }
            var rawTokens: [String] = []
            if let v = versionText {
                let parts = v
                    .components(separatedBy: "·")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                rawTokens.append(contentsOf: parts.isEmpty ? [v] : parts)
            }

            var built: [String] = []
            if let t = timeText {
                // Keep live recording clock cleanly on Line 1 whenever wrapping into >= 2 lines
                built.append(t)
            }

            var currentLine = ""
            for tok in rawTokens {
                if currentLine.isEmpty {
                    currentLine = tok
                } else {
                    let candidate = "\(currentLine) · \(tok)"
                    let candW = (candidate as NSString).size(withAttributes: attrs).width
                    if candW <= multiLineTextBudget {
                        currentLine = candidate
                    } else {
                        built.append(currentLine)
                        currentLine = tok
                    }
                }
            }
            if !currentLine.isEmpty {
                built.append(currentLine)
            }
            return built.isEmpty ? [singleLineText] : built
        }()

        let lines = wrappedStrings.map { $0 as NSString }
        let showDot = !isPlainText && lines.count == 1
        let availTextBudget = showDot ? singleLineTextBudget : multiLineTextBudget

        // Pre-resolve exact per-line font & measured size so pill dimensions and draw(at:) match 1:1 without TextKit truncation
        var resolvedLineAttrs: [[NSAttributedString.Key: Any]] = []
        var resolvedLineSizes: [CGSize] = []
        for (idx, line) in lines.enumerated() {
            var lineAttrs = attrs
            if lines.count > 1 && idx >= 1 && timeText != nil {
                lineAttrs[.foregroundColor] = UIColor(white: isPlainText ? 0.92 : 0.86, alpha: 0.95)
            }
            var sz = line.size(withAttributes: lineAttrs)
            if sz.width > availTextBudget && sz.width > 1 {
                let shrink = max(0.52, availTextBudget / sz.width)
                lineAttrs[.font] = UIFont.monospacedDigitSystemFont(
                    ofSize: baseFontSize * shrink,
                    weight: isPlainText ? .bold : .semibold
                )
                sz = line.size(withAttributes: lineAttrs)
            }
            resolvedLineAttrs.append(lineAttrs)
            resolvedLineSizes.append(sz)
        }

        let maxTextW = resolvedLineSizes.map(\.width).max() ?? 40
        let lineGap: CGFloat = lines.count > 1 ? (1.8 * s) : 0
        let totalTextH = resolvedLineSizes.map(\.height).reduce(0, +) + lineGap * CGFloat(max(0, lines.count - 1))

        let rawContentW = showDot ? (padX * 2 + dotD + gap + maxTextW) : (padX * 2 + maxTextW)
        let pillW = min(maxAllowedW, ceil(rawContentW) + 1.0 * s)
        let pillH = max((isPlainText ? 15.0 : 18.0) * s, ceil(totalTextH + padY * 2))

        var x: CGFloat
        var y: CGFloat

        switch effectivePos {
        case .topCenter, .statusBarIntegrated, .outsideTop:
            // Hug the very top edge of the video! When statusBarPos == .topCenter, status bar will render right below this rect.
            let idealCenterX = videoStageRect.midX - pillW / 2.0
            x = min(max(idealCenterX, topSafeMinX), max(topSafeMinX, topSafeMaxX - pillW))
            y = videoStageRect.minY + (isConstrainedCenterGap ? 5.0 * s : topEdgePadY)
            if layout == .quadGrid && hasMultiCamBadges && statusBarPos != .topCenter {
                // Keep clear of top-right quad tile's top-left camera angle badge at x = 0.5*W + 8*s
                y += 18.0 * s
            }
        case .topRight:
            x = max(topSafeMinX, topSafeMaxX - pillW)
            y = videoStageRect.minY + topEdgePadY
        case .topLeft:
            x = min(topSafeMinX, max(topSafeMinX, topSafeMaxX - pillW))
            y = videoStageRect.minY + topEdgePadY
            if statusBarPos != .topCenter && !hasTopLeftPiP {
                if hasFloatingTopLeftChart {
                    y += 84.0 * s
                } else if hasMultiCamBadges {
                    y += 21.0 * s
                }
            }
        case .bottomRight:
            x = videoStageRect.maxX - pillW - edgeMarginX
            y = videoStageRect.maxY - pillH - bottomEdgePadY
            if !statusBarPos.isOutsideVideo && (statusBarPos == .bottomRight || statusBarPos == .bottomCenter) {
                y -= 40.5 * s
            }
        case .bottomLeft:
            x = videoStageRect.minX + edgeMarginX
            y = videoStageRect.maxY - pillH - bottomEdgePadY
            if !statusBarPos.isOutsideVideo && (statusBarPos == .bottomLeft || statusBarPos == .bottomCenter) {
                y -= 40.5 * s
            }
        }

        let pillRect = CGRect(x: x, y: y, width: pillW, height: pillH)
        ctx.saveGState()

        if !isPlainText {
            let cornerR = lines.count > 1 ? (8.5 * s) : (pillH / 2.0)
            let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: cornerR)
            ctx.setShadow(offset: CGSize(width: 0, height: 2 * s), blur: 6 * s, color: UIColor.black.withAlphaComponent(0.28).cgColor)
            ctx.setFillColor(UIColor(red: 10/255, green: 13/255, blue: 19/255, alpha: 0.60).cgColor)
            ctx.addPath(pillPath.cgPath)
            ctx.fillPath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)

            ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.18).cgColor)
            ctx.setLineWidth(0.85 * s)
            ctx.addPath(pillPath.cgPath)
            ctx.strokePath()
        }

        var textLeftX = pillRect.minX + padX
        if showDot {
            let dotCol = isAutonomous
                ? UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 1.0)
                : UIColor(white: 0.72, alpha: 0.85)
            let dotRect = CGRect(x: pillRect.minX + padX, y: pillRect.midY - dotD / 2.0, width: dotD, height: dotD)
            if isAutonomous {
                ctx.setShadow(offset: .zero, blur: 4.5 * s, color: dotCol.cgColor)
            }
            ctx.setFillColor(dotCol.cgColor)
            ctx.fillEllipse(in: dotRect)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            textLeftX = dotRect.maxX + gap
        }

        let centerAligned = (effectivePos == .topCenter || effectivePos == .statusBarIntegrated || effectivePos == .outsideTop || isConstrainedCenterGap)
        let rightAligned = (effectivePos == .topRight || effectivePos == .bottomRight) && !centerAligned

        if lines.count == 1 {
            let finalSz = resolvedLineSizes[0]
            let drawX: CGFloat
            if showDot {
                drawX = textLeftX
            } else if centerAligned {
                drawX = max(pillRect.minX + padX, pillRect.midX - finalSz.width / 2.0)
            } else if rightAligned {
                drawX = max(pillRect.minX + padX, pillRect.maxX - padX - finalSz.width)
            } else {
                drawX = textLeftX
            }
            let pt = CGPoint(x: drawX, y: pillRect.midY - finalSz.height / 2.0)
            if isPlainText {
                drawStrokedHUDLine(in: ctx, text: lines[0], at: pt, baseAttrs: resolvedLineAttrs[0], contrastBoost: 1.0, scale: s)
            } else {
                lines[0].draw(at: pt, withAttributes: resolvedLineAttrs[0])
            }
        } else {
            var curY = pillRect.midY - totalTextH / 2.0
            for (idx, line) in lines.enumerated() {
                let finalSz = resolvedLineSizes[idx]
                let drawX: CGFloat
                if centerAligned {
                    drawX = max(pillRect.minX + padX, pillRect.midX - finalSz.width / 2.0)
                } else if rightAligned {
                    drawX = max(pillRect.minX + padX, pillRect.maxX - padX - finalSz.width)
                } else {
                    drawX = pillRect.minX + padX
                }
                let pt = CGPoint(x: drawX, y: curY)
                if isPlainText {
                    drawStrokedHUDLine(in: ctx, text: line, at: pt, baseAttrs: resolvedLineAttrs[idx], contrastBoost: 1.0, scale: s)
                } else {
                    line.draw(at: pt, withAttributes: resolvedLineAttrs[idx])
                }
                curY += finalSz.height + lineGap
            }
        }
        ctx.restoreGState()
        return pillRect
    }

    // MARK: - 2. 3D Projected Driving Trajectory Ribbon (Classic CamCut Blue + 1:1 Tesla FSD v14 Single-Spectrum Rainbow Ribbon)

    // Sampled directly from real Tesla FSD v13/v14 Rainbow Road visualization (near -> far):
    // Royal Indigo-Violet -> Amethyst Purple -> Orchid Magenta -> Vermilion Red -> Sunset Orange -> Golden Amber -> Lush Emerald -> Teal-Cyan -> FSD Blue
    private static let teslaFSDRainbowStops: [(r: CGFloat, g: CGFloat, b: CGFloat)] = [
        (0.310, 0.220, 0.950), // 0: Royal Indigo-Violet (#4F38F2)
        (0.555, 0.165, 0.920), // 1: Amethyst Purple (#8E2AEB)
        (0.820, 0.155, 0.745), // 2: Orchid Magenta (#D127BE)
        (0.945, 0.245, 0.275), // 3: Coral Vermilion Red (#F13E46)
        (0.965, 0.545, 0.115), // 4: Warm Sunset Orange (#F68B1D)
        (0.920, 0.785, 0.110), // 5: Balanced Golden Amber (#EBC81C)
        (0.095, 0.775, 0.375), // 6: Lush Tesla Emerald Green (#18C660)
        (0.075, 0.615, 0.915), // 7: Sky Teal-Cyan (#139DE9)
        (0.195, 0.385, 0.955)  // 8: Deep FSD Sapphire Blue (#3262F4 -> wraps seamlessly back to Indigo-Violet)
    ]

    private static func rainbowSpectrumColor(at phase: Double, alpha: CGFloat = 1.0) -> UIColor {
        let wrapped = ((phase.truncatingRemainder(dividingBy: 1.0)) + 1.0).truncatingRemainder(dividingBy: 1.0)
        let stopCount = teslaFSDRainbowStops.count
        let scaled = wrapped * Double(stopCount)
        let idx0 = Int(floor(scaled)) % stopCount
        let idx1 = (idx0 + 1) % stopCount
        let rawT = CGFloat(scaled - floor(scaled))
        let t = 0.5 - 0.5 * cos(rawT * .pi)

        let c0 = teslaFSDRainbowStops[idx0]
        let c1 = teslaFSDRainbowStops[idx1]
        return UIColor(
            red: c0.r + (c1.r - c0.r) * t,
            green: c0.g + (c1.g - c0.g) * t,
            blue: c0.b + (c1.b - c0.b) * t,
            alpha: alpha
        )
    }

    private static func samplePolyline(_ pts: [TrajectoryPoint2D], at progress: Double) -> TrajectoryPoint2D {
        let n = pts.count
        guard n >= 2 else { return pts.first ?? TrajectoryPoint2D(xNorm: 0.5, yNorm: 1.0) }
        let clamped = min(1.0, max(0.0, progress))
        let pos = clamped * Double(n - 1)
        let i0 = min(n - 2, Int(floor(pos)))
        let frac = pos - Double(i0)
        let p0 = pts[i0]
        let p1 = pts[i0 + 1]
        return TrajectoryPoint2D(
            xNorm: p0.xNorm + (p1.xNorm - p0.xNorm) * frac,
            yNorm: p0.yNorm + (p1.yNorm - p0.yNorm) * frac
        )
    }

    private static func samplePolylineExtrapolated(_ pts: [TrajectoryPoint2D], at progress: Double) -> TrajectoryPoint2D {
        let n = pts.count
        guard n >= 2 else { return pts.first ?? TrajectoryPoint2D(xNorm: 0.5, yNorm: 1.0) }
        if progress < 0.0 {
            let p0 = pts[0]
            let p1 = pts[1]
            let scale = progress * Double(n - 1)
            return TrajectoryPoint2D(
                xNorm: p0.xNorm + (p1.xNorm - p0.xNorm) * scale,
                yNorm: p0.yNorm + (p1.yNorm - p0.yNorm) * scale
            )
        } else if progress > 1.0 {
            let pPrev = pts[n - 2]
            let pLast = pts[n - 1]
            let scale = (progress - 1.0) * Double(n - 1)
            return TrajectoryPoint2D(
                xNorm: pLast.xNorm + (pLast.xNorm - pPrev.xNorm) * scale,
                yNorm: pLast.yNorm + (pLast.yNorm - pPrev.yNorm) * scale
            )
        }
        return samplePolyline(pts, at: progress)
    }

    private static func drawTrajectoryRibbon(
        in ctx: CGContext,
        viewportRect: CGRect,
        frame: DashcamSEIFrame,
        style: DashcamTrajectoryStyle,
        showAccelDecelChevrons: Bool
    ) {
        let ribbon = DashcamTrajectoryProjector.projectRibbon(for: frame, style: style)
        let count = ribbon.leftEdge.count
        guard count >= 3, ribbon.rightEdge.count == count, ribbon.centerLine.count == count else { return }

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

        // Render 140 curve-orthogonal slices inside anti-aliased fullPoly clip using .copy blend inside a transparency layer:
        // - Keeps both the color spectrum AND the leading-edge alpha feather 100% perpendicular to the curved constant-width ribbon even on -160° sharp turns!
        // - Zero seams, zero overlap bands, zero border strokes, zero center white line.
        let slices = 140
        // In both D (front camera) and R (rear camera), the trajectory is projected onto the camera facing the travel direction!
        let scrollOffset = frame.timestampSec * 0.24
        let isRainbow = ribbon.isAutonomous && style == .rainbowRoad

        ctx.saveGState()
        ctx.addPath(fullPoly)
        ctx.clip()
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)

        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.setBlendMode(.copy)

        for k in 0..<slices {
            let u0 = Double(k) / Double(slices)
            let u1 = Double(k + 1) / Double(slices)
            let uMid = 0.5 * (u0 + u1)

            let l0 = pt(samplePolyline(ribbon.leftEdge, at: u0))
            let l1 = pt(samplePolyline(ribbon.leftEdge, at: u1))
            let r1 = pt(samplePolyline(ribbon.rightEdge, at: u1))
            let r0 = pt(samplePolyline(ribbon.rightEdge, at: u0))

            let quad = CGMutablePath()
            quad.move(to: l0)
            quad.addLine(to: l1)
            quad.addLine(to: r1)
            quad.addLine(to: r0)
            quad.closeSubpath()

            let sliceColor: UIColor
            if isRainbow {
                let phase = uMid * 0.90 + scrollOffset
                let alpha: CGFloat
                if uMid < 0.76 {
                    alpha = CGFloat(0.76 - 0.06 * (uMid / 0.76))
                } else {
                    let fadeT = (uMid - 0.76) / 0.24
                    alpha = CGFloat(0.70 * 0.5 * (1.0 + cos(fadeT * .pi)))
                }
                sliceColor = rainbowSpectrumColor(at: phase, alpha: alpha)
            } else if ribbon.isAutonomous {
                let alpha: CGFloat
                if uMid < 0.74 {
                    alpha = CGFloat(0.66 - 0.08 * (uMid / 0.74))
                } else {
                    let fadeT = (uMid - 0.74) / 0.26
                    alpha = CGFloat(0.58 * 0.5 * (1.0 + cos(fadeT * .pi)))
                }
                let r = CGFloat(45.0 + 38.0 * uMid) / 255.0
                let g = CGFloat(122.0 + 36.0 * uMid) / 255.0
                let b: CGFloat = 250.0 / 255.0
                sliceColor = UIColor(red: r, green: g, blue: b, alpha: alpha)
            } else {
                let alpha: CGFloat
                if uMid < 0.72 {
                    alpha = CGFloat(0.36 - 0.08 * (uMid / 0.72))
                } else {
                    let fadeT = (uMid - 0.72) / 0.28
                    alpha = CGFloat(0.28 * 0.5 * (1.0 + cos(fadeT * .pi)))
                }
                sliceColor = UIColor(red: 226/255, green: 232/255, blue: 240/255, alpha: alpha)
            }

            ctx.setFillColor(sliceColor.cgColor)
            ctx.addPath(quad)
            ctx.fillPath()
        }

        ctx.restoreGState()
        ctx.endTransparencyLayer()

        if showAccelDecelChevrons && ribbon.chevronMode != .none && ribbon.chevronIntensity > 0.01 {
            drawAccelDecelChevrons(
                in: ctx,
                ribbon: ribbon,
                frame: frame,
                isRainbow: isRainbow,
                project: pt
            )
        } else if !showAccelDecelChevrons && ribbon.isBraking {
            drawBrakeNearGlow(in: ctx, nearPt: nearPt, farPt: farPt, colorSpace: colorSpace)
        }
        ctx.restoreGState()
    }

    /// Renders 1:1 FSD v15 3D perspective-foreshortened curved V-chevrons clipped inside the trajectory ribbon:
    /// - Decelerating (`▼` / `⌄`): 4 repeating full-width downward V-bands flowing far -> near (clips into a crisp inverted `▼` triangle at the top cut edge), shading the blue/rainbow ribbon in deep navy-slate (`~48%` peak darkening).
    /// - Accelerating (`▲` / `⌃`): exact 180° longitudinal mirror — 4 repeating upward/forward V-bands flowing near -> far (clips into a forward `▲` triangle), highlighted in luminous ice-cyan / white thrust bands.
    private static func drawAccelDecelChevrons(
        in ctx: CGContext,
        ribbon: TrajectoryRibbon2D,
        frame: DashcamSEIFrame,
        isRainbow: Bool,
        project: (TrajectoryPoint2D) -> CGPoint
    ) {
        let count = ribbon.centerLine.count
        guard count >= 3 else { return }

        let yHorizon = (frame.gear == .reverse) ? 0.420 : 0.405
        let yNear = max(yHorizon + 0.08, ribbon.centerLine[0].yNorm)
        let yFar = max(yHorizon + 0.05, ribbon.centerLine[count - 1].yNorm)
        let ySpan = max(0.05, yNear - yFar)

        let invNear = 1.0 / (yNear - yHorizon)
        let invFar = 1.0 / (yFar - yHorizon)

        // Exact closed-form mapping from normalized 3D ground distance g in [0, 1] -> ribbon polyline parameter u in [0, 1]
        func groundToRibbonU(_ g: Double) -> Double {
            let invY = max(0.25, invNear + g * (invFar - invNear))
            let targetY = yHorizon + (1.0 / invY)
            return (yNear - targetY) / ySpan
        }

        // Interpolates (or extrapolates near ends) across leftEdge (-1) -> centerLine (0) -> rightEdge (+1)
        func ribbonScreenPoint(u: Double, lateralV: Double) -> CGPoint {
            let c = samplePolylineExtrapolated(ribbon.centerLine, at: u)
            if abs(lateralV) < 0.0001 {
                return project(c)
            } else if lateralV < 0 {
                let l = samplePolylineExtrapolated(ribbon.leftEdge, at: u)
                let t = min(1.0, -lateralV)
                return project(
                    TrajectoryPoint2D(
                        xNorm: c.xNorm + (l.xNorm - c.xNorm) * t,
                        yNorm: c.yNorm + (l.yNorm - c.yNorm) * t
                    )
                )
            } else {
                let r = samplePolylineExtrapolated(ribbon.rightEdge, at: u)
                let t = min(1.0, lateralV)
                return project(
                    TrajectoryPoint2D(
                        xNorm: c.xNorm + (r.xNorm - c.xNorm) * t,
                        yNorm: c.yNorm + (r.yNorm - c.yNorm) * t
                    )
                )
            }
        }

        // Gently rounded central ~8.5% V-apex matching FSD v15 reference pixels
        func roundedApexLateral(_ v: Double) -> Double {
            let r = 0.085
            return sqrt(v * v + r * r) - r
        }

        let intensity = min(1.0, max(0.0, ribbon.chevronIntensity))
        let isDecel = (ribbon.chevronMode == .decelerating)
        let lambdaG = 0.25 // 4.0 repeating perspective-foreshortened chevrons along the ribbon
        let sweepG = 0.67 * lambdaG // ~43 deg 3D ground-plane wing sweepback
        let dutyThicknessG = 0.47 * lambdaG // 47% filled chevron band / 53% base ribbon band

        let cycleRateHz = isDecel ? 1.55 : 1.65
        let rawScroll = (frame.timestampSec * cycleRateHz).truncatingRemainder(dividingBy: 1.0)
        let scrollFrac = (rawScroll < 0) ? (rawScroll + 1.0) : rawScroll

        let lateralSteps = 18
        let lateralVs: [Double] = (0...lateralSteps).map { -1.0 + 2.0 * Double($0) / Double(lateralSteps) }

        ctx.saveGState()
        ctx.setShouldAntialias(true)

        for m in -3...6 {
            // Decel (▼) scrolls far -> near (decreasing g); Accel (▲) scrolls near -> far (increasing g)
            let gApex: Double = isDecel
                ? (Double(m) - scrollFrac) * lambdaG
                : (Double(m) + scrollFrac) * lambdaG

            // Quick reject if entire V-band is completely outside [-0.30, 1.35]
            let gMinEst = gApex - sweepG - dutyThicknessG
            let gMaxEst = gApex + sweepG + dutyThicknessG
            if gMaxEst < -0.25 || gMinEst > 1.32 { continue }

            let uCenter = groundToRibbonU(min(1.25, max(-0.25, gApex)))
            // Keep strong visibility up to top edge so the clipped top ▼ / ▲ triangle wedge stays crisp, with gentle far feather
            let farEnvelope: CGFloat = {
                if uCenter <= 0.80 { return 1.0 }
                let t = min(1.0, max(0.0, (uCenter - 0.80) / 0.28))
                return CGFloat(0.42 + 0.58 * 0.5 * (1.0 + cos(t * .pi)))
            }()

            let bandPoly = CGMutablePath()
            for (idx, v) in lateralVs.enumerated() {
                let prof = roundedApexLateral(v)
                let gLower = isDecel
                    ? (gApex + sweepG * prof)
                    : (gApex - sweepG * prof - dutyThicknessG)
                let ptLower = ribbonScreenPoint(u: groundToRibbonU(gLower), lateralV: v)
                if idx == 0 {
                    bandPoly.move(to: ptLower)
                } else {
                    bandPoly.addLine(to: ptLower)
                }
            }
            for v in lateralVs.reversed() {
                let prof = roundedApexLateral(v)
                let gUpper = isDecel
                    ? (gApex + sweepG * prof + dutyThicknessG)
                    : (gApex - sweepG * prof)
                let ptUpper = ribbonScreenPoint(u: groundToRibbonU(gUpper), lateralV: v)
                bandPoly.addLine(to: ptUpper)
            }
            bandPoly.closeSubpath()

            if isDecel {
                // Wide proportional opacity dynamic range: ~5% whisper-translucent on light regen -> ~68% bold slate on hard braking
                let peakAlpha: CGFloat = isRainbow ? 0.64 : (ribbon.isAutonomous ? 0.68 : 0.54)
                let fillCol = UIColor(
                    red: 4.0 / 255.0,
                    green: 12.0 / 255.0,
                    blue: 26.0 / 255.0,
                    alpha: peakAlpha * CGFloat(intensity) * farEnvelope
                )
                ctx.setFillColor(fillCol.cgColor)
                ctx.addPath(bandPoly)
                ctx.fillPath()
            } else {
                // Acceleration (▲): proportional opacity from ~5% gentle throttle hint -> ~64% vivid forward thrust bands
                let gapPoly = CGMutablePath()
                for (idx, v) in lateralVs.enumerated() {
                    let prof = roundedApexLateral(v)
                    let gGapLow = gApex - sweepG * prof - lambdaG
                    let p = ribbonScreenPoint(u: groundToRibbonU(gGapLow), lateralV: v)
                    if idx == 0 { gapPoly.move(to: p) } else { gapPoly.addLine(to: p) }
                }
                for v in lateralVs.reversed() {
                    let prof = roundedApexLateral(v)
                    let gGapHigh = gApex - sweepG * prof - dutyThicknessG
                    gapPoly.addLine(to: ribbonScreenPoint(u: groundToRibbonU(gGapHigh), lateralV: v))
                }
                gapPoly.closeSubpath()

                let troughAlpha: CGFloat = (isRainbow ? 0.22 : 0.20) * CGFloat(intensity) * farEnvelope
                ctx.setFillColor(UIColor(red: 5/255, green: 12/255, blue: 24/255, alpha: troughAlpha).cgColor)
                ctx.addPath(gapPoly)
                ctx.fillPath()

                let highlightCol: UIColor = isRainbow
                    ? UIColor(white: 1.0, alpha: 0.58 * CGFloat(intensity) * farEnvelope)
                    : UIColor(red: 214/255, green: 245/255, blue: 255/255, alpha: 0.64 * CGFloat(intensity) * farEnvelope)
                ctx.setFillColor(highlightCol.cgColor)
                ctx.addPath(bandPoly)
                ctx.fillPath()
            }
        }

        ctx.restoreGState()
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

    @discardableResult
    private static func drawStatusBar(
        in ctx: CGContext,
        totalCanvasSize: CGSize,
        videoStageRect: CGRect,
        statusBarFooterRect: CGRect,
        frame: DashcamSEIFrame,
        position: DashcamStatusBarPosition,
        barOpacity: Double,
        topMetadataMaxY: CGFloat? = nil,
        integratedTimeText: String? = nil,
        integratedWatermarkText: String? = nil
    ) -> CGRect {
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
            // Slimmer capsule height & tight 4.5*s vertical edge margin so floating bottom/top status bars sit snug near the video edge!
            let barH: CGFloat = (isCorner ? 33.5 : 36.0) * s
            let pillW: CGFloat = min(videoStageRect.width - 16 * s, (isCorner ? 332.0 : 396.0) * s)
            let sideMargin: CGFloat = 10.0 * s
            let verticalEdgeMargin: CGFloat = 4.5 * s

            switch position {
            case .bottomCenter, .outsideBottom:
                barRect = CGRect(
                    x: videoStageRect.midX - pillW / 2.0,
                    y: videoStageRect.maxY - barH - verticalEdgeMargin,
                    width: pillW,
                    height: barH
                )
            case .topCenter:
                // If time/version watermark is displayed at top, sit right underneath it; otherwise hug the top edge of the video!
                let topY: CGFloat
                if let metaMaxY = topMetadataMaxY {
                    topY = metaMaxY + 3.0 * s
                } else {
                    topY = videoStageRect.minY + verticalEdgeMargin
                }
                barRect = CGRect(x: videoStageRect.midX - pillW / 2.0, y: topY, width: pillW, height: barH)
            case .bottomLeft:
                barRect = CGRect(
                    x: videoStageRect.minX + sideMargin,
                    y: videoStageRect.maxY - barH - verticalEdgeMargin,
                    width: pillW,
                    height: barH
                )
            case .bottomRight:
                barRect = CGRect(
                    x: videoStageRect.maxX - pillW - sideMargin,
                    y: videoStageRect.maxY - barH - verticalEdgeMargin,
                    width: pillW,
                    height: barH
                )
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

        // Progressive optical contrast boost when status bar floats over live video with low/transparent background opacity (0% ~ 68%)
        let lowBgBoost: CGFloat = isOutside ? 0.0 : max(0.0, min(1.0, (0.68 - alpha) / 0.68))
        ctx.saveGState()

        // Soft edge-less ambient contrast scrim behind floating transparent HUD so daylight sky glare is gently tamed without any visible box border
        if !isOutside && lowBgBoost > 0.04 {
            ctx.saveGState()
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let scrimAlpha = 0.28 * lowBgBoost
            let scrimRect = barRect.insetBy(dx: -8.0 * s, dy: -6.0 * s)
            let scrimClip = UIBezierPath(roundedRect: scrimRect, cornerRadius: scrimRect.height / 2.0)
            ctx.addPath(scrimClip.cgPath)
            ctx.clip()
            let gradColors = [
                UIColor(red: 4/255, green: 8/255, blue: 16/255, alpha: 0.0).cgColor,
                UIColor(red: 4/255, green: 8/255, blue: 16/255, alpha: scrimAlpha).cgColor,
                UIColor(red: 4/255, green: 8/255, blue: 16/255, alpha: scrimAlpha).cgColor,
                UIColor(red: 4/255, green: 8/255, blue: 16/255, alpha: 0.0).cgColor
            ] as CFArray
            if let vGrad = CGGradient(colorsSpace: colorSpace, colors: gradColors, locations: [0.0, 0.26, 0.74, 1.0]) {
                ctx.drawLinearGradient(
                    vGrad,
                    start: CGPoint(x: scrimRect.midX, y: scrimRect.minY),
                    end: CGPoint(x: scrimRect.midX, y: scrimRect.maxY),
                    options: []
                )
            }
            ctx.restoreGState()
        }

        let cScale = isCorner ? (s * 0.86) : s
        let hasIntegratedStrip = isOutside && (integratedTimeText != nil || integratedWatermarkText != nil)
        let metaStripH: CGFloat = hasIntegratedStrip ? min(barRect.height * 0.36, max(16.0, (20.0 * s).rounded())) : 0.0
        let mainControlsRect = CGRect(
            x: barRect.minX,
            y: barRect.minY,
            width: barRect.width,
            height: max(24.0, barRect.height - metaStripH)
        )

        // Slightly increased horizontal side margin so D/R gears on left and pedals on right sit comfortably inset from card edges
        let padH: CGFloat = (isOutside ? 20.0 : 15.5) * cScale
        let leftX = mainControlsRect.minX + padH
        let rightX = mainControlsRect.maxX - padH
        let midX = mainControlsRect.midX
        let midY = mainControlsRect.midY

        // 1. Far Left: ONLY D and R Gears (high-contrast dark-glass badge core when bar background is transparent)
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
                    fillCol = blendColor(
                        from: UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 0.24),
                        to: UIColor(red: 64/255, green: 14/255, blue: 20/255, alpha: 0.84),
                        t: lowBgBoost
                    )
                    borderCol = blendColor(
                        from: UIColor(red: 239/255, green: 68/255, blue: 68/255, alpha: 0.88),
                        to: UIColor(red: 255/255, green: 122/255, blue: 122/255, alpha: 0.98),
                        t: lowBgBoost
                    )
                    textCol = blendColor(
                        from: UIColor(red: 252/255, green: 129/255, blue: 129/255, alpha: 1.0),
                        to: UIColor(red: 255/255, green: 196/255, blue: 196/255, alpha: 1.0),
                        t: lowBgBoost
                    )
                } else {
                    fillCol = blendColor(
                        from: UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 0.24),
                        to: UIColor(red: 10/255, green: 24/255, blue: 52/255, alpha: 0.84),
                        t: lowBgBoost
                    )
                    borderCol = blendColor(
                        from: UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 0.88),
                        to: UIColor(red: 112/255, green: 190/255, blue: 255/255, alpha: 0.98),
                        t: lowBgBoost
                    )
                    textCol = blendColor(
                        from: UIColor(red: 96/255, green: 165/255, blue: 250/255, alpha: 1.0),
                        to: UIColor(red: 196/255, green: 230/255, blue: 255/255, alpha: 1.0),
                        t: lowBgBoost
                    )
                }
                ctx.saveGState()
                if lowBgBoost > 0.02 {
                    ctx.setShadow(
                        offset: CGSize(width: 0, height: 1.0 * cScale),
                        blur: 3.2 * cScale,
                        color: UIColor.black.withAlphaComponent(0.72 * lowBgBoost).cgColor
                    )
                }
                ctx.setFillColor(fillCol.cgColor)
                ctx.addPath(badgePath.cgPath)
                ctx.fillPath()
                ctx.setShadow(offset: .zero, blur: 0, color: nil)
                ctx.setStrokeColor(borderCol.cgColor)
                ctx.setLineWidth((1.1 + 0.25 * lowBgBoost) * cScale)
                ctx.addPath(badgePath.cgPath)
                ctx.strokePath()
                ctx.restoreGState()

                drawCenteredText(
                    in: ctx,
                    g.label,
                    rect: cellRect,
                    font: .systemFont(ofSize: 11.0 * cScale, weight: .bold),
                    color: textCol,
                    contrastBoost: lowBgBoost * 0.35,
                    scale: cScale
                )
            } else {
                let inactiveGearCol = UIColor(
                    white: 0.48 + 0.42 * lowBgBoost,
                    alpha: 0.68 + 0.26 * lowBgBoost
                )
                drawCenteredText(
                    in: ctx,
                    g.label,
                    rect: cellRect,
                    font: .systemFont(ofSize: 10.5 * cScale, weight: lowBgBoost > 0.35 ? .bold : .semibold),
                    color: inactiveGearCol,
                    contrastBoost: lowBgBoost,
                    scale: cScale
                )
            }
            gx += cellW + cellGap
        }

        // 2. Far Right: 100% Vertically Level (平齐) Tesla Ribbed Brake & Accelerator Pedals with crisp high-contrast contours
        let pedalBoxH = 19.0 * cScale
        let accelW = 8.6 * cScale
        let accelRect = CGRect(x: rightX - accelW, y: midY - pedalBoxH / 2.0, width: accelW, height: pedalBoxH)
        drawCamCutAcceleratorBar(
            in: ctx,
            rect: accelRect,
            throttle: frame.acceleratorPedal,
            contrastBoost: lowBgBoost,
            scale: cScale
        )

        let pedalGap = 11.4 * cScale
        let brakeW = 17.4 * cScale
        let brakeRect = CGRect(x: accelRect.minX - pedalGap - brakeW, y: midY - pedalBoxH / 2.0, width: brakeW, height: pedalBoxH)
        drawCamCutBrakePedal(
            in: ctx,
            rect: brakeRect,
            pressed: frame.brakeApplied,
            contrastBoost: lowBgBoost,
            scale: cScale
        )

        // 3. DEAD-CENTER Steering Wheel (exact barRect.midX!)
        let wheelCenter = CGPoint(x: midX, y: midY)
        let wheelR = 8.6 * cScale
        drawCamCutSteeringWheel(
            in: ctx,
            center: wheelCenter,
            radius: wheelR,
            angleDeg: frame.steeringAngleDeg,
            isAutonomous: frame.autopilotState.isAutonomous,
            contrastBoost: lowBgBoost,
            scale: cScale
        )

        // 4. Tightly Grouped Symmetric Speed (Left of Wheel) & Autopilot Text (Right of Wheel) + Blinking Turn-Signal Arrows
        let speedInt = Int(frame.speedKmh.rounded())
        let speedText = "\(speedInt) KM/H" as NSString
        let speedFont = UIFont.monospacedDigitSystemFont(
            ofSize: 12.4 * cScale,
            weight: lowBgBoost > 0.20 ? .bold : .medium
        )
        let speedAttrs: [NSAttributedString.Key: Any] = [
            .font: speedFont,
            .foregroundColor: UIColor(white: 0.97 + 0.03 * lowBgBoost, alpha: 1.0)
        ]
        let speedSz = speedText.size(withAttributes: speedAttrs)

        let modeString: String
        let modeColor: UIColor
        let isAutopilotActive = (frame.autopilotState != .none)
        switch frame.autopilotState {
        case .selfDriving, .autosteer:
            modeString = "自动驾驶"
            modeColor = blendColor(
                from: UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 1.0),
                to: UIColor(red: 112/255, green: 198/255, blue: 255/255, alpha: 1.0),
                t: lowBgBoost
            )
        case .tacc:
            modeString = "定速巡航"
            modeColor = blendColor(
                from: UIColor(red: 96/255, green: 165/255, blue: 250/255, alpha: 0.95),
                to: UIColor(red: 148/255, green: 214/255, blue: 255/255, alpha: 1.0),
                t: lowBgBoost
            )
        case .none:
            modeString = "手动驾驶"
            modeColor = blendColor(
                from: UIColor(white: 0.56, alpha: 0.90),
                to: UIColor(red: 238/255, green: 242/255, blue: 248/255, alpha: 0.98),
                t: lowBgBoost
            )
        }
        let modeText = modeString as NSString
        let modeFont = UIFont.systemFont(
            ofSize: 12.2 * cScale,
            weight: lowBgBoost > 0.20 ? .heavy : .semibold
        )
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
        drawStrokedHUDLine(
            in: ctx,
            text: speedText,
            at: CGPoint(x: speedDrawX, y: midY - speedSz.height / 2.0),
            baseAttrs: speedAttrs,
            contrastBoost: lowBgBoost,
            scale: cScale
        )

        let rightSlotLeft = midX + wheelR + innerGap
        let modeDrawPt = CGPoint(x: rightSlotLeft, y: midY - modeSz.height / 2.0)
        // When transparent in bright daylight AND Autopilot is active, add a subtle deep-sapphire glass micro-pill behind "自动驾驶" so blue-on-sky contrast exceeds 12:1!
        if isAutopilotActive && lowBgBoost > 0.22 {
            let pillPadX = 5.5 * cScale
            let pillPadY = 2.2 * cScale
            let modePillRect = CGRect(
                x: modeDrawPt.x - pillPadX,
                y: midY - (modeSz.height + pillPadY * 2) / 2.0,
                width: modeSz.width + pillPadX * 2,
                height: modeSz.height + pillPadY * 2
            )
            let modePillPath = UIBezierPath(roundedRect: modePillRect, cornerRadius: modePillRect.height / 2.0)
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: 1.0 * cScale),
                blur: 3.0 * cScale,
                color: UIColor.black.withAlphaComponent(0.55 * lowBgBoost).cgColor
            )
            ctx.setFillColor(UIColor(red: 8/255, green: 20/255, blue: 46/255, alpha: 0.72 * lowBgBoost).cgColor)
            ctx.addPath(modePillPath.cgPath)
            ctx.fillPath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(UIColor(red: 96/255, green: 178/255, blue: 255/255, alpha: 0.75 * lowBgBoost).cgColor)
            ctx.setLineWidth(0.95 * cScale)
            ctx.addPath(modePillPath.cgPath)
            ctx.strokePath()
            ctx.restoreGState()
        }
        drawStrokedHUDLine(
            in: ctx,
            text: modeText,
            at: modeDrawPt,
            baseAttrs: modeAttrs,
            contrastBoost: isAutopilotActive && lowBgBoost > 0.22 ? (lowBgBoost * 0.45) : lowBgBoost,
            scale: cScale
        )

        // Symmetric CamCut Turn-Signal Arrows closely framing the center cluster (static gray when OFF; alternating vivid green <-> translucent green at ~1.5 Hz when ON!)
        let leftArrowCenter = CGPoint(x: midX - arrowOffset, y: midY)
        let rightArrowCenter = CGPoint(x: midX + arrowOffset, y: midY)
        drawCamCutTurnArrow(
            in: ctx,
            center: leftArrowCenter,
            scale: cScale,
            pointingLeft: true,
            active: frame.blinkerLeft,
            timestampSec: frame.timestampSec,
            contrastBoost: lowBgBoost
        )
        drawCamCutTurnArrow(
            in: ctx,
            center: rightArrowCenter,
            scale: cScale,
            pointingLeft: false,
            active: frame.blinkerRight,
            timestampSec: frame.timestampSec,
            contrastBoost: lowBgBoost
        )

        // 5. Optional Zero-Occlusion Integrated Metadata Strip (Left: Live Recording Clock | Right: Vehicle · Firmware · FSD Version)
        if hasIntegratedStrip && metaStripH >= 12.0 {
            let stripRect = CGRect(
                x: barRect.minX,
                y: mainControlsRect.maxY,
                width: barRect.width,
                height: metaStripH
            )
            ctx.saveGState()
            ctx.setStrokeColor(UIColor(white: 1.0, alpha: 0.07).cgColor)
            ctx.setLineWidth(0.75 * s)
            ctx.move(to: CGPoint(x: leftX, y: stripRect.minY))
            ctx.addLine(to: CGPoint(x: rightX, y: stripRect.minY))
            ctx.strokePath()

            let metaFontSize = 9.4 * cScale
            let timeFont = UIFont.monospacedDigitSystemFont(ofSize: metaFontSize, weight: .semibold)
            let wmFont = UIFont.monospacedDigitSystemFont(ofSize: metaFontSize, weight: .medium)
            let timeColor = UIColor(red: 226/255, green: 232/255, blue: 240/255, alpha: 0.90)
            let wmColor = UIColor(red: 158/255, green: 170/255, blue: 189/255, alpha: 0.86)

            let dotD = 4.8 * cScale
            let dotCol = frame.autopilotState.isAutonomous
                ? UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 0.95)
                : UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 0.85)

            if let tStr = integratedTimeText, let wStr = integratedWatermarkText {
                // Balanced split row: [● 2026-12-12 20:35:41] on Left, [Model Y · 车机 2026.26.200.11 · FSD v14.3.8] on Right
                let dotRect = CGRect(x: leftX, y: stripRect.midY - dotD / 2.0, width: dotD, height: dotD)
                ctx.setFillColor(dotCol.cgColor)
                ctx.fillEllipse(in: dotRect)

                let tNS = tStr as NSString
                let tAttrs: [NSAttributedString.Key: Any] = [.font: timeFont, .foregroundColor: timeColor]
                let tSz = tNS.size(withAttributes: tAttrs)
                let tDrawX = dotRect.maxX + 5.0 * cScale
                tNS.draw(at: CGPoint(x: tDrawX, y: stripRect.midY - tSz.height / 2.0), withAttributes: tAttrs)

                let maxRightW = max(40.0, rightX - (tDrawX + tSz.width + 12.0 * cScale))
                let wNS = wStr as NSString
                var wAttrs: [NSAttributedString.Key: Any] = [.font: wmFont, .foregroundColor: wmColor]
                var wSz = wNS.size(withAttributes: wAttrs)
                if wSz.width > maxRightW {
                    let shrink = max(0.70, maxRightW / wSz.width)
                    wAttrs[.font] = UIFont.monospacedDigitSystemFont(ofSize: metaFontSize * shrink, weight: .medium)
                    wSz = wNS.size(withAttributes: wAttrs)
                }
                let wDrawW = min(maxRightW, wSz.width)
                let wRect = CGRect(
                    x: rightX - wDrawW,
                    y: stripRect.midY - wSz.height / 2.0,
                    width: wDrawW,
                    height: wSz.height
                )
                wNS.draw(with: wRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: wAttrs, context: nil)
            } else if let onlyText = integratedTimeText ?? integratedWatermarkText {
                let isTimeOnly = (integratedTimeText != nil)
                let ns = onlyText as NSString
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: isTimeOnly ? timeFont : wmFont,
                    .foregroundColor: isTimeOnly ? timeColor : wmColor
                ]
                let maxAvail = max(40.0, (rightX - leftX) - dotD - 6.0 * cScale)
                var sz = ns.size(withAttributes: attrs)
                if sz.width > maxAvail {
                    let shrink = max(0.72, maxAvail / sz.width)
                    attrs[.font] = UIFont.monospacedDigitSystemFont(ofSize: metaFontSize * shrink, weight: .medium)
                    sz = ns.size(withAttributes: attrs)
                }
                let totalGroupW = dotD + 5.0 * cScale + min(maxAvail, sz.width)
                let startX = stripRect.midX - totalGroupW / 2.0
                let dotRect = CGRect(x: startX, y: stripRect.midY - dotD / 2.0, width: dotD, height: dotD)
                ctx.setFillColor(dotCol.cgColor)
                ctx.fillEllipse(in: dotRect)
                ns.draw(
                    with: CGRect(x: dotRect.maxX + 5.0 * cScale, y: stripRect.midY - sz.height / 2.0, width: min(maxAvail, sz.width), height: sz.height),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    attributes: attrs,
                    context: nil
                )
            }
            ctx.restoreGState()
        }

        ctx.restoreGState()
        return barRect
    }

    // MARK: - Exact CamCut Vector Icons (Turn Arrow, Curved-Arm Brake Pedal, Vertical Throttle Bar, Sculpted Steering Wheel)

    /// Computes smooth ~1.5 Hz automotive turn-signal lamp brightness in `[0.0, 1.0]`:
    /// - `1.0` = bright solid emerald green phase (`0.00 .. 0.50` of 0.66s cycle)
    /// - `0.0` = semi-transparent emerald green phase (`0.50 .. 1.00` of 0.66s cycle)
    private static func turnSignalFlashLevel(at timestampSec: Double) -> CGFloat {
        let period = 0.66
        let wrapped = ((timestampSec.truncatingRemainder(dividingBy: period)) + period).truncatingRemainder(dividingBy: period)
        let u = wrapped / period // [0, 1)
        let edge = 0.07 // soft ~45ms lamp rise/fall transition
        if u < edge {
            return CGFloat(0.5 + 0.5 * (u / edge))
        } else if u < 0.50 - edge {
            return 1.0
        } else if u < 0.50 + edge {
            let t = (u - (0.50 - edge)) / (2.0 * edge)
            return CGFloat(1.0 - t)
        } else if u < 1.0 - edge {
            return 0.0
        } else {
            let t = (u - (1.0 - edge)) / edge
            return CGFloat(0.5 * t)
        }
    }

    private static func drawCamCutTurnArrow(
        in ctx: CGContext,
        center: CGPoint,
        scale s: CGFloat,
        pointingLeft: Bool,
        active: Bool,
        timestampSec: Double = 0.0,
        contrastBoost: CGFloat = 0.0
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

        let flashLevel: CGFloat = active ? turnSignalFlashLevel(at: timestampSec) : 0.0

        // Outer dark halo casing pass when background opacity is low/transparent so arrow edges stay razor-sharp on bright sky
        if contrastBoost > 0.02 {
            let haloAlphaScale: CGFloat = active ? (0.45 + 0.55 * flashLevel) : 1.0
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: 0.9 * s),
                blur: 2.6 * s,
                color: UIColor.black.withAlphaComponent(0.68 * contrastBoost * haloAlphaScale).cgColor
            )
            ctx.setStrokeColor(UIColor(red: 5/255, green: 8/255, blue: 15/255, alpha: 0.92 * contrastBoost * haloAlphaScale).cgColor)
            ctx.setLineWidth((1.2 + 2.4 * contrastBoost) * s)
            ctx.setLineJoin(.round)
            ctx.addPath(path)
            ctx.strokePath()
            ctx.restoreGState()
        }

        ctx.saveGState()
        let fillCol: UIColor
        let strokeCol: UIColor
        if active {
            // Engaged turn signal alternates between vivid solid green (alpha 1.0 + glow) and semi-transparent green (alpha 0.28, still green!)
            let fillAlpha: CGFloat = 0.28 + 0.72 * flashLevel
            let borderAlpha: CGFloat = 0.46 + 0.54 * flashLevel
            fillCol = UIColor(red: 34/255, green: 197/255, blue: 94/255, alpha: fillAlpha)
            strokeCol = UIColor(
                red: (34 + 100 * flashLevel) / 255.0,
                green: (205 + 34 * flashLevel) / 255.0,
                blue: (102 + 70 * flashLevel) / 255.0,
                alpha: borderAlpha
            )
            if flashLevel > 0.25 {
                ctx.setShadow(
                    offset: .zero,
                    blur: 6.5 * s * flashLevel,
                    color: UIColor(red: 34/255, green: 197/255, blue: 94/255, alpha: 0.95 * flashLevel).cgColor
                )
            }
        } else {
            // Inactive turn signal stays neutral gray (with crisp daylight visibility when transparent)
            fillCol = blendColor(
                from: UIColor(red: 100/255, green: 108/255, blue: 122/255, alpha: 0.72),
                to: UIColor(red: 176/255, green: 186/255, blue: 202/255, alpha: 0.92),
                t: contrastBoost
            )
            strokeCol = blendColor(
                from: fillCol,
                to: UIColor(red: 212/255, green: 220/255, blue: 234/255, alpha: 0.96),
                t: contrastBoost
            )
        }
        ctx.setFillColor(fillCol.cgColor)
        ctx.setStrokeColor(strokeCol.cgColor)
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
        contrastBoost: CGFloat = 0.0,
        scale s: CGFloat
    ) {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let padW = 16.0 * s
        // Exact same 12.6*s pad height & vertical center as Accelerator Pad so both pedals sit 100% level (平齐)!
        let padH = 12.6 * s
        let padRect = CGRect(
            x: rect.minX,
            y: rect.midY - padH / 2.0 + 1.1 * s,
            width: padW,
            height: padH
        )

        // 1. Diagonal top-right lever stalk fading upward into darkness (exact match to Tesla pedal graphic!)
        let stalkStart = CGPoint(x: padRect.minX + padW * 0.62, y: padRect.minY + 0.8 * s)
        let stalkEnd = CGPoint(x: rect.maxX - 0.6 * s, y: rect.minY + 0.6 * s)
        let stalkBaseCol = pressed
            ? UIColor(red: 235/255, green: 64/255, blue: 64/255, alpha: 0.92)
            : blendColor(
                from: UIColor(red: 108/255, green: 116/255, blue: 132/255, alpha: 0.85),
                to: UIColor(red: 186/255, green: 196/255, blue: 214/255, alpha: 0.95),
                t: contrastBoost
            )
        let stalkTipCol = stalkBaseCol.withAlphaComponent(0.05 + 0.12 * contrastBoost)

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
        if contrastBoost > 0.02 {
            let stalkHalo = stalkLine.copy(
                strokingWithWidth: (2.35 + 2.0 * contrastBoost) * s,
                lineCap: .round,
                lineJoin: .round,
                miterLimit: 4
            )
            ctx.saveGState()
            ctx.setFillColor(UIColor(red: 6/255, green: 9/255, blue: 16/255, alpha: 0.72 * contrastBoost).cgColor)
            ctx.addPath(stalkHalo)
            ctx.fillPath()
            ctx.restoreGState()
        }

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

        // Outer dark casing stroke so pedal pad stands out crisply against bright white/cyan sky
        if contrastBoost > 0.02 {
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: 1.0 * s),
                blur: 2.8 * s,
                color: UIColor.black.withAlphaComponent(0.68 * contrastBoost).cgColor
            )
            ctx.setStrokeColor(UIColor(red: 6/255, green: 9/255, blue: 16/255, alpha: 0.90 * contrastBoost).cgColor)
            ctx.setLineWidth(2.8 * contrastBoost * s)
            ctx.setLineJoin(.round)
            ctx.addPath(padPath)
            ctx.strokePath()
            ctx.restoreGState()
        }

        let topFill: UIColor
        let botFill: UIColor
        let rimColor: UIColor
        let ribColor: UIColor

        if pressed {
            topFill = UIColor(red: 235/255, green: 58/255, blue: 58/255, alpha: 0.96)
            botFill = UIColor(red: 185/255, green: 28/255, blue: 28/255, alpha: 0.96)
            rimColor = UIColor(red: 255/255, green: 138/255, blue: 138/255, alpha: 1.0)
            ribColor = UIColor(red: 112/255, green: 16/255, blue: 16/255, alpha: 0.85)
        } else {
            topFill = blendColor(
                from: UIColor(red: 82/255, green: 88/255, blue: 102/255, alpha: 0.92),
                to: UIColor(red: 68/255, green: 76/255, blue: 92/255, alpha: 0.96),
                t: contrastBoost
            )
            botFill = blendColor(
                from: UIColor(red: 60/255, green: 65/255, blue: 76/255, alpha: 0.92),
                to: UIColor(red: 42/255, green: 48/255, blue: 60/255, alpha: 0.97),
                t: contrastBoost
            )
            rimColor = blendColor(
                from: UIColor(red: 120/255, green: 128/255, blue: 144/255, alpha: 0.95),
                to: UIColor(red: 222/255, green: 230/255, blue: 242/255, alpha: 0.98),
                t: contrastBoost
            )
            ribColor = blendColor(
                from: UIColor(red: 40/255, green: 44/255, blue: 52/255, alpha: 0.88),
                to: UIColor(red: 158/255, green: 170/255, blue: 190/255, alpha: 0.62),
                t: contrastBoost
            )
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
        ctx.setLineWidth((1.25 + 0.15 * contrastBoost) * s)
        ctx.addPath(padPath)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawCamCutAcceleratorBar(
        in ctx: CGContext,
        rect: CGRect,
        throttle: Double,
        contrastBoost: CGFloat = 0.0,
        scale s: CGFloat
    ) {
        let clamped = min(1.0, max(0.0, throttle))
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        // Exact same 12.6*s pad height & vertical center as Brake Pad so both pedals sit 100% level (平齐)!
        let padH = 12.6 * s
        let padRect = CGRect(
            x: rect.minX,
            y: rect.midY - padH / 2.0 + 1.1 * s,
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
        if contrastBoost > 0.02 {
            let stalkHalo = stalkLine.copy(
                strokingWithWidth: (2.15 + 2.0 * contrastBoost) * s,
                lineCap: .round,
                lineJoin: .round,
                miterLimit: 4
            )
            ctx.saveGState()
            ctx.setFillColor(UIColor(red: 6/255, green: 9/255, blue: 16/255, alpha: 0.72 * contrastBoost).cgColor)
            ctx.addPath(stalkHalo)
            ctx.fillPath()
            ctx.restoreGState()
        }

        let stalkCol = (clamped > 0.04)
            ? UIColor(red: 52/255, green: 211/255, blue: 153/255, alpha: 0.85)
            : blendColor(
                from: UIColor(red: 100/255, green: 108/255, blue: 124/255, alpha: 0.72),
                to: UIColor(red: 186/255, green: 196/255, blue: 214/255, alpha: 0.92),
                t: contrastBoost
            )
        ctx.saveGState()
        ctx.addPath(strokedStalk)
        ctx.clip()
        if let sGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: [stalkCol.cgColor, stalkCol.withAlphaComponent(0.05 + 0.10 * contrastBoost).cgColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(sGrad, start: stalkStart, end: stalkEnd, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.restoreGState()

        // Outer dark casing stroke so accelerator pad stands out crisply against bright white/cyan sky
        if contrastBoost > 0.02 {
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: 1.0 * s),
                blur: 2.8 * s,
                color: UIColor.black.withAlphaComponent(0.68 * contrastBoost).cgColor
            )
            ctx.setStrokeColor(UIColor(red: 6/255, green: 9/255, blue: 16/255, alpha: 0.90 * contrastBoost).cgColor)
            ctx.setLineWidth(2.7 * contrastBoost * s)
            ctx.setLineJoin(.round)
            ctx.addPath(padPath)
            ctx.strokePath()
            ctx.restoreGState()
        }

        // 2. Vertical rounded-rectangle accelerator pedal pad with progressive emerald fill & 3 vertical tread grooves
        let idleTop = blendColor(
            from: UIColor(red: 84/255, green: 90/255, blue: 104/255, alpha: 0.92),
            to: UIColor(red: 68/255, green: 76/255, blue: 92/255, alpha: 0.96),
            t: contrastBoost
        )
        let idleBot = blendColor(
            from: UIColor(red: 62/255, green: 67/255, blue: 78/255, alpha: 0.92),
            to: UIColor(red: 42/255, green: 48/255, blue: 60/255, alpha: 0.97),
            t: contrastBoost
        )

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
            let activeTop = UIColor(red: 52/255, green: 211/255, blue: 153/255, alpha: 0.96)
            let activeBot = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 0.96)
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
        let accelRibColor: UIColor = (clamped > 0.35)
            ? UIColor(red: 12/255, green: 54/255, blue: 38/255, alpha: 0.72)
            : blendColor(
                from: UIColor(red: 34/255, green: 38/255, blue: 46/255, alpha: 0.76),
                to: UIColor(red: 158/255, green: 170/255, blue: 190/255, alpha: 0.62),
                t: contrastBoost
            )
        ctx.setStrokeColor(accelRibColor.cgColor)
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
            ? UIColor(red: 126/255, green: 238/255, blue: 192/255, alpha: 0.98)
            : blendColor(
                from: UIColor(red: 120/255, green: 128/255, blue: 144/255, alpha: 0.95),
                to: UIColor(red: 222/255, green: 230/255, blue: 242/255, alpha: 0.98),
                t: contrastBoost
            )
        ctx.saveGState()
        ctx.setStrokeColor(rimColor.cgColor)
        ctx.setLineWidth((1.2 + 0.15 * contrastBoost) * s)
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
        contrastBoost: CGFloat = 0.0,
        scale s: CGFloat
    ) {
        let wheelColor = isAutonomous
            ? UIColor.white
            : UIColor(white: 0.80 + 0.16 * contrastBoost, alpha: 0.92 + 0.06 * contrastBoost)

        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: CGFloat(angleDeg * Double.pi / 180.0))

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

        // High-contrast dark outer casing ring & spoke halo when bar background is transparent
        if contrastBoost > 0.02 {
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: 1.0 * s),
                blur: 2.8 * s,
                color: UIColor.black.withAlphaComponent(0.72 * contrastBoost).cgColor
            )
            let darkHalo = UIColor(red: 6/255, green: 10/255, blue: 18/255, alpha: 0.88 * contrastBoost)
            ctx.setStrokeColor(darkHalo.cgColor)
            ctx.setFillColor(darkHalo.cgColor)
            ctx.setLineWidth((1.85 + 2.2 * contrastBoost) * s)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokeEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
            ctx.setLineWidth(2.1 * contrastBoost * s)
            ctx.addPath(hubPath)
            ctx.drawPath(using: .fillStroke)
            ctx.restoreGState()
        }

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

        ctx.addPath(hubPath)
        ctx.fillPath()

        ctx.restoreGState()
    }

    private static func blendColor(from c0: UIColor, to c1: UIColor, t rawT: CGFloat) -> UIColor {
        let t = min(1.0, max(0.0, rawT))
        if t <= 0.001 { return c0 }
        if t >= 0.999 { return c1 }
        var r0: CGFloat = 0, g0: CGFloat = 0, b0: CGFloat = 0, a0: CGFloat = 0
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        c0.getRed(&r0, green: &g0, blue: &b0, alpha: &a0)
        c1.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        return UIColor(
            red: r0 + (r1 - r0) * t,
            green: g0 + (g1 - g0) * t,
            blue: b0 + (b1 - b0) * t,
            alpha: a0 + (a1 - a0) * t
        )
    }

    /// Physical-pixel solid outer dark border + drop shadow HUD text renderer:
    /// Unlike `NSAttributedString.Key.strokeWidth` (which is a tiny `%` of font point size and hollows out glyphs),
    /// this renders a solid multi-angle circular obsidian outer casing (`~1.5pt` physical thickness) strictly outside the glyphs,
    /// followed by the 100% full-weight crisp foreground glyphs on top.
    private static func drawStrokedHUDLine(
        in ctx: CGContext,
        text: NSString,
        at point: CGPoint,
        baseAttrs: [NSAttributedString.Key: Any],
        contrastBoost: CGFloat,
        scale s: CGFloat
    ) {
        if contrastBoost > 0.03 {
            var haloAttrs = baseAttrs
            haloAttrs.removeValue(forKey: .shadow)
            let darkAlpha = min(0.96, 0.92 * contrastBoost)
            haloAttrs[.foregroundColor] = UIColor(red: 4/255, green: 7/255, blue: 14/255, alpha: darkAlpha)

            // Soft contact shadow pass first
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: 1.1 * s),
                blur: 3.4 * s,
                color: UIColor.black.withAlphaComponent(0.88 * contrastBoost).cgColor
            )
            text.draw(at: point, withAttributes: haloAttrs)
            ctx.restoreGState()

            // Solid 8-direction outer ring + 4-direction inner ring in physical pixel points (zero hollowing, 100% solid black contour!)
            let outerR = (0.55 + 0.90 * contrastBoost) * s
            let diagR = outerR * 0.72
            let offsets: [(CGFloat, CGFloat)] = [
                (-outerR, 0), (outerR, 0), (0, -outerR), (0, outerR),
                (-diagR, -diagR), (diagR, -diagR), (-diagR, diagR), (diagR, diagR)
            ]
            for (dx, dy) in offsets {
                text.draw(at: CGPoint(x: point.x + dx, y: point.y + dy), withAttributes: haloAttrs)
            }
            if outerR > 1.05 * s {
                let innerR = outerR * 0.52
                for (dx, dy) in [(-innerR, 0), (innerR, 0), (0, -innerR), (0, innerR)] {
                    text.draw(at: CGPoint(x: point.x + dx, y: point.y + dy), withAttributes: haloAttrs)
                }
            }
        }
        text.draw(at: point, withAttributes: baseAttrs)
    }

    private static func drawCenteredText(
        in ctx: CGContext,
        _ text: String,
        rect: CGRect,
        font: UIFont,
        color: UIColor,
        contrastBoost: CGFloat = 0.0,
        scale s: CGFloat = 1.0
    ) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let str = text as NSString
        let sz = str.size(withAttributes: attrs)
        let pt = CGPoint(x: rect.midX - sz.width / 2.0, y: rect.midY - sz.height / 2.0)
        drawStrokedHUDLine(in: ctx, text: str, at: pt, baseAttrs: attrs, contrastBoost: contrastBoost, scale: s)
    }
}
#endif
