import SwiftUI
#if os(iOS)
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers
import UIKit
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

@MainActor
final class CamCutStudioViewModel: ObservableObject {
    @Published var usbEvents: [DashcamUSBEvent] = []
    @Published var selectedCategoryFilter: DashcamClipCategory? = nil
    @Published var selectedEventID: String?
    @Published var clipGroups: [DashcamEventClipGroup] = []
    @Published var selectedGroupID: String?
    @Published var isMultiSegmentMode: Bool = false
    @Published var isRangeSelectMode: Bool = false
    @Published var rangeAnchorSegmentID: String?
    @Published var selectedSegmentIDs: [String] = []
    @Published var segmentTimelines: [DashcamSEIParser.StitchedSegmentTimeline] = []
    @Published var multiCamLayout: DashcamMultiCamLayout = .single
    @Published var slotAngles: [DashcamCameraAngle] = [.front]

    @Published var seiFrames: [DashcamSEIFrame] = []
    @Published var eventMarkers: [DashcamEventMarker] = []
    @Published var isDemoMode: Bool = true
    @Published var isBuiltInRealSampleMode: Bool = false

    /// Built-in demo / sample clips are exclusively for real-time HUD & SEI preview (export disabled by design).
    var isBuiltInPreviewOnlySample: Bool {
        isDemoMode || isBuiltInRealSampleMode
    }
    @Published var isParsingSEI: Bool = false
    @Published var singleCameraAspectRatio: CGFloat = 1448.0 / 938.0

    @Published var durationSec: Double = 36.0
    @Published var currentTimeSec: Double = 19.6
    @Published var trimStartSec: Double = 0.0
    @Published var trimEndSec: Double = 36.0
    @Published var isPlaying: Bool = false

    @Published var isExporting: Bool = false
    @Published var exportProgress: Double = 0.0
    @Published var lastExportedURL: URL?
    @Published var activeClipDate: Date?
    @Published var activeClipSoftwareTag: String?

    // Up to 4 hardware-decoded synchronized AVPlayers (one per active layout slot)
    let slotPlayers: [AVPlayer] = [AVPlayer(), AVPlayer(), AVPlayer(), AVPlayer()]

    private var stitchedCompositionsByAngle: [DashcamCameraAngle: AVAsset] = [:]
    private var slotStatusObservers: [NSKeyValueObservation?] = [nil, nil, nil, nil]
    private var timeObserverToken: Any?
    private var endObserver: NSObjectProtocol?
    private var demoTimer: Timer?
    private var activeSecurityScopedURL: URL?
    private var parseTask: Task<Void, Never>?
    private var compositionLoadTask: Task<Void, Never>?
    private var folderScanTask: Task<Void, Never>?

    init() {
        loadBuiltInDemo()
    }

    var filteredUSBEvents: [DashcamUSBEvent] {
        guard let cat = selectedCategoryFilter else { return usbEvents }
        return usbEvents.filter { $0.category == cat }
    }

    var activeUSBEvent: DashcamUSBEvent? {
        if let id = selectedEventID, let found = usbEvents.first(where: { $0.id == id }) {
            return found
        }
        return filteredUSBEvents.first ?? usbEvents.first
    }

    func eventCount(for category: DashcamClipCategory) -> Int {
        usbEvents.filter { $0.category == category }.count
    }

    var activeGroup: DashcamEventClipGroup? {
        guard let id = selectedGroupID else { return clipGroups.first }
        return clipGroups.first(where: { $0.id == id }) ?? clipGroups.first
    }

    /// Chronologically ordered segments currently active in the timeline (1 segment in normal mode, unlimited segments in multi-stitch mode).
    var activeStitchedSegments: [DashcamEventClipGroup] {
        let matched = clipGroups
            .filter { selectedSegmentIDs.contains($0.id) }
            .sorted { $0.timestampKey < $1.timestampKey }
        if !matched.isEmpty {
            return matched
        }
        if let grp = activeGroup {
            return [grp]
        }
        return []
    }

    var previousAdjacentSegmentToStitch: DashcamEventClipGroup? {
        let current = activeStitchedSegments
        guard let firstSeg = current.first else { return nil }
        let chronological = clipGroups.sorted { $0.timestampKey < $1.timestampKey }
        guard let idx = chronological.firstIndex(where: { $0.id == firstSeg.id }),
              idx > 0 else {
            return nil
        }
        return chronological[idx - 1]
    }

    var nextAdjacentSegmentToStitch: DashcamEventClipGroup? {
        let current = activeStitchedSegments
        guard let lastSeg = current.last else { return nil }
        let chronological = clipGroups.sorted { $0.timestampKey < $1.timestampKey }
        guard let idx = chronological.firstIndex(where: { $0.id == lastSeg.id }),
              idx + 1 < chronological.count else {
            return nil
        }
        return chronological[idx + 1]
    }

    var segmentBoundaryMarkersSec: [Double] {
        guard segmentTimelines.count > 1 else { return [] }
        return Array(segmentTimelines.dropFirst().map(\.timelineStartSec))
    }

    func liveRecordingDate(at playbackTimeSec: Double) -> Date? {
        DashcamSEIParser.resolveLiveRecordingDate(
            at: playbackTimeSec,
            timelines: segmentTimelines,
            fallbackClipDate: activeClipDate
        )
    }

    var availableAnglesForPicker: [DashcamCameraAngle] {
        if isDemoMode {
            return DashcamCameraAngle.allCases
        }
        var unionSet = Set<DashcamCameraAngle>()
        for seg in activeStitchedSegments {
            for a in seg.availableAngles { unionSet.insert(a) }
        }
        let angles = DashcamCameraAngle.allCases.filter { unionSet.contains($0) }
        return angles.isEmpty ? [.front] : angles
    }

    var currentSEIFrame: DashcamSEIFrame? {
        DashcamSEIParser.nearestFrame(in: seiFrames, at: currentTimeSec)
    }

    func angle(forSlot index: Int) -> DashcamCameraAngle {
        if index < slotAngles.count {
            return slotAngles[index]
        }
        return .front
    }

    func videoURL(forSlot index: Int) -> URL? {
        guard !isDemoMode, let grp = activeStitchedSegments.first ?? activeGroup else { return nil }
        let chosen = angle(forSlot: index)
        return grp.cameraURLs[chosen] ?? grp.primaryURL
    }

    func slotSegmentSources(forSlot index: Int) -> [CamCutSegmentSource] {
        guard !isDemoMode else { return [] }
        let chosen = angle(forSlot: index)
        let segs = activeStitchedSegments
        guard !segs.isEmpty else { return [] }

        var sources: [CamCutSegmentSource] = []
        var fallbackCursor = 0.0
        for seg in segs {
            guard let url = seg.cameraURLs[chosen] ?? seg.primaryURL else { continue }
            if let tl = segmentTimelines.first(where: { $0.segmentID == seg.id }) {
                sources.append(
                    CamCutSegmentSource(
                        url: url,
                        timelineStartSec: tl.timelineStartSec,
                        durationSec: tl.durationSec
                    )
                )
                fallbackCursor = tl.timelineStartSec + tl.durationSec
            } else {
                let d = max(1.0, durationSec / Double(max(1, segs.count)))
                sources.append(
                    CamCutSegmentSource(
                        url: url,
                        timelineStartSec: fallbackCursor,
                        durationSec: d
                    )
                )
                fallbackCursor += d
            }
        }
        return sources
    }

    func loadBuiltInDemo() {
        parseTask?.cancel()
        compositionLoadTask?.cancel()
        folderScanTask?.cancel()
        stopPlayback()
        releaseSecurityScope()
        stitchedCompositionsByAngle = [:]

        // Check if real multi-cam FSD sample clips are bundled in Payload/TeteFSD.app/DemoClips/ (local & iCloud IPA)
        if let demoDir = Bundle.main.resourceURL?.appendingPathComponent("DemoClips", isDirectory: true),
           FileManager.default.fileExists(atPath: demoDir.path) {
            let scanned = Self.collectTeslaCamFiles(in: demoDir, maxDepth: 4)
            let realSampleEvents = DashcamSEIParser.scanTeslaCamUSB(
                urls: scanned.mp4s,
                eventJSONByFolder: scanned.eventJSONs
            )
            if let firstSample = realSampleEvents.first, !firstSample.segments.isEmpty {
                let daytimePreferred = realSampleEvents.first(where: { $0.id.contains("2026-11-21") })
                    ?? realSampleEvents.first(where: { $0.id.contains("2026-12-06") })
                    ?? firstSample
                isDemoMode = false
                isBuiltInRealSampleMode = true
                usbEvents = realSampleEvents
                selectedCategoryFilter = nil
                isMultiSegmentMode = false
                selectUSBEvent(daytimePreferred)
                return
            }
        }

        // Fallback procedural demo when built on public GitHub CI without personal road footage
        isDemoMode = true
        isBuiltInRealSampleMode = false
        isParsingSEI = false
        singleCameraAspectRatio = 1448.0 / 938.0
        usbEvents = []
        selectedCategoryFilter = nil
        selectedEventID = nil
        clipGroups = []
        selectedGroupID = nil
        isMultiSegmentMode = false
        isRangeSelectMode = false
        rangeAnchorSegmentID = nil
        selectedSegmentIDs = []
        multiCamLayout = .single
        slotAngles = multiCamLayout.defaultAssignments(availableAngles: DashcamCameraAngle.allCases)

        let demoStartDate = TeslaFirmwareFSDMapper.parseDashcamTimestamp("2026-12-12_20-35-27")
        let demo = DashcamSEIParser.demoFrames(durationSec: 36.0)
        seiFrames = demo
        eventMarkers = DashcamSEIParser.detectEvents(in: demo)
        durationSec = 36.0
        trimStartSec = 0.0
        trimEndSec = 36.0
        currentTimeSec = 19.6
        lastExportedURL = nil
        activeClipDate = demoStartDate
        segmentTimelines = [
            DashcamSEIParser.StitchedSegmentTimeline(
                segmentID: "demo",
                timelineStartSec: 0.0,
                durationSec: 36.0,
                clipStartDate: demoStartDate
            )
        ]
        activeClipSoftwareTag = nil
    }

    func selectLayout(_ newLayout: DashcamMultiCamLayout) {
        let savedTime = currentTimeSec
        let wasPlaying = isPlaying
        stopPlayback()
        multiCamLayout = newLayout
        slotAngles = newLayout.defaultAssignments(availableAngles: availableAnglesForPicker)
        configurePlayers()
        seek(to: savedTime)
        if wasPlaying { togglePlayPause() }
        ensureMissingStitchedCompositionsIfNeeded(savedTime: savedTime, resumePlaying: wasPlaying)
    }

    func setSlotAngle(_ angle: DashcamCameraAngle, forSlot slotIndex: Int) {
        guard slotIndex >= 0 && slotIndex < multiCamLayout.slots.count else { return }
        while slotAngles.count < multiCamLayout.slots.count {
            slotAngles.append(.front)
        }
        let savedTime = currentTimeSec
        let wasPlaying = isPlaying
        stopPlayback()
        slotAngles[slotIndex] = angle
        configurePlayers()
        seek(to: savedTime)
        if wasPlaying { togglePlayPause() }
        ensureMissingStitchedCompositionsIfNeeded(savedTime: savedTime, resumePlaying: wasPlaying)
    }

    private func ensureMissingStitchedCompositionsIfNeeded(savedTime: Double, resumePlaying: Bool) {
        guard !isDemoMode else { return }
        let segs = activeStitchedSegments
        guard segs.count >= 2 else { return }
        let timelines = segmentTimelines
        let activeAngles = Set(slotAngles.prefix(multiCamLayout.slots.count))
        let union = Set(availableAnglesForPicker)
        let missing = activeAngles.filter { union.contains($0) && stitchedCompositionsByAngle[$0] == nil }
        guard !missing.isEmpty else { return }

        let expectedSig = segs.map(\.id).joined(separator: "|")
        compositionLoadTask?.cancel()
        compositionLoadTask = Task {
            var newlyBuilt: [DashcamCameraAngle: AVAsset] = [:]
            for angle in missing {
                if Task.isCancelled { return }
                if let comp = await Self.buildSeamlessComposition(
                    for: angle,
                    segments: segs,
                    timelines: timelines
                ) {
                    newlyBuilt[angle] = comp
                }
            }
            let currentSig = self.activeStitchedSegments.map(\.id).joined(separator: "|")
            guard !Task.isCancelled, !newlyBuilt.isEmpty, currentSig == expectedSig else { return }
            let liveTime = self.isPlaying ? self.currentTimeSec : savedTime
            let shouldResume = self.isPlaying || resumePlaying
            self.stopPlayback()
            for (k, v) in newlyBuilt {
                self.stitchedCompositionsByAngle[k] = v
            }
            self.configurePlayers()
            self.seek(to: liveTime)
            if shouldResume {
                self.togglePlayPause()
            }
        }
    }

    func importUSBFolder(folderURL: URL, onToast: @escaping (String, Bool) -> Void) {
        parseTask?.cancel()
        compositionLoadTask?.cancel()
        folderScanTask?.cancel()
        stopPlayback()
        releaseSecurityScope()
        if folderURL.startAccessingSecurityScopedResource() {
            activeSecurityScopedURL = folderURL
        }
        isParsingSEI = true

        folderScanTask = Task {
            let events = await Task.detached(priority: .userInitiated) {
                let scanned = Self.collectTeslaCamFiles(in: folderURL, maxDepth: 6)
                return DashcamSEIParser.scanTeslaCamUSB(
                    urls: scanned.mp4s,
                    eventJSONByFolder: scanned.eventJSONs
                )
            }.value
            guard !Task.isCancelled else { return }

            guard let firstEvent = events.first, !firstEvent.segments.isEmpty else {
                self.isParsingSEI = false
                self.releaseSecurityScope()
                onToast("该目录下未找到特斯拉行车记录仪 .mp4 视频", true)
                return
            }

            self.isDemoMode = false
            self.isBuiltInRealSampleMode = false
            self.usbEvents = events
            self.selectedCategoryFilter = nil

            let savedCnt = events.filter { $0.category == .saved }.count
            let sentryCnt = events.filter { $0.category == .sentry }.count
            let recentCnt = events.filter { $0.category == .recent }.count
            var summaryParts: [String] = []
            if savedCnt > 0 { summaryParts.append("保存 \(savedCnt)") }
            if sentryCnt > 0 { summaryParts.append("哨兵 \(sentryCnt)") }
            if recentCnt > 0 { summaryParts.append("最近 \(recentCnt)") }
            let summaryToast = summaryParts.isEmpty
                ? "已识别 \(events.count) 条行车记录"
                : "已识别 \(events.count) 条记录（\(summaryParts.joined(separator: " · "))）"

            self.selectUSBEvent(firstEvent, customSummaryToast: summaryToast, onToast: onToast)
        }
    }

    func setCategoryFilter(_ category: DashcamClipCategory?, onToast: ((String, Bool) -> Void)? = nil) {
        selectedCategoryFilter = category
        let matching = filteredUSBEvents
        guard let first = matching.first else { return }
        if activeUSBEvent?.category != category && category != nil {
            selectUSBEvent(first, onToast: onToast)
        }
    }

    func selectUSBEvent(
        _ event: DashcamUSBEvent,
        customSummaryToast: String? = nil,
        onToast: ((String, Bool) -> Void)? = nil
    ) {
        selectedEventID = event.id
        clipGroups = event.segments
        isMultiSegmentMode = false
        isRangeSelectMode = event.segments.count > 6
        rangeAnchorSegmentID = nil
        guard let targetSeg = event.defaultSegment ?? event.segments.last else { return }

        // If this event's metadata indicates R->D reverse demo or multi-segment demo, set helpful initial layout/stitching!
        let subtitleHint = event.subtitle
        if subtitleHint.contains("R→D") || subtitleHint.contains("倒车") {
            if targetSeg.cameraURLs[.back] != nil {
                multiCamLayout = .pipTopRight
            }
        } else if targetSeg.availableAngles.count >= 3 && multiCamLayout == .single {
            multiCamLayout = .tripleBlindSpot
        }

        if isBuiltInRealSampleMode && event.segments.count >= 2 && subtitleHint.contains("拼接") {
            isMultiSegmentMode = true
            selectedGroupID = event.segments[0].id
            selectedSegmentIDs = event.segments.map(\.id)
            loadActiveStitchedSegments { msg, isErr in
                onToast?(customSummaryToast ?? msg, isErr)
            }
            return
        }

        selectClipGroup(targetSeg) { msg, isErr in
            if let summary = customSummaryToast, !isErr {
                onToast?(summary, false)
            } else {
                onToast?(msg, isErr)
            }
        }
    }

    func importPickedVideos(fileURLs: [URL], isSecurityScoped: Bool, onToast: @escaping (String, Bool) -> Void) {
        guard !fileURLs.isEmpty else { return }
        if fileURLs.count == 1, let single = fileURLs.first {
            importSingleVideo(fileURL: single, isSecurityScoped: isSecurityScoped, onToast: onToast)
            return
        }

        parseTask?.cancel()
        compositionLoadTask?.cancel()
        folderScanTask?.cancel()
        stopPlayback()
        releaseSecurityScope()
        if isSecurityScoped, let first = fileURLs.first, first.startAccessingSecurityScopedResource() {
            activeSecurityScopedURL = first
        }

        // Group picked multi-files by timestamp prefix and sort chronologically (oldest -> newest) for seamless multi-minute stitching!
        let groups = DashcamSEIParser.groupDirectoryClips(urls: fileURLs).sorted { $0.timestampKey < $1.timestampKey }
        guard let first = groups.first else {
            releaseSecurityScope()
            onToast("未能识别所选视频文件", true)
            return
        }

        isDemoMode = false
        isBuiltInRealSampleMode = false
        usbEvents = []
        selectedCategoryFilter = nil
        selectedEventID = nil
        clipGroups = groups
        selectedGroupID = first.id

        let maxAngles = groups.map { $0.availableAngles.count }.max() ?? 1
        if maxAngles >= 3 {
            multiCamLayout = .tripleBlindSpot
        } else if maxAngles == 2 {
            multiCamLayout = .pipTopRight
        } else {
            multiCamLayout = .single
        }

        if groups.count >= 2 {
            isMultiSegmentMode = true
            isRangeSelectMode = groups.count > 6
            rangeAnchorSegmentID = nil
            selectedSegmentIDs = groups.map(\.id)
            loadActiveStitchedSegments(onToast: onToast)
        } else {
            isMultiSegmentMode = false
            isRangeSelectMode = false
            rangeAnchorSegmentID = nil
            selectClipGroup(first, onToast: onToast)
        }
    }

