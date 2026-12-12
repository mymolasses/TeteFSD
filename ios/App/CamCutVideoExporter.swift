import Foundation
#if os(iOS)
import AVFoundation
import CoreImage
import CoreVideo
import Photos
import UIKit
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

enum CamCutExportError: Error, LocalizedError {
    case missingVideoTrack
    case exportCreationFailed
    case exportFailed(String)
    case photoPermissionDenied

    var errorDescription: String? {
        switch self {
        case .missingVideoTrack:
            return "所选视频中未检测到画面轨道"
        case .exportCreationFailed:
            return "无法初始化视频硬件编码器"
        case .exportFailed(let reason):
            return "视频导出失败：\(reason)"
        case .photoPermissionDenied:
            return "无系统相册写入权限，请在系统设置中允许访问照片"
        }
    }
}

struct CamCutSegmentSource {
    let url: URL
    let timelineStartSec: Double
    let durationSec: Double
}

struct CamCutSlotInput {
    let slot: DashcamLayoutSlot
    let angle: DashcamCameraAngle
    let segments: [CamCutSegmentSource]
    let liveAsset: AVAsset?

    init(
        slot: DashcamLayoutSlot,
        angle: DashcamCameraAngle,
        segments: [CamCutSegmentSource],
        liveAsset: AVAsset? = nil
    ) {
        self.slot = slot
        self.angle = angle
        self.segments = segments
        self.liveAsset = liveAsset
    }

    init(
        slot: DashcamLayoutSlot,
        angle: DashcamCameraAngle,
        url: URL,
        durationSec: Double = 60.0,
        liveAsset: AVAsset? = nil
    ) {
        self.slot = slot
        self.angle = angle
        self.segments = [CamCutSegmentSource(url: url, timelineStartSec: 0.0, durationSec: durationSec)]
        self.liveAsset = liveAsset
    }
}

struct CamCutTrackBinding {
    let slot: DashcamLayoutSlot
    let angle: DashcamCameraAngle
    let trackID: CMPersistentTrackID
    let preferredTransform: CGAffineTransform
}

final class CamCutCompositionInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    var timeRange: CMTimeRange
    var enablePostProcessing: Bool = true
    var containsTweening: Bool = true
    var requiredSourceTrackIDs: [NSValue]?
    var passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid

    let bindings: [CamCutTrackBinding]
    let layout: DashcamMultiCamLayout
    let aspectMode: DashcamAspectMode
    let topHeaderHeight: CGFloat
    let videoStageHeight: CGFloat
    let statusBarFooterHeight: CGFloat
    let bottomChartHeight: CGFloat
    let trimStartOffsetSec: Double
    let trimEndSec: Double
    let seiFrames: [DashcamSEIFrame]
    let statusBarPosition: DashcamStatusBarPosition
    let statusBarOpacity: Double
    let showTrajectory: Bool
    let trajectoryStyle: DashcamTrajectoryStyle
    let showAccelDecelChevrons: Bool
    let showTimeSeriesChart: Bool
    let chartMetrics: [DashcamChartMetric]
    let chartPlacement: DashcamChartPlacement
    let bottomChartMode: DashcamBottomChartMode
    let showRecordingTimestamp: Bool
    let segmentTimelines: [DashcamSEIParser.StitchedSegmentTimeline]
    let fallbackClipDate: Date?
    let watermarkText: String?
    let watermarkPosition: DashcamWatermarkPosition
    let watermarkStyle: DashcamWatermarkStyle

    init(
        timeRange: CMTimeRange,
        bindings: [CamCutTrackBinding],
        layout: DashcamMultiCamLayout,
        aspectMode: DashcamAspectMode,
        topHeaderHeight: CGFloat = 0,
        videoStageHeight: CGFloat,
        statusBarFooterHeight: CGFloat,
        bottomChartHeight: CGFloat,
        trimStartOffsetSec: Double,
        trimEndSec: Double,
        seiFrames: [DashcamSEIFrame],
        statusBarPosition: DashcamStatusBarPosition,
        statusBarOpacity: Double,
        showTrajectory: Bool,
        trajectoryStyle: DashcamTrajectoryStyle,
        showAccelDecelChevrons: Bool = true,
        showTimeSeriesChart: Bool,
        chartMetrics: [DashcamChartMetric],
        chartPlacement: DashcamChartPlacement,
        bottomChartMode: DashcamBottomChartMode,
        showRecordingTimestamp: Bool = false,
        segmentTimelines: [DashcamSEIParser.StitchedSegmentTimeline] = [],
        fallbackClipDate: Date? = nil,
        watermarkText: String?,
        watermarkPosition: DashcamWatermarkPosition,
        watermarkStyle: DashcamWatermarkStyle = .frostedCapsule
    ) {
        self.timeRange = timeRange
        self.bindings = bindings
        self.layout = layout
        self.aspectMode = aspectMode
        self.topHeaderHeight = topHeaderHeight
        self.videoStageHeight = videoStageHeight
        self.statusBarFooterHeight = statusBarFooterHeight
        self.bottomChartHeight = bottomChartHeight
        self.trimStartOffsetSec = trimStartOffsetSec
        self.trimEndSec = trimEndSec
        self.seiFrames = seiFrames
        self.statusBarPosition = statusBarPosition
        self.statusBarOpacity = statusBarOpacity
        self.showTrajectory = showTrajectory
        self.trajectoryStyle = trajectoryStyle
        self.showAccelDecelChevrons = showAccelDecelChevrons
        self.showTimeSeriesChart = showTimeSeriesChart
        self.chartMetrics = chartMetrics
        self.chartPlacement = chartPlacement
        self.bottomChartMode = bottomChartMode
        self.showRecordingTimestamp = showRecordingTimestamp
        self.segmentTimelines = segmentTimelines
        self.fallbackClipDate = fallbackClipDate
        self.watermarkText = watermarkText
        self.watermarkPosition = watermarkPosition
        self.watermarkStyle = watermarkStyle
        self.requiredSourceTrackIDs = bindings.map { NSNumber(value: $0.trackID) }
        super.init()
    }
}

