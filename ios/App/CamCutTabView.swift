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
    @Published var multiCamLayout: DashcamMultiCamLayout = .single
    @Published var slotAngles: [DashcamCameraAngle] = [.front]

    @Published var seiFrames: [DashcamSEIFrame] = []
    @Published var eventMarkers: [DashcamEventMarker] = []
    @Published var isDemoMode: Bool = true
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

    private var slotStatusObservers: [NSKeyValueObservation?] = [nil, nil, nil, nil]
    private var timeObserverToken: Any?
    private var endObserver: NSObjectProtocol?
    private var demoTimer: Timer?
    private var activeSecurityScopedURL: URL?
    private var parseTask: Task<Void, Never>?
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

    var availableAnglesForPicker: [DashcamCameraAngle] {
        if isDemoMode {
            return DashcamCameraAngle.allCases
        }
        let angles = activeGroup?.availableAngles ?? []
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
        guard !isDemoMode, let grp = activeGroup else { return nil }
        let chosen = angle(forSlot: index)
        return grp.cameraURLs[chosen] ?? grp.primaryURL
    }

    func loadBuiltInDemo() {
        parseTask?.cancel()
        folderScanTask?.cancel()
        stopPlayback()
        releaseSecurityScope()
        isDemoMode = true
        isParsingSEI = false
        singleCameraAspectRatio = 1448.0 / 938.0
        usbEvents = []
        selectedCategoryFilter = nil
        selectedEventID = nil
        clipGroups = []
        selectedGroupID = nil
        multiCamLayout = .single
        slotAngles = multiCamLayout.defaultAssignments(availableAngles: DashcamCameraAngle.allCases)

        let demo = DashcamSEIParser.demoFrames(durationSec: 36.0)
        seiFrames = demo
        eventMarkers = DashcamSEIParser.detectEvents(in: demo)
        durationSec = 36.0
        trimStartSec = 0.0
        trimEndSec = 36.0
        currentTimeSec = 19.6
        lastExportedURL = nil
        activeClipDate = nil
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
    }

    func importUSBFolder(folderURL: URL, onToast: @escaping (String, Bool) -> Void) {
        parseTask?.cancel()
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
        guard let targetSeg = event.defaultSegment ?? event.segments.last else { return }
        if targetSeg.availableAngles.count >= 3 && multiCamLayout == .single {
            multiCamLayout = .tripleBlindSpot
        }
        selectClipGroup(targetSeg) { msg, isErr in
            if let summary = customSummaryToast, !isErr {
                onToast?(summary, false)
            } else {
                onToast?(msg, isErr)
            }
        }
    }

    func importSingleVideo(fileURL: URL, isSecurityScoped: Bool, onToast: @escaping (String, Bool) -> Void) {
        parseTask?.cancel()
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
        usbEvents = []
        selectedCategoryFilter = nil
        selectedEventID = nil
        clipGroups = [first]
        multiCamLayout = .single
        selectClipGroup(first, onToast: onToast)
    }

    func selectClipGroup(_ group: DashcamEventClipGroup, onToast: ((String, Bool) -> Void)? = nil) {
        parseTask?.cancel()
        stopPlayback()
        selectedGroupID = group.id
        if group.availableAngles.count <= 1 {
            multiCamLayout = .single
        }
        slotAngles = multiCamLayout.defaultAssignments(availableAngles: group.availableAngles)
        lastExportedURL = nil

        configurePlayers()

        guard let seiSourceURL = group.cameraURLs[.front] ?? group.primaryURL else { return }
        let displayURL = videoURL(forSlot: 0) ?? seiSourceURL
        let expectedGroupID = group.id
        isParsingSEI = true

        parseTask = Task {
            let displayAsset = AVURLAsset(url: displayURL)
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

            let seiAsset = AVURLAsset(url: seiSourceURL)
            let dur = (try? await seiAsset.load(.duration)).map(CMTimeGetSeconds) ?? 60.0
            let validDur = (dur.isFinite && dur > 0.2) ? dur : 60.0

            // Extract clip recording timestamp from TeslaCam filename or file metadata + check MP4 software metadata atom
            let fileCreation = (try? seiSourceURL.resourceValues(forKeys: [.creationDateKey]))?.creationDate
            let parsedClipDate = TeslaFirmwareFSDMapper.parseDashcamTimestamp(group.timestampKey)
                ?? TeslaFirmwareFSDMapper.parseDashcamTimestamp(seiSourceURL.lastPathComponent)
                ?? fileCreation

            var extractedSW: String?
            if let metaItems = try? await seiAsset.load(.metadata) {
                for item in metaItems {
                    if let str = try? await item.load(.stringValue),
                       str.range(of: #"^202\d\.\d+(\.\d+)*"#, options: .regularExpression) != nil {
                        extractedSW = TeslaFirmwareFSDMapper.cleanFirmwareToken(str)
                        break
                    }
                }
            }

            let parsedResult = await Task.detached(priority: .userInitiated) {
                (try? DashcamSEIParser.parseMP4(at: seiSourceURL)) ?? []
            }.value

            guard !Task.isCancelled, !self.isDemoMode, self.selectedGroupID == expectedGroupID else { return }

            self.singleCameraAspectRatio = resolvedAspect
            self.activeClipDate = parsedClipDate
            self.activeClipSoftwareTag = extractedSW
            self.durationSec = validDur
            self.trimStartSec = 0.0
            self.trimEndSec = validDur
            self.seiFrames = parsedResult
            self.eventMarkers = DashcamSEIParser.detectEvents(in: parsedResult)
            self.isParsingSEI = false

            if let takeover = self.eventMarkers.first(where: { $0.kind == .takeover }) {
                self.seek(to: max(0, takeover.timestampSec - 1.5))
                onToast?("已加载 \(group.availableAngles.count) 路机位 · 解析 \(parsedResult.count) 帧 SEI", false)
            } else if !parsedResult.isEmpty {
                self.seek(to: 0)
                onToast?("已加载 \(group.availableAngles.count) 路机位 · 解析 \(parsedResult.count) 帧 SEI", false)
            } else {
                self.seek(to: 0)
                onToast?("视频已加载（未检出车机 SEI 流，可能为哨兵或旧固件片段）", false)
            }
        }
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
        watermarkText: String?,
        watermarkPosition: DashcamWatermarkPosition,
        watermarkStyle: DashcamWatermarkStyle,
        onToast: @escaping (String, Bool) -> Void
    ) async {
        guard !isDemoMode else {
            onToast("当前为内置演示流，请先读取 U 盘或选择一段行车视频再导出", true)
            return
        }
        guard !isExporting else { return }

        var inputs: [CamCutSlotInput] = []
        for slot in multiCamLayout.slots {
            if let url = videoURL(forSlot: slot.index) {
                let liveAsset = (slot.index < slotPlayers.count) ? slotPlayers[slot.index].currentItem?.asset : nil
                inputs.append(
                    CamCutSlotInput(
                        slot: slot,
                        angle: angle(forSlot: slot.index),
                        url: url,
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
        for idx in 0..<slotPlayers.count {
            if idx < activeSlots.count, let url = videoURL(forSlot: idx) {
                let existingURL = (slotPlayers[idx].currentItem?.asset as? AVURLAsset)?.url
                let activeItem: AVPlayerItem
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

    nonisolated static func persistPickedVideoToSandbox(_ sourceURL: URL) -> URL {
        let fm = FileManager.default
        guard let cachesRoot = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return sourceURL
        }
        let importsRoot = cachesRoot.appendingPathComponent("CamCutImports", isDirectory: true)
        // Clean older single-file import batches so sandbox cache never accumulates stale copies
        if let oldBatches = try? fm.contentsOfDirectory(at: importsRoot, includingPropertiesForKeys: nil) {
            for item in oldBatches {
                try? fm.removeItem(at: item)
            }
        }
        let batchDir = importsRoot.appendingPathComponent("pick_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(6))", isDirectory: true)
        try? fm.createDirectory(at: batchDir, withIntermediateDirectories: true)

        let fileName = sourceURL.lastPathComponent.isEmpty ? "dashcam.mp4" : sourceURL.lastPathComponent
        let dstURL = batchDir.appendingPathComponent(fileName)

        let didScope = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didScope { sourceURL.stopAccessingSecurityScopedResource() }
        }

        if (try? fm.copyItem(at: sourceURL, to: dstURL)) != nil {
            return dstURL
        }
        return sourceURL
    }

    nonisolated private static func collectTeslaCamFiles(
        in rootURL: URL,
        maxDepth: Int
    ) -> (mp4s: [URL], eventJSONs: [String: Data]) {
        var mp4s: [URL] = []
        var eventJSONs: [String: Data] = [:]
        let fm = FileManager.default
        let ignoredDirNames: Set<String> = [
            "system volume information", "$recycle.bin", "boombox", "lightshow", "teslatrackmode"
        ]

        func walk(_ dir: URL, depth: Int) {
            guard depth <= maxDepth,
                  let items = try? fm.contentsOfDirectory(
                      at: dir,
                      includingPropertiesForKeys: [.isDirectoryKey],
                      options: [.skipsHiddenFiles]
                  ) else { return }

            for item in items {
                let name = item.lastPathComponent
                if name.hasPrefix(".") || name.hasPrefix("._") { continue }
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    if !ignoredDirNames.contains(name.lowercased()) {
                        walk(item, depth: depth + 1)
                    }
                } else {
                    let lowerName = name.lowercased()
                    if item.pathExtension.lowercased() == "mp4" {
                        mp4s.append(item)
                    } else if lowerName == "event.json",
                              let data = try? Data(contentsOf: item),
                              data.count <= 32_768 {
                        eventJSONs[dir.standardizedFileURL.path] = data
                    }
                }
            }
        }

        walk(rootURL, depth: 0)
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
    @AppStorage("tetefsd.camcut.watermarkPos") private var watermarkPosRaw: String = DashcamWatermarkPosition.topRight.rawValue
    @AppStorage("tetefsd.camcut.watermarkStyle") private var watermarkStyleRaw: String = DashcamWatermarkStyle.frostedCapsule.rawValue
    @AppStorage("tetefsd.camcut.wmShowCar") private var wmShowCarName: Bool = true
    @AppStorage("tetefsd.camcut.wmShowFW") private var wmShowFirmware: Bool = true
    @AppStorage("tetefsd.camcut.wmShowFSD") private var wmShowFSD: Bool = true
    @AppStorage("tetefsd.camcut.customWatermark") private var customWatermarkText: String = ""
    @AppStorage(DashcamExportFormatSpec.containerStorageKey) private var exportContainerRaw: String = DashcamExportContainer.mp4.rawValue
    @AppStorage(DashcamExportFormatSpec.codecStorageKey) private var exportCodecRaw: String = DashcamExportCodec.h264.rawValue
    @AppStorage(DashcamExportFormatSpec.resolutionStorageKey) private var exportResolutionRaw: String = DashcamExportResolution.hd1080p.rawValue
    @State private var showInlineFormatPicker = false
    @State private var expandUSBEventList = false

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
        DashcamWatermarkPosition(rawValue: watermarkPosRaw) ?? .topRight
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
        return custom.isEmpty ? autoDetectedWatermarkText : custom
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
            aspectMode: .autoMobile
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
            ScrollView {
                VStack(spacing: 16) {
                    importToolbarCard
                    if !vm.usbEvents.isEmpty {
                        usbLibraryBrowserCard
                    } else if vm.clipGroups.count > 1 {
                        clipGroupStrip
                    }
                    previewCanvasCard
                    timelineAndTakeoverCard
                    multiCamLayoutCard
                    styleAndChartCard
                    exportActionCard
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(TetePalette.canvas.ignoresSafeArea())
            .navigationTitle("行车影像")
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case .usbFolder:
                    DocumentPickerSheet(contentTypes: [.folder], asCopy: false) { url in
                        vm.importUSBFolder(folderURL: url) { msg, isErr in
                            store.showToast(msg, isError: isErr)
                        }
                    }
                case .videoFile:
                    DocumentPickerSheet(contentTypes: [.movie, .mpeg4Movie], asCopy: true) { url in
                        vm.importSingleVideo(fileURL: url, isSecurityScoped: false) { msg, isErr in
                            store.showToast(msg, isError: isErr)
                        }
                    }
                case .photoPicker:
                    RawVideoPhotoPickerSheet { result in
                        switch result {
                        case .success(let url):
                            vm.importSingleVideo(fileURL: url, isSecurityScoped: false) { msg, isErr in
                                store.showToast(msg, isError: isErr)
                            }
                        case .failure(let err):
                            store.showToast(err.localizedDescription, isError: true)
                        }
                    }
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
                    Text("直读 U 盘多机位目录合并或单段 MP4 · 本地解析 SEI")
                        .font(.system(size: 12))
                        .foregroundStyle(TetePalette.textSecondary)
                }
                Spacer()
                if !vm.isDemoMode {
                    Button {
                        vm.loadBuiltInDemo()
                    } label: {
                        Text("演示模式")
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
                    Image(systemName: "externaldrive.fill.badge.checkmark")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(TetePalette.accent)
                    Text("U 盘记录仪素材库")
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

            // 4. Per-Event 1-Minute Segment Selector (when current event contains >= 2 segments, e.g. 10-min Saved/Sentry event!)
            if let ev = currentEvent, ev.segments.count > 1 {
                Divider().overlay(TetePalette.hairline)

                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 0) {
                        Text("当前记录分段（共 \(ev.segments.count) 段")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(TetePalette.textSecondary)
                        Text(ev.category != .recent ? " · ★ 为事件触发段）" : " · 按时间顺序排列）")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(TetePalette.textTertiary)
                        Spacer()
                    }

                    ScrollViewReader { segProxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Array(ev.segments.enumerated()), id: \.element.id) { idx, seg in
                                    let isSegSelected = (seg.id == vm.activeGroup?.id)
                                    let isTriggerSeg = (ev.category != .recent && seg.id == ev.defaultSegmentID)
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        vm.selectClipGroup(seg) { msg, err in
                                            store.showToast(msg, isError: err)
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            if isTriggerSeg {
                                                Image(systemName: "star.fill")
                                                    .font(.system(size: 9.5, weight: .bold))
                                                    .foregroundStyle(isSegSelected ? Color.yellow : categoryTint(ev.category))
                                            }
                                            Text("\(idx + 1). \(seg.shortTimeLabel)")
                                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                        }
                                        .foregroundStyle(isSegSelected ? Color.white : TetePalette.textPrimary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            isSegSelected ? categoryTint(ev.category) : TetePalette.subtle,
                                            in: Capsule()
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .id(seg.id)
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
                        .onChange(of: ev.id) { _ in
                            if let activeID = vm.activeGroup?.id {
                                DispatchQueue.main.async {
                                    withAnimation(.easeOut(duration: 0.2)) {
                                        segProxy.scrollTo(activeID, anchor: .center)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .surfaceCard(padding: 16)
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
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                ForEach(vm.clipGroups) { grp in
                    let selected = (grp.id == vm.activeGroup?.id)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        vm.selectClipGroup(grp) { msg, isErr in
                            store.showToast(msg, isError: isErr)
                        }
                    } label: {
                        HStack(spacing: 5) {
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
                        .background(selected ? TetePalette.accent : TetePalette.card, in: Capsule())
                        .overlay(Capsule().stroke(TetePalette.hairline, lineWidth: selected ? 0 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - 3. WYSIWYG Multi-Cam + Extended Outside-Footer Cinema Canvas

    private var previewCanvasCard: some View {
        let canvasGeo = currentCanvasGeometry
        let totalH = CGFloat(max(1, canvasGeo.canvasHeight))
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
            let videoStageRect = CGRect(x: 0, y: 0, width: geo.size.width, height: geo.size.height * videoHeightFraction)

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

                // Shared CoreGraphics CamCut Overlays (3D Blue/Rainbow Trajectory + Bottom/Floating Charts + PRND/Pedal Status Bar)
                CamCutLiveOverlayRepresentable(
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

            VStack(spacing: 6) {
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

                        ForEach(vm.eventMarkers) { marker in
                            let mX = geo.size.width * CGFloat(min(1.0, max(0.0, marker.timestampSec / dur)))
                            Circle()
                                .fill(marker.kind == .takeover ? Color.orange : Color.red)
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
                .frame(height: 24)

                if !vm.eventMarkers.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(vm.eventMarkers) { marker in
                                Button {
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    vm.focusOnEvent(marker)
                                    store.showToast("已截取 \(marker.kind.label) 前后 15 秒片段")
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("\(marker.kind.label) \(formatTime(marker.timestampSec))")
                                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                        Text("· 截取15s")
                                            .font(.system(size: 11, weight: .medium))
                                            .opacity(0.85)
                                    }
                                    .foregroundStyle(marker.kind == .takeover ? Color.orange : Color.red)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        (marker.kind == .takeover ? Color.orange : Color.red).opacity(0.13),
                                        in: Capsule()
                                    )
                                }
                                .buttonStyle(PressableScaleStyle())
                            }
                        }
                    }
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

    // MARK: - 5. Multi-Camera Layout Presets & Slot-to-Video Mapping Card

    private var multiCamLayoutCard: some View {
        let slots = vm.multiCamLayout.slots
        let angleOptions = vm.availableAnglesForPicker

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("多路机位合并布局")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                    Text("支持 U 盘多视角同屏合并 · 可自由指定每个位置对应的机位视频")
                        .font(.system(size: 11))
                        .foregroundStyle(TetePalette.textSecondary)
                }
                Spacer()
                Text("\(slots.count) 路画面")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(TetePalette.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(TetePalette.accentSoft, in: Capsule())
            }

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
        .surfaceCard(padding: 18)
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
        if let url = vm.videoURL(forSlot: slotIndex) {
            return url.lastPathComponent
        }
        return "未匹配到该机位文件"
    }

    // MARK: - 6. Status Bar Position, Opacity Slider, Trajectory & Time-Series Chart Card

    private var styleAndChartCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Status Bar Position (Outside-Bottom Default + 4 Floating Presets)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("状态栏位置")
                        .font(.system(size: 15, weight: .semibold))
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

            // Status Bar Opacity Slider (0% ~ 100%)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("状态栏背景不透明度")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                    Spacer()
                    Text("\(Int((statusBarOpacity * 100).rounded()))%")
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(TetePalette.accent)
                }
                Slider(value: $statusBarOpacity, in: 0.0...1.0, step: 0.02)
                    .tint(TetePalette.accent)
            }

            Divider().overlay(TetePalette.hairline)

            // CamCut Time-Series Line Chart Toggle, Placement & Multi-Select Stackable Metrics
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $showTimeSeriesChart) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("CamCut 实时遥测走势图")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TetePalette.textPrimary)
                        Text("支持最下方独立全宽展示与多指标同时勾选叠加")
                            .font(.system(size: 11))
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                }
                .tint(TetePalette.accent)

                if showTimeSeriesChart {
                    // Placement selector: Bottom-Docked (CamCut style) vs Inside-Video Floating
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

                    // Multi-select metric chips (tap to toggle 1..4 metrics simultaneously)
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

                    // When >= 2 metrics are selected in Bottom-Docked mode, allow choosing Stacked CamCut lanes vs Overlaid single chart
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

            Divider().overlay(TetePalette.hairline)

            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $showTrajectory) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("3D 车辆行驶预计轨迹光毯")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TetePalette.textPrimary)
                        Text("严格锁定前视机位画面 · 支持经典电光蓝与 FSD 彩虹之路")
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
                            Text("加减速正/倒三角动态指示")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(TetePalette.textPrimary)
                            Text("减速时轨迹内向车头流动倒三角 ▼ · 加速时向前推进正三角 ▲")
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

            Divider().overlay(TetePalette.hairline)

            // Vehicle Firmware & FSD Version Watermark Toggle, Corner Position & Auto-Detected Preview
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $showVersionWatermark) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("车机与 FSD 版本水印")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TetePalette.textPrimary)
                        Text("按录像时间自动匹配当时的车机固件与 FSD 版本号")
                            .font(.system(size: 11))
                            .foregroundStyle(TetePalette.textSecondary)
                    }
                }
                .tint(TetePalette.accent)

                if showVersionWatermark {
                    // 1. Watermark Background Style: Frosted Capsule vs Transparent Pure Text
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

                    // 2. Corner Position
                    HStack(spacing: 6) {
                        ForEach(DashcamWatermarkPosition.allCases) { wPos in
                            let selected = (watermarkPosition == wPos)
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                watermarkPosRaw = wPos.rawValue
                            } label: {
                                Text(wPos.title)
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

                    // 3. Composable Watermark Fields (车辆名称 / 车机版本 / FSD 版本)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("展示字段自由组合（可多选组合）")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(TetePalette.textSecondary)

                        HStack(spacing: 6) {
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

                    // 4. Editable Vehicle Display Name (syncs across Home & Watermark)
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

                    // 5. Preview / Optional Custom Full Override
                    VStack(alignment: .leading, spacing: 5) {
                        Text("当前自动组合：\(autoDetectedWatermarkText)（下方留空即使用自动组合）")
                            .font(.system(size: 10.5))
                            .foregroundStyle(TetePalette.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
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
        .surfaceCard(padding: 18)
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

    private func toggleWatermarkPart(car: Bool = false, fw: Bool = false, fsd: Bool = false) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let activeCount = [wmShowCarName, wmShowFirmware, wmShowFSD].filter { $0 }.count
        if car {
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
        uiView.watermarkText = watermarkText
        uiView.watermarkPosition = watermarkPosition
        uiView.watermarkStyle = watermarkStyle
        uiView.setNeedsDisplay()
    }

    final class OverlayCanvasUIView: UIView {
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
        var watermarkText: String?
        var watermarkPosition: DashcamWatermarkPosition = .topRight
        var watermarkStyle: DashcamWatermarkStyle = .frostedCapsule

        override func layoutSubviews() {
            super.layoutSubviews()
            setNeedsDisplay()
        }

        override func draw(_ rect: CGRect) {
            guard let ctx = UIGraphicsGetCurrentContext(), bounds.width > 10, bounds.height > 10 else { return }
            let videoH = bounds.height * videoHeightFraction
            let barH = bounds.height * statusBarHeightFraction
            let chartH = bounds.height * bottomChartHeightFraction

            let stage = CGRect(x: 0, y: 0, width: bounds.width, height: videoH)
            let barFooterRect = CGRect(x: 0, y: videoH, width: bounds.width, height: barH)
            let bottomChartRect = CGRect(x: 0, y: videoH + barH, width: bounds.width, height: chartH)

            var trajRect: CGRect?
            var badges: [CamCutSlotBadgeInfo] = []
            for slot in slots {
                let sRect = CamCutHUDRenderer.resolveSlotRect(for: slot, in: stage, avoiding: position)
                let angle = slot.index < slotAngles.count ? slotAngles[slot.index] : .front
                badges.append(CamCutSlotBadgeInfo(rect: sRect, title: angle.title, isOverlayPiP: slot.isOverlayPiP))
                if trajRect == nil && angle == .front && !slot.isOverlayPiP {
                    trajRect = sRect
                }
            }

            CamCutHUDRenderer.drawOverlays(
                in: ctx,
                totalCanvasSize: bounds.size,
                videoStageRect: stage,
                statusBarFooterRect: barFooterRect,
                bottomChartRect: bottomChartRect,
                trajectoryTargetRect: trajRect,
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
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(asCopy: asCopy, onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: asCopy)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let asCopy: Bool
        let onPick: (URL) -> Void
        init(asCopy: Bool, onPick: @escaping (URL) -> Void) {
            self.asCopy = asCopy
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let first = urls.first else { return }
            // CRITICAL: When `asCopy == true`, UIKit places `first` in ephemeral `tmp/...-Inbox/` and deletes it right after sheet dismissal!
            // Persist synchronously into `Caches/CamCutImports/` before returning so later hardware export always finds the video track.
            let stableURL = asCopy ? CamCutStudioViewModel.persistPickedVideoToSandbox(first) : first
            onPick(stableURL)
        }
    }
}

private struct RawVideoPhotoPickerSheet: UIViewControllerRepresentable {
    let onComplete: (Result<URL, Error>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onComplete: onComplete) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .videos
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onComplete: (Result<URL, Error>) -> Void
        init(onComplete: @escaping (Result<URL, Error>) -> Void) { self.onComplete = onComplete }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let provider = results.first?.itemProvider else { return }
            let movieType = UTType.movie.identifier
            guard provider.hasItemConformingToTypeIdentifier(movieType) else { return }

            provider.loadFileRepresentation(forTypeIdentifier: movieType) { tempURL, error in
                if let error {
                    DispatchQueue.main.async { self.onComplete(.failure(error)) }
                    return
                }
                guard let tempURL else { return }
                let persisted = CamCutStudioViewModel.persistPickedVideoToSandbox(tempURL)
                DispatchQueue.main.async { self.onComplete(.success(persisted)) }
            }
        }
    }
}
#endif