    func importSingleVideo(fileURL: URL, isSecurityScoped: Bool, onToast: @escaping (String, Bool) -> Void) {
        parseTask?.cancel()
        compositionLoadTask?.cancel()
        folderScanTask?.cancel()
        stopPlayback()
        releaseSecurityScope()
        if isSecurityScoped && fileURL.startAccessingSecurityScopedResource() {
            activeSecurityScopedURL = fileURL
        }

        let groups = DashcamSEIParser.groupDirectoryClips(urls: [fileURL])
        guard let first = groups.first else {
            releaseSecurityScope()
            onToast("未能识别该视频文件", true)
            return
        }
        isDemoMode = false
        isBuiltInRealSampleMode = false
        usbEvents = []
        selectedCategoryFilter = nil
        selectedEventID = nil
        clipGroups = [first]
        isMultiSegmentMode = false
        multiCamLayout = .single
        selectClipGroup(first, onToast: onToast)
    }

    func toggleMultiSegmentMode(onToast: ((String, Bool) -> Void)? = nil) {
        isMultiSegmentMode.toggle()
        if !isMultiSegmentMode {
            rangeAnchorSegmentID = nil
            // Collapse back to the first/current segment cleanly
            if let primary = activeStitchedSegments.first ?? activeGroup {
                selectClipGroup(primary, onToast: onToast)
            }
        } else if let cur = activeGroup {
            selectedSegmentIDs = [cur.id]
            isRangeSelectMode = clipGroups.count > 6
            rangeAnchorSegmentID = isRangeSelectMode ? cur.id : nil
            let hint = isRangeSelectMode
                ? "已开启区间连选：当前段已设为起点，点击任意终点分段即可一键连选中间全部片段"
                : "已开启多段拼接：点击多个 1 分钟分段即可无上限连成一条时间轴剪辑"
            onToast?(hint, false)
        }
    }

    func setRangeSelectSubMode(_ enabled: Bool) {
        isRangeSelectMode = enabled
        if enabled {
            if activeStitchedSegments.count == 1, let only = activeStitchedSegments.first {
                rangeAnchorSegmentID = only.id
            } else {
                rangeAnchorSegmentID = nil
            }
        } else {
            rangeAnchorSegmentID = nil
        }
    }

    func stitchNextAdjacentSegment(onToast: ((String, Bool) -> Void)? = nil) {
        guard let nextSeg = nextAdjacentSegmentToStitch else { return }
        var ids = activeStitchedSegments.map(\.id)
        if !ids.contains(nextSeg.id) {
            ids.append(nextSeg.id)
        }
        isMultiSegmentMode = true
        rangeAnchorSegmentID = nil
        selectedSegmentIDs = ids
        loadActiveStitchedSegments(onToast: onToast)
    }

    func extendAdjacentSegments(count: Int = 5, forward: Bool, onToast: ((String, Bool) -> Void)? = nil) {
        let chronological = clipGroups.sorted { $0.timestampKey < $1.timestampKey }
        let current = activeStitchedSegments
        guard !chronological.isEmpty, let firstSeg = current.first, let lastSeg = current.last else { return }
        guard let startIdx = chronological.firstIndex(where: { $0.id == firstSeg.id }),
              let endIdx = chronological.firstIndex(where: { $0.id == lastSeg.id }) else {
            return
        }

        var idSet = Set(current.map(\.id))
        let step = max(1, count)
        if forward {
            let upper = min(chronological.count - 1, endIdx + step)
            guard upper > endIdx else { return }
            for i in (endIdx + 1)...upper {
                idSet.insert(chronological[i].id)
            }
        } else {
            let lower = max(0, startIdx - step)
            guard lower < startIdx else { return }
            for i in lower..<startIdx {
                idSet.insert(chronological[i].id)
            }
        }

        let ordered = chronological.filter { idSet.contains($0.id) }.map(\.id)
        isMultiSegmentMode = true
        rangeAnchorSegmentID = nil
        selectedSegmentIDs = ordered
        if let firstID = ordered.first {
            selectedGroupID = firstID
        }
        loadActiveStitchedSegments(onToast: onToast)
    }

    func selectBatchSegments(
        _ batch: [DashcamEventClipGroup],
        label: String,
        onToast: ((String, Bool) -> Void)? = nil
    ) {
        let ordered = batch.sorted { $0.timestampKey < $1.timestampKey }.map(\.id)
        guard !ordered.isEmpty else { return }
        isMultiSegmentMode = ordered.count > 1 || isMultiSegmentMode
        rangeAnchorSegmentID = (ordered.count == 1 && isRangeSelectMode) ? ordered.first : nil
        selectedSegmentIDs = ordered
        selectedGroupID = ordered.first
        loadActiveStitchedSegments { msg, isErr in
            if !isErr && ordered.count >= 2 {
                onToast?("已选定\(label)（共 \(ordered.count) 段）· \(msg)", false)
            } else {
                onToast?(msg, isErr)
            }
        }
    }

    func resetMultiSelectionToSingle(onToast: ((String, Bool) -> Void)? = nil) {
        guard let primary = activeStitchedSegments.first ?? activeGroup else { return }
        selectedGroupID = primary.id
        selectedSegmentIDs = [primary.id]
        rangeAnchorSegmentID = isRangeSelectMode ? primary.id : nil
        loadActiveStitchedSegments { _, isErr in
            if !isErr {
                let msg = self.isRangeSelectMode
                    ? "已重置为单段起点 \(primary.shortTimeLabel)，点击另一终点分段即可重新区间连选"
                    : "已重置为当前 1 段视频"
                onToast?(msg, false)
            }
        }
    }

    func handleSegmentTap(_ segment: DashcamEventClipGroup, onToast: ((String, Bool) -> Void)? = nil) {
        if !isMultiSegmentMode {
            rangeAnchorSegmentID = nil
            selectClipGroup(segment, onToast: onToast)
            return
        }

        if isRangeSelectMode {
            let chronological = clipGroups.sorted { $0.timestampKey < $1.timestampKey }
            if let anchorID = rangeAnchorSegmentID {
                if anchorID == segment.id {
                    onToast?("当前分段已是连选起点（\(segment.shortTimeLabel)），请点击另一分段作为终点", false)
                    return
                }
                if let i0 = chronological.firstIndex(where: { $0.id == anchorID }),
                   let i1 = chronological.firstIndex(where: { $0.id == segment.id }) {
                    let lo = min(i0, i1)
                    let hi = max(i0, i1)
                    let slice = Array(chronological[lo...hi])
                    selectedSegmentIDs = slice.map(\.id)
                    selectedGroupID = slice.first?.id
                    rangeAnchorSegmentID = nil
                    loadActiveStitchedSegments(onToast: onToast)
                    return
                }
            }
            // Start a fresh 2-tap range selection anchor
            rangeAnchorSegmentID = segment.id
            selectedGroupID = segment.id
            selectedSegmentIDs = [segment.id]
            loadActiveStitchedSegments { _, isErr in
                if !isErr {
                    onToast?("已设连选起点 \(segment.shortTimeLabel)，再点击任意终点分段即可一键连选", false)
                }
            }
            return
        }

        var currentSet = Set(selectedSegmentIDs)
        if currentSet.contains(segment.id) {
            guard currentSet.count > 1 else {
                onToast?("多段拼接模式下至少需保留 1 段视频", false)
                return
            }
            currentSet.remove(segment.id)
        } else {
            currentSet.insert(segment.id)
        }

        let ordered = clipGroups
            .filter { currentSet.contains($0.id) }
            .sorted { $0.timestampKey < $1.timestampKey }
            .map(\.id)
        selectedSegmentIDs = ordered
        if let firstID = ordered.first {
            selectedGroupID = firstID
        }
        loadActiveStitchedSegments(onToast: onToast)
    }

    func selectClipGroup(_ group: DashcamEventClipGroup, onToast: ((String, Bool) -> Void)? = nil) {
        selectedGroupID = group.id
        selectedSegmentIDs = [group.id]
        rangeAnchorSegmentID = nil
        loadActiveStitchedSegments(onToast: onToast)
    }

    private func loadActiveStitchedSegments(onToast: ((String, Bool) -> Void)? = nil) {
        let segments = activeStitchedSegments
        guard let firstGroup = segments.first else { return }

        parseTask?.cancel()
        compositionLoadTask?.cancel()
        stopPlayback()
        stitchedCompositionsByAngle = [:]
        selectedGroupID = firstGroup.id

        let unionAngles = availableAnglesForPicker
        if unionAngles.count <= 1 {
            multiCamLayout = .single
        }
        slotAngles = multiCamLayout.defaultAssignments(availableAngles: unionAngles)
        lastExportedURL = nil

        if segments.count == 1 {
            configurePlayers()
        }

        let expectedSignature = segments.map(\.id).joined(separator: "|")
        let firstDisplayURL = videoURL(forSlot: 0) ?? firstGroup.cameraURLs[.front] ?? firstGroup.primaryURL
        guard let firstDisplayURL else { return }
        isParsingSEI = true

        parseTask = Task {
            let displayAsset = AVURLAsset(url: firstDisplayURL)
            var resolvedAspect: CGFloat = 1448.0 / 938.0
            if let vTrack = (try? await displayAsset.loadTracks(withMediaType: .video))?.first,
               let natSize = try? await vTrack.load(.naturalSize),
               let prefTx = try? await vTrack.load(.preferredTransform) {
                let rect = CGRect(origin: .zero, size: natSize).applying(prefTx)
                let w = abs(rect.width), h = abs(rect.height)
                if w > 10 && h > 10 {
                    resolvedAspect = min(2.4, max(0.5, w / h))
                }
            }

            let segCount = segments.count
            let adaptiveStride: Int = {
                if segCount <= 8 { return 1 }
                if segCount <= 24 { return 3 }
                if segCount <= 60 { return 6 }
                return max(8, segCount / 8)
            }()

            var extractedSW: String?
            var perSegmentInputs: [(segmentID: String, durationSec: Double, clipStartDate: Date?, frames: [DashcamSEIFrame])] = []
            perSegmentInputs.reserveCapacity(segCount)

            for (idx, seg) in segments.enumerated() {
                if Task.isCancelled { return }
                guard let seiURL = seg.cameraURLs[.front] ?? seg.primaryURL else { continue }

                if idx == 0 {
                    let firstMetaAsset = AVURLAsset(url: seiURL)
                    if let metaItems = try? await firstMetaAsset.load(.metadata) {
                        for item in metaItems {
                            if let str = try? await item.load(.stringValue),
                               str.range(of: #"^202\d\.\d+(\.\d+)*"#, options: .regularExpression) != nil {
                                extractedSW = TeslaFirmwareFSDMapper.cleanFirmwareToken(str)
                                break
                            }
                        }
                    }
                }

                let parsed = await Task.detached(priority: .userInitiated) {
                    try? DashcamSEIParser.parseMP4WithDuration(at: seiURL, sampleStride: adaptiveStride)
                }.value

                let segFrames = parsed?.frames ?? []
                var validDur: Double = 60.0
                if let moovDur = parsed?.durationSec, moovDur.isFinite, moovDur > 0.2 {
                    validDur = moovDur
                } else {
                    let fallbackAsset = AVURLAsset(url: seiURL)
                    if let d = (try? await fallbackAsset.load(.duration)).map(CMTimeGetSeconds), d.isFinite, d > 0.2 {
                        validDur = d
                    }
                }

                let segDate = TeslaFirmwareFSDMapper.parseDashcamTimestamp(seg.timestampKey)
                    ?? TeslaFirmwareFSDMapper.parseDashcamTimestamp(seiURL.lastPathComponent)
                    ?? (try? seiURL.resourceValues(forKeys: [.creationDateKey]))?.creationDate

                perSegmentInputs.append((
                    segmentID: seg.id,
                    durationSec: validDur,
                    clipStartDate: segDate,
                    frames: segFrames
                ))
            }

            let stitched = DashcamSEIParser.stitchSegmentSEI(segments: perSegmentInputs)

            // Build seamless AVMutableCompositions lazily for currently displayed layout angles (other angles build on-demand when switched!)
            let activeAnglesNeeded = Set(self.slotAngles.prefix(self.multiCamLayout.slots.count))
            var builtCompositions: [DashcamCameraAngle: AVAsset] = [:]
            if segments.count >= 2 {
                for angle in unionAngles where activeAnglesNeeded.contains(angle) {
                    if Task.isCancelled { return }
                    if let comp = await Self.buildSeamlessComposition(
                        for: angle,
                        segments: segments,
                        timelines: stitched.timelines
                    ) {
                        builtCompositions[angle] = comp
                    }
                }
            }

            let currentSig = self.activeStitchedSegments.map(\.id).joined(separator: "|")
            guard !Task.isCancelled, !self.isDemoMode, currentSig == expectedSignature else { return }

            self.singleCameraAspectRatio = resolvedAspect
            self.activeClipDate = stitched.timelines.first?.clipStartDate
            self.activeClipSoftwareTag = extractedSW
            self.segmentTimelines = stitched.timelines
            self.stitchedCompositionsByAngle = builtCompositions
            self.durationSec = max(0.5, stitched.totalDurationSec)
            self.trimStartSec = 0.0
            self.trimEndSec = max(0.5, stitched.totalDurationSec)
            self.seiFrames = stitched.combinedFrames
            self.eventMarkers = DashcamSEIParser.detectEvents(in: stitched.combinedFrames)
            self.isParsingSEI = false

            if segments.count >= 2 {
                self.configurePlayers()
            }

            let camCount = unionAngles.count
            if segments.count >= 2 {
                // Position playhead right before the first cross-segment seam so user can immediately preview cross-minute continuity!
                let firstSeam = stitched.timelines.dropFirst().first?.timelineStartSec ?? 0
                let initialSeek = firstSeam > 4.0 ? (firstSeam - 3.0) : 0.0
                self.seek(to: initialSeek)
                onToast?(
                    String(format: "已无缝拼接 %d 段视频（共 %.0f 秒 · %d 路机位 · %d 帧 SEI）", segments.count, stitched.totalDurationSec, camCount, stitched.combinedFrames.count),
                    false
                )
            } else if let takeover = self.eventMarkers.first(where: { $0.kind == .takeover }) {
                self.seek(to: max(0, takeover.timestampSec - 1.5))
                onToast?("已加载 \(camCount) 路机位 · 解析 \(stitched.combinedFrames.count) 帧 SEI", false)
            } else if !stitched.combinedFrames.isEmpty {
                self.seek(to: 0)
                onToast?("已加载 \(camCount) 路机位 · 解析 \(stitched.combinedFrames.count) 帧 SEI", false)
            } else {
                self.seek(to: 0)
                onToast?("视频已加载（未检出车机 SEI 流，可能为哨兵或旧固件片段）", false)
            }
        }
    }

    private static func buildSeamlessComposition(
        for angle: DashcamCameraAngle,
        segments: [DashcamEventClipGroup],
        timelines: [DashcamSEIParser.StitchedSegmentTimeline]
    ) async -> AVAsset? {
        let comp = AVMutableComposition()
        guard let compTrack = comp.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            return nil
        }

        var cursor: CMTime = .zero
        var didInsert = false
        var appliedTransform = false
        let durationByID = Dictionary(uniqueKeysWithValues: timelines.map { ($0.segmentID, $0.durationSec) })

        for seg in segments {
            if Task.isCancelled { return nil }
            guard let url = seg.cameraURLs[angle] ?? seg.primaryURL else { continue }
            let asset = AVURLAsset(url: url)
            guard let vTrack = (try? await asset.loadTracks(withMediaType: .video))?.first else { continue }

            let expectedDur = durationByID[seg.id] ?? 60.0
            let assetDurSec = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? expectedDur
            let safeSec = max(0.1, min(expectedDur, (assetDurSec.isFinite && assetDurSec > 0.1) ? assetDurSec : expectedDur))
            let range = CMTimeRange(start: .zero, duration: CMTime(seconds: safeSec, preferredTimescale: 600))

            if (try? compTrack.insertTimeRange(range, of: vTrack, at: cursor)) != nil {
                if !appliedTransform, let tx = try? await vTrack.load(.preferredTransform) {
                    compTrack.preferredTransform = tx
                    appliedTransform = true
                }
                cursor = CMTimeAdd(cursor, range.duration)
                didInsert = true
            }
        }