final class CamCutVideoCompositor: NSObject, AVVideoCompositing {
    private let renderQueue = DispatchQueue(label: "com.mymolasses.tetefsd.camcut.compositor", qos: .userInitiated)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var renderContext: AVVideoCompositionRenderContext?
    private var isCancelled = false

    var sourcePixelBufferAttributes: [String: Any]? {
        [
            kCVPixelBufferPixelFormatTypeKey as String: [
                kCVPixelFormatType_32BGRA,
                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            ]
        ]
    }

    var requiredPixelBufferAttributesForRenderContext: [String: Any] {
        [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
        renderQueue.sync {
            self.renderContext = newRenderContext
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        renderQueue.sync {
            isCancelled = true
        }
        renderQueue.async {
            self.isCancelled = false
        }
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        renderQueue.async {
            autoreleasepool {
                if self.isCancelled {
                    request.finishCancelledRequest()
                    return
                }
                guard let instruction = request.videoCompositionInstruction as? CamCutCompositionInstruction,
                      !instruction.bindings.isEmpty,
                      let dstBuffer = request.renderContext.newPixelBuffer() else {
                    request.finish(with: CamCutExportError.missingVideoTrack)
                    return
                }

                let totalSize = request.renderContext.size
                let topHeaderRect = CGRect(x: 0, y: 0, width: totalSize.width, height: instruction.topHeaderHeight)
                let videoStageRect = CGRect(
                    x: 0,
                    y: instruction.topHeaderHeight,
                    width: totalSize.width,
                    height: instruction.videoStageHeight
                )

                // 1. Composite base (non-PiP) camera tiles in hardware CIImage space (bottom-left origin)
                // Because stageAspectRatio preserves every camera tile's exact native aspect ratio, single camera uses aspectFit (0% crop)
                // and multi-camera uses aspectFill only to avoid 1px rounding seams while still matching exact native aspect ratio!
                var composedCI = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: totalSize))
                let baseBindingCount = instruction.bindings.filter { !$0.slot.isOverlayPiP }.count
                let useAspectFillForBase = baseBindingCount > 1

                for binding in instruction.bindings where !binding.slot.isOverlayPiP {
                    guard let srcBuf = request.sourceFrame(byTrackID: binding.trackID) else { continue }
                    let topLeftSlotRect = CamCutHUDRenderer.resolveSlotRect(
                        for: binding.slot,
                        in: videoStageRect,
                        avoiding: instruction.statusBarPosition
                    )
                    // Convert top-left rect -> bottom-left CIImage rect
                    let ciSlotRect = CGRect(
                        x: topLeftSlotRect.minX,
                        y: totalSize.height - topLeftSlotRect.maxY,
                        width: topLeftSlotRect.width,
                        height: topLeftSlotRect.height
                    )
                    let tileCI = Self.placedCIImage(
                        from: srcBuf,
                        preferredTransform: binding.preferredTransform,
                        into: ciSlotRect,
                        aspectFill: useAspectFillForBase
                    )
                    composedCI = tileCI.composited(over: composedCI)
                }

                self.ciContext.render(composedCI, to: dstBuffer)

                // Pre-extract CGImages for any floating overlay PiP slots
                var pipImages: [(rect: CGRect, cgImage: CGImage)] = []
                for binding in instruction.bindings where binding.slot.isOverlayPiP {
                    guard let pipBuf = request.sourceFrame(byTrackID: binding.trackID) else { continue }
                    let oriented = Self.orientedCIImage(from: pipBuf, preferredTransform: binding.preferredTransform)
                    if oriented.extent.width > 0, oriented.extent.height > 0,
                       let cg = self.ciContext.createCGImage(oriented, from: oriented.extent) {
                        let rect = CamCutHUDRenderer.resolveSlotRect(
                            for: binding.slot,
                            in: videoStageRect,
                            avoiding: instruction.statusBarPosition
                        )
                        pipImages.append((rect, cg))
                    }
                }

                CVPixelBufferLockBaseAddress(dstBuffer, [])
                defer { CVPixelBufferUnlockBaseAddress(dstBuffer, []) }

                let width = CVPixelBufferGetWidth(dstBuffer)
                let height = CVPixelBufferGetHeight(dstBuffer)
                let bytesPerRow = CVPixelBufferGetBytesPerRow(dstBuffer)
                let colorSpace = CGColorSpaceCreateDeviceRGB()
                let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

                if let baseAddr = CVPixelBufferGetBaseAddress(dstBuffer),
                   let cgCtx = CGContext(
                       data: baseAddr,
                       width: width,
                       height: height,
                       bitsPerComponent: 8,
                       bytesPerRow: bytesPerRow,
                       space: colorSpace,
                       bitmapInfo: bitmapInfo
                   ) {
                    cgCtx.translateBy(x: 0, y: CGFloat(height))
                    cgCtx.scaleBy(x: 1.0, y: -1.0)

                    UIGraphicsPushContext(cgCtx)
                    let s = max(0.35, totalSize.width / 460.0)

                    // 2. Draw floating rounded PiP camera windows
                    for pip in pipImages {
                        let clipPath = UIBezierPath(roundedRect: pip.rect, cornerRadius: 10.0 * s)
                        cgCtx.saveGState()
                        cgCtx.setShadow(offset: CGSize(width: 0, height: 3 * s), blur: 10 * s, color: UIColor.black.withAlphaComponent(0.38).cgColor)
                        UIColor.black.setFill()
                        clipPath.fill()
                        cgCtx.setShadow(offset: .zero, blur: 0, color: nil)
                        clipPath.addClip()
                        Self.drawAspectFilled(UIImage(cgImage: pip.cgImage), in: pip.rect)
                        cgCtx.restoreGState()

                        UIColor(white: 1.0, alpha: 0.25).setStroke()
                        clipPath.lineWidth = 1.2 * s
                        clipPath.stroke()
                    }

                    // 3. Look up frame-accurate SEI & live recording timestamp FIRST so R -> D gear switches route trajectory dynamically!
                    let originalTimeSec = instruction.trimStartOffsetSec + CMTimeGetSeconds(request.compositionTime)
                    let seiFrame = DashcamSEIParser.nearestFrame(in: instruction.seiFrames, at: originalTimeSec)

                    var badges: [CamCutSlotBadgeInfo] = []
                    for binding in instruction.bindings {
                        let rect = CamCutHUDRenderer.resolveSlotRect(
                            for: binding.slot,
                            in: videoStageRect,
                            avoiding: instruction.statusBarPosition
                        )
                        badges.append(CamCutSlotBadgeInfo(rect: rect, title: binding.angle.title, isOverlayPiP: binding.slot.isOverlayPiP))
                    }

                    let orderedSlots = instruction.bindings.map(\.slot)
                    var slotAnglesByIdx = [DashcamCameraAngle](
                        repeating: .front,
                        count: (orderedSlots.map(\.index).max() ?? 0) + 1
                    )
                    for binding in instruction.bindings where binding.slot.index < slotAnglesByIdx.count {
                        slotAnglesByIdx[binding.slot.index] = binding.angle
                    }
                    let trajTarget = CamCutHUDRenderer.resolveTrajectoryTarget(
                        gear: seiFrame?.gear ?? .drive,
                        slots: orderedSlots,
                        slotAngles: slotAnglesByIdx,
                        in: videoStageRect,
                        avoiding: instruction.statusBarPosition
                    )

                    let liveRecordingTimeText: String? = {
                        guard instruction.showRecordingTimestamp,
                              let liveDate = DashcamSEIParser.resolveLiveRecordingDate(
                                  at: originalTimeSec,
                                  timelines: instruction.segmentTimelines,
                                  fallbackClipDate: instruction.fallbackClipDate
                              ) else {
                            return nil
                        }
                        return TeslaFirmwareFSDMapper.formatRecordingTimestamp(liveDate)
                    }()

                    let chartSlices: [DashcamTimeSeriesSlice] = instruction.showTimeSeriesChart
                        ? DashcamTimeSeriesSampler.sampleMultiple(
                            frames: instruction.seiFrames,
                            trimStart: instruction.trimStartOffsetSec,
                            trimEnd: instruction.trimEndSec,
                            currentTime: originalTimeSec,
                            metrics: instruction.chartMetrics
                        )
                        : []

                    let barFooterRect = CGRect(
                        x: 0,
                        y: instruction.topHeaderHeight + instruction.videoStageHeight,
                        width: totalSize.width,
                        height: instruction.statusBarFooterHeight
                    )
                    let bottomChartRect = CGRect(
                        x: 0,
                        y: instruction.topHeaderHeight + instruction.videoStageHeight + instruction.statusBarFooterHeight,
                        width: totalSize.width,
                        height: instruction.bottomChartHeight
                    )

                    CamCutHUDRenderer.drawOverlays(
                        in: cgCtx,
                        totalCanvasSize: totalSize,
                        topHeaderRect: topHeaderRect,
                        videoStageRect: videoStageRect,
                        statusBarFooterRect: barFooterRect,
                        bottomChartRect: bottomChartRect,
                        trajectoryTargetRect: trajTarget?.rect,
                        trajectoryIsOverlayPiP: trajTarget?.isOverlayPiP ?? false,
                        slotBadges: badges,
                        frame: seiFrame,
                        position: instruction.statusBarPosition,
                        barOpacity: instruction.statusBarOpacity,
                        showTrajectory: instruction.showTrajectory,
                        trajectoryStyle: instruction.trajectoryStyle,
                        showAccelDecelChevrons: instruction.showAccelDecelChevrons,
                        timeSeriesSlices: chartSlices,
                        chartPlacement: instruction.chartPlacement,
                        bottomChartMode: instruction.bottomChartMode,
                        layout: instruction.layout,
                        recordingTimestampText: liveRecordingTimeText,
                        watermarkText: instruction.watermarkText,
                        watermarkPosition: instruction.watermarkPosition,
                        watermarkStyle: instruction.watermarkStyle
                    )
                    UIGraphicsPopContext()
                }

                request.finish(withComposedVideoFrame: dstBuffer)
            }
        }
    }

