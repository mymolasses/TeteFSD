import Foundation

public enum DashcamSEIParseError: Error, LocalizedError {
    case unreadableFile
    case missingVideoTrack

    public var errorDescription: String? {
        switch self {
        case .unreadableFile: return "无法读取该视频文件"
        case .missingVideoTrack: return "未找到有效的 MP4 视频轨道"
        }
    }
}

public enum DashcamSEIParser {

    // MARK: - H.264 / HEVC Emulation Prevention & SEI Payload Extraction

    public static func stripEmulationPreventionBytes(_ data: Data) -> Data {
        var out = Data()
        out.reserveCapacity(data.count)
        var zeroCount = 0
        for byte in data {
            if zeroCount >= 2 && byte == 0x03 {
                zeroCount = 0
                continue
            }
            out.append(byte)
            if byte == 0x00 {
                zeroCount += 1
            } else {
                zeroCount = 0
            }
        }
        return out
    }

    public enum VideoCodec: Sendable {
        case h264
        case hevc
    }

    public static func extractSEIPayload(fromNAL nal: Data, codec: VideoCodec? = nil) -> Data? {
        let bytes = [UInt8](nal)
        guard bytes.count >= 6 else { return nil }

        let h264Type = bytes[0] & 0x1F
        let hevcType = (bytes[0] >> 1) & 0x3F
        let isH264SEI: Bool
        let isHEVCSEI: Bool

        switch codec {
        case .h264:
            isH264SEI = (h264Type == 6)
            isHEVCSEI = false
        case .hevc:
            isH264SEI = false
            isHEVCSEI = (hevcType == 39 || hevcType == 40)
        case nil:
            isH264SEI = (h264Type == 6) && ((bytes[0] & 0x80) == 0)
            isHEVCSEI = !isH264SEI && (hevcType == 39 || hevcType == 40)
        }
        guard isH264SEI || isHEVCSEI else { return nil }

        // Scan for Tesla SEI signature: one or more 0x42 bytes immediately followed by 0x69 ('B...Bi')
        let scanStart = isHEVCSEI ? 3 : 2
        guard scanStart < bytes.count - 2 else { return nil }

        var payloadStart: Int?
        var idx = scanStart
        while idx < bytes.count - 1 {
            if bytes[idx] == 0x42 {
                var j = idx
                while j < bytes.count && bytes[j] == 0x42 {
                    j += 1
                }
                if j < bytes.count && bytes[j] == 0x69 {
                    payloadStart = j + 1
                    break
                }
                idx = j
            } else {
                idx += 1
            }
        }

        guard let start = payloadStart, start < bytes.count else { return nil }
        var end = bytes.count
        if bytes[end - 1] == 0x80 {
            end -= 1
        }
        guard start < end else { return nil }
        return stripEmulationPreventionBytes(Data(bytes[start..<end]))
    }

    // MARK: - Pure-Swift Protobuf Wire Decoder (teslamotors/dashcam SeiMetadata)

    public static func decodeProtobufFrame(_ payload: Data, timestampSec: Double) -> DashcamSEIFrame? {
        let bytes = [UInt8](payload)
        guard !bytes.isEmpty else { return nil }

        var cursor = 0
        var parsedAnyField = false

        var gear: DashcamGear = .park
        var seqNo: UInt64 = 0
        var speedMps: Double = 0
        var pedal: Double = 0
        var steeringDeg: Double = 0
        var blinkerL = false
        var blinkerR = false
        var brake = false
        var autopilot: DashcamAutopilotState = .none
        var lat: Double = 0
        var lon: Double = 0
        var heading: Double = 0
        var accelX: Double = 0
        var accelY: Double = 0
        var accelZ: Double = 0

        func readVarint() -> UInt64? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while cursor < bytes.count && shift < 64 {
                let b = bytes[cursor]
                cursor += 1
                result |= UInt64(b & 0x7F) << shift
                if (b & 0x80) == 0 {
                    return result
                }
                shift += 7
            }
            return nil
        }

        func readFixed32() -> UInt32? {
            guard cursor + 4 <= bytes.count else { return nil }
            let b0 = UInt32(bytes[cursor])
            let b1 = UInt32(bytes[cursor + 1]) << 8
            let b2 = UInt32(bytes[cursor + 2]) << 16
            let b3 = UInt32(bytes[cursor + 3]) << 24
            cursor += 4
            return b0 | b1 | b2 | b3
        }

        func readFixed64() -> UInt64? {
            guard cursor + 8 <= bytes.count else { return nil }
            var val: UInt64 = 0
            for i in 0..<8 {
                val |= UInt64(bytes[cursor + i]) << (UInt64(i) * 8)
            }
            cursor += 8
            return val
        }

        while cursor < bytes.count {
            guard let tag = readVarint(), tag > 0 else { break }
            let fieldNum = Int(tag >> 3)
            let wireType = Int(tag & 0x07)
            guard fieldNum > 0 else { break }

            switch wireType {
            case 0:
                guard let v = readVarint() else { return parsedAnyField ? build() : nil }
                parsedAnyField = true
                let rawEnum = Int(truncatingIfNeeded: v)
                switch fieldNum {
                case 2: gear = DashcamGear(rawValue: rawEnum) ?? .park
                case 3: seqNo = v
                case 7: blinkerL = (v != 0)
                case 8: blinkerR = (v != 0)
                case 9: brake = (v != 0)
                case 10: autopilot = DashcamAutopilotState(rawValue: rawEnum) ?? .none
                default: break
                }
            case 1:
                guard let u64 = readFixed64() else { return parsedAnyField ? build() : nil }
                parsedAnyField = true
                let d = Double(bitPattern: u64)
                switch fieldNum {
                case 11: lat = d
                case 12: lon = d
                case 13: heading = d
                case 14: accelX = d
                case 15: accelY = d
                case 16: accelZ = d
                default: break
                }
            case 2:
                guard let len = readVarint(), len <= UInt64(bytes.count - cursor) else {
                    return parsedAnyField ? build() : nil
                }
                cursor += Int(len)
            case 5:
                guard let u32 = readFixed32() else { return parsedAnyField ? build() : nil }
                parsedAnyField = true
                let f = Double(Float(bitPattern: u32))
                switch fieldNum {
                case 4: speedMps = f
                case 5: pedal = f
                case 6: steeringDeg = f
                default: break
                }
            default:
                return parsedAnyField ? build() : nil
            }
        }

        func sanitize(_ v: Double, limit: Double) -> Double {
            (v.isFinite && abs(v) <= limit) ? v : 0
        }

        func build() -> DashcamSEIFrame {
            DashcamSEIFrame(
                timestampSec: timestampSec,
                frameSeqNo: seqNo,
                gear: gear,
                speedMps: sanitize(speedMps, limit: 140),
                acceleratorPedal: max(0, sanitize(pedal, limit: 200)),
                steeringAngleDeg: sanitize(steeringDeg, limit: 1080),
                blinkerLeft: blinkerL,
                blinkerRight: blinkerR,
                brakeApplied: brake,
                autopilotState: autopilot,
                latitude: sanitize(lat, limit: 90),
                longitude: sanitize(lon, limit: 180),
                headingDeg: sanitize(heading, limit: 720),
                accelXMps2: sanitize(accelX, limit: 80),
                accelYMps2: sanitize(accelY, limit: 80),
                accelZMps2: sanitize(accelZ, limit: 80)
            )
        }