        return didInsert ? comp : nil
    }

    func togglePlayPause() {
        if isPlaying {
            stopPlayback()
            return
        }

        if currentTimeSec >= trimEndSec - 0.1 || currentTimeSec < trimStartSec {
            seek(to: trimStartSec)
        }

        isPlaying = true
        if isDemoMode {
            demoTimer?.invalidate()
            demoTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isPlaying else { return }
                    let next = self.currentTimeSec + (1.0 / 30.0)
                    if next >= self.trimEndSec {
                        self.currentTimeSec = self.trimStartSec
                    } else {
                        self.currentTimeSec = next
                    }
                }
            }
        } else {
            for idx in 0..<multiCamLayout.slots.count where idx < slotPlayers.count {
                if videoURL(forSlot: idx) != nil {
                    slotPlayers[idx].play()
                }
            }
        }
    }

    func stopPlayback() {
        isPlaying = false
        demoTimer?.invalidate()
        demoTimer = nil
        for player in slotPlayers {
            player.pause()
        }
    }

    func seek(to timeSec: Double) {
        let clamped = max(0, min(durationSec, timeSec))
        currentTimeSec = clamped
        guard !isDemoMode else { return }
        let cm = CMTime(seconds: clamped, preferredTimescale: 600)
        for idx in 0..<multiCamLayout.slots.count where idx < slotPlayers.count {
            if videoURL(forSlot: idx) != nil {
                slotPlayers[idx].seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
    }

    func focusOnEvent(_ marker: DashcamEventMarker) {
        stopPlayback()
        let start = max(0.0, marker.timestampSec - 8.0)
        let end = min(durationSec, marker.timestampSec + 7.0)
        trimStartSec = start
        trimEndSec = min(durationSec, max(start + min(1.0, durationSec), end))
        seek(to: max(start, marker.timestampSec - 1.5))
    }

    func resetTrimRange() {
        trimStartSec = 0.0
        trimEndSec = durationSec
    }

    func exportCurrentClip(
        aspectMode: DashcamAspectMode,
        exportSpec: DashcamExportFormatSpec,
        statusBarPosition: DashcamStatusBarPosition,
        statusBarOpacity: Double,
        showTrajectory: Bool,
        trajectoryStyle: DashcamTrajectoryStyle,
        showAccelDecelChevrons: Bool,
        showTimeSeriesChart: Bool,
        chartMetrics: [DashcamChartMetric],
        chartPlacement: DashcamChartPlacement,
        bottomChartMode: DashcamBottomChartMode,
        showRecordingTimestamp: Bool,
        watermarkText: String?,
        watermarkPosition: DashcamWatermarkPosition,
        watermarkStyle: DashcamWatermarkStyle,
        onToast: @escaping (String, Bool) -> Void
    ) async {
        guard !isBuiltInPreviewOnlySample else {
            onToast("内置案例仅供功能预览，请先读取 U 盘或导入实车视频后再合成导出", true)
            return
        }
        guard !isExporting else { return }

        var inputs: [CamCutSlotInput] = []
        for slot in multiCamLayout.slots {
            let segSources = slotSegmentSources(forSlot: slot.index)
            if !segSources.isEmpty {
                let liveAsset = (slot.index < slotPlayers.count) ? slotPlayers[slot.index].currentItem?.asset : nil
                inputs.append(
                    CamCutSlotInput(
                        slot: slot,
                        angle: angle(forSlot: slot.index),
                        segments: segSources,
                        liveAsset: liveAsset
                    )
                )
            }
        }
        guard !inputs.isEmpty else {
            onToast("未找到可导出的视频轨道", true)
            return
        }

        stopPlayback()
        isExporting = true
        exportProgress = 0.0

        do {
            let outURL = try await CamCutVideoExporter.exportCompositedVideo(
                slotInputs: inputs,
                layout: multiCamLayout,
                aspectMode: aspectMode,
                exportSpec: exportSpec,
                trimStart: trimStartSec,
                trimEnd: trimEndSec,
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
                fallbackClipDate: activeClipDate,
                watermarkText: watermarkText,
                watermarkPosition: watermarkPosition,
                watermarkStyle: watermarkStyle
            ) { [weak self] prog in
                Task { @MainActor [weak self] in
                    self?.exportProgress = prog
                }
            }

            self.lastExportedURL = outURL
            do {
                try await CamCutVideoExporter.saveToPhotoLibrary(videoURL: outURL)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onToast("已合成 \(inputs.count) 路画面与遥测数据并保存至相册", false)
            } catch {
                onToast("视频已合成完成，可点击「直接分享」保存（相册权限未开启）", false)
            }
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            onToast(error.localizedDescription, true)
        }

        isExporting = false
    }

    // MARK: - Private Helpers

    private func configurePlayers() {
        if let token = timeObserverToken {
            slotPlayers[0].removeTimeObserver(token)
            timeObserverToken = nil
        }
        if let endObs = endObserver {
            NotificationCenter.default.removeObserver(endObs)
            endObserver = nil
        }

        let activeSlots = multiCamLayout.slots
        let isMultiStitched = activeStitchedSegments.count >= 2
        for idx in 0..<slotPlayers.count {
            let chosenAngle = angle(forSlot: idx)
            let stitchedAsset: AVAsset? = isMultiStitched
                ? stitchedCompositionsByAngle[chosenAngle]
                : nil

            if idx < activeSlots.count, (stitchedAsset != nil || videoURL(forSlot: idx) != nil) {
                let activeItem: AVPlayerItem
                if let stitchedAsset {
                    if slotPlayers[idx].currentItem?.asset === stitchedAsset, let current = slotPlayers[idx].currentItem {
                        activeItem = current
                    } else {
                        slotStatusObservers[idx] = nil
                        let item = AVPlayerItem(asset: stitchedAsset)
                        slotPlayers[idx].replaceCurrentItem(with: item)
                        slotPlayers[idx].isMuted = true
                        let targetSlot = idx
                        slotStatusObservers[idx] = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
                            guard observed.status == .readyToPlay else { return }
                            Task { @MainActor [weak self] in
                                guard let self, !self.isDemoMode, !self.isPlaying, targetSlot < self.slotPlayers.count else { return }
                                let cm = CMTime(seconds: self.currentTimeSec, preferredTimescale: 600)
                                self.slotPlayers[targetSlot].seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
                            }
                        }
                        activeItem = item
                    }
                } else if let url = videoURL(forSlot: idx) {
                    let existingURL = (slotPlayers[idx].currentItem?.asset as? AVURLAsset)?.url
                    if existingURL == url, let current = slotPlayers[idx].currentItem {
                        activeItem = current
                    } else {
                        slotStatusObservers[idx] = nil
                        let item = AVPlayerItem(url: url)
                        slotPlayers[idx].replaceCurrentItem(with: item)
                        slotPlayers[idx].isMuted = true
                        let targetSlot = idx
                        slotStatusObservers[idx] = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
                            guard observed.status == .readyToPlay else { return }
                            Task { @MainActor [weak self] in
                                guard let self, !self.isDemoMode, !self.isPlaying, targetSlot < self.slotPlayers.count else { return }
                                let cm = CMTime(seconds: self.currentTimeSec, preferredTimescale: 600)
                                self.slotPlayers[targetSlot].seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
                            }
                        }
                        activeItem = item
                    }
                } else {
                    continue
                }

                if idx == 0 {
                    endObserver = NotificationCenter.default.addObserver(
                        forName: .AVPlayerItemDidPlayToEndTime,
                        object: activeItem,
                        queue: .main
                    ) { [weak self] _ in
                        Task { @MainActor [weak self] in
                            guard let self, !self.isDemoMode, self.isPlaying else { return }
                            self.seek(to: self.trimStartSec)
                            for sIdx in 0..<self.multiCamLayout.slots.count where sIdx < self.slotPlayers.count {
                                if self.videoURL(forSlot: sIdx) != nil {
                                    self.slotPlayers[sIdx].play()
                                }
                            }
                        }
                    }

                    let interval = CMTime(value: 1, timescale: 30)
                    timeObserverToken = slotPlayers[0].addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
                        Task { @MainActor [weak self] in
                            guard let self, !self.isDemoMode, self.isPlaying else { return }
                            let sec = CMTimeGetSeconds(time)
                            if sec.isFinite {
                                if sec >= self.trimEndSec {
                                    self.seek(to: self.trimStartSec)
                                    for sIdx in 0..<self.multiCamLayout.slots.count where sIdx < self.slotPlayers.count {
                                        if self.videoURL(forSlot: sIdx) != nil {
                                            self.slotPlayers[sIdx].play()
                                        }
                                    }
                                } else {
                                    self.currentTimeSec = sec
                                }
                            }
                        }
                    }
                }
            } else {
                slotStatusObservers[idx] = nil
                slotPlayers[idx].replaceCurrentItem(with: nil)
            }
        }
    }

    private func releaseSecurityScope() {
        if let scoped = activeSecurityScopedURL {
            scoped.stopAccessingSecurityScopedResource()
            activeSecurityScopedURL = nil
        }
    }

    nonisolated static func persistPickedVideosToSandbox(_ sourceURLs: [URL]) -> [URL] {
        guard !sourceURLs.isEmpty else { return [] }
        let fm = FileManager.default
        guard let cachesRoot = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return sourceURLs
        }
        let importsRoot = cachesRoot.appendingPathComponent("CamCutImports", isDirectory: true)
        if let oldBatches = try? fm.contentsOfDirectory(at: importsRoot, includingPropertiesForKeys: nil) {
            for item in oldBatches {
                try? fm.removeItem(at: item)
            }
        }
        let batchDir = importsRoot.appendingPathComponent("pick_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(6))", isDirectory: true)
        try? fm.createDirectory(at: batchDir, withIntermediateDirectories: true)

        var persisted: [URL] = []
        for (idx, sourceURL) in sourceURLs.enumerated() {
            let rawName = sourceURL.lastPathComponent.isEmpty ? "dashcam_\(idx).mp4" : sourceURL.lastPathComponent
            var dstURL = batchDir.appendingPathComponent(rawName)
            if fm.fileExists(atPath: dstURL.path) {
                let stem = dstURL.deletingPathExtension().lastPathComponent
                let ext = dstURL.pathExtension.isEmpty ? "mp4" : dstURL.pathExtension
                dstURL = batchDir.appendingPathComponent("\(stem)_\(idx).\(ext)")
            }

            let didScope = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if didScope { sourceURL.stopAccessingSecurityScopedResource() }
            }

            if (try? fm.copyItem(at: sourceURL, to: dstURL)) != nil {
                persisted.append(dstURL)
            } else {
                persisted.append(sourceURL)
            }
        }
        return persisted
    }

    nonisolated static func persistPickedVideoToSandbox(_ sourceURL: URL) -> URL {
        persistPickedVideosToSandbox([sourceURL]).first ?? sourceURL
    }

    nonisolated private static func collectTeslaCamFiles(
        in rootURL: URL,
        maxDepth: Int
    ) -> (mp4s: [URL], eventJSONs: [String: Data]) {
        var mp4s: [URL] = []
        var eventJSONs: [String: Data] = [:]
        let fm = FileManager.default
        let ignoredDirNames: Set<String> = [
            "system volume information", "$recycle.bin", "boombox", "lightshow", "teslatrackmode", "encryptedclips", "wraps"
        ]

        // If user selected the USB drive root (e.g. /Volumes/TESLADRIVE) and a `TeslaCam` folder exists inside, scan ONLY `TeslaCam`!
        let startURL: URL = {
            let teslaCamSubdir = rootURL.appendingPathComponent("TeslaCam", isDirectory: true)
            var isDir: ObjCBool = false
            if rootURL.lastPathComponent.lowercased() != "teslacam",
               fm.fileExists(atPath: teslaCamSubdir.path, isDirectory: &isDir),
               isDir.boolValue {
                return teslaCamSubdir
            }
            return rootURL
        }()

        func walk(_ dir: URL, depth: Int) {
            guard depth <= maxDepth,
                  let items = try? fm.contentsOfDirectory(
                      at: dir,
                      includingPropertiesForKeys: nil,
                      options: [.skipsHiddenFiles]
                  ) else { return }

            for item in items {
                let name = item.lastPathComponent
                if name.hasPrefix(".") || name.hasPrefix("._") { continue }

                // Fast FAT32/exFAT extension check BEFORE querying filesystem directory attributes (3000+ MP4s scan in ~15ms instead of 30s!)
                let ext = item.pathExtension.lowercased()
                if ext == "mp4" {
                    mp4s.append(item)
                    continue
                } else if ext == "json" {
                    if name.lowercased() == "event.json",
                       let data = try? Data(contentsOf: item),
                       data.count <= 32_768 {
                        eventJSONs[dir.standardizedFileURL.path] = data
                    }
                    continue
                } else if !ext.isEmpty && TeslaFirmwareFSDMapper.parseDashcamTimestamp(name) == nil {
                    continue
                }

                var isDir: ObjCBool = false
                if fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue {
                    if !ignoredDirNames.contains(name.lowercased()) {
                        walk(item, depth: depth + 1)
                    }
                }
            }
        }

        walk(startURL, depth: 0)
        return (mp4s, eventJSONs)
    }
}