    static func orientedCIImage(from buffer: CVPixelBuffer, preferredTransform t: CGAffineTransform) -> CIImage {
        let base = CIImage(cvPixelBuffer: buffer)
        let angle = atan2(t.b, t.a)
        if abs(angle - (.pi / 2)) < 0.1 {
            return base.oriented(.right)
        } else if abs(angle + (.pi / 2)) < 0.1 {
            return base.oriented(.left)
        } else if abs(abs(angle) - .pi) < 0.1 {
            return base.oriented(.down)
        }
        return base
    }

    private static func placedCIImage(
        from buffer: CVPixelBuffer,
        preferredTransform: CGAffineTransform,
        into dstRect: CGRect,
        aspectFill: Bool
    ) -> CIImage {
        let oriented = orientedCIImage(from: buffer, preferredTransform: preferredTransform)
        let ext = oriented.extent
        guard ext.width > 0, ext.height > 0, dstRect.width > 0, dstRect.height > 0 else { return oriented }
        let scale = aspectFill
            ? max(dstRect.width / ext.width, dstRect.height / ext.height)
            : min(dstRect.width / ext.width, dstRect.height / ext.height)
        let scaled = oriented
            .transformed(by: CGAffineTransform(translationX: -ext.origin.x, y: -ext.origin.y))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let dx = dstRect.minX + (dstRect.width - ext.width * scale) / 2.0
        let dy = dstRect.minY + (dstRect.height - ext.height * scale) / 2.0
        return scaled
            .transformed(by: CGAffineTransform(translationX: dx, y: dy))
            .cropped(to: dstRect)
    }