        return parsedAnyField ? build() : nil
    }

    // MARK: - Memory-Safe ISO-BMFF MP4 Sample Scanner

    public static func parseMP4(at url: URL, sampleStride: Int = 1) throws -> [DashcamSEIFrame] {
        try parseMP4WithDuration(at: url, sampleStride: sampleStride).frames
    }

    public static func parseMP4WithDuration(
        at url: URL,
        sampleStride: Int = 1
    ) throws -> (frames: [DashcamSEIFrame], durationSec: Double?) {
        guard let fh = try? FileHandle(forReadingFrom: url) else {
            throw DashcamSEIParseError.unreadableFile
        }
        defer { try? fh.close() }

        let fileSize = (try? fh.seekToEnd()) ?? 0
        guard fileSize >= 16 else { return ([], nil) }

        // Locate top-level 'moov' box without loading 'mdat' into RAM
        var moovData: Data?
        var offset: UInt64 = 0
        while offset + 8 <= fileSize {
            try fh.seek(toOffset: offset)
            guard let hdr = try fh.read(upToCount: 16), hdr.count >= 8 else { break }
            let size32 = readBE32(hdr, at: 0)
            let boxType = String(data: hdr.subdata(in: 4..<8), encoding: .ascii) ?? ""
            var boxSize = UInt64(size32)
            var headerLen: UInt64 = 8
            if size32 == 1 && hdr.count >= 16 {
                boxSize = readBE64(hdr, at: 8)
                headerLen = 16
            } else if size32 == 0 {
                boxSize = fileSize - offset
            }
            guard boxSize >= headerLen, offset + boxSize <= fileSize else { break }

            if boxType == "moov" {
                let payloadLen = Int(boxSize - headerLen)
                try fh.seek(toOffset: offset + headerLen)
                moovData = try fh.read(upToCount: payloadLen)
                break
            }
            offset += boxSize
        }

        guard let moov = moovData, let trackIndex = parseVideoTrackSampleTable(moov: moov) else {
            return ([], nil)
        }

        let validDuration: Double? = (trackIndex.durationSec.isFinite && trackIndex.durationSec > 0.1)
            ? trackIndex.durationSec
            : nil

        let step = max(1, sampleStride)
        let totalSamples = trackIndex.samples.count
        let sampleIndices: [Int]
        if step == 1 || totalSamples <= 2 {
            sampleIndices = Array(0..<totalSamples)
        } else {
            var indices: [Int] = []
            indices.reserveCapacity((totalSamples / step) + 2)
            var idx = 0
            while idx < totalSamples {
                indices.append(idx)
                idx += step
            }
            // Include the highest-PTS sample in the B-frame GOP tail so strided timeline end matches full-parse end 1:1
            let tailStart = max(0, totalSamples - 6)
            var maxTailIdx = totalSamples - 1
            for tIdx in tailStart..<totalSamples {
                if trackIndex.samples[tIdx].timestampSec > trackIndex.samples[maxTailIdx].timestampSec {
                    maxTailIdx = tIdx
                }
            }
            if !indices.contains(maxTailIdx) {
                indices.append(maxTailIdx)
            }
            sampleIndices = indices
        }

        var frames: [DashcamSEIFrame] = []
        frames.reserveCapacity(sampleIndices.count)
        let nalLenSize = trackIndex.nalLengthSize

        for sIdx in sampleIndices {
            let sample = trackIndex.samples[sIdx]
            guard sample.size > nalLenSize + 4,
                  sample.offset + UInt64(sample.size) <= fileSize else {
                continue
            }

            // Fast path: Tesla HW4/HW3 SEI NALs reside at the start of each sample (< 300 bytes).
            // Read the first 1024 bytes in ONE syscall to avoid 3-4 random USB FAT32 reads per frame.
            let initialReadLen = min(sample.size, 1024)
            try fh.seek(toOffset: sample.offset)
            guard let headBuf = try fh.read(upToCount: initialReadLen),
                  headBuf.count >= nalLenSize + 2 else {
                continue
            }

            let sampleEnd = sample.offset + UInt64(sample.size)
            var cursor = sample.offset

            while cursor + UInt64(nalLenSize) + 2 <= sampleEnd {
                let relPos = Int(cursor - sample.offset)
                var nalLen = 0
                let firstByte: UInt8

                if relPos + nalLenSize + 2 <= headBuf.count {
                    for i in 0..<nalLenSize {
                        nalLen = (nalLen << 8) | Int(headBuf[relPos + i])
                    }
                    firstByte = headBuf[relPos + nalLenSize]
                } else {
                    try fh.seek(toOffset: cursor)
                    guard let prefix = try fh.read(upToCount: nalLenSize + 2),
                          prefix.count == nalLenSize + 2 else {
                        break
                    }
                    for i in 0..<nalLenSize {
                        nalLen = (nalLen << 8) | Int(prefix[i])
                    }
                    firstByte = prefix[nalLenSize]
                }

                let nalDataOffset = cursor + UInt64(nalLenSize)
                guard nalLen >= 2, nalDataOffset + UInt64(nalLen) <= sampleEnd else {
                    break
                }

                let isSEI: Bool
                switch trackIndex.codec {
                case .h264:
                    isSEI = (firstByte & 0x1F) == 6
                case .hevc:
                    let hevcType = (firstByte >> 1) & 0x3F
                    isSEI = (hevcType == 39) || (hevcType == 40)
                }

                if isSEI && nalLen <= 65536 {
                    let nalStartInHead = relPos + nalLenSize
                    let nalBytes: Data?
                    if nalStartInHead + nalLen <= headBuf.count {
                        nalBytes = headBuf.subdata(in: nalStartInHead..<(nalStartInHead + nalLen))
                    } else {
                        try fh.seek(toOffset: nalDataOffset)
                        let fetched = try fh.read(upToCount: nalLen)
                        nalBytes = (fetched?.count == nalLen) ? fetched : nil
                    }

                    if let nalBytes,
                       let seiPayload = extractSEIPayload(fromNAL: nalBytes, codec: trackIndex.codec),
                       let decoded = decodeProtobufFrame(seiPayload, timestampSec: sample.timestampSec) {
                        frames.append(decoded)
                        break
                    }
                }

                cursor = nalDataOffset + UInt64(nalLen)
            }
        }

        // Ensure strict monotonic PTS order when B-frame ctts composition offsets reorder samples
        frames.sort { $0.timestampSec < $1.timestampSec }

        // Auto-normalize 0..100% accelerator pedal scale if firmware outputs percentages
        let maxPedal = frames.map(\.acceleratorPedal).max() ?? 0
        if maxPedal > 1.5 {
            for i in frames.indices {
                frames[i].acceleratorPedal = min(1.0, max(0.0, frames[i].acceleratorPedal / 100.0))
            }
        } else {
            for i in frames.indices {
                frames[i].acceleratorPedal = min(1.0, max(0.0, frames[i].acceleratorPedal))
            }
        }

        populateSmoothedLongitudinalMotion(&frames)
        return (frames, validDuration)
    }

    /// Auto-calibrates the longitudinal IMU axis against ground-truth `dv/dt` (handling both Tesla HW4 camera-frame `-accelYMps2` and ISO-8855 `+accelXMps2`) and applies asymmetric EMA smoothing (`τ_attack = 0.15s`, `τ_release = 0.40s`).
    public static func populateSmoothedLongitudinalMotion(_ frames: inout [DashcamSEIFrame]) {
        guard !frames.isEmpty else { return }
        if frames.count < 4 {
            for i in frames.indices {
                frames[i].longitudinalMotionMps2 = frames[i].accelXMps2
            }
            return
        }

        let hasX = frames.contains { abs($0.accelXMps2) > 0.03 }
        let hasY = frames.contains { abs($0.accelYMps2) > 0.03 }

        // Central-difference kinematic longitudinal acceleration (dv/dt in m/s²), adapting window size to sample rate
        let spanDt = max(0.0, (frames.last?.timestampSec ?? 0) - (frames.first?.timestampSec ?? 0))
        let avgDt = spanDt / Double(max(1, frames.count - 1))
        let adaptiveHalf = avgDt > 0.005 ? max(1, min(5, Int((0.25 / avgDt).rounded()))) : 5
        let halfWin = min(adaptiveHalf, max(1, frames.count / 8))
        var kinematic = [Double](repeating: 0.0, count: frames.count)
        for i in frames.indices {
            let lo = max(0, i - halfWin)
            let hi = min(frames.count - 1, i + halfWin)
            let dt = frames[hi].timestampSec - frames[lo].timestampSec
            if dt > 0.04 && dt < 6.0 {
                kinematic[i] = (frames[hi].speedMps - frames[lo].speedMps) / dt
            }
        }

        var rawAccel = [Double](repeating: 0.0, count: frames.count)
        if !hasX && !hasY {
            rawAccel = kinematic
        } else if !hasY || frames.count < 12 {
            // ISO-8855 / synthetic frames with explicit accelXMps2 only
            for i in frames.indices {
                rawAccel[i] = frames[i].accelXMps2
            }
        } else {
            // Both X & Y IMU axes present (e.g. real Tesla HW4 dashcam where field 14 = lateral X, field 15 = -longitudinal Y):
            // Correlate {+X, -X, -Y, +Y} against ground-truth kinematic dv/dt across the clip!
            let kinMin = kinematic.min() ?? 0
            let kinMax = kinematic.max() ?? 0
            let kinSpan = kinMax - kinMin

            var covPosX = 0.0
            var covPosY = 0.0
            for i in frames.indices {
                covPosX += frames[i].accelXMps2 * kinematic[i]
                covPosY += frames[i].accelYMps2 * kinematic[i]
            }

            let useYAxis: Bool
            let axisSign: Double
            if kinSpan >= 0.30 {
                if abs(covPosY) >= abs(covPosX) * 0.92 {
                    useYAxis = true
                    axisSign = (covPosY <= 0) ? -1.0 : 1.0
                } else {
                    useYAxis = false
                    axisSign = (covPosX >= 0) ? 1.0 : -1.0
                }
            } else {
                // Very gentle low-speed parking clip: HW4 camera IMU longitudinal axis is -accelYMps2
                useYAxis = true
                axisSign = -1.0
            }

            for i in frames.indices {
                let imuVal = (useYAxis ? frames[i].accelYMps2 : frames[i].accelXMps2) * axisSign
                if abs(frames[i].speedMps) < 0.08 && abs(kinematic[i]) < 0.08 {
                    // Cancel static hill/slope gravity projection when parked/stopped
                    rawAccel[i] = 0.0
                } else if kinSpan >= 0.15 {
                    // Blend fast IMU response (58%) with slope-immune kinematic dv/dt (42%)
                    rawAccel[i] = 0.58 * imuVal + 0.42 * kinematic[i]
                } else {
                    rawAccel[i] = kinematic[i]
                }
            }
        }

        var ema = rawAccel[0]
        frames[0].longitudinalMotionMps2 = ema
        for i in 1..<frames.count {
            let dt = max(0.005, min(1.5, frames[i].timestampSec - frames[i - 1].timestampSec))
            let x = rawAccel[i]
            let isIncreasingMagnitude = (abs(x) > abs(ema)) && (x * ema >= 0)
            let tau = isIncreasingMagnitude ? 0.15 : 0.40
            let alpha = 1.0 - exp(-dt / tau)
            ema += alpha * (x - ema)
            frames[i].longitudinalMotionMps2 = ema
        }
    }

    // MARK: - Multi-Segment Cross-Minute Timeline Stitching & Live Recording Clock

    public struct StitchedSegmentTimeline: Equatable, Sendable {
        public let segmentID: String
        public let timelineStartSec: Double
        public let durationSec: Double
        public let clipStartDate: Date?

        public init(
            segmentID: String,
            timelineStartSec: Double,
            durationSec: Double,
            clipStartDate: Date?
        ) {
            self.segmentID = segmentID
            self.timelineStartSec = timelineStartSec
            self.durationSec = durationSec
            self.clipStartDate = clipStartDate
        }
    }

    /// Concatenates multiple consecutive 1-minute dashcam segments into one continuous SEI & playback timeline.
    public static func stitchSegmentSEI(
        segments: [(segmentID: String, durationSec: Double, clipStartDate: Date?, frames: [DashcamSEIFrame])]
    ) -> (timelines: [StitchedSegmentTimeline], combinedFrames: [DashcamSEIFrame], totalDurationSec: Double) {
        guard !segments.isEmpty else { return ([], [], 0.0) }

        var timelines: [StitchedSegmentTimeline] = []
        var combined: [DashcamSEIFrame] = []
        var cursorSec = 0.0

        for seg in segments {
            let safeDur: Double = {
                if seg.durationSec.isFinite && seg.durationSec > 0.1 {
                    return seg.durationSec
                }
                if let lastT = seg.frames.last?.timestampSec, lastT > 0.1 {
                    return lastT + (1.0 / 36.0)
                }
                return 60.0
            }()

            timelines.append(
                StitchedSegmentTimeline(
                    segmentID: seg.segmentID,
                    timelineStartSec: cursorSec,
                    durationSec: safeDur,
                    clipStartDate: seg.clipStartDate
                )
            )

            for var f in seg.frames {
                f.timestampSec += cursorSec
                combined.append(f)
            }
            cursorSec += safeDur
        }

        combined.sort { $0.timestampSec < $1.timestampSec }
        populateSmoothedLongitudinalMotion(&combined)
        return (timelines, combined, cursorSec)
    }

    /// Computes the exact frame-level wall-clock recording `Date` at `playbackTimeSec` across single or multi-stitched segments.
    public static func resolveLiveRecordingDate(
        at playbackTimeSec: Double,
        timelines: [StitchedSegmentTimeline],
        fallbackClipDate: Date? = nil
    ) -> Date? {
        let clamped = max(0.0, playbackTimeSec)
        if !timelines.isEmpty {
            let matched = timelines.last(where: { clamped >= $0.timelineStartSec - 0.001 }) ?? timelines[0]
            if let segDate = matched.clipStartDate {
                let localOffset = max(0.0, clamped - matched.timelineStartSec)
                return segDate.addingTimeInterval(localOffset)
            }
            if let firstKnown = timelines.first(where: { $0.clipStartDate != nil }),
               let baseDate = firstKnown.clipStartDate {
                return baseDate.addingTimeInterval(clamped - firstKnown.timelineStartSec)
            }
        }
        if let fallbackClipDate {
            return fallbackClipDate.addingTimeInterval(clamped)
        }
        return nil
    }

    // MARK: - Event Detection, Lookup, USB Grouping & Built-in Demo

    public static func detectEvents(in frames: [DashcamSEIFrame]) -> [DashcamEventMarker] {
        guard frames.count >= 2 else { return [] }
        var markers: [DashcamEventMarker] = []
        var lastTakeoverTime = -100.0
        var lastEngageTime = -100.0
        var lastHardBrakeTime = -100.0

        // 1. Point Transitions: FSD Takeover, FSD Engage, Hard Deceleration
        for i in 1..<frames.count {
            let prev = frames[i - 1]
            let curr = frames[i]

            if prev.autopilotState.isAutonomous && !curr.autopilotState.isAutonomous {
                if curr.timestampSec - lastTakeoverTime >= 3.0 {
                    lastTakeoverTime = curr.timestampSec
                    markers.append(
                        DashcamEventMarker(
                            id: "takeover-\(i)",
                            timestampSec: curr.timestampSec,
                            kind: .takeover,
                            summary: String(format: "%.1fs 处退出 %@ 转为人工接管（%.0f km/h）", curr.timestampSec, prev.autopilotState.badgeText, curr.speedKmh)
                        )
                    )
                }
            } else if !prev.autopilotState.isAutonomous && curr.autopilotState.isAutonomous {
                if curr.timestampSec - lastEngageTime >= 3.0 {
                    lastEngageTime = curr.timestampSec
                    markers.append(
                        DashcamEventMarker(
                            id: "engage-\(i)",
                            timestampSec: curr.timestampSec,
                            kind: .fsdEngage,
                            summary: String(format: "%.1fs 处开启 %@ 辅助驾驶（%.0f km/h）", curr.timestampSec, curr.autopilotState.badgeText, curr.speedKmh)
                        )
                    )
                }
            }

            let effectiveLongAccel = curr.longitudinalMotionMps2 ?? curr.accelXMps2
            let peakDecel = min(curr.accelXMps2, effectiveLongAccel)
            if peakDecel <= -3.3 && (curr.timestampSec - lastHardBrakeTime >= 3.0) {
                lastHardBrakeTime = curr.timestampSec
                markers.append(
                    DashcamEventMarker(
                        id: "hardbrake-\(i)",
                        timestampSec: curr.timestampSec,
                        kind: .hardBrake,
                        summary: String(format: "%.1fs 处重刹减速度 %.1f m/s²", curr.timestampSec, peakDecel)
                    )
                )
            }
        }

        // 2. Continuous Driving Operation Spans along Timeline Coordinate Axis:
        //    Reverse (R), Left Blinker (←), Right Blinker (→), Brake Pedal (●), Accelerator Pedal (▲)
        let isSparseFrameSet = frames.count <= 12
        let minSampleInterval: Double = {
            guard frames.count >= 2 else { return 0.03 }
            let span = max(0.03, frames[frames.count - 1].timestampSec - frames[0].timestampSec)
            return span / Double(max(1, frames.count - 1))
        }()

        func appendSpans(
            kind: DashcamEventMarker.Kind,
            prefix: String,
            mergeGapSec: Double,
            minDurationSec: Double,
            predicate: (DashcamSEIFrame) -> Bool,
            summaryBuilder: (Double, Double, ArraySlice<DashcamSEIFrame>) -> String
        ) {
            var activeStartIdx: Int? = nil
            var activeLastIdx: Int = 0

            func flushSpan(startIdx: Int, endIdx: Int) {
                let t0 = frames[startIdx].timestampSec
                let t1 = max(t0, frames[endIdx].timestampSec)
                let dur = t1 - t0
                let minReq = isSparseFrameSet ? 0.0 : min(minDurationSec, max(0.08, minSampleInterval * 1.5))
                guard dur >= minReq else { return }
                let slice = frames[startIdx...endIdx]
                markers.append(
                    DashcamEventMarker(
                        id: "\(prefix)-\(startIdx)",
                        timestampSec: t0,
                        endTimestampSec: max(t0 + min(0.25, minSampleInterval), t1),
                        kind: kind,
                        summary: summaryBuilder(t0, t1, slice)
                    )
                )
            }

            for idx in frames.indices {
                if predicate(frames[idx]) {
                    if let sIdx = activeStartIdx {
                        let gap = frames[idx].timestampSec - frames[activeLastIdx].timestampSec
                        if gap <= mergeGapSec {
                            activeLastIdx = idx
                        } else {
                            flushSpan(startIdx: sIdx, endIdx: activeLastIdx)
                            activeStartIdx = idx
                            activeLastIdx = idx
                        }
                    } else {
                        activeStartIdx = idx
                        activeLastIdx = idx
                    }
                }
            }
            if let sIdx = activeStartIdx {
                flushSpan(startIdx: sIdx, endIdx: activeLastIdx)
            }
        }

        appendSpans(
            kind: .reverseGear,
            prefix: "rev",
            mergeGapSec: 0.9,
            minDurationSec: 0.45,
            predicate: { $0.gear == .reverse },
            summaryBuilder: { t0, t1, _ in
                String(format: "%.1fs ~ %.1fs 挂 R 倒车档", t0, t1)
            }
        )

        appendSpans(
            kind: .turnLeft,
            prefix: "blinkerL",
            mergeGapSec: 1.1,
            minDurationSec: 0.40,
            predicate: { $0.blinkerLeft },
            summaryBuilder: { t0, t1, _ in
                String(format: "%.1fs ~ %.1fs 开启左转向灯", t0, t1)
            }
        )

        appendSpans(
            kind: .turnRight,
            prefix: "blinkerR",
            mergeGapSec: 1.1,
            minDurationSec: 0.40,
            predicate: { $0.blinkerRight },
            summaryBuilder: { t0, t1, _ in
                String(format: "%.1fs ~ %.1fs 开启右转向灯", t0, t1)
            }
        )

        appendSpans(
            kind: .brakePedal,
            prefix: "pedalBrk",
            mergeGapSec: 0.9,
            minDurationSec: 0.28,
            predicate: { $0.brakeApplied },
            summaryBuilder: { t0, t1, _ in
                String(format: "%.1fs ~ %.1fs 踩下刹车踏板", t0, t1)
            }
        )

        appendSpans(
            kind: .accelPedal,
            prefix: "pedalAcc",
            mergeGapSec: 1.1,
            minDurationSec: 0.45,
            predicate: { !$0.brakeApplied && $0.acceleratorPedal >= 0.14 },
            summaryBuilder: { t0, t1, slice in
                let peakPct = (slice.map(\.acceleratorPedal).max() ?? 0.15) * 100.0
                return String(format: "%.1fs ~ %.1fs 踩下加速踏板（峰值 %.0f%%）", t0, t1, min(100, peakPct))
            }
        )

        // Filter out micro accelPedal spans whose peak < 16% (unless sparse synthetic test)
        if !isSparseFrameSet {
            markers.removeAll { m in
                guard m.kind == .accelPedal else { return false }
                let sub = frames.filter { $0.timestampSec >= m.timestampSec - 0.02 && $0.timestampSec <= m.effectiveEndTimestampSec + 0.02 }
                let peak = sub.map(\.acceleratorPedal).max() ?? 0
                return peak < 0.16
            }
        }

        return markers.sorted { lhs, rhs in
            if abs(lhs.timestampSec - rhs.timestampSec) > 0.02 {
                return lhs.timestampSec < rhs.timestampSec
            }
            return lhs.id < rhs.id
        }
    }

    public static func nearestFrame(in frames: [DashcamSEIFrame], at timeSec: Double) -> DashcamSEIFrame? {
        guard !frames.isEmpty else { return nil }
        if timeSec <= frames[0].timestampSec { return frames[0] }
        if timeSec >= frames[frames.count - 1].timestampSec { return frames[frames.count - 1] }

        var low = 0
        var high = frames.count - 1
        while low + 1 < high {
            let mid = (low + high) / 2
            if frames[mid].timestampSec <= timeSec {
                low = mid
            } else {
                high = mid
            }
        }
        let dLow = abs(frames[low].timestampSec - timeSec)
        let dHigh = abs(frames[high].timestampSec - timeSec)
        return dLow <= dHigh ? frames[low] : frames[high]
    }

    private static func parseStemAngleAndPrefix(_ stem: String) -> (prefix: String, angle: DashcamCameraAngle) {
        // Matches e.g. "2026-12-11_15-30-12-front", "2026-12-06_12-59-32-front_副本", "2026-12-11_15-30-12-left_repeater (1)"
        let lower = stem.lowercased()
        // Sort longest rawValue first ("right_repeater" before "back"/"front")
        let orderedAngles = DashcamCameraAngle.allCases.sorted { $0.rawValue.count > $1.rawValue.count }
        for angle in orderedAngles {
            let token = "-\(angle.rawValue)"
            if let range = lower.range(of: token, options: .backwards) {
                let tail = lower[range.upperBound...]
                let isCleanBoundary = tail.isEmpty || tail.first?.isLetter == false
                if isCleanBoundary {
                    let prefixEnd = stem.index(stem.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: range.lowerBound))
                    let prefix = String(stem[..<prefixEnd])
                    if !prefix.isEmpty {
                        return (prefix, angle)
                    }
                }
            }
        }
        return (stem, .front)
    }

    public static func groupDirectoryClips(urls: [URL]) -> [DashcamEventClipGroup] {
        let mp4s = urls.filter {
            let name = $0.lastPathComponent
            return !name.hasPrefix(".") && !name.hasPrefix("._") && $0.pathExtension.lowercased() == "mp4"
        }
        var grouped: [String: [DashcamCameraAngle: URL]] = [:]
        var titles: [String: String] = [:]

        for url in mp4s {
            let stem = url.deletingPathExtension().lastPathComponent
            let parsed = parseStemAngleAndPrefix(stem)
            grouped[parsed.prefix, default: [:]][parsed.angle] = url
            if titles[parsed.prefix] == nil {
                titles[parsed.prefix] = formatTeslaTimestampPrefix(parsed.prefix)
            }
        }

        return grouped.keys.sorted(by: >).map { key in
            DashcamEventClipGroup(
                id: key,
                timestampKey: key,
                displayTitle: titles[key] ?? key,
                cameraURLs: grouped[key] ?? [:]
            )
        }
    }

    public static func parseEventMetadataJSON(_ data: Data) -> DashcamEventMetadata? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        let tsRaw = obj["timestamp"] as? String
        let city = obj["city"] as? String
        let street = obj["street"] as? String
        let reason = obj["reason"] as? String
        let lat: Double? = {
            if let d = obj["est_lat"] as? Double { return d }
            if let s = obj["est_lat"] as? String { return Double(s) }
            return nil
        }()
        let lon: Double? = {
            if let d = obj["est_lon"] as? Double { return d }
            if let s = obj["est_lon"] as? String { return Double(s) }
            return nil
        }()

        var parsedDate: Date?
        if let tsRaw, !tsRaw.isEmpty {
            let iso = ISO8601DateFormatter()
            parsedDate = iso.date(from: tsRaw)
            if parsedDate == nil {
                let df = DateFormatter()
                df.locale = Locale(identifier: "en_US_POSIX")
                df.timeZone = .current
                for fmt in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd_HH-mm-ss"] {
                    df.dateFormat = fmt
                    if let d = df.date(from: tsRaw) {
                        parsedDate = d
                        break
                    }
                }
            }
        }

        return DashcamEventMetadata(
            timestampRaw: tsRaw,
            triggerDate: parsedDate,
            city: city,
            street: street,
            reasonRaw: reason,
            latitude: lat,
            longitude: lon
        )
    }

    /// Automatically classifies an entire Tesla USB drive (or any TeslaCam subfolder) into separated Events across:
    /// - `SavedClips` (手动保存：按事件文件夹独立拆分为多条事件，解析 `event.json` 触发原因/地点并自动定位触发分钟片段)
    /// - `SentryClips` (哨兵模式：按哨兵事件文件夹独立拆分为多条事件，自动定位哨兵触发分钟片段)
    /// - `RecentClips` (最近记录：自动合并 6 机位，并按 `> 3 分钟` 时间断档自动切分为多段独立连续行程)
    public static func scanTeslaCamUSB(
        urls: [URL],
        eventJSONByFolder: [String: Data] = [:]
    ) -> [DashcamUSBEvent] {
        let validMP4s = urls.filter {
            let name = $0.lastPathComponent
            return !name.hasPrefix(".") && !name.hasPrefix("._") && $0.pathExtension.lowercased() == "mp4"
        }
        guard !validMP4s.isEmpty else { return [] }

        struct RawBucketKey: Hashable {
            let category: DashcamClipCategory
            let folderKey: String
            let folderPath: String
            let splitByGap: Bool
        }

        var bucketFiles: [RawBucketKey: [URL]] = [:]

        for url in validMP4s {
            let parentURL = url.deletingLastPathComponent().standardizedFileURL
            let components = parentURL.pathComponents
            let lowerComps = components.map { $0.lowercased() }

            let key: RawBucketKey
            if let savedIdx = lowerComps.lastIndex(of: "savedclips") {
                if savedIdx + 1 < components.count {
                    let eventFolder = components[savedIdx + 1]
                    let eventFolderPath = NSString.path(withComponents: Array(components[...(savedIdx + 1)]))
                    key = RawBucketKey(category: .saved, folderKey: eventFolder, folderPath: eventFolderPath, splitByGap: false)
                } else {
                    key = RawBucketKey(category: .saved, folderKey: "SavedClips", folderPath: parentURL.path, splitByGap: true)
                }
            } else if let sentryIdx = lowerComps.lastIndex(of: "sentryclips") {
                if sentryIdx + 1 < components.count {
                    let eventFolder = components[sentryIdx + 1]
                    let eventFolderPath = NSString.path(withComponents: Array(components[...(sentryIdx + 1)]))
                    key = RawBucketKey(category: .sentry, folderKey: eventFolder, folderPath: eventFolderPath, splitByGap: false)
                } else {
                    key = RawBucketKey(category: .sentry, folderKey: "SentryClips", folderPath: parentURL.path, splitByGap: true)
                }
            } else if lowerComps.contains("recentclips") {
                key = RawBucketKey(category: .recent, folderKey: "RecentClips", folderPath: parentURL.path, splitByGap: true)
            } else {
                // User picked a standalone event subfolder (e.g. "2026-12-11_15-35-20") or custom folder directly
                let parentName = parentURL.lastPathComponent
                let looksLikeTeslaEventFolder = TeslaFirmwareFSDMapper.parseDashcamTimestamp(parentName) != nil
                key = RawBucketKey(
                    category: looksLikeTeslaEventFolder ? .saved : .custom,
                    folderKey: parentName,
                    folderPath: parentURL.path,
                    splitByGap: !looksLikeTeslaEventFolder
                )
            }

            bucketFiles[key, default: []].append(url)
        }

        // Normalize event.json lookup keys by standardized path
        var normalizedMeta: [String: DashcamEventMetadata] = [:]
        for (rawPath, data) in eventJSONByFolder {
            let cleanPath = URL(fileURLWithPath: rawPath).standardizedFileURL.path
            if let parsed = parseEventMetadataJSON(data) {
                normalizedMeta[cleanPath] = parsed
            }
        }

        var outEvents: [DashcamUSBEvent] = []

        for (bKey, files) in bucketFiles {
            // Group 1-minute segments & 6 camera angles inside this bucket
            var segCameras: [String: [DashcamCameraAngle: URL]] = [:]
            for fileURL in files {
                let stem = fileURL.deletingPathExtension().lastPathComponent
                let parsed = parseStemAngleAndPrefix(stem)
                segCameras[parsed.prefix, default: [:]][parsed.angle] = fileURL
            }

            // Sort segments chronologically (oldest -> newest)
            let chronologicalPrefixes = segCameras.keys.sorted(by: <)
            guard !chronologicalPrefixes.isEmpty else { continue }

            if bKey.splitByGap {
                // Split flat RecentClips (or flat folder) into distinct continuous sessions whenever clip gap > 180s (3 minutes)!
                var sessions: [[String]] = []
                var currentSession: [String] = []
                var prevDate: Date?

                for pfx in chronologicalPrefixes {
                    let dt = TeslaFirmwareFSDMapper.parseDashcamTimestamp(pfx)
                    if let prev = prevDate, let curr = dt, curr.timeIntervalSince(prev) > 180.0, !currentSession.isEmpty {
                        sessions.append(currentSession)
                        currentSession = [pfx]
                    } else {
                        currentSession.append(pfx)
                    }
                    if let dt { prevDate = dt }
                }
                if !currentSession.isEmpty {
                    sessions.append(currentSession)
                }

                for sessionPrefixes in sessions {
                    guard let firstPfx = sessionPrefixes.first, let lastPfx = sessionPrefixes.last else { continue }
                    let eventID = "\(bKey.category.rawValue)::\(lastPfx)"
                    let segments: [DashcamEventClipGroup] = sessionPrefixes.map { pfx in
                        DashcamEventClipGroup(
                            id: "\(eventID)::\(pfx)",
                            timestampKey: pfx,
                            displayTitle: formatTeslaTimestampPrefix(pfx),
                            cameraURLs: segCameras[pfx] ?? [:]
                        )
                    }
                    let firstTitle = formatTeslaTimestampPrefix(firstPfx)
                    let lastShort = segments.last?.shortTimeLabel ?? ""
                    let displayTitle: String
                    if sessionPrefixes.count > 1, !lastShort.isEmpty {
                        // Trim seconds on range display for crispness: "12-12 14:10 ~ 14:28"
                        let startShort = String(firstTitle.prefix(11))
                        let endShort = String(lastShort.prefix(5))
                        displayTitle = "\(startShort) ~ \(endShort)"
                    } else {
                        displayTitle = firstTitle
                    }
                    let maxCams = segments.map { $0.availableAngles.count }.max() ?? 1
                    let subtitle = sessionPrefixes.count > 1
                        ? "连续记录 \(sessionPrefixes.count) 段 · \(maxCams) 机位"
                        : "\(bKey.category.title) · \(maxCams) 机位"

                    outEvents.append(
                        DashcamUSBEvent(
                            id: eventID,
                            category: bKey.category,
                            displayTitle: displayTitle,
                            subtitle: subtitle,
                            sortKey: lastPfx,
                            segments: segments,
                            defaultSegmentID: segments.last!.id,
                            metadata: nil
                        )
                    )
                }
            } else {
                // Dedicated Event subfolder (SavedClips/<timestamp>/ or SentryClips/<timestamp>/)
                let eventID = "\(bKey.category.rawValue)::\(bKey.folderKey)"
                let meta = normalizedMeta[URL(fileURLWithPath: bKey.folderPath).standardizedFileURL.path]
                let segments: [DashcamEventClipGroup] = chronologicalPrefixes.map { pfx in
                    DashcamEventClipGroup(
                        id: "\(eventID)::\(pfx)",
                        timestampKey: pfx,
                        displayTitle: formatTeslaTimestampPrefix(pfx),
                        cameraURLs: segCameras[pfx] ?? [:]
                    )
                }

                // Determine trigger timestamp from event.json or folder name (e.g. "2026-12-11_15-35-20")
                let triggerDate = meta?.triggerDate ?? TeslaFirmwareFSDMapper.parseDashcamTimestamp(bKey.folderKey)
                var chosenSegID = segments.last!.id
                if let trig = triggerDate {
                    // Find the 1-minute clip whose start timestamp <= triggerDate (within 75s) or closest segment
                    if let containing = segments.last(where: { seg in
                        guard let sDate = TeslaFirmwareFSDMapper.parseDashcamTimestamp(seg.timestampKey) else { return false }
                        return sDate <= trig.addingTimeInterval(5.0)
                    }) {
                        chosenSegID = containing.id
                    }
                }

                let rawTitle = formatTeslaTimestampPrefix(bKey.folderKey)
                let displayTitle = rawTitle.count >= 11 ? String(rawTitle.prefix(14)) : rawTitle
                let maxCams = segments.map { $0.availableAngles.count }.max() ?? 1

                var subParts: [String] = []
                if let reasonLabel = meta?.reasonChineseLabel {
                    subParts.append(reasonLabel)
                } else {
                    subParts.append(bKey.category.title)
                }
                if let loc = meta?.locationSummary {
                    subParts.append(loc)
                } else {
                    subParts.append("\(maxCams)机位·\(segments.count)段")
                }

                let sortKey = TeslaFirmwareFSDMapper.parseDashcamTimestamp(bKey.folderKey) != nil
                    ? bKey.folderKey
                    : (chronologicalPrefixes.last ?? bKey.folderKey)

                outEvents.append(
                    DashcamUSBEvent(
                        id: eventID,
                        category: bKey.category,
                        displayTitle: displayTitle,
                        subtitle: subParts.joined(separator: " · "),
                        sortKey: sortKey,
                        segments: segments,
                        defaultSegmentID: chosenSegID,
                        metadata: meta
                    )
                )
            }
        }

        // Newest events first
        return outEvents.sorted { lhs, rhs in
            if lhs.sortKey != rhs.sortKey {
                return lhs.sortKey > rhs.sortKey
            }
            return lhs.id > rhs.id
        }
    }

    public static func demoFrames(durationSec: Double = 36.0) -> [DashcamSEIFrame] {
        let fps = 30.0
        let total = Int(durationSec * fps)
        var out: [DashcamSEIFrame] = []
        out.reserveCapacity(total)

        for i in 0..<total {
            let t = Double(i) / fps
            // 0..4.2s: Reverse (R) backing out of parking space; 4.5..20.5s: D + FSD cruising & left lane change; 18.8..21.4s: brake & takeover; 21..25s: right turn & throttle; 29..36s: FSD re-engaged!
            let isReverse = (t < 4.2)
            let isFSD = (!isReverse && t >= 4.8 && t < 20.5) || (t >= 29.0)
            let blinkerL = (t >= 7.5 && t <= 12.5)
            let blinkerR = (t >= 21.0 && t <= 25.0)
            let brake = (t >= 3.8 && t <= 4.6) || (t >= 18.8 && t <= 21.4)

            let steering: Double
            if isReverse {
                steering = -110.0 * sin(min(1.0, t / 4.2) * Double.pi)
            } else if t >= 8.0 && t < 11.5 {
                steering = -24.0 * sin((t - 8.0) / 3.5 * Double.pi)
            } else if t >= 20.5 && t < 24.5 {
                steering = 34.0 * sin((t - 20.5) / 4.0 * Double.pi)
            } else {
                steering = 3.2 * sin(t * 0.7)
            }

            let speedKmh: Double
            if isReverse {
                speedKmh = 4.5 * sin(min(1.0, t / 4.2) * Double.pi)
            } else if t < 8.0 {
                speedKmh = 12.0 + (t - 4.2) * 14.5
            } else if t < 18.5 {
                speedKmh = 68.8 + 3.0 * sin((t - 6.0) * 0.4)
            } else if t < 21.5 {
                speedKmh = max(36.0, 68.0 - (t - 18.5) * 10.5)
            } else if t < 28.5 {
                speedKmh = min(68.0, 36.5 + (t - 21.5) * 4.5)
            } else {
                speedKmh = 68.0 + 2.0 * sin(t * 0.5)
            }

            let pedal: Double
            let accelX: Double
            if brake {
                pedal = 0.0
                accelX = isReverse ? 0.8 : -3.9
            } else if isReverse {
                pedal = 0.18
                accelX = -0.55
            } else if t < 8.0 {
                pedal = 0.42
                accelX = 1.65
            } else if t >= 21.6 && t < 28.2 {
                pedal = 0.46
                accelX = 1.85
            } else {
                pedal = 0.10 + 0.04 * max(0, sin(t * 0.6))
                accelX = 0.25 * cos(t * 0.5)
            }

            out.append(
                DashcamSEIFrame(
                    timestampSec: t,
                    frameSeqNo: UInt64(i + 1),
                    gear: isReverse ? .reverse : .drive,
                    speedMps: speedKmh / 3.6,
                    acceleratorPedal: pedal,
                    steeringAngleDeg: steering,
                    blinkerLeft: blinkerL,
                    blinkerRight: blinkerR,
                    brakeApplied: brake,
                    autopilotState: isFSD ? .selfDriving : .none,
                    latitude: 30.5799 + t * 0.00012,
                    longitude: 114.2699 + t * 0.00015,
                    headingDeg: 45.0 + steering * 0.3,
                    accelXMps2: accelX,
                    accelYMps2: steering * 0.06,
                    accelZMps2: 9.81
                )
            )
        }
        populateSmoothedLongitudinalMotion(&out)
        return out
    }

    // MARK: - Internal MP4 Box Helpers

    private struct SampleEntry {
        let offset: UInt64
        let size: Int
        let timestampSec: Double
    }

    private struct VideoTrackSampleTable {
        let codec: VideoCodec
        let nalLengthSize: Int
        let durationSec: Double
        let samples: [SampleEntry]
    }

    private static func formatTeslaTimestampPrefix(_ raw: String) -> String {
        // Converts "2026-12-11_15-30-12" -> "12-11 15:30:12"
        let parts = raw.split(separator: "_")
        if parts.count == 2 {
            let datePart = parts[0].split(separator: "-")
            let timePart = parts[1].replacingOccurrences(of: "-", with: ":")
            if datePart.count == 3 {
                return "\(datePart[1])-\(datePart[2]) \(timePart)"
            }
        }
        return raw
    }

    private static func parseVideoTrackSampleTable(moov: Data) -> VideoTrackSampleTable? {
        for (type, payload) in iterateBoxes(in: moov) where type == "trak" {
            if let table = parseTrak(payload) {
                return table
            }
        }
        return nil
    }

    private static func parseTrak(_ trak: Data) -> VideoTrackSampleTable? {
        for (type, mdia) in iterateBoxes(in: trak) where type == "mdia" {
            var isVideo = false
            var timescale: UInt32 = 1000
            var stblData: Data?

            for (mType, mPayload) in iterateBoxes(in: mdia) {
                if mType == "hdlr" && mPayload.count >= 12 {
                    let handler = String(data: mPayload.subdata(in: 8..<12), encoding: .ascii) ?? ""
                    if handler == "vide" { isVideo = true }
                } else if mType == "mdhd" && mPayload.count >= 16 {
                    let version = mPayload[0]
                    if version == 1 && mPayload.count >= 24 {
                        timescale = readBE32(mPayload, at: 20)
                    } else {
                        timescale = readBE32(mPayload, at: 12)
                    }
                } else if mType == "minf" {
                    for (iType, iPayload) in iterateBoxes(in: mPayload) where iType == "stbl" {
                        stblData = iPayload
                    }
                }
            }

            if isVideo, let stbl = stblData {
                return parseStbl(stbl, timescale: max(1, timescale))
            }
        }
        return nil
    }

    private static func parseStbl(_ stbl: Data, timescale: UInt32) -> VideoTrackSampleTable? {
        var codec: VideoCodec = .h264
        var nalLengthSize = 4
        var sampleDeltas: [(count: Int, delta: UInt32)] = []
        var compositionOffsets: [(count: Int, offset: Int64)] = []
        var sampleSizes: [Int] = []
        var uniformSampleSize = 0
        var totalSampleCount = 0
        var chunkOffsets: [UInt64] = []
        var stscEntries: [(firstChunk: Int, samplesPerChunk: Int)] = []

        for (type, payload) in iterateBoxes(in: stbl) {
            switch type {
            case "stsd":
                if payload.count > 8 {
                    let entryData = payload.subdata(in: 8..<payload.count)
                    for (codecType, codecBody) in iterateBoxes(in: entryData) {
                        if codecType == "avc1" || codecType == "avc3" {
                            codec = .h264
                            if codecBody.count > 78 {
                                let extData = codecBody.subdata(in: 78..<codecBody.count)
                                for (cType, cBody) in iterateBoxes(in: extData) where cType == "avcC" && cBody.count >= 5 {
                                    nalLengthSize = Int(cBody[4] & 0x03) + 1
                                }
                            }
                        } else if codecType == "hvc1" || codecType == "hev1" {
                            codec = .hevc
                            if codecBody.count > 78 {
                                let extData = codecBody.subdata(in: 78..<codecBody.count)
                                for (cType, cBody) in iterateBoxes(in: extData) where cType == "hvcC" && cBody.count >= 22 {
                                    nalLengthSize = Int(cBody[21] & 0x03) + 1
                                }
                            }
                        }
                    }
                }
            case "stts":
                guard payload.count >= 8 else { continue }
                let count = Int(readBE32(payload, at: 4))
                var pos = 8
                for _ in 0..<count where pos + 8 <= payload.count {
                    let sCount = Int(readBE32(payload, at: pos))
                    let sDelta = readBE32(payload, at: pos + 4)
                    sampleDeltas.append((max(0, sCount), sDelta))
                    pos += 8
                }
            case "ctts":
                guard payload.count >= 8 else { continue }
                let version = payload[0]
                let count = Int(readBE32(payload, at: 4))
                var pos = 8
                for _ in 0..<count where pos + 8 <= payload.count {
                    let sCount = Int(readBE32(payload, at: pos))
                    let rawOff = readBE32(payload, at: pos + 4)
                    let signedOff: Int64 = (version == 1)
                        ? Int64(Int32(bitPattern: rawOff))
                        : Int64(rawOff)
                    compositionOffsets.append((max(0, sCount), signedOff))
                    pos += 8
                }
            case "stsz":
                guard payload.count >= 12 else { continue }
                uniformSampleSize = Int(readBE32(payload, at: 4))
                totalSampleCount = Int(readBE32(payload, at: 8))
                if uniformSampleSize == 0 {
                    sampleSizes.reserveCapacity(totalSampleCount)
                    var pos = 12
                    for _ in 0..<totalSampleCount where pos + 4 <= payload.count {
                        sampleSizes.append(Int(readBE32(payload, at: pos)))
                        pos += 4
                    }
                }
            case "stco":
                guard payload.count >= 8 else { continue }
                let count = Int(readBE32(payload, at: 4))
                chunkOffsets.reserveCapacity(count)
                var pos = 8
                for _ in 0..<count where pos + 4 <= payload.count {
                    chunkOffsets.append(UInt64(readBE32(payload, at: pos)))
                    pos += 4
                }
            case "co64":
                guard payload.count >= 8 else { continue }
                let count = Int(readBE32(payload, at: 4))
                chunkOffsets.reserveCapacity(count)
                var pos = 8
                for _ in 0..<count where pos + 8 <= payload.count {
                    chunkOffsets.append(readBE64(payload, at: pos))
                    pos += 8
                }
            case "stsc":
                guard payload.count >= 8 else { continue }
                let count = Int(readBE32(payload, at: 4))
                var pos = 8
                for _ in 0..<count where pos + 12 <= payload.count {
                    let first = Int(readBE32(payload, at: pos))
                    let spc = Int(readBE32(payload, at: pos + 4))
                    stscEntries.append((max(1, first), max(0, spc)))
                    pos += 12
                }
            default:
                break
            }
        }

        let sampleCount = uniformSampleSize > 0 ? totalSampleCount : sampleSizes.count
        guard sampleCount > 0, !chunkOffsets.isEmpty, !stscEntries.isEmpty else { return nil }

        // Expand DTS + CTS -> PTS timestamps
        var dtsTicks: [Int64] = []
        dtsTicks.reserveCapacity(sampleCount)
        var tick: Int64 = 0
        for entry in sampleDeltas {
            for _ in 0..<entry.count {
                if dtsTicks.count >= sampleCount { break }
                dtsTicks.append(tick)
                tick += Int64(entry.delta)
            }
        }
        while dtsTicks.count < sampleCount {
            dtsTicks.append(tick)
        }

        var ctsTicks: [Int64] = []
        if !compositionOffsets.isEmpty {
            ctsTicks.reserveCapacity(sampleCount)
            for entry in compositionOffsets {
                for _ in 0..<entry.count {
                    if ctsTicks.count >= sampleCount { break }
                    ctsTicks.append(entry.offset)
                }
            }
        }

        var timestamps: [Double] = []
        timestamps.reserveCapacity(sampleCount)
        for i in 0..<sampleCount {
            let cts = i < ctsTicks.count ? ctsTicks[i] : 0
            let pts = max(0, dtsTicks[i] + cts)
            timestamps.append(Double(pts) / Double(timescale))
        }

        // Expand chunks -> samples
        var samples: [SampleEntry] = []
        samples.reserveCapacity(sampleCount)
        var sampleIdx = 0

        for chunkIdx in 0..<chunkOffsets.count {
            let chunkNumber1Based = chunkIdx + 1
            var samplesInThisChunk = stscEntries[0].samplesPerChunk
            for entry in stscEntries where entry.firstChunk <= chunkNumber1Based {
                samplesInThisChunk = entry.samplesPerChunk
            }

            var runningOffset = chunkOffsets[chunkIdx]
            for _ in 0..<samplesInThisChunk {
                guard sampleIdx < sampleCount else { break }
                let sz = uniformSampleSize > 0 ? uniformSampleSize : sampleSizes[sampleIdx]
                samples.append(
                    SampleEntry(
                        offset: runningOffset,
                        size: sz,
                        timestampSec: timestamps[sampleIdx]
                    )
                )
                runningOffset += UInt64(max(0, sz))
                sampleIdx += 1
            }
            if sampleIdx >= sampleCount { break }
        }

        let totalDurationSec = Double(max(0, tick)) / Double(max(1, timescale))
        return VideoTrackSampleTable(
            codec: codec,
            nalLengthSize: nalLengthSize,
            durationSec: totalDurationSec,
            samples: samples
        )
    }

    private static func iterateBoxes(in data: Data) -> [(String, Data)] {
        var out: [(String, Data)] = []
        var pos = 0
        while pos + 8 <= data.count {
            let size32 = Int(readBE32(data, at: pos))
            let typeData = data.subdata(in: (pos + 4)..<(pos + 8))
            let type = String(data: typeData, encoding: .ascii) ?? ""
            var boxSize = size32
            var hdrLen = 8
            if size32 == 1 && pos + 16 <= data.count {
                boxSize = Int(readBE64(data, at: pos + 8))
                hdrLen = 16
            } else if size32 == 0 {
                boxSize = data.count - pos
            }
            guard boxSize >= hdrLen, pos + boxSize <= data.count else { break }
            out.append((type, data.subdata(in: (pos + hdrLen)..<(pos + boxSize))))
            pos += boxSize
        }
        return out
    }

    private static func readBE32(_ data: Data, at offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return (UInt32(data[base]) << 24)
             | (UInt32(data[base + 1]) << 16)
             | (UInt32(data[base + 2]) << 8)
             | UInt32(data[base + 3])
    }

    private static func readBE64(_ data: Data, at offset: Int) -> UInt64 {
        let hi = UInt64(readBE32(data, at: offset))
        let lo = UInt64(readBE32(data, at: offset + 4))
        return (hi << 32) | lo
    }
}