struct CamCutTabView: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var vm = CamCutStudioViewModel()

    @AppStorage("tetefsd.camcut.statusPos.v2") private var statusPosRaw: String = DashcamStatusBarPosition.outsideBottom.rawValue
    @AppStorage("tetefsd.camcut.barOpacity") private var statusBarOpacity: Double = 0.78
    @AppStorage("tetefsd.camcut.showTrajectory") private var showTrajectory: Bool = true
    @AppStorage("tetefsd.camcut.trajectoryStyle") private var trajectoryStyleRaw: String = DashcamTrajectoryStyle.classicBlue.rawValue
    @AppStorage("tetefsd.camcut.showTrajectoryChevrons") private var showTrajectoryChevrons: Bool = true
    @AppStorage("tetefsd.camcut.showChart") private var showTimeSeriesChart: Bool = true
    @AppStorage("tetefsd.camcut.chartMetricsCSV") private var chartMetricsCSV: String = "gForce,speed"
    @AppStorage("tetefsd.camcut.chartPlacement") private var chartPlacementRaw: String = DashcamChartPlacement.bottomDocked.rawValue
    @AppStorage("tetefsd.camcut.bottomChartMode") private var bottomChartModeRaw: String = DashcamBottomChartMode.stackedLanes.rawValue
    @AppStorage("tetefsd.camcut.aspectMode") private var aspectModeRaw: String = DashcamAspectMode.autoMobile.rawValue
    @AppStorage("tetefsd.camcut.showWatermark") private var showVersionWatermark: Bool = true
    @AppStorage("tetefsd.camcut.watermarkPos.v2") private var watermarkPosRaw: String = DashcamWatermarkPosition.statusBarIntegrated.rawValue
    @AppStorage("tetefsd.camcut.watermarkStyle") private var watermarkStyleRaw: String = DashcamWatermarkStyle.frostedCapsule.rawValue
    @AppStorage("tetefsd.camcut.wmShowTime") private var wmShowTimestamp: Bool = true
    @AppStorage("tetefsd.camcut.wmShowCar") private var wmShowCarName: Bool = true
    @AppStorage("tetefsd.camcut.wmShowFW") private var wmShowFirmware: Bool = true
    @AppStorage("tetefsd.camcut.wmShowFSD") private var wmShowFSD: Bool = true
    @AppStorage("tetefsd.camcut.customWatermark") private var customWatermarkText: String = ""
    @AppStorage(DashcamExportFormatSpec.containerStorageKey) private var exportContainerRaw: String = DashcamExportContainer.mp4.rawValue
    @AppStorage(DashcamExportFormatSpec.codecStorageKey) private var exportCodecRaw: String = DashcamExportCodec.h264.rawValue
    @AppStorage(DashcamExportFormatSpec.resolutionStorageKey) private var exportResolutionRaw: String = DashcamExportResolution.hd1080p.rawValue
    @State private var showInlineFormatPicker = false
    @State private var expandUSBEventList = false
    @State private var expandSegmentGrid = false
    @State private var selectedSegmentHourKey: String? = nil
    @State private var segmentSortNewestFirst = false
    @State private var showFullScreenSegmentPicker = false
    @State private var expandCamLayoutSection = false
    @State private var expandStatusAndTrajectorySection = false
    @State private var expandWatermarkSection = false
    @State private var expandChartSection = false
    @State private var showExportFormatSheet = false
    @State private var scrolledDistance: CGFloat = 0

    private enum ImportSheet: Identifiable {
        case usbFolder
        case videoFile
        case photoPicker
        var id: Self { self }
    }

    @State private var activeSheet: ImportSheet?

    private var statusBarPosition: DashcamStatusBarPosition {
        DashcamStatusBarPosition(rawValue: statusPosRaw) ?? .outsideBottom
    }

    private var trajectoryStyle: DashcamTrajectoryStyle {
        DashcamTrajectoryStyle(rawValue: trajectoryStyleRaw) ?? .classicBlue
    }

    private var selectedChartMetrics: [DashcamChartMetric] {
        DashcamChartMetric.parseCSV(chartMetricsCSV)
    }

    private var chartPlacement: DashcamChartPlacement {
        DashcamChartPlacement(rawValue: chartPlacementRaw) ?? .bottomDocked
    }

    private var bottomChartMode: DashcamBottomChartMode {
        DashcamBottomChartMode(rawValue: bottomChartModeRaw) ?? .stackedLanes
    }

    private var watermarkPosition: DashcamWatermarkPosition {
        DashcamWatermarkPosition(rawValue: watermarkPosRaw) ?? .statusBarIntegrated
    }

    private var watermarkStyle: DashcamWatermarkStyle {
        DashcamWatermarkStyle(rawValue: watermarkStyleRaw) ?? .frostedCapsule
    }

    private var exportFormatSpec: DashcamExportFormatSpec {
        DashcamExportFormatSpec(
            container: DashcamExportContainer(rawValue: exportContainerRaw) ?? .mp4,
            codec: DashcamExportCodec(rawValue: exportCodecRaw) ?? .h264,
            resolution: DashcamExportResolution(rawValue: exportResolutionRaw) ?? .hd1080p
        )
    }

    private var liveRecordingTimestampText: String? {
        guard showVersionWatermark && wmShowTimestamp else { return nil }
        guard let liveDate = vm.liveRecordingDate(at: vm.currentTimeSec) else { return nil }
        return TeslaFirmwareFSDMapper.formatRecordingTimestamp(liveDate)
    }

    private var autoDetectedWatermarkText: String {
        TeslaFirmwareFSDMapper.resolveVideoWatermark(
            clipDate: vm.isDemoMode ? nil : vm.activeClipDate,
            mp4SoftwareTag: vm.activeClipSoftwareTag,
            updates: store.firmwareUpdates,
            drives: store.drives,
            fallbackFirmware: store.overview?.softwareVersion,
            fallbackFSD: store.fsdSummary?.fsdVersion ?? "14.3.8",
            fsdActivatedAt: store.fsdActivatedAt,
            carName: store.displayCarName,
            includeCarName: wmShowCarName,
            includeFirmware: wmShowFirmware,
            includeFSD: wmShowFSD
        )
    }

    private var effectiveWatermarkText: String? {
        guard showVersionWatermark else { return nil }
        let custom = customWatermarkText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { return custom }
        guard wmShowCarName || wmShowFirmware || wmShowFSD else { return nil }
        return autoDetectedWatermarkText
    }

    private var hasOutsideTopHeader: Bool {
        watermarkPosition.isOutsideTop
            && showVersionWatermark
            && (liveRecordingTimestampText != nil || (effectiveWatermarkText?.isEmpty == false))
    }

    private var hasIntegratedMetadataStrip: Bool {
        !hasOutsideTopHeader
            && statusBarPosition.isOutsideVideo
            && watermarkPosition.isIntegratedInStatusBar
            && showVersionWatermark
            && (liveRecordingTimestampText != nil || (effectiveWatermarkText?.isEmpty == false))
    }

    private var currentCanvasGeometry: DashcamCanvasLayout {
        let stageAspect = vm.multiCamLayout.stageAspectRatio(singleCameraAspect: Double(vm.singleCameraAspectRatio))
        let baseW = 1000
        let baseH = max(300, Int((Double(baseW) / max(0.35, stageAspect)).rounded()))
        let bottomLanes = (showTimeSeriesChart && chartPlacement == .bottomDocked) ? selectedChartMetrics.count : 0
        return DashcamCanvasLayout.compute(
            videoWidth: baseW,
            videoHeight: baseH,
            position: statusBarPosition,
            bottomChartLaneCount: bottomLanes,
            bottomChartMode: bottomChartMode,
            layout: vm.multiCamLayout,
            aspectMode: .autoMobile,
            hasIntegratedMetadataStrip: hasIntegratedMetadataStrip,
            hasOutsideTopHeader: hasOutsideTopHeader
        )
    }

    private var activeAspectBadgeText: String {
        let ratio = totalPreviewAspectRatio
        if abs(ratio - 9.0 / 16.0) < 0.04 { return "9:16 手机竖屏 · 原画无裁切" }
        if abs(ratio - 3.0 / 4.0) < 0.05 { return "3:4 手机竖屏 · 原画无裁切" }
        if ratio < 1.0 { return "上下竖屏构图 · 原画无裁切" }
        return "记录仪原画比例"
    }

    private var totalPreviewAspectRatio: CGFloat {
        let geo = currentCanvasGeometry
        return CGFloat(geo.canvasWidth) / CGFloat(max(1, geo.canvasHeight))
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                ScrollView {
                    VStack(spacing: 16) {
                        UnifiedTabHeaderRow(title: "行车影像") {
                            EmptyView()
                        } trailing: {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                showExportFormatSheet = true
                            } label: {
                                UnifiedHeaderCapsuleLabel(icon: "film.stack", title: "导出设置")
                            }
                            .buttonStyle(PressableScaleStyle())
                        }

                        importToolbarCard
                        if !vm.usbEvents.isEmpty {
                            usbLibraryBrowserCard
                        } else if vm.clipGroups.count > 1 {
                            clipGroupStrip
                        }
                        previewCanvasCard
                        timelineAndTakeoverCard
                        studioSettingsGroupSection
                        exportActionCard
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 32)
                }
                .modifier(ReliableScrollOffsetModifier(scrolledY: $scrolledDistance))
                .background(TetePalette.canvas.ignoresSafeArea())

                PinnedCollapsedTabBar(title: "行车影像", scrolledDistance: scrolledDistance) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showExportFormatSheet = true
                    } label: {
                        UnifiedHeaderCapsuleLabel(icon: "film.stack", title: "导出设置", compact: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showExportFormatSheet) {
                VideoExportSettingsSheet()
            }
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case .usbFolder:
                    DocumentPickerSheet(contentTypes: [.folder], asCopy: false, allowsMultipleSelection: false) { urls in
                        guard let folder = urls.first else { return }
                        vm.importUSBFolder(folderURL: folder) { msg, isErr in
                            store.showToast(msg, isError: isErr)
                        }
                    }
                case .videoFile:
                    DocumentPickerSheet(contentTypes: [.movie, .mpeg4Movie], asCopy: true, allowsMultipleSelection: true) { urls in
                        vm.importPickedVideos(fileURLs: urls, isSecurityScoped: false) { msg, isErr in
                            store.showToast(msg, isError: isErr)
                        }
                    }
                case .photoPicker:
                    RawVideoPhotoPickerSheet(selectionLimit: 0) { result in
                        switch result {
                        case .success(let urls):
                            vm.importPickedVideos(fileURLs: urls, isSecurityScoped: false) { msg, isErr in
                                store.showToast(msg, isError: isErr)
                            }
                        case .failure(let err):
                            store.showToast(err.localizedDescription, isError: true)
                        }
                    }
                }
            }
            .sheet(isPresented: $showFullScreenSegmentPicker) {
                if let ev = vm.activeUSBEvent, ev.segments.count > 1 {
                    fullScreenSegmentPickerSheet(for: ev)
                }
            }
            .onDisappear {
                vm.stopPlayback()
            }
        }
    }

    // MARK: - 1. Import Toolbar Card

    private var importToolbarCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("导入特斯拉记录仪素材")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                    Text("直读 U 盘多机位目录 · 支持多选跨分钟连续拼接剪辑")
                        .font(.system(size: 12))
                        .foregroundStyle(TetePalette.textSecondary)
                }
                Spacer()
                if vm.isBuiltInRealSampleMode {
                    Text("实车 FSD 样例")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TetePalette.emerald)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(TetePalette.emerald.opacity(0.14), in: Capsule())
                } else if !vm.isDemoMode {
                    Button {
                        vm.loadBuiltInDemo()
                    } label: {
                        Text("内置样例")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(TetePalette.accent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(TetePalette.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 8) {
                importPillButton(title: "读取 U 盘目录", icon: "externaldrive.fill") {
                    activeSheet = .usbFolder
                }
                importPillButton(title: "文件选视频", icon: "doc.fill") {
                    activeSheet = .videoFile
                }
                importPillButton(title: "系统相册", icon: "photo.on.rectangle") {
                    activeSheet = .photoPicker
                }
            }
        }
        .surfaceCard(padding: 16)
    }

    private func importPillButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(TetePalette.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(PressableScaleStyle())
    }

    // MARK: - 2. Smart TeslaCam USB Library Browser (保存 / 哨兵 / 最近 分类 + 多条独立事件 + 事件内分段切换)

    private func categoryTint(_ category: DashcamClipCategory) -> Color {
        switch category {
        case .saved: return TetePalette.accent
        case .sentry: return Color(red: 239/255, green: 68/255, blue: 68/255)
        case .recent: return TetePalette.emerald
        case .custom: return Color.purple
        }
    }

    private var usbLibraryBrowserCard: some View {
        let visibleEvents = vm.filteredUSBEvents
        let currentEvent = vm.activeUSBEvent
        let standardCategories: [DashcamClipCategory] = [.saved, .sentry, .recent]
        let hasCustom = vm.eventCount(for: .custom) > 0
        let displayCategories = hasCustom ? (standardCategories + [.custom]) : standardCategories

        return VStack(alignment: .leading, spacing: 12) {
            // 1. Header Row
            HStack(alignment: .center) {
                HStack(spacing: 6) {
                    Image(systemName: vm.isBuiltInRealSampleMode ? "sparkles.tv.fill" : "externaldrive.fill.badge.checkmark")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(vm.isBuiltInRealSampleMode ? TetePalette.emerald : TetePalette.accent)
                    Text(vm.isBuiltInRealSampleMode ? "内置 FSD 实车多机位样例" : "U 盘记录仪素材库")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                    Text("\(vm.usbEvents.count) 条")
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(TetePalette.accentSoft, in: Capsule())
                        .foregroundStyle(TetePalette.accent)
                }
                Spacer()
                if visibleEvents.count > 2 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            expandUSBEventList.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(expandUSBEventList ? "横向卡片" : "展开列表")
                                .font(.system(size: 11.5, weight: .semibold))
                            Image(systemName: expandUSBEventList ? "rectangle.grid.1x2" : "list.bullet")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(TetePalette.accent)
                    }
                    .buttonStyle(.plain)
                }
            }

            // 2. Category Filter Bar (全部 / 手动保存 / 哨兵模式 / 最近记录)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    usbCategoryChip(
                        title: "全部",
                        icon: "square.grid.2x2.fill",
                        count: vm.usbEvents.count,
                        tint: TetePalette.accent,
                        isSelected: vm.selectedCategoryFilter == nil
                    ) {
                        vm.setCategoryFilter(nil) { msg, err in store.showToast(msg, isError: err) }
                    }

                    ForEach(displayCategories) { cat in
                        let cnt = vm.eventCount(for: cat)
                        usbCategoryChip(
                            title: cat.title,
                            icon: cat.iconName,
                            count: cnt,
                            tint: categoryTint(cat),
                            isSelected: vm.selectedCategoryFilter == cat
                        ) {
                            guard cnt > 0 else {
                                store.showToast("当前 U 盘目录下暂无「\(cat.title)」视频", isError: false)
                                return
                            }
                            vm.setCategoryFilter(cat) { msg, err in store.showToast(msg, isError: err) }
                        }
                        .opacity(cnt > 0 ? 1.0 : 0.48)
                    }
                }
            }

            // 3. Separated Multi-Event Cards (Horizontal Strip OR Expanded Vertical List)
            if visibleEvents.isEmpty {
                Text("该分类下暂无记录")
                    .font(.system(size: 12.5))
                    .foregroundStyle(TetePalette.textSecondary)
                    .padding(.vertical, 8)
            } else if expandUSBEventList {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 8) {
                        ForEach(visibleEvents) { ev in
                            usbEventItemCard(ev, isSelected: ev.id == currentEvent?.id, fullWidth: true)
                        }
                    }
                }
                .frame(maxHeight: 220)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(visibleEvents) { ev in
                            usbEventItemCard(ev, isSelected: ev.id == currentEvent?.id, fullWidth: false)
                        }
                    }
                }
            }

            // 4. Per-Event 1-Minute Segment Selector + Unlimited Multi-Segment Grid & 2-Tap Range Selector!
            if let ev = currentEvent, ev.segments.count > 1 {
                Divider().overlay(TetePalette.hairline)
                usbEventSegmentBrowserSection(for: ev)
                    .onChange(of: ev.id) { _ in
                        selectedSegmentHourKey = nil
                    }
            }
        }
        .surfaceCard(padding: 16)
    }

    private struct IndexedDashcamSegment: Identifiable {
        let number1Based: Int
        let segment: DashcamEventClipGroup
        let hourKey: String
        let hourTitle: String
        var id: String { segment.id }
    }

    private struct SegmentHourBucket: Identifiable {
        let key: String
        let title: String
        let count: Int
        var id: String { key }
    }

    private func buildIndexedSegmentsAndHours(
        for segments: [DashcamEventClipGroup]
    ) -> (items: [IndexedDashcamSegment], hours: [SegmentHourBucket]) {
        var distinctDates = Set<String>()
        var rawParts: [(dateToken: String, hourToken: String)] = []
        rawParts.reserveCapacity(segments.count)

        for seg in segments {
            let ts = seg.timestampKey
            let splitDate = ts.split(separator: "_")
            if splitDate.count == 2 {
                let dStr = String(splitDate[0])
                let hStr = String(splitDate[1].prefix(2))
                distinctDates.insert(dStr)
                rawParts.append((dStr, hStr))
            } else {
                let hStr = String(seg.shortTimeLabel.prefix(2))
                rawParts.append(("", hStr))
            }
        }

        let spansMultipleDays = distinctDates.count > 1
        var items: [IndexedDashcamSegment] = []
        items.reserveCapacity(segments.count)
        var orderedKeys: [String] = []
        var titlesByKey: [String: String] = [:]
        var countsByKey: [String: Int] = [:]

        for (idx, seg) in segments.enumerated() {
            let p = rawParts[idx]
            let key = "\(p.dateToken)#\(p.hourToken)"
            let title: String = {
                guard !p.hourToken.isEmpty, Int(p.hourToken) != nil else { return "其他" }
                if spansMultipleDays, p.dateToken.count >= 10 {
                    let dayStr = String(p.dateToken.suffix(2))
                    return "\(dayStr)日\(p.hourToken)时"
                }
                return "\(p.hourToken)时"
            }()
            items.append(
                IndexedDashcamSegment(
                    number1Based: idx + 1,
                    segment: seg,
                    hourKey: key,
                    hourTitle: title
                )
            )
            if countsByKey[key] == nil {
                orderedKeys.append(key)
                titlesByKey[key] = title
            }
            countsByKey[key, default: 0] += 1
        }

        let buckets = orderedKeys.map { k in
            SegmentHourBucket(key: k, title: titlesByKey[k] ?? k, count: countsByKey[k] ?? 0)
        }
        return (items, buckets)
    }

    @ViewBuilder
    private func usbEventSegmentBrowserSection(for ev: DashcamUSBEvent) -> some View {
        let tint = categoryTint(ev.category)
        let indexed = buildIndexedSegmentsAndHours(for: ev.segments)
        let hourBuckets = indexed.hours
        let validHourFilter = hourBuckets.contains(where: { $0.key == selectedSegmentHourKey }) ? selectedSegmentHourKey : nil
        let hourFiltered = validHourFilter == nil
            ? indexed.items
            : indexed.items.filter { $0.hourKey == validHourFilter }
        let displayedItems = segmentSortNewestFirst ? Array(hourFiltered.reversed()) : hourFiltered
        let useGrid = expandSegmentGrid || ev.segments.count > 8 || vm.isMultiSegmentMode
        let stitchedIDs = vm.activeStitchedSegments.map(\.id)
        let stitchedSet = Set(stitchedIDs)

        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Text("分段 \(ev.segments.count) 段")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(TetePalette.textPrimary)
                    if ev.category != .recent {
                        Text("· ★触发")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(TetePalette.textTertiary)
                    }
                }

                if ev.segments.count > 4 && !vm.isMultiSegmentMode && ev.segments.count <= 8 {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            expandSegmentGrid.toggle()
                        }
                    } label: {
                        HStack(spacing: 2.5) {
                            Image(systemName: useGrid ? "rectangle.compress.vertical" : "square.grid.3x2")
                                .font(.system(size: 10, weight: .semibold))
                            Text(useGrid ? "单行" : "网格")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(TetePalette.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(TetePalette.subtle, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if ev.segments.count >= 12 {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showFullScreenSegmentPicker = true
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("全屏选段")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(TetePalette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(TetePalette.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 4)

                if vm.nextAdjacentSegmentToStitch != nil && !vm.isMultiSegmentMode {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        vm.stitchNextAdjacentSegment { msg, err in
                            store.showToast(msg, isError: err)
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 10.5, weight: .bold))
                            Text("拼下一段")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(TetePalette.emerald)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(TetePalette.emerald.opacity(0.13), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    vm.toggleMultiSegmentMode { msg, err in
                        store.showToast(msg, isError: err)
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: vm.isMultiSegmentMode ? "checkmark.rectangle.stack.fill" : "rectangle.stack.badge.plus")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(vm.isMultiSegmentMode ? "退出多选" : "多段拼接")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(vm.isMultiSegmentMode ? Color.white : TetePalette.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        vm.isMultiSegmentMode ? TetePalette.accent : TetePalette.accentSoft,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
            }

            if vm.isMultiSegmentMode {
                VStack(alignment: .leading, spacing: 7) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            HStack(spacing: 2) {
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    vm.setRangeSelectSubMode(true)
                                } label: {
                                    Text("区间连选")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(vm.isRangeSelectMode ? Color.white : TetePalette.textSecondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(vm.isRangeSelectMode ? TetePalette.accent : Color.clear, in: Capsule())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    vm.setRangeSelectSubMode(false)
                                } label: {
                                    Text("逐段点选")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(!vm.isRangeSelectMode ? Color.white : TetePalette.textSecondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(!vm.isRangeSelectMode ? TetePalette.accent : Color.clear, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(2)
                            .background(TetePalette.subtle, in: Capsule())

                            if vm.previousAdjacentSegmentToStitch != nil {
                                quickBatchSegmentChip(title: "+前5段", icon: "arrow.uturn.backward") {
                                    vm.extendAdjacentSegments(count: 5, forward: false) { msg, err in
                                        store.showToast(msg, isError: err)
                                    }
                                }
                            }

                            if vm.nextAdjacentSegmentToStitch != nil {
                                quickBatchSegmentChip(title: "+后5段", icon: "plus") {
                                    vm.extendAdjacentSegments(count: 5, forward: true) { msg, err in
                                        store.showToast(msg, isError: err)
                                    }
                                }
                            }

                            if hourFiltered.count >= 2 && hourFiltered.count != vm.activeStitchedSegments.count {
                                let scopeLabel = validHourFilter != nil
                                    ? (hourBuckets.first(where: { $0.key == validHourFilter })?.title ?? "本时段")
                                    : "全部"
                                quickBatchSegmentChip(
                                    title: "全选\(scopeLabel)(\(hourFiltered.count))",
                                    icon: "checkmark.circle"
                                ) {
                                    vm.selectBatchSegments(hourFiltered.map(\.segment), label: scopeLabel) { msg, err in
                                        store.showToast(msg, isError: err)
                                    }
                                }
                            }

                            if vm.activeStitchedSegments.count > 1 {
                                quickBatchSegmentChip(title: "重选起点", icon: "arrow.counterclockwise") {
                                    vm.resetMultiSelectionToSingle { msg, err in
                                        store.showToast(msg, isError: err)
                                    }
                                }
                            }
                        }
                    }

                    HStack(spacing: 5) {
                        Image(systemName: vm.isRangeSelectMode && vm.rangeAnchorSegmentID != nil ? "scope" : "link")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(TetePalette.accent)
                        if vm.isRangeSelectMode,
                           let anchorID = vm.rangeAnchorSegmentID,
                           let anchorItem = indexed.items.first(where: { $0.id == anchorID }) {
                            Text("已设起点 #\(anchorItem.number1Based) (\(anchorItem.segment.shortTimeLabel)) · 点击任意终点分段一键连选中间全部片段")
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(TetePalette.accent)
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                        } else {
                            Text("已无缝拼接 \(vm.activeStitchedSegments.count) 段（总长 \(formatTime(vm.durationSec))）· 无段数上限，可自由连选")
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(TetePalette.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                }
            }

            if useGrid && (hourBuckets.count >= 2 || ev.segments.count > 10) {
                HStack(spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            hourBucketFilterChip(
                                title: "全部 \(ev.segments.count)",
                                isSelected: validHourFilter == nil,
                                tint: tint
                            ) {
                                selectedSegmentHourKey = nil
                            }

                            ForEach(hourBuckets) { hb in
                                hourBucketFilterChip(
                                    title: "\(hb.title) \(hb.count)",
                                    isSelected: validHourFilter == hb.key,
                                    tint: tint
                                ) {
                                    selectedSegmentHourKey = (validHourFilter == hb.key) ? nil : hb.key
                                }
                            }
                        }
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        segmentSortNewestFirst.toggle()
                    } label: {
                        HStack(spacing: 2.5) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 9.5, weight: .bold))
                            Text(segmentSortNewestFirst ? "最新" : "正序")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(TetePalette.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(TetePalette.subtle, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            if useGrid {
                let gridColumns = [
                    GridItem(.flexible(), spacing: 6),
                    GridItem(.flexible(), spacing: 6),
                    GridItem(.flexible(), spacing: 6)
                ]
                ScrollViewReader { gridProxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVGrid(columns: gridColumns, spacing: 6) {
                            ForEach(displayedItems) { item in
                                segmentCellButton(
                                    item: item,
                                    event: ev,
                                    tint: tint,
                                    stitchedIDs: stitchedIDs,
                                    stitchedSet: stitchedSet,
                                    compactGrid: true
                                )
                                .id(item.id)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(maxHeight: displayedItems.count > 9 ? 232 : (displayedItems.count > 6 ? 162 : 114))
                    .onAppear {
                        if let activeID = vm.activeStitchedSegments.last?.id ?? vm.activeGroup?.id {
                            DispatchQueue.main.async {
                                gridProxy.scrollTo(activeID, anchor: .center)
                            }
                        }
                    }
                }
            } else {
                ScrollViewReader { segProxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(displayedItems) { item in
                                segmentCellButton(
                                    item: item,
                                    event: ev,
                                    tint: tint,
                                    stitchedIDs: stitchedIDs,
                                    stitchedSet: stitchedSet,
                                    compactGrid: false
                                )
                                .id(item.id)
                            }
                        }
                    }
                    .onAppear {
                        if let activeID = vm.activeGroup?.id {
                            DispatchQueue.main.async {
                                segProxy.scrollTo(activeID, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
    }

    private func segmentCellButton(
        item: IndexedDashcamSegment,
        event: DashcamUSBEvent,
        tint: Color,
        stitchedIDs: [String],
        stitchedSet: Set<String>,
        compactGrid: Bool
    ) -> some View {
        let seg = item.segment
        let isSegSelected = vm.isMultiSegmentMode
            ? stitchedSet.contains(seg.id)
            : (seg.id == vm.activeGroup?.id)
        let isRangeAnchor = vm.isMultiSegmentMode && vm.isRangeSelectMode && (vm.rangeAnchorSegmentID == seg.id)
        let isFirstStitched = vm.isMultiSegmentMode && stitchedIDs.count > 1 && (stitchedIDs.first == seg.id)
        let isLastStitched = vm.isMultiSegmentMode && stitchedIDs.count > 1 && (stitchedIDs.last == seg.id)
        let isTriggerSeg = (event.category != .recent && seg.id == event.defaultSegmentID)

        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            vm.handleSegmentTap(seg) { msg, err in
                store.showToast(msg, isError: err)
            }
        } label: {
            if compactGrid {
                // Two-tier distinct card cell: Top Row = [#124] index badge + [起/终/序号/★], Bottom Row = large bold 21:09:41 timestamp!
                VStack(alignment: .leading, spacing: 3.5) {
                    HStack(spacing: 4) {
                        Text("#\(item.number1Based)")
                            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(isSegSelected ? Color.white.opacity(0.95) : TetePalette.textSecondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(
                                isSegSelected ? Color.white.opacity(0.22) : TetePalette.card,
                                in: RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            )

                        Spacer(minLength: 2)

                        if isRangeAnchor || isFirstStitched {
                            Text("起")
                                .font(.system(size: 8.5, weight: .heavy))
                                .foregroundStyle(tint)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(Color.white, in: Capsule())
                        } else if isLastStitched {
                            Text("终")
                                .font(.system(size: 8.5, weight: .heavy))
                                .foregroundStyle(tint)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(Color.white, in: Capsule())
                        } else if vm.isMultiSegmentMode, isSegSelected, let ord = stitchedIDs.firstIndex(of: seg.id) {
                            Text(stitchedIDs.count <= 99 ? "第\(ord + 1)段" : "✓")
                                .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(Color.white.opacity(0.92))
                        } else if isTriggerSeg {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(isSegSelected ? Color.yellow : tint)
                        }
                    }

                    Text(seg.shortTimeLabel)
                        .font(.system(size: 12.2, weight: .bold).monospacedDigit())
                        .foregroundStyle(isSegSelected ? Color.white : TetePalette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 6.5)
                .background(
                    isSegSelected ? tint : TetePalette.subtle,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(
                    Group {
                        if isRangeAnchor {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.white.opacity(0.92), lineWidth: 1.5)
                        }
                    }
                )
            } else {
                // Single-row horizontal pill (<= 8 clips): distinct [#1] mini badge clearly separated from 20:50:51!
                HStack(spacing: 6) {
                    if isRangeAnchor || isFirstStitched {
                        Text("起")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(tint)
                            .frame(width: 15, height: 15)
                            .background(Color.white, in: Circle())
                    } else if isLastStitched {
                        Text("终")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(tint)
                            .frame(width: 15, height: 15)
                            .background(Color.white, in: Circle())
                    } else if isTriggerSeg {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(isSegSelected ? Color.yellow : tint)
                    }

                    Text("#\(item.number1Based)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(isSegSelected ? Color.white.opacity(0.95) : TetePalette.textSecondary)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 2)
                        .background(
                            isSegSelected ? Color.white.opacity(0.22) : TetePalette.card,
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )

                    Text(seg.shortTimeLabel)
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(isSegSelected ? Color.white : TetePalette.textPrimary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6.5)
                .background(
                    isSegSelected ? tint : TetePalette.subtle,
                    in: Capsule()
                )
            }
        }
        .buttonStyle(.plain)
    }

    private func quickBatchSegmentChip(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .bold))
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(TetePalette.accent)
            .padding(.horizontal, 8.5)
            .padding(.vertical, 5)
            .background(TetePalette.accentSoft, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func hourBucketFilterChip(title: String, isSelected: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(isSelected ? Color.white : TetePalette.textSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(isSelected ? tint : TetePalette.subtle, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func fullScreenSegmentPickerSheet(for ev: DashcamUSBEvent) -> some View {
        let tint = categoryTint(ev.category)
        let indexed = buildIndexedSegmentsAndHours(for: ev.segments)
        let hourBuckets = indexed.hours
        let validHourFilter = hourBuckets.contains(where: { $0.key == selectedSegmentHourKey }) ? selectedSegmentHourKey : nil
        let hourFiltered = validHourFilter == nil
            ? indexed.items
            : indexed.items.filter { $0.hourKey == validHourFilter }
        let displayedItems = segmentSortNewestFirst ? Array(hourFiltered.reversed()) : hourFiltered
        let stitchedIDs = vm.activeStitchedSegments.map(\.id)
        let stitchedSet = Set(stitchedIDs)
        let columns = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8)
        ]

        return NavigationStack {
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ev.displayTitle)
                                .font(.system(size: 15, weight: .bold).monospacedDigit())
                                .foregroundStyle(TetePalette.textPrimary)
                            Text(vm.isMultiSegmentMode
                                 ? "已选 \(vm.activeStitchedSegments.count) 段（共 \(formatTime(vm.durationSec))）· 无段数上限"
                                 : "单段预览模式 · 开启右上角「多段拼接」可跨分钟连选")
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundStyle(vm.isMultiSegmentMode ? TetePalette.accent : TetePalette.textSecondary)
                        }
                        Spacer()
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            vm.toggleMultiSegmentMode { msg, err in
                                store.showToast(msg, isError: err)
                            }
                        } label: {
                            Text(vm.isMultiSegmentMode ? "退出多选" : "开启多段拼接")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(vm.isMultiSegmentMode ? Color.white : TetePalette.accent)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(vm.isMultiSegmentMode ? TetePalette.accent : TetePalette.accentSoft, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    if vm.isMultiSegmentMode {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                HStack(spacing: 2) {
                                    Button("区间连选") { vm.setRangeSelectSubMode(true) }
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(vm.isRangeSelectMode ? Color.white : TetePalette.textSecondary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(vm.isRangeSelectMode ? TetePalette.accent : Color.clear, in: Capsule())
                                        .buttonStyle(.plain)

                                    Button("逐段点选") { vm.setRangeSelectSubMode(false) }
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(!vm.isRangeSelectMode ? Color.white : TetePalette.textSecondary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(!vm.isRangeSelectMode ? TetePalette.accent : Color.clear, in: Capsule())
                                        .buttonStyle(.plain)
                                }
                                .padding(2)
                                .background(TetePalette.subtle, in: Capsule())

                                if vm.previousAdjacentSegmentToStitch != nil {
                                    quickBatchSegmentChip(title: "+前5段", icon: "arrow.uturn.backward") {
                                        vm.extendAdjacentSegments(count: 5, forward: false)
                                    }
                                }
                                if vm.nextAdjacentSegmentToStitch != nil {
                                    quickBatchSegmentChip(title: "+后5段", icon: "plus") {
                                        vm.extendAdjacentSegments(count: 5, forward: true)
                                    }
                                }
                                if hourFiltered.count >= 2 && hourFiltered.count != vm.activeStitchedSegments.count {
                                    let scopeLabel = validHourFilter != nil
                                        ? (hourBuckets.first(where: { $0.key == validHourFilter })?.title ?? "本时段")
                                        : "全部"
                                    quickBatchSegmentChip(title: "全选\(scopeLabel)(\(hourFiltered.count))", icon: "checkmark.circle") {
                                        vm.selectBatchSegments(hourFiltered.map(\.segment), label: scopeLabel)
                                    }
                                }
                                if vm.activeStitchedSegments.count > 1 {
                                    quickBatchSegmentChip(title: "重选起点", icon: "arrow.counterclockwise") {
                                        vm.resetMultiSelectionToSingle()
                                    }
                                }
                            }
                        }

                        if vm.isRangeSelectMode,
                           let anchorID = vm.rangeAnchorSegmentID,
                           let anchorItem = indexed.items.first(where: { $0.id == anchorID }) {
                            Text("已设起点 #\(anchorItem.number1Based) (\(anchorItem.segment.shortTimeLabel)) → 请点击任意终点分段完成区间连选")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(TetePalette.accent)
                        }
                    }

                    HStack(spacing: 6) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                hourBucketFilterChip(title: "全部 \(ev.segments.count)", isSelected: validHourFilter == nil, tint: tint) {
                                    selectedSegmentHourKey = nil
                                }
                                ForEach(hourBuckets) { hb in
                                    hourBucketFilterChip(title: "\(hb.title) \(hb.count)", isSelected: validHourFilter == hb.key, tint: tint) {
                                        selectedSegmentHourKey = (validHourFilter == hb.key) ? nil : hb.key
                                    }
                                }
                            }
                        }

                        Button {
                            segmentSortNewestFirst.toggle()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.up.arrow.down")
                                    .font(.system(size: 10, weight: .bold))
                                Text(segmentSortNewestFirst ? "最新在前" : "时间正序")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(TetePalette.textPrimary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5.5)
                            .background(TetePalette.subtle, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)

                Divider().overlay(TetePalette.hairline)

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(displayedItems) { item in
                                segmentCellButton(
                                    item: item,
                                    event: ev,
                                    tint: tint,
                                    stitchedIDs: stitchedIDs,
                                    stitchedSet: stitchedSet,
                                    compactGrid: true
                                )
                                .id(item.id)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                    }
                    .onAppear {
                        if let activeID = vm.activeStitchedSegments.first?.id ?? vm.activeGroup?.id {
                            DispatchQueue.main.async {
                                proxy.scrollTo(activeID, anchor: .center)
                            }
                        }
                    }
                }
            }
            .background(TetePalette.canvas.ignoresSafeArea())
            .navigationTitle("分段快速浏览与连选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        showFullScreenSegmentPicker = false
                    }
                    .font(.system(size: 15, weight: .semibold))
                }
            }
        }
    }

    private func usbCategoryChip(
        title: String,
        icon: String,
        count: Int,
        tint: Color,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text("\(title) \(count)")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(isSelected ? Color.white : TetePalette.textPrimary)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(isSelected ? tint : TetePalette.subtle, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func usbEventItemCard(_ event: DashcamUSBEvent, isSelected: Bool, fullWidth: Bool) -> some View {
        let tint = categoryTint(event.category)
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            vm.selectUSBEvent(event) { msg, err in
                store.showToast(msg, isError: err)
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(event.category.shortBadge)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(isSelected ? tint : Color.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(isSelected ? Color.white : tint, in: Capsule())

                    Text(event.displayTitle)
                        .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(isSelected ? Color.white : TetePalette.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text("\(event.maxCameraCount)机位")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(isSelected ? Color.white.opacity(0.9) : TetePalette.textSecondary)
                }

                HStack(spacing: 6) {
                    Text(event.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.88) : TetePalette.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if event.segments.count > 1 {
                        Text("\(event.segments.count)段")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(isSelected ? Color.white.opacity(0.9) : TetePalette.textTertiary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(width: fullWidth ? nil : 212)
            .frame(maxWidth: fullWidth ? .infinity : nil, alignment: .leading)
            .background(
                isSelected ? tint : TetePalette.subtle,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private var clipGroupStrip: some View {
        let chronologicalGroups = vm.clipGroups.sorted { $0.timestampKey < $1.timestampKey }
        let useGrid = chronologicalGroups.count > 6 || vm.isMultiSegmentMode
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(vm.isMultiSegmentMode
                     ? "已拼接 \(vm.activeStitchedSegments.count) 段所选视频（共 \(formatTime(vm.durationSec))）"
                     : "已导入 \(chronologicalGroups.count) 段视频")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(TetePalette.textPrimary)
                Spacer()
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    vm.toggleMultiSegmentMode { msg, err in
                        store.showToast(msg, isError: err)
                    }
                } label: {
                    Text(vm.isMultiSegmentMode ? "退出多段拼接" : "多段拼接")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(vm.isMultiSegmentMode ? Color.white : TetePalette.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(vm.isMultiSegmentMode ? TetePalette.accent : TetePalette.accentSoft, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if vm.isMultiSegmentMode && chronologicalGroups.count > 4 {
                HStack(spacing: 6) {
                    Button(vm.isRangeSelectMode ? "区间连选中" : "切换区间连选") {
                        vm.setRangeSelectSubMode(!vm.isRangeSelectMode)
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(vm.isRangeSelectMode ? Color.white : TetePalette.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(vm.isRangeSelectMode ? TetePalette.accent : TetePalette.accentSoft, in: Capsule())
                    .buttonStyle(.plain)

                    if chronologicalGroups.count != vm.activeStitchedSegments.count {
                        quickBatchSegmentChip(title: "全选(\(chronologicalGroups.count))", icon: "checkmark.circle") {
                            vm.selectBatchSegments(chronologicalGroups, label: "全部导入视频") { msg, err in
                                store.showToast(msg, isError: err)
                            }
                        }
                    }

                    if vm.activeStitchedSegments.count > 1 {
                        quickBatchSegmentChip(title: "重选起点", icon: "arrow.counterclockwise") {
                            vm.resetMultiSelectionToSingle { msg, err in
                                store.showToast(msg, isError: err)
                            }
                        }
                    }
                }
            }

            let stitchedIDs = vm.activeStitchedSegments.map(\.id)
            if useGrid {
                let cols = [
                    GridItem(.flexible(), spacing: 6),
                    GridItem(.flexible(), spacing: 6),
                    GridItem(.flexible(), spacing: 6)
                ]
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVGrid(columns: cols, spacing: 6) {
                        ForEach(Array(chronologicalGroups.enumerated()), id: \.element.id) { idx, grp in
                            let ord = stitchedIDs.firstIndex(of: grp.id)
                            let selected = vm.isMultiSegmentMode ? (ord != nil) : (grp.id == vm.activeGroup?.id)
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                vm.handleSegmentTap(grp) { msg, isErr in
                                    store.showToast(msg, isError: isErr)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 3.5) {
                                    HStack(spacing: 4) {
                                        Text("#\(idx + 1)")
                                            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                            .foregroundStyle(selected ? Color.white.opacity(0.95) : TetePalette.textSecondary)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(selected ? Color.white.opacity(0.22) : TetePalette.card, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                                        Spacer(minLength: 2)
                                        if vm.isMultiSegmentMode, let ord {
                                            Text("第\(ord + 1)段")
                                                .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                                                .foregroundStyle(Color.white.opacity(0.92))
                                        }
                                    }
                                    Text(grp.shortTimeLabel)
                                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .foregroundStyle(selected ? Color.white : TetePalette.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 7.5)
                                .padding(.vertical, 6.5)
                                .background(selected ? TetePalette.accent : TetePalette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 196)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(chronologicalGroups) { grp in
                            let ord = stitchedIDs.firstIndex(of: grp.id)
                            let selected = vm.isMultiSegmentMode ? (ord != nil) : (grp.id == vm.activeGroup?.id)
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                vm.handleSegmentTap(grp) { msg, isErr in
                                    store.showToast(msg, isError: isErr)
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    if vm.isMultiSegmentMode, let ord {
                                        Text("\(ord + 1)")
                                            .font(.system(size: 9.5, weight: .heavy).monospacedDigit())
                                            .foregroundStyle(TetePalette.accent)
                                            .frame(width: 15, height: 15)
                                            .background(Color.white, in: Circle())
                                    }
                                    Text(grp.displayTitle)
                                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                    if grp.availableAngles.count > 1 {
                                        Text("\(grp.availableAngles.count)机位")
                                            .font(.system(size: 10, weight: .medium))
                                            .opacity(0.85)
                                    }
                                }
                                .foregroundStyle(selected ? Color.white : TetePalette.textPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(selected ? TetePalette.accent : TetePalette.subtle, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .surfaceCard(padding: 14)
    }

    // MARK: - 3. WYSIWYG Multi-Cam + Extended Outside-Footer Cinema Canvas

    private var previewCanvasCard: some View {
        let canvasGeo = currentCanvasGeometry
        let totalH = CGFloat(max(1, canvasGeo.canvasHeight))
        let topHeaderHeightFraction = CGFloat(canvasGeo.topHeaderHeight) / totalH
        let videoHeightFraction = CGFloat(canvasGeo.videoHeight) / totalH
        let statusBarHeightFraction = CGFloat(canvasGeo.statusBarHeight) / totalH
        let bottomChartHeightFraction = CGFloat(canvasGeo.bottomChartHeight) / totalH
        let activeSlots = vm.multiCamLayout.slots
        let baseSlotCount = activeSlots.filter { !$0.isOverlayPiP }.count
        let useAspectFillBase = baseSlotCount > 1
        let isTallPhoneCanvas = totalPreviewAspectRatio < 0.78
        let liveSlices: [DashcamTimeSeriesSlice] = showTimeSeriesChart
            ? DashcamTimeSeriesSampler.sampleMultiple(
                frames: vm.seiFrames,
                trimStart: vm.trimStartSec,
                trimEnd: vm.trimEndSec,
                currentTime: vm.currentTimeSec,
                metrics: selectedChartMetrics
            )
            : []

        return GeometryReader { geo in
            let topHeaderH = geo.size.height * topHeaderHeightFraction
            let videoStageRect = CGRect(
                x: 0,
                y: topHeaderH,
                width: geo.size.width,
                height: geo.size.height * videoHeightFraction
            )

            ZStack(alignment: .topLeading) {
                Color.black

                // Base & overlay camera slots
                ForEach(activeSlots) { slot in
                    let rect = CamCutHUDRenderer.resolveSlotRect(
                        for: slot,
                        in: videoStageRect,
                        avoiding: statusBarPosition
                    )
                    let assignedAngle = vm.angle(forSlot: slot.index)

                    Group {
                        if vm.isDemoMode {
                            DemoRoadBackdropView(frame: vm.currentSEIFrame, angle: assignedAngle)
                        } else if slot.index < vm.slotPlayers.count {
                            PlayerLayerRepresentable(
                                player: vm.slotPlayers[slot.index],
                                gravity: (slot.isOverlayPiP || useAspectFillBase) ? .resizeAspectFill : .resizeAspect
                            )
                        }
                    }
                    .frame(width: max(1, rect.width), height: max(1, rect.height))
                    .clipped()
                    .clipShape(
                        RoundedRectangle(
                            cornerRadius: slot.isOverlayPiP ? 10 : 0,
                            style: .continuous
                        )
                    )
                    .overlay(
                        Group {
                            if slot.isOverlayPiP {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.white.opacity(0.25), lineWidth: 1)
                            }
                        }
                    )
                    .shadow(color: slot.isOverlayPiP ? Color.black.opacity(0.35) : .clear, radius: 8, x: 0, y: 3)
                    .position(x: rect.midX, y: rect.midY)
                }

                // Shared CoreGraphics CamCut Overlays (Outside-Top Header + 3D Blue/Rainbow Trajectory + Bottom/Floating Charts + PRND/Pedal Status Bar)
                CamCutLiveOverlayRepresentable(
                    topHeaderHeightFraction: topHeaderHeightFraction,
                    videoHeightFraction: videoHeightFraction,
                    statusBarHeightFraction: statusBarHeightFraction,
                    bottomChartHeightFraction: bottomChartHeightFraction,
                    slots: activeSlots,
                    slotAngles: vm.slotAngles,
                    frame: vm.currentSEIFrame,
                    position: statusBarPosition,
                    barOpacity: statusBarOpacity,
                    showTrajectory: showTrajectory,
                    trajectoryStyle: trajectoryStyle,
                    showAccelDecelChevrons: showTrajectoryChevrons,
                    timeSeriesSlices: liveSlices,
                    chartPlacement: chartPlacement,
                    bottomChartMode: bottomChartMode,
                    layout: vm.multiCamLayout,
                    recordingTimestampText: liveRecordingTimestampText,
                    watermarkText: effectiveWatermarkText,
                    watermarkPosition: watermarkPosition,
                    watermarkStyle: watermarkStyle
                )

                if vm.isParsingSEI {
                    HStack(spacing: 6) {
                        ProgressView().tint(.white).scaleEffect(0.75)
                        Text("正在扫描并解析逐帧 SEI...")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.65), in: Capsule())
                    .padding(10)
                }
            }
        }
        .aspectRatio(totalPreviewAspectRatio, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(TetePalette.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(isTallPhoneCanvas ? 0.16 : 0.04), radius: 12, x: 0, y: 4)
        .frame(maxWidth: .infinity)
        .frame(height: isTallPhoneCanvas ? 456 : nil)
    }

    // MARK: - 4. Timeline Scrubber, Takeover Markers & Trimming

    private var timelineAndTakeoverCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    vm.togglePlayPause()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text(vm.isPlaying ? "暂停" : "播放预览")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(TetePalette.textPrimary)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(TetePalette.subtle, in: Capsule())
                }
                .buttonStyle(PressableScaleStyle())

                Spacer()

                Text("\(formatTime(vm.currentTimeSec)) / \(formatTime(vm.durationSec))")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(TetePalette.textSecondary)

                Spacer()

                Text(seiStatusBadgeText)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(vm.seiFrames.isEmpty ? TetePalette.textTertiary : TetePalette.emerald)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        (vm.seiFrames.isEmpty ? TetePalette.subtle : TetePalette.emerald.opacity(0.14)),
                        in: Capsule()
                    )
            }

            VStack(spacing: 8) {
                GeometryReader { geo in
                    let dur = max(vm.durationSec, 0.1)
                    let startX = geo.size.width * CGFloat(vm.trimStartSec / dur)
                    let endX = geo.size.width * CGFloat(vm.trimEndSec / dur)
                    let playX = geo.size.width * CGFloat(min(1.0, max(0.0, vm.currentTimeSec / dur)))

                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(TetePalette.subtle)
                            .frame(height: 8)

                        Capsule()
                            .fill(TetePalette.accent.opacity(0.28))
                            .frame(width: max(4, endX - startX), height: 8)
                            .offset(x: startX)

                        // Cross-segment minute seam ticks when >= 2 segments are stitched together
                        ForEach(Array(vm.segmentBoundaryMarkersSec.enumerated()), id: \.offset) { _, seamSec in
                            let seamX = geo.size.width * CGFloat(min(1.0, max(0.0, seamSec / dur)))
                            RoundedRectangle(cornerRadius: 1)
                                .fill(TetePalette.emerald)
                                .frame(width: 2.2, height: 14)
                                .offset(x: max(0, min(geo.size.width - 2.2, seamX - 1.1)))
                        }

                        // Critical highlight pins right on scrubber bar; all driving operations are plotted on the coordinate axis directly below!
                        ForEach(vm.eventMarkers.filter { $0.kind.isCriticalHighlight }) { marker in
                            let mX = geo.size.width * CGFloat(min(1.0, max(0.0, marker.timestampSec / dur)))
                            Circle()
                                .fill(eventMarkerTint(marker.kind))
                                .frame(width: 9, height: 9)
                                .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                                .offset(x: max(0, min(geo.size.width - 9, mX - 4.5)))
                        }

                        Circle()
                            .fill(TetePalette.accent)
                            .frame(width: 16, height: 16)
                            .shadow(color: Color.black.opacity(0.2), radius: 3, x: 0, y: 1)
                            .offset(x: max(0, min(geo.size.width - 16, playX - 8)))
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { val in
                                if vm.isPlaying { vm.stopPlayback() }
                                let ratio = min(1.0, max(0.0, val.location.x / max(1, geo.size.width)))
                                vm.seek(to: Double(ratio) * vm.durationSec)
                            }
                    )
                }
                .frame(height: 22)

                if !vm.eventMarkers.isEmpty {
                    operationCoordinateAxisSection
                }
            }

        HStack(spacing: 10) {
                Button {
                    vm.trimStartSec = min(vm.currentTimeSec, vm.trimEndSec - 0.5)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Text("设当前为起点 \(formatTime(vm.trimStartSec))")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(TetePalette.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    vm.trimEndSec = max(vm.currentTimeSec, vm.trimStartSec + 0.5)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Text("设当前为终点 \(formatTime(vm.trimEndSec))")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(TetePalette.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)

                if vm.trimStartSec > 0.05 || vm.trimEndSec < vm.durationSec - 0.05 {
                    Button {
                        vm.resetTrimRange()
                    } label: {
                        Text("重置")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(TetePalette.accent)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 32)
                            .background(TetePalette.accentSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .surfaceCard(padding: 16)
    }

    private func eventMarkerTint(_ kind: DashcamEventMarker.Kind) -> Color {
        switch kind {
        case .takeover:
            return Color.orange
        case .fsdEngage:
            return TetePalette.accent
        case .reverseGear:
            return Color(red: 239/255, green: 68/255, blue: 68/255)
        case .turnLeft, .turnRight:
            return TetePalette.emerald
        case .brakePedal, .hardBrake:
            return Color(red: 244/255, green: 88/255, blue: 68/255)
        case .accelPedal:
            return Color(red: 14/255, green: 165/255, blue: 233/255)
        }
    }

    private struct PositionedCoordinateMarker: Identifiable {
        let marker: DashcamEventMarker
        let lane: Int
        var id: String { marker.id }
    }

    private func layoutCoordinateMarkers(width: CGFloat, duration: Double) -> [PositionedCoordinateMarker] {
        let safeDur = max(0.1, duration)
        let minLabelSpacing: CGFloat = 46.0
        var laneLastRightX: [CGFloat] = [-999, -999]
        var result: [PositionedCoordinateMarker] = []
        result.reserveCapacity(vm.eventMarkers.count)

        for m in vm.eventMarkers {
            let x = width * CGFloat(min(1.0, max(0.0, m.timestampSec / safeDur)))
            let chosenLane: Int
            if x - laneLastRightX[0] >= minLabelSpacing {
                chosenLane = 0
            } else if x - laneLastRightX[1] >= minLabelSpacing {
                chosenLane = 1
            } else {
                chosenLane = (laneLastRightX[0] <= laneLastRightX[1]) ? 0 : 1
            }
            laneLastRightX[chosenLane] = x
            result.append(PositionedCoordinateMarker(marker: m, lane: chosenLane))
        }
        return result
    }

    private var operationCoordinateAxisSection: some View {
        let dur = max(vm.durationSec, 0.1)
        return VStack(alignment: .leading, spacing: 8) {
            // 1. Precision Coordinate Axis aligned 1:1 with the scrubber width above
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let positioned = layoutCoordinateMarkers(width: w, duration: dur)
                let playX = w * CGFloat(min(1.0, max(0.0, vm.currentTimeSec / dur)))
                let rulerY: CGFloat = 33.0

                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(TetePalette.subtle.opacity(0.68))

                    // Coordinate baseline ruler + 5 quarter time ticks
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: rulerY))
                        p.addLine(to: CGPoint(x: w, y: rulerY))
                        for step in 0...4 {
                            let tx = w * CGFloat(step) / 4.0
                            p.move(to: CGPoint(x: tx, y: rulerY - 3))
                            p.addLine(to: CGPoint(x: tx, y: rulerY + 2.5))
                        }
                    }
                    .stroke(TetePalette.textTertiary.opacity(0.35), lineWidth: 1)

                    // Time coordinate labels along bottom of ruler
                    ForEach(0..<5, id: \.self) { step in
                        let frac = Double(step) / 4.0
                        let labelStr = formatCoordinateTick(frac * dur)
                        let tx = w * CGFloat(frac)
                        Text(labelStr)
                            .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(TetePalette.textTertiary)
                            .position(
                                x: step == 0 ? 15 : (step == 4 ? max(15, w - 16) : tx),
                                y: 41.5
                            )
                    }

                    // Plotted driving operation spans, vertical coordinate drop-pins, and staggered tags
                    ForEach(positioned) { item in
                        let m = item.marker
                        let tint = eventMarkerTint(m.kind)
                        let x0 = w * CGFloat(min(1.0, max(0.0, m.timestampSec / dur)))
                        let x1 = w * CGFloat(min(1.0, max(0.0, m.effectiveEndTimestampSec / dur)))
                        let spanW = max(3.5, x1 - x0)
                        let laneY: CGFloat = (item.lane == 0) ? 9.5 : 22.0
                        let isNowActive = vm.currentTimeSec >= m.timestampSec - 0.15
                            && vm.currentTimeSec <= m.effectiveEndTimestampSec + 0.20

                        Capsule()
                            .fill(tint.opacity(isNowActive ? 0.85 : 0.45))
                            .frame(width: min(w - x0, spanW), height: 3.2)
                            .offset(x: min(w - 3.5, x0), y: rulerY - 1.6)

                        Rectangle()
                            .fill(tint.opacity(0.65))
                            .frame(width: 1.2, height: max(3, rulerY - laneY))
                            .offset(x: min(w - 1.5, x0), y: laneY)

                        Circle()
                            .fill(tint)
                            .frame(width: 5.5, height: 5.5)
                            .offset(x: max(0, min(w - 5.5, x0 - 2.75)), y: rulerY - 2.75)

                        Text(m.kind.shortCoordinateTag)
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(isNowActive ? Color.white : tint)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1.2)
                            .background(
                                isNowActive ? tint : TetePalette.card.opacity(0.92),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().stroke(tint.opacity(0.45), lineWidth: 0.7)
                            )
                            .position(
                                x: min(max(18, x0 + 10), max(18, w - 18)),
                                y: laneY
                            )
                    }

                    // Live playhead cursor needle across coordinate ruler
                    Rectangle()
                        .fill(TetePalette.accent)
                        .frame(width: 1.5, height: rulerY + 2)
                        .offset(x: max(0, min(w - 1.5, playX - 0.75)), y: 0)
                }
                .contentShape(Rectangle())
                .onTapGesture { loc in
                    if vm.isPlaying { vm.stopPlayback() }
                    let tappedSec = Double(min(1.0, max(0.0, loc.x / w))) * dur
                    let snapTol = dur * 0.045
                    if let nearest = vm.eventMarkers.min(by: { abs($0.timestampSec - tappedSec) < abs($1.timestampSec - tappedSec) }),
                       abs(nearest.timestampSec - tappedSec) <= snapTol {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        vm.seek(to: nearest.timestampSec)
                    } else {
                        vm.seek(to: tappedSec)
                    }
                }
            }
            .frame(height: 49)

            // 2. Chronological Tappable Operation Coordinate Chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(vm.eventMarkers) { marker in
                        let tint = eventMarkerTint(marker.kind)
                        let isActiveNow = vm.currentTimeSec >= marker.timestampSec - 0.15
                            && vm.currentTimeSec <= marker.effectiveEndTimestampSec + 0.20

                        HStack(spacing: 3) {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                if vm.isPlaying { vm.stopPlayback() }
                                vm.seek(to: marker.timestampSec)
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(isActiveNow ? Color.white : tint)
                                        .frame(width: 5.5, height: 5.5)
                                    Text(marker.kind.label)
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(formatTime(marker.timestampSec))
                                        .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                        .opacity(0.92)
                                }
                                .foregroundStyle(isActiveNow ? Color.white : tint)
                                .padding(.leading, 8.5)
                                .padding(.trailing, marker.kind.isCriticalHighlight ? 5 : 8.5)
                                .padding(.vertical, 5)
                            }
                            .buttonStyle(.plain)

                            if marker.kind.isCriticalHighlight {
                                Button {
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    vm.focusOnEvent(marker)
                                    store.showToast("已截取 \(marker.kind.label) 前后 15 秒片段")
                                } label: {
                                    Text("截取15s")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(isActiveNow ? tint : Color.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2.5)
                                        .background(isActiveNow ? Color.white : tint, in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .padding(.trailing, 5)
                            }
                        }
                        .background(
                            isActiveNow ? tint : tint.opacity(0.13),
                            in: Capsule()
                        )
                    }
                }
            }
        }
    }

    private func formatCoordinateTick(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = clamped - Double(mins * 60)
        if mins > 0 {
            return String(format: "%02d:%02.0f", mins, secs)
        }
        return String(format: "%.0fs", secs)
    }

    // MARK: - 5. Categorized & Collapsible Studio Layer Settings (Layout / Status & Trajectory / Watermark / Telemetry Chart)

    private var allStudioSectionsExpanded: Bool {
        expandCamLayoutSection && expandStatusAndTrajectorySection && expandWatermarkSection && expandChartSection
    }

    private var studioSettingsGroupSection: some View {
        VStack(spacing: 12) {
            HStack(alignment: .center) {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.below.square.and.square.filled")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(TetePalette.accent)
                    Text("画面图层与遥测参数")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(TetePalette.textSecondary)
                }
                Spacer()
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    let target = !allStudioSectionsExpanded
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        expandCamLayoutSection = target
                        expandStatusAndTrajectorySection = target
                        expandWatermarkSection = target
                        expandChartSection = target
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: allStudioSectionsExpanded ? "rectangle.compress.vertical" : "rectangle.expand.vertical")
                            .font(.system(size: 11, weight: .semibold))
                        Text(allStudioSectionsExpanded ? "全部收起" : "全部展开")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(TetePalette.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(TetePalette.accentSoft, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 2)

            multiCamLayoutCard
            statusAndTrajectoryCard
            watermarkSettingsCard
            telemetryChartCard
        }
    }

    private func camCutCollapsibleHeader(
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String,
        badgeText: String,
        badgeColor: Color = TetePalette.accent,
        isExpanded: Binding<Bool>
    ) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                isExpanded.wrappedValue.toggle()
            }
        } label: {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(iconColor.opacity(0.14))
                        .frame(width: 32, height: 32)
                    Image(systemName: icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(iconColor)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(TetePalette.textPrimary)

                        Spacer(minLength: 4)

                        Text(badgeText)
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(badgeColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(badgeColor)
                            .fixedSize(horizontal: true, vertical: false)

                        Image(systemName: isExpanded.wrappedValue ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(TetePalette.textTertiary)
                    }

                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(TetePalette.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var multiCamLayoutCard: some View {
        let slots = vm.multiCamLayout.slots
        let angleOptions = vm.availableAnglesForPicker

        return VStack(alignment: .leading, spacing: 14) {
            camCutCollapsibleHeader(
                icon: "square.grid.2x2.fill",
                iconColor: TetePalette.accent,
                title: "多路机位合并布局",
                subtitle: "支持 U 盘多视角同屏合并，自由指定各槽位机位视频（\(activeAspectBadgeText)）",
                badgeText: "\(vm.multiCamLayout.title) · \(slots.count)路",
                badgeColor: TetePalette.accent,
                isExpanded: $expandCamLayoutSection
            )

            if expandCamLayoutSection {
                Divider().overlay(TetePalette.hairline)

                // 7 Layout Presets Selector
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(DashcamMultiCamLayout.allCases) { preset in
                            let selected = (vm.multiCamLayout == preset)
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                vm.selectLayout(preset)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: layoutIconName(preset))
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(preset.title)
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundStyle(selected ? Color.white : TetePalette.textPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    selected ? TetePalette.accent : TetePalette.subtle,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                HStack {
                    Image(systemName: totalPreviewAspectRatio < 1.0 ? "iphone" : "aspectratio")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TetePalette.accent)
                    Text("当前成片比例：\(activeAspectBadgeText)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(TetePalette.textSecondary)
                    Spacer()
                }

                // Explicit Slot Position <-> Assigned Camera Video List
                VStack(spacing: 8) {
                    ForEach(slots) { slot in
                        let assigned = vm.angle(forSlot: slot.index)
                        let fileLabel = slotFileSubtitle(slotIndex: slot.index, angle: assigned)

                        HStack(spacing: 10) {
                            Text("\(slot.index + 1)")
                                .font(.system(size: 11, weight: .bold).monospacedDigit())
                                .foregroundStyle(TetePalette.accent)
                                .frame(width: 22, height: 22)
                                .background(TetePalette.accentSoft, in: Circle())

                            VStack(alignment: .leading, spacing: 2) {
                                Text(slot.positionTitle)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(TetePalette.textPrimary)
                                Text(fileLabel)
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundStyle(TetePalette.textSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer()

                            Menu {
                                ForEach(angleOptions) { candidate in
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        vm.setSlotAngle(candidate, forSlot: slot.index)
                                    } label: {
                                        HStack {
                                            Text(candidate.title)
                                            if candidate == assigned {
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(assigned.title)
                                        .font(.system(size: 12, weight: .semibold))
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.system(size: 10, weight: .bold))
                                }
                                .foregroundStyle(TetePalette.textPrimary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(TetePalette.card, in: Capsule())
                                .overlay(Capsule().stroke(TetePalette.hairline, lineWidth: 1))
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
        }
        .surfaceCard(padding: 16)
    }

    private func layoutIconName(_ preset: DashcamMultiCamLayout) -> String {
        switch preset {
        case .single: return "rectangle"
        case .pipTopRight: return "pip"
        case .pipTopLeft: return "pip.swap"
        case .tripleBlindSpot: return "squares.leading.rectangle"
        case .splitTopBottom: return "rectangle.split.1x2"
        case .topMainBottomPair: return "rectangle.split.2x2"
        case .quadGrid: return "square.grid.2x2"
        }
    }

    private func slotFileSubtitle(slotIndex: Int, angle: DashcamCameraAngle) -> String {
        if vm.isDemoMode {
            return "内置演示 · \(angle.rawValue).mp4"
        }
        let segs = vm.activeStitchedSegments
        if segs.count >= 2, let url = vm.videoURL(forSlot: slotIndex) {
            return "已拼接 \(segs.count) 段 · \(url.lastPathComponent)"
        }
        if let url = vm.videoURL(forSlot: slotIndex) {
            return url.lastPathComponent
        }
        return "未匹配到该机位文件"
    }

    // MARK: - 6A. Collapsible Status Bar & 3D Trajectory Ribbon Card

    private var statusAndTrajectoryCard: some View {
        let opacityPct = Int((statusBarOpacity * 100).rounded())
        let trajTag = showTrajectory ? (trajectoryStyle == .rainbowRoad ? "彩虹路" : "蓝色轨迹") : "轨迹关"
        let badge = statusBarPosition.isOutsideVideo
            ? "\(statusBarPosition.title) · \(trajTag)"
            : "\(statusBarPosition.title) \(opacityPct)% · \(trajTag)"

        return VStack(alignment: .leading, spacing: 14) {
            camCutCollapsibleHeader(
                icon: "steeringwheel",
                iconColor: TetePalette.emerald,
                title: "驾驶状态栏与行驶轨迹",
                subtitle: "状态栏位置与透明度 · 3D 车身轨迹光毯（经典蓝 / FSD 彩虹路）与加减速三角",
                badgeText: badge,
                badgeColor: TetePalette.emerald,
                isExpanded: $expandStatusAndTrajectorySection
            )

            if expandStatusAndTrajectorySection {
                Divider().overlay(TetePalette.hairline)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("状态栏位置")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TetePalette.textPrimary)
                        Spacer()
                        Text(statusBarPosition.isOutsideVideo ? "视频外独立底栏 · 零遮挡" : statusBarPosition.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(TetePalette.accent)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(DashcamStatusBarPosition.allCases) { pos in
                                let selected = (statusBarPosition == pos)
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    withAnimation(.easeOut(duration: 0.18)) {
                                        statusPosRaw = pos.rawValue
                                    }
                                } label: {
                                    Text(pos.title)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(selected ? Color.white : TetePalette.textPrimary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(
                                            selected ? TetePalette.accent : TetePalette.subtle,
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("状态栏背景不透明度")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(TetePalette.textPrimary)
                        Spacer()
                        Text("\(opacityPct)%")
                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                            .foregroundStyle(TetePalette.accent)
                    }
                    Slider(value: $statusBarOpacity, in: 0.0...1.0, step: 0.02)
                        .tint(TetePalette.accent)
                }

                Divider().overlay(TetePalette.hairline)

                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: $showTrajectory) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("3D 车辆行驶预计轨迹光毯")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(TetePalette.textPrimary)
                            Text("前进锁定前视 · R 档倒车自动切至后视机位 · 支持彩虹之路")
                                .font(.system(size: 11))
                                .foregroundStyle(TetePalette.textSecondary)
                        }
                    }
                    .tint(TetePalette.accent)

                    if showTrajectory {
                        HStack(spacing: 6) {
                            ForEach(DashcamTrajectoryStyle.allCases) { style in
                                let selected = (trajectoryStyle == style)
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    trajectoryStyleRaw = style.rawValue
                                } label: {
                                    HStack(spacing: 5) {
                                        if style == .rainbowRoad {
                                            Image(systemName: "sparkles")
                                                .font(.system(size: 11, weight: .bold))
                                        }
                                        Text(style.title)
                                            .font(.system(size: 12, weight: .semibold))
                                    }
                                    .foregroundStyle(selected ? Color.white : TetePalette.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background {
                                        if selected && style == .rainbowRoad {
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .fill(
                                                    LinearGradient(
                                                        colors: [.red, .orange, .green, .cyan, .blue, .purple],
                                                        startPoint: .leading,
                                                        endPoint: .trailing
                                                    )
                                                )
                                        } else {
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .fill(selected ? TetePalette.accent : TetePalette.subtle)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Toggle(isOn: $showTrajectoryChevrons) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("加减速正/倒三角动态透明度指示")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(TetePalette.textPrimary)
                                Text("减速流动倒三角 ▼ · 加速推进正三角 ▲ · 透明度随加减速程度动态渐变")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(TetePalette.textSecondary)
                            }
                        }
                        .tint(TetePalette.accent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
        .surfaceCard(padding: 16)
    }

    // MARK: - 6B. Collapsible Timestamp & Firmware/FSD Watermark Card

    private var watermarkSettingsCard: some View {
        let badge = showVersionWatermark ? watermarkPosition.title : "已关闭"
        let badgeCol: Color = showVersionWatermark ? TetePalette.accent : TetePalette.textSecondary

        return VStack(alignment: .leading, spacing: 14) {
            camCutCollapsibleHeader(
                icon: "clock.badge.checkmark",
                iconColor: Color.indigo,
                title: "记录仪时间与车机版本水印",
                subtitle: "支持画面外顶栏/底栏一体化零遮挡展示，自由组合时间、车名、固件与 FSD 版本",
                badgeText: badge,
                badgeColor: badgeCol,
                isExpanded: $expandWatermarkSection
            )

            if expandWatermarkSection {
                Divider().overlay(TetePalette.hairline)

                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: $showVersionWatermark) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("开启时间与车机/FSD 版本水印")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(TetePalette.textPrimary)
                            Text("画中画与多机位布局自动避让不撞窗")
                                .font(.system(size: 11))
                                .foregroundStyle(TetePalette.textSecondary)
                        }
                    }
                    .tint(TetePalette.accent)

                    if showVersionWatermark {
                        let outsidePositions: [DashcamWatermarkPosition] = [.outsideTop, .statusBarIntegrated]
                        let insidePositions: [DashcamWatermarkPosition] = [.topCenter, .topRight, .topLeft, .bottomRight, .bottomLeft]

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("展示位置")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(TetePalette.textSecondary)
                                Spacer()
                                Text(
                                    watermarkPosition.isOutsideTop
                                        ? "画面外独立最上方顶栏 · 零画面遮挡"
                                        : (watermarkPosition.isIntegratedInStatusBar && statusBarPosition.isOutsideVideo
                                            ? "左时间 · 右车型/版本 · 零画面遮挡"
                                            : watermarkPosition.title)
                                )
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(TetePalette.accent)
                            }

                            HStack(spacing: 6) {
                                ForEach(outsidePositions) { wPos in
                                    let selected = (watermarkPosition == wPos)
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        withAnimation(.easeOut(duration: 0.18)) {
                                            watermarkPosRaw = wPos.rawValue
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: wPos.isOutsideTop ? "menubar.dock.rectangle" : "dock.rectangle")
                                                .font(.system(size: 11, weight: .semibold))
                                            Text(wPos.title)
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .lineLimit(1)
                                                .minimumScaleFactor(0.85)
                                        }
                                        .foregroundStyle(selected ? Color.white : TetePalette.textPrimary)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(
                                            selected ? TetePalette.accent : TetePalette.subtle,
                                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            LazyVGrid(
                                columns: [
                                    GridItem(.flexible(), spacing: 6),
                                    GridItem(.flexible(), spacing: 6),
                                    GridItem(.flexible(), spacing: 6)
                                ],
                                spacing: 6
                            ) {
                                ForEach(insidePositions) { wPos in
                                    let selected = (watermarkPosition == wPos)
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        withAnimation(.easeOut(duration: 0.18)) {
                                            watermarkPosRaw = wPos.rawValue
                                        }
                                    } label: {
                                        Text(wPos.title)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.85)
                                            .foregroundStyle(selected ? Color.white : TetePalette.textPrimary)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 7)
                                            .background(
                                                selected ? TetePalette.accent : TetePalette.subtle,
                                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        if !watermarkPosition.isOutsideTop && (!watermarkPosition.isIntegratedInStatusBar || !statusBarPosition.isOutsideVideo) {
                            HStack(spacing: 6) {
                                ForEach(DashcamWatermarkStyle.allCases) { wStyle in
                                    let selected = (watermarkStyle == wStyle)
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        watermarkStyleRaw = wStyle.rawValue
                                    } label: {
                                        Text(wStyle.title)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(selected ? Color.white : TetePalette.textPrimary)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 7)
                                            .background(
                                                selected ? TetePalette.accent : TetePalette.subtle,
                                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("展示字段自由组合（记录仪时间随播放逐秒跳动）")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(TetePalette.textSecondary)

                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                                watermarkFieldChip(title: "记录仪时间", isOn: wmShowTimestamp) {
                                    toggleWatermarkPart(time: true)
                                }
                                watermarkFieldChip(title: "车辆名称", isOn: wmShowCarName) {
                                    toggleWatermarkPart(car: true)
                                }
                                watermarkFieldChip(title: "车机版本", isOn: wmShowFirmware) {
                                    toggleWatermarkPart(fw: true)
                                }
                                watermarkFieldChip(title: "FSD 版本", isOn: wmShowFSD) {
                                    toggleWatermarkPart(fsd: true)
                                }
                            }
                        }

                        if wmShowCarName {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text("车辆显示名称（可修改，首页与水印同步生效）")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(TetePalette.textSecondary)
                                    Spacer()
                                    if !store.customCarName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        Button("恢复原名") {
                                            store.customCarName = ""
                                        }
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(TetePalette.accent)
                                        .buttonStyle(.plain)
                                    }
                                }
                                TextField(store.overview?.carName ?? "Model Y", text: $store.customCarName)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(TetePalette.textPrimary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 8)
                                    .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            Text("当前自动组合：\(autoDetectedWatermarkText)（下方留空即使用自动组合）")
                                .font(.system(size: 10.5))
                                .foregroundStyle(TetePalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            TextField("留空自动组合，或输入完全自定义文案覆盖", text: $customWatermarkText)
                                .font(.system(size: 12.5))
                                .foregroundStyle(TetePalette.textPrimary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 8)
                                .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                }
            }
        }
        .surfaceCard(padding: 16)
    }

    // MARK: - 6C. Collapsible Real-Time Telemetry Line Chart Card

    private var telemetryChartCard: some View {
        let badge = showTimeSeriesChart
            ? "\(chartPlacement.title) · \(selectedChartMetrics.count)项"
            : "已关闭"
        let badgeCol: Color = showTimeSeriesChart ? Color.orange : TetePalette.textSecondary

        return VStack(alignment: .leading, spacing: 14) {
            camCutCollapsibleHeader(
                icon: "chart.xyaxis.line",
                iconColor: Color.orange,
                title: "实时遥测走势图",
                subtitle: "车速、纵向 G 值、方向盘转角与踏板曲线 · 支持视频外下方独立展示或多指标叠加",
                badgeText: badge,
                badgeColor: badgeCol,
                isExpanded: $expandChartSection
            )

            if expandChartSection {
                Divider().overlay(TetePalette.hairline)

                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: $showTimeSeriesChart) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("开启 CamCut 实时遥测走势图")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(TetePalette.textPrimary)
                            Text("支持最下方独立全宽展示与多指标同时勾选叠加")
                                .font(.system(size: 11))
                                .foregroundStyle(TetePalette.textSecondary)
                        }
                    }
                    .tint(TetePalette.accent)

                    if showTimeSeriesChart {
                        HStack(spacing: 6) {
                            ForEach(DashcamChartPlacement.allCases) { place in
                                let selected = (chartPlacement == place)
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    chartPlacementRaw = place.rawValue
                                } label: {
                                    Text(place.title)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(selected ? Color.white : TetePalette.textPrimary)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 7)
                                        .background(
                                            selected ? TetePalette.accent : TetePalette.subtle,
                                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("走势图指标（可多选叠加展示）")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(TetePalette.textSecondary)

                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                                ForEach(DashcamChartMetric.allCases) { metric in
                                    let isSelected = selectedChartMetrics.contains(metric)
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        toggleChartMetric(metric)
                                    } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 12, weight: .semibold))
                                            Text(metric.title)
                                                .font(.system(size: 12, weight: .semibold))
                                        }
                                        .foregroundStyle(isSelected ? Color.white : TetePalette.textPrimary)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(
                                            isSelected ? TetePalette.accent : TetePalette.subtle,
                                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        if chartPlacement == .bottomDocked && selectedChartMetrics.count >= 2 {
                            HStack(spacing: 6) {
                                ForEach(DashcamBottomChartMode.allCases) { mode in
                                    let selected = (bottomChartMode == mode)
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        bottomChartModeRaw = mode.rawValue
                                    } label: {
                                        Text(mode.title)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(selected ? TetePalette.accent : TetePalette.textSecondary)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 6)
                                            .background(
                                                selected ? TetePalette.accentSoft : TetePalette.subtle,
                                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
        }
        .surfaceCard(padding: 16)
    }

    // MARK: - 7. Hardware Export & Share Card

    private var exportActionCard: some View {
        let clipLen = max(0.1, vm.trimEndSec - vm.trimStartSec)
        let slotCount = vm.multiCamLayout.slots.count
        let spec = exportFormatSpec
        return VStack(spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "film")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TetePalette.accent)
                    Text("导出格式：\(spec.summaryBadge)")
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(TetePalette.textPrimary)
                }
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showInlineFormatPicker.toggle()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(showInlineFormatPicker ? "收起格式" : "修改格式")
                            .font(.system(size: 11.5, weight: .semibold))
                        Image(systemName: showInlineFormatPicker ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(TetePalette.accent)
                }
                .buttonStyle(.plain)
            }

            if showInlineFormatPicker {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        ForEach(DashcamExportContainer.allCases) { c in
                            let sel = (spec.container == c)
                            Button {
                                exportContainerRaw = c.rawValue
                            } label: {
                                Text(c.title)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(sel ? Color.white : TetePalette.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(sel ? TetePalette.accent : TetePalette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    HStack(spacing: 6) {
                        ForEach(DashcamExportCodec.allCases) { cd in
                            let sel = (spec.codec == cd)
                            Button {
                                exportCodecRaw = cd.rawValue
                            } label: {
                                Text(cd.title)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(sel ? Color.white : TetePalette.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(sel ? TetePalette.accent : TetePalette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    HStack(spacing: 6) {
                        ForEach(DashcamExportResolution.allCases) { res in
                            let sel = (spec.resolution == res)
                            Button {
                                exportResolutionRaw = res.rawValue
                            } label: {
                                Text(res.title)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(sel ? Color.white : TetePalette.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(sel ? TetePalette.accent : TetePalette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text("也可在「设置 → 影像导出格式与画质」中随时查看与配置详细参数。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(TetePalette.textTertiary)
                }
                .padding(10)
                .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if vm.isBuiltInPreviewOnlySample {
                HStack(spacing: 10) {
                    Image(systemName: "eye.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(TetePalette.accent)
                    VStack(alignment: .leading, spacing: 2.5) {
                        Text("内置案例仅供实时预览，不支持合成导出")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(TetePalette.textPrimary)
                        Text("请通过上方「读取 U 盘目录 / 文件选视频 / 系统相册」导入你的实车录像后再导出高清成片。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(TetePalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                Button {
                    guard !vm.isExporting else { return }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    Task {
                        await vm.exportCurrentClip(
                            aspectMode: .autoMobile,
                            exportSpec: spec,
                            statusBarPosition: statusBarPosition,
                            statusBarOpacity: statusBarOpacity,
                            showTrajectory: showTrajectory,
                            trajectoryStyle: trajectoryStyle,
                            showAccelDecelChevrons: showTrajectoryChevrons,
                            showTimeSeriesChart: showTimeSeriesChart,
                            chartMetrics: selectedChartMetrics,
                            chartPlacement: chartPlacement,
                            bottomChartMode: bottomChartMode,
                            showRecordingTimestamp: showVersionWatermark && wmShowTimestamp,
                            watermarkText: effectiveWatermarkText,
                            watermarkPosition: watermarkPosition,
                            watermarkStyle: watermarkStyle
                        ) { msg, isErr in
                            store.showToast(msg, isError: isErr)
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if vm.isExporting {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.88)
                            Text(String(format: "正在逐帧硬件合成 %.0f%%...", vm.exportProgress * 100.0))
                                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                        } else {
                            Image(systemName: "square.and.arrow.down.fill")
                                .font(.system(size: 15, weight: .semibold))
                            Text(String(format: "合成导出 %d 路高清视频 (%.1f 秒)", slotCount, clipLen))
                                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                        }
                    }
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(TetePalette.primaryBtnBG, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressableScaleStyle())
            }

            if vm.isExporting {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(TetePalette.subtle)
                        Capsule()
                            .fill(TetePalette.accent)
                            .frame(width: geo.size.width * CGFloat(min(1.0, max(0.0, vm.exportProgress))))
                    }
                }
                .frame(height: 6)
            }

            if let exported = vm.lastExportedURL {
                ShareLink(item: exported) {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 14, weight: .semibold))
                        Text("直接分享刚导出的视频")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(TetePalette.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(TetePalette.accentSoft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(PressableScaleStyle())
            }
        }
        .surfaceCard(padding: 16)
    }

    private var seiStatusBadgeText: String {
        if vm.isDemoMode { return "演示 SEI 流" }
        if vm.isParsingSEI { return "解析中..." }
        if vm.seiFrames.isEmpty { return "无 SEI 流" }
        return "\(vm.seiFrames.count) 帧 SEI"
    }

    private func formatTime(_ sec: Double) -> String {
        let s = max(0, sec)
        let mins = Int(s) / 60
        let rem = s - Double(mins * 60)
        return String(format: "%02d:%04.1f", mins, rem)
    }

    private func toggleChartMetric(_ metric: DashcamChartMetric) {
        var current = selectedChartMetrics
        if current.contains(metric) {
            guard current.count > 1 else { return }
            current.removeAll { $0 == metric }
        } else {
            current.append(metric)
        }
        chartMetricsCSV = DashcamChartMetric.encodeCSV(current)
    }

    private func watermarkFieldChip(title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(isOn ? Color.white : TetePalette.textPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                isOn ? TetePalette.accent : TetePalette.subtle,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private func toggleWatermarkPart(time: Bool = false, car: Bool = false, fw: Bool = false, fsd: Bool = false) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let activeCount = [wmShowTimestamp, wmShowCarName, wmShowFirmware, wmShowFSD].filter { $0 }.count
        if time {
            if wmShowTimestamp && activeCount <= 1 { return }
            wmShowTimestamp.toggle()
        } else if car {
            if wmShowCarName && activeCount <= 1 { return }
            wmShowCarName.toggle()
        } else if fw {
            if wmShowFirmware && activeCount <= 1 { return }
            wmShowFirmware.toggle()
        } else if fsd {
            if wmShowFSD && activeCount <= 1 { return }
            wmShowFSD.toggle()
        }
    }
}

// MARK: - UIKit Bridges

private struct PlayerLayerRepresentable: UIViewRepresentable {
    let player: AVPlayer
    let gravity: AVLayerVideoGravity

    func makeUIView(context: Context) -> PlayerContainerUIView {
        let v = PlayerContainerUIView()
        v.playerLayer.player = player
        v.playerLayer.videoGravity = gravity
        return v
    }

    func updateUIView(_ uiView: PlayerContainerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        uiView.playerLayer.videoGravity = gravity
        uiView.setNeedsLayout()
    }

    final class PlayerContainerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

        override func layoutSubviews() {
            super.layoutSubviews()
            playerLayer.frame = bounds
        }
    }
}

private struct CamCutLiveOverlayRepresentable: UIViewRepresentable {
    let topHeaderHeightFraction: CGFloat
    let videoHeightFraction: CGFloat
    let statusBarHeightFraction: CGFloat
    let bottomChartHeightFraction: CGFloat
    let slots: [DashcamLayoutSlot]
    let slotAngles: [DashcamCameraAngle]
    let frame: DashcamSEIFrame?
    let position: DashcamStatusBarPosition
    let barOpacity: Double
    let showTrajectory: Bool
    let trajectoryStyle: DashcamTrajectoryStyle
    let showAccelDecelChevrons: Bool
    let timeSeriesSlices: [DashcamTimeSeriesSlice]
    let chartPlacement: DashcamChartPlacement
    let bottomChartMode: DashcamBottomChartMode
    let layout: DashcamMultiCamLayout
    let recordingTimestampText: String?
    let watermarkText: String?
    let watermarkPosition: DashcamWatermarkPosition
    let watermarkStyle: DashcamWatermarkStyle

    func makeUIView(context: Context) -> OverlayCanvasUIView {
        let v = OverlayCanvasUIView()
        v.isOpaque = false
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = false
        v.contentMode = .redraw
        return v
    }

    func updateUIView(_ uiView: OverlayCanvasUIView, context: Context) {
        uiView.topHeaderHeightFraction = topHeaderHeightFraction
        uiView.videoHeightFraction = videoHeightFraction
        uiView.statusBarHeightFraction = statusBarHeightFraction
        uiView.bottomChartHeightFraction = bottomChartHeightFraction
        uiView.slots = slots
        uiView.slotAngles = slotAngles
        uiView.frameData = frame
        uiView.position = position
        uiView.barOpacity = barOpacity
        uiView.showTrajectory = showTrajectory
        uiView.trajectoryStyle = trajectoryStyle
        uiView.showAccelDecelChevrons = showAccelDecelChevrons
        uiView.timeSeriesSlices = timeSeriesSlices
        uiView.chartPlacement = chartPlacement
        uiView.bottomChartMode = bottomChartMode
        uiView.multiCamLayout = layout
        uiView.recordingTimestampText = recordingTimestampText
        uiView.watermarkText = watermarkText
        uiView.watermarkPosition = watermarkPosition
        uiView.watermarkStyle = watermarkStyle
        uiView.setNeedsDisplay()
    }

    final class OverlayCanvasUIView: UIView {
        var topHeaderHeightFraction: CGFloat = 0.0
        var videoHeightFraction: CGFloat = 1.0
        var statusBarHeightFraction: CGFloat = 0.0
        var bottomChartHeightFraction: CGFloat = 0.0
        var slots: [DashcamLayoutSlot] = []
        var slotAngles: [DashcamCameraAngle] = []
        var frameData: DashcamSEIFrame?
        var position: DashcamStatusBarPosition = .outsideBottom
        var barOpacity: Double = 0.78
        var showTrajectory: Bool = true
        var trajectoryStyle: DashcamTrajectoryStyle = .classicBlue
        var showAccelDecelChevrons: Bool = true
        var timeSeriesSlices: [DashcamTimeSeriesSlice] = []
        var chartPlacement: DashcamChartPlacement = .bottomDocked
        var bottomChartMode: DashcamBottomChartMode = .stackedLanes
        var multiCamLayout: DashcamMultiCamLayout = .single
        var recordingTimestampText: String?
        var watermarkText: String?
        var watermarkPosition: DashcamWatermarkPosition = .statusBarIntegrated
        var watermarkStyle: DashcamWatermarkStyle = .frostedCapsule

        override func layoutSubviews() {
            super.layoutSubviews()
            setNeedsDisplay()
        }

        override func draw(_ rect: CGRect) {
            guard let ctx = UIGraphicsGetCurrentContext(), bounds.width > 10, bounds.height > 10 else { return }
            let topH = bounds.height * topHeaderHeightFraction
            let videoH = bounds.height * videoHeightFraction
            let barH = bounds.height * statusBarHeightFraction
            let chartH = bounds.height * bottomChartHeightFraction

            let topHeaderRect = CGRect(x: 0, y: 0, width: bounds.width, height: topH)
            let stage = CGRect(x: 0, y: topH, width: bounds.width, height: videoH)
            let barFooterRect = CGRect(x: 0, y: topH + videoH, width: bounds.width, height: barH)
            let bottomChartRect = CGRect(x: 0, y: topH + videoH + barH, width: bounds.width, height: chartH)

            var badges: [CamCutSlotBadgeInfo] = []
            for slot in slots {
                let sRect = CamCutHUDRenderer.resolveSlotRect(for: slot, in: stage, avoiding: position)
                let angle = slot.index < slotAngles.count ? slotAngles[slot.index] : .front
                badges.append(CamCutSlotBadgeInfo(rect: sRect, title: angle.title, isOverlayPiP: slot.isOverlayPiP))
            }

            let trajTarget = CamCutHUDRenderer.resolveTrajectoryTarget(
                gear: frameData?.gear ?? .drive,
                slots: slots,
                slotAngles: slotAngles,
                in: stage,
                avoiding: position
            )

            CamCutHUDRenderer.drawOverlays(
                in: ctx,
                totalCanvasSize: bounds.size,
                topHeaderRect: topHeaderRect,
                videoStageRect: stage,
                statusBarFooterRect: barFooterRect,
                bottomChartRect: bottomChartRect,
                trajectoryTargetRect: trajTarget?.rect,
                trajectoryIsOverlayPiP: trajTarget?.isOverlayPiP ?? false,
                slotBadges: badges,
                frame: frameData,
                position: position,
                barOpacity: barOpacity,
                showTrajectory: showTrajectory,
                trajectoryStyle: trajectoryStyle,
                showAccelDecelChevrons: showAccelDecelChevrons,
                timeSeriesSlices: timeSeriesSlices,
                chartPlacement: chartPlacement,
                bottomChartMode: bottomChartMode,
                layout: multiCamLayout,
                recordingTimestampText: recordingTimestampText,
                watermarkText: watermarkText,
                watermarkPosition: watermarkPosition,
                watermarkStyle: watermarkStyle
            )
        }
    }
}

private struct DemoRoadBackdropView: View {
    let frame: DashcamSEIFrame?
    let angle: DashcamCameraAngle

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(
                    colors: backdropGradientColors,
                    startPoint: .top,
                    endPoint: .bottom
                )

                Path { p in
                    let hY = geo.size.height * 0.545
                    p.move(to: CGPoint(x: 0, y: hY))
                    p.addLine(to: CGPoint(x: geo.size.width, y: hY))
                }
                .stroke(Color.white.opacity(0.08), lineWidth: 1)

                Path { p in
                    let hY = geo.size.height * 0.545
                    let bY = geo.size.height
                    let shift = CGFloat((frame?.steeringAngleDeg ?? 0) * (angle == .back ? 0.35 : -0.45))
                    p.move(to: CGPoint(x: geo.size.width * 0.44 + shift, y: hY))
                    p.addLine(to: CGPoint(x: geo.size.width * 0.06, y: bY))
                    p.move(to: CGPoint(x: geo.size.width * 0.56 + shift, y: hY))
                    p.addLine(to: CGPoint(x: geo.size.width * 0.94, y: bY))
                }
                .stroke(Color.white.opacity(0.11), style: StrokeStyle(lineWidth: 1.2, dash: [6, 6]))
            }
        }
    }

    private var backdropGradientColors: [Color] {
        switch angle {
        case .front:
            return [
                Color(red: 14/255, green: 19/255, blue: 30/255),
                Color(red: 24/255, green: 31/255, blue: 46/255),
                Color(red: 18/255, green: 21/255, blue: 28/255)
            ]
        case .leftRepeater, .leftPillar:
            return [
                Color(red: 17/255, green: 22/255, blue: 34/255),
                Color(red: 21/255, green: 29/255, blue: 40/255),
                Color(red: 15/255, green: 18/255, blue: 25/255)
            ]
        case .rightRepeater, .rightPillar:
            return [
                Color(red: 16/255, green: 23/255, blue: 33/255),
                Color(red: 23/255, green: 28/255, blue: 41/255),
                Color(red: 15/255, green: 18/255, blue: 25/255)
            ]
        case .back:
            return [
                Color(red: 19/255, green: 20/255, blue: 30/255),
                Color(red: 26/255, green: 27/255, blue: 39/255),
                Color(red: 16/255, green: 18/255, blue: 24/255)
            ]
        }
    }
}

private struct DocumentPickerSheet: UIViewControllerRepresentable {
    let contentTypes: [UTType]
    let asCopy: Bool
    let allowsMultipleSelection: Bool
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(asCopy: asCopy, onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: asCopy)
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let asCopy: Bool
        let onPick: ([URL]) -> Void
        init(asCopy: Bool, onPick: @escaping ([URL]) -> Void) {
            self.asCopy = asCopy
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !urls.isEmpty else { return }
            // CRITICAL: When `asCopy == true`, UIKit places picked files in ephemeral `tmp/...-Inbox/` and deletes them right after sheet dismissal!
            // Persist synchronously into `Caches/CamCutImports/` before returning so multi-segment stitching & hardware export always find every video track.
            let stableURLs = asCopy ? CamCutStudioViewModel.persistPickedVideosToSandbox(urls) : urls
            onPick(stableURLs)
        }
    }
}

private struct RawVideoPhotoPickerSheet: UIViewControllerRepresentable {
    var selectionLimit: Int = 6
    let onComplete: (Result<[URL], Error>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onComplete: onComplete) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .videos
        config.selectionLimit = selectionLimit
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onComplete: (Result<[URL], Error>) -> Void
        init(onComplete: @escaping (Result<[URL], Error>) -> Void) { self.onComplete = onComplete }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            let movieType = UTType.movie.identifier
            let providers = results.map(\.itemProvider).filter { $0.hasItemConformingToTypeIdentifier(movieType) }
            guard !providers.isEmpty else { return }

            let lock = NSLock()
            let group = DispatchGroup()
            var loadedByOrder: [Int: URL] = [:]
            var firstError: Error?

            for (idx, provider) in providers.enumerated() {
                group.enter()
                provider.loadFileRepresentation(forTypeIdentifier: movieType) { tempURL, error in
                    defer { group.leave() }
                    if let error {
                        lock.lock()
                        if firstError == nil { firstError = error }
                        lock.unlock()
                        return
                    }
                    guard let tempURL else { return }
                    let fm = FileManager.default
                    let tmpStage = fm.temporaryDirectory.appendingPathComponent("ph_pick_\(idx)_\(UUID().uuidString.prefix(6))_\(tempURL.lastPathComponent)")
                    if (try? fm.copyItem(at: tempURL, to: tmpStage)) != nil {
                        lock.lock()
                        loadedByOrder[idx] = tmpStage
                        lock.unlock()
                    }
                }
            }

            group.notify(queue: .global(qos: .userInitiated)) {
                let orderedTemp = loadedByOrder.keys.sorted().compactMap { loadedByOrder[$0] }
                if orderedTemp.isEmpty, let err = firstError {
                    DispatchQueue.main.async { self.onComplete(.failure(err)) }
                    return
                }
                let persisted = CamCutStudioViewModel.persistPickedVideosToSandbox(orderedTemp)
                for u in orderedTemp { try? FileManager.default.removeItem(at: u) }
                DispatchQueue.main.async { self.onComplete(.success(persisted)) }
            }
        }
    }
}
#endif