    private static func drawAspectFilled(_ image: UIImage, in targetRect: CGRect) {
        let imgSz = image.size
        guard imgSz.width > 0, imgSz.height > 0 else {
            image.draw(in: targetRect)
            return
        }
        let scale = max(targetRect.width / imgSz.width, targetRect.height / imgSz.height)
        let drawW = imgSz.width * scale
        let drawH = imgSz.height * scale
        let drawRect = CGRect(
            x: targetRect.midX - drawW / 2.0,
            y: targetRect.midY - drawH / 2.0,
            width: drawW,
            height: drawH
        )
        image.draw(in: drawRect)
    }
}

enum CamCutVideoExporter {
    private static func loadFirstVideoTrack(from asset: AVAsset) async -> AVAssetTrack? {
        if let vTrack = (try? await asset.loadTracks(withMediaType: .video))?.first {
            return vTrack
        }
        if let visTrack = (try? await asset.loadTracks(withMediaCharacteristic: .visual))?.first {
            return visTrack
        }
        return nil
    }

    /// Ensures external USB / DocumentPicker files are locally readable inside the app sandbox for out-of-process `mediaserverd` export, skipping copies for app-bundle & sandbox files and staging ONLY overlapping segments.
    private static func resolveReadableURLAssetAndVideoTrack(
        srcURL: URL,
        fallbackLiveAsset: AVAsset? = nil,
        slotIndex: Int = 0,
        stagingDir: URL,
        stagedBySourcePath: inout [String: URL]
    ) async -> (asset: AVAsset, videoTrack: AVAssetTrack, cacheKey: String)? {
        let fm = FileManager.default
        let homePath = NSHomeDirectory()
        let bundlePath = Bundle.main.bundlePath
        let srcPath = srcURL.standardizedFileURL.path

        var workingURL: URL = srcURL
        if let alreadyStaged = stagedBySourcePath[srcPath], fm.fileExists(atPath: alreadyStaged.path) {
            workingURL = alreadyStaged
        } else {
            let didScope = srcURL.startAccessingSecurityScopedResource()
            defer {
                if didScope { srcURL.stopAccessingSecurityScopedResource() }
            }

            let isInsideSandboxOrBundle = (srcPath.hasPrefix(homePath) || srcPath.hasPrefix(bundlePath)) && !srcPath.contains("-Inbox/")
            if fm.fileExists(atPath: srcPath) {
                if !isInsideSandboxOrBundle {
                    try? fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
                    let ext = srcURL.pathExtension.isEmpty ? "mp4" : srcURL.pathExtension
                    let stagedURL = stagingDir.appendingPathComponent("slot_\(stagedBySourcePath.count)_\(UUID().uuidString.prefix(6)).\(ext)")
                    if (try? fm.copyItem(at: srcURL, to: stagedURL)) != nil {
                        stagedBySourcePath[srcPath] = stagedURL
                        workingURL = stagedURL
                    }
                }
            }
        }

        if fm.fileExists(atPath: workingURL.path) {
            let urlAsset = AVURLAsset(url: workingURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            if let track = await loadFirstVideoTrack(from: urlAsset) {
                return (urlAsset, track, workingURL.standardizedFileURL.path)
            }
        }

        if let live = fallbackLiveAsset, let track = await loadFirstVideoTrack(from: live) {
            let key = (live as? AVURLAsset)?.url.standardizedFileURL.path ?? "live_slot_\(slotIndex)"
            return (live, track, key)
        }

        return nil
    }

    static func exportCompositedVideo(
        slotInputs: [CamCutSlotInput],
        layout: DashcamMultiCamLayout,
        aspectMode: DashcamAspectMode = .autoMobile,
        exportSpec: DashcamExportFormatSpec = DashcamExportFormatSpec(),
        trimStart: Double,
        trimEnd: Double,
        seiFrames: [DashcamSEIFrame],
        statusBarPosition: DashcamStatusBarPosition,
        statusBarOpacity: Double,
        showTrajectory: Bool,
        trajectoryStyle: DashcamTrajectoryStyle,
        showAccelDecelChevrons: Bool = true,
        showTimeSeriesChart: Bool,
        chartMetrics: [DashcamChartMetric],
        chartPlacement: DashcamChartPlacement,
        bottomChartMode: DashcamBottomChartMode,
        showRecordingTimestamp: Bool = false,
        segmentTimelines: [DashcamSEIParser.StitchedSegmentTimeline] = [],
        fallbackClipDate: Date? = nil,
        watermarkText: String? = nil,
        watermarkPosition: DashcamWatermarkPosition = .statusBarIntegrated,
        watermarkStyle: DashcamWatermarkStyle = .frostedCapsule,
        onProgress: @Sendable @escaping (Double) -> Void
    ) async throws -> URL {
        guard let primaryInput = slotInputs.first, !primaryInput.segments.isEmpty else {
            throw CamCutExportError.missingVideoTrack
        }

        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TeteFSD_ExportStage_\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: stagingDir)
        }
        var stagedBySourcePath: [String: URL] = [:]

        // Compute total stitched timeline duration
        let declaredTotalSec: Double = primaryInput.segments.map { $0.timelineStartSec + $0.durationSec }.max() ?? 0.0
        var totalSec = max(0.2, declaredTotalSec > 0.1 ? declaredTotalSec : max(trimEnd, 1.0))

        // If single segment with placeholder duration, probe actual track duration
        if primaryInput.segments.count == 1, let firstSeg = primaryInput.segments.first {
            if let probed = await resolveReadableURLAssetAndVideoTrack(
                srcURL: firstSeg.url,
                fallbackLiveAsset: primaryInput.liveAsset,
                slotIndex: primaryInput.slot.index,
                stagingDir: stagingDir,
                stagedBySourcePath: &stagedBySourcePath
            ) {
                let assetDur = (try? await probed.asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
                if assetDur.isFinite && assetDur > 0.1 {
                    totalSec = assetDur
                }
            }
        }

        let safeStart = max(0.0, min(trimStart, max(0.0, totalSec - 0.15)))
        let safeEnd = max(safeStart + 0.1, min(max(trimEnd, safeStart + 0.1), totalSec))

        let composition = AVMutableComposition()
        var bindings: [CamCutTrackBinding] = []
        var sharedCompositionTracks: [String: (trackID: CMPersistentTrackID, transform: CGAffineTransform)] = [:]
        var referenceVideoTrack: AVAssetTrack?
        var primaryAudioSegments: [(asset: AVAsset, localRange: CMTimeRange)] = []

        for (slotOrd, input) in slotInputs.enumerated() {
            let slotCacheKey = input.segments
                .map { "\($0.url.standardizedFileURL.path)@\($0.timelineStartSec)" }
                .joined(separator: "|")

            if let existing = sharedCompositionTracks[slotCacheKey] {
                bindings.append(
                    CamCutTrackBinding(
                        slot: input.slot,
                        angle: input.angle,
                        trackID: existing.trackID,
                        preferredTransform: existing.transform
                    )
                )
                continue
            }

            guard let compTrack = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
                continue
            }

            var insertCursor: CMTime = .zero
            var firstTransform: CGAffineTransform?
            var insertedAnySlice = false

            for seg in input.segments {
                let segStart = seg.timelineStartSec
                let segEnd = (input.segments.count == 1) ? max(segStart + seg.durationSec, totalSec) : (segStart + seg.durationSec)
                let ovStart = max(safeStart, segStart)
                let ovEnd = min(safeEnd, segEnd)
                guard ovEnd > ovStart + 0.02 else { continue }

                guard let resolved = await resolveReadableURLAssetAndVideoTrack(
                    srcURL: seg.url,
                    fallbackLiveAsset: (input.segments.count == 1) ? input.liveAsset : nil,
                    slotIndex: input.slot.index,
                    stagingDir: stagingDir,
                    stagedBySourcePath: &stagedBySourcePath
                ) else {
                    continue
                }

                let asset = resolved.asset
                let srcTrack = resolved.videoTrack
                if referenceVideoTrack == nil {
                    referenceVideoTrack = srcTrack
                }

                let assetDurSec = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? seg.durationSec
                let actualDur = (assetDurSec.isFinite && assetDurSec > 0.05) ? assetDurSec : seg.durationSec
                let localStart = min(max(0.0, ovStart - segStart), max(0.0, actualDur - 0.05))
                let maxLocalDur = max(0.0, actualDur - localStart)
                let sliceDur = min(ovEnd - ovStart, maxLocalDur)
                guard sliceDur > 0.02 else { continue }

                let localRange = CMTimeRange(
                    start: CMTime(seconds: localStart, preferredTimescale: 600),
                    duration: CMTime(seconds: sliceDur, preferredTimescale: 600)
                )

                if (try? compTrack.insertTimeRange(localRange, of: srcTrack, at: insertCursor)) != nil {
                    if firstTransform == nil {
                        firstTransform = (try? await srcTrack.load(.preferredTransform)) ?? .identity
                    }
                    insertCursor = CMTimeAdd(insertCursor, localRange.duration)
                    insertedAnySlice = true
                    if slotOrd == 0 {
                        primaryAudioSegments.append((asset: asset, localRange: localRange))
                    }
                }
            }

            if insertedAnySlice {
                let tx = firstTransform ?? .identity
                sharedCompositionTracks[slotCacheKey] = (compTrack.trackID, tx)
                bindings.append(
                    CamCutTrackBinding(
                        slot: input.slot,
                        angle: input.angle,
                        trackID: compTrack.trackID,
                        preferredTransform: tx
                    )
                )
            } else {
                composition.removeTrack(compTrack)
            }
        }

        guard !bindings.isEmpty, let primarySrcTrack = referenceVideoTrack else {
            throw CamCutExportError.missingVideoTrack
        }

        // Insert matching audio slices if source videos carry audio (e.g. system album recordings)
        if !primaryAudioSegments.isEmpty,
           let compAudio = composition.addMutableTrack(
               withMediaType: .audio,
               preferredTrackID: kCMPersistentTrackID_Invalid
           ) {
            var audioCursor: CMTime = .zero
            var insertedAudio = false
            for item in primaryAudioSegments {
                if let srcAudio = (try? await item.asset.loadTracks(withMediaType: .audio))?.first,
                   (try? compAudio.insertTimeRange(item.localRange, of: srcAudio, at: audioCursor)) != nil {
                    insertedAudio = true
                }
                audioCursor = CMTimeAdd(audioCursor, item.localRange.duration)
            }
            if !insertedAudio {
                composition.removeTrack(compAudio)
            }
        }

        let naturalSize = try await primarySrcTrack.load(.naturalSize)
        let mainTransform = try await primarySrcTrack.load(.preferredTransform)
        let nominalFPS = try await primarySrcTrack.load(.nominalFrameRate)

        let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(mainTransform)
        let singleW = abs(transformedRect.width) > 10 ? abs(transformedRect.width) : 1448.0
        let singleH = abs(transformedRect.height) > 10 ? abs(transformedRect.height) : 938.0
        let singleAspect = Double(singleW / singleH)

        let stageAspect = layout.stageAspectRatio(singleCameraAspect: singleAspect)
        let maxEdge: Double = exportSpec.resolution.maxPixelEdge
        let desiredBaseW = (exportSpec.resolution == .qhd2k) ? max(1920.0, Double(singleW) * 1.5) : Double(singleW)
        let rawStageW: Double = min(maxEdge, max(min(1080.0, maxEdge), desiredBaseW))
        let rawStageH: Double = rawStageW / max(0.35, stageAspect)

        let cleanWM = watermarkText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasAnyMeta = showRecordingTimestamp || !cleanWM.isEmpty
        let hasOutsideTopMeta = watermarkPosition.isOutsideTop && hasAnyMeta
        let hasIntegratedMeta = !hasOutsideTopMeta
            && statusBarPosition.isOutsideVideo
            && watermarkPosition.isIntegratedInStatusBar
            && hasAnyMeta

        let bottomLaneCount = (showTimeSeriesChart && chartPlacement == .bottomDocked) ? chartMetrics.count : 0
        var canvasGeo = DashcamCanvasLayout.compute(
            videoWidth: Int(rawStageW.rounded()),
            videoHeight: Int(rawStageH.rounded()),
            position: statusBarPosition,
            bottomChartLaneCount: bottomLaneCount,
            bottomChartMode: bottomChartMode,
            layout: layout,
            aspectMode: aspectMode,
            hasIntegratedMetadataStrip: hasIntegratedMeta,
            hasOutsideTopHeader: hasOutsideTopMeta
        )
        // Constrain longest edge strictly to user-selected resolution (1280 / 1920 / 2560 px)
        let longestCanvasEdge = Double(max(canvasGeo.canvasWidth, canvasGeo.canvasHeight))
        if longestCanvasEdge > maxEdge {
            let fit = maxEdge / longestCanvasEdge
            canvasGeo = DashcamCanvasLayout.compute(
                videoWidth: Int((rawStageW * fit).rounded()),
                videoHeight: Int((rawStageH * fit).rounded()),
                position: statusBarPosition,
                bottomChartLaneCount: bottomLaneCount,
                bottomChartMode: bottomChartMode,
                layout: layout,
                aspectMode: aspectMode,
                hasIntegratedMetadataStrip: hasIntegratedMeta,
                hasOutsideTopHeader: hasOutsideTopMeta
            )
        }

        let fps = (nominalFPS >= 10 && nominalFPS <= 60) ? Int32(nominalFPS.rounded()) : 36
        let instruction = CamCutCompositionInstruction(
            timeRange: CMTimeRange(start: .zero, duration: composition.duration),
            bindings: bindings,
            layout: layout,
            aspectMode: aspectMode,
            topHeaderHeight: CGFloat(canvasGeo.topHeaderHeight),
            videoStageHeight: CGFloat(canvasGeo.videoHeight),
            statusBarFooterHeight: CGFloat(canvasGeo.statusBarHeight),
            bottomChartHeight: CGFloat(canvasGeo.bottomChartHeight),
            trimStartOffsetSec: safeStart,
            trimEndSec: safeEnd,
            seiFrames: seiFrames,
            statusBarPosition: statusBarPosition,
            statusBarOpacity: statusBarOpacity,
            showTrajectory: showTrajectory,
            trajectoryStyle: trajectoryStyle,
            showAccelDecelChevrons: showAccelDecelChevrons,
            showTimeSeriesChart: showTimeSeriesChart,
            chartMetrics: chartMetrics,
            chartPlacement: chartPlacement,
            bottomChartMode: bottomChartMode,
            showRecordingTimestamp: showRecordingTimestamp,
            segmentTimelines: segmentTimelines,
            fallbackClipDate: fallbackClipDate,
            watermarkText: watermarkText,
            watermarkPosition: watermarkPosition,
            watermarkStyle: watermarkStyle
        )

        let videoComp = AVMutableVideoComposition()
        videoComp.customVideoCompositorClass = CamCutVideoCompositor.self
        videoComp.renderSize = CGSize(width: canvasGeo.canvasWidth, height: canvasGeo.canvasHeight)
        videoComp.frameDuration = CMTime(value: 1, timescale: fps)
        videoComp.instructions = [instruction]

        let compatiblePresets = AVAssetExportSession.exportPresets(compatibleWith: composition)
        let preferredPreset: String = {
            if exportSpec.codec == .hevc || (exportSpec.resolution == .qhd2k && max(canvasGeo.canvasWidth, canvasGeo.canvasHeight) > 1920) {
                if compatiblePresets.contains(AVAssetExportPresetHEVCHighestQuality) {
                    return AVAssetExportPresetHEVCHighestQuality
                }
            }
            return AVAssetExportPresetHighestQuality
        }()

        let session = AVAssetExportSession(asset: composition, presetName: preferredPreset)
            ?? AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)
        guard let session else {
            throw CamCutExportError.exportCreationFailed
        }

        let desiredFileType: AVFileType = (exportSpec.container == .mov) ? .mov : .mp4
        let chosenFileType: AVFileType
        let chosenExt: String
        if session.supportedFileTypes.contains(desiredFileType) {
            chosenFileType = desiredFileType
            chosenExt = exportSpec.container.fileExtension
        } else if session.supportedFileTypes.contains(.mp4) {
            chosenFileType = .mp4
            chosenExt = "mp4"
        } else {
            chosenFileType = session.supportedFileTypes.first ?? .mov
            chosenExt = "mov"
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("TeteFSD_CamCut_\(Int(Date().timeIntervalSince1970)).\(chosenExt)")
        try? FileManager.default.removeItem(at: outputURL)

        session.outputURL = outputURL
        session.outputFileType = chosenFileType
        session.videoComposition = videoComp
        session.shouldOptimizeForNetworkUse = true

        let progressTask = Task {
            while !Task.isCancelled {
                onProgress(Double(session.progress))
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        defer { progressTask.cancel() }

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously {
                cont.resume()
            }
        }

        switch session.status {
        case .completed:
            onProgress(1.0)
            return outputURL
        default:
            let msg = session.error?.localizedDescription ?? "状态码 \(session.status.rawValue)"
            throw CamCutExportError.exportFailed(msg)
        }
    }

    static func saveToPhotoLibrary(videoURL: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw CamCutExportError.photoPermissionDenied
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: videoURL)
        }
    }
}
#endif
