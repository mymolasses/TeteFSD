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

        func build() -> DashcamSEIFrame {
            DashcamSEIFrame(
                timestampSec: timestampSec,
                frameSeqNo: seqNo,
                gear: gear,
                speedMps: speedMps.isFinite ? speedMps : 0,
                acceleratorPedal: pedal.isFinite ? max(0, pedal) : 0,
                steeringAngleDeg: steeringDeg.isFinite ? steeringDeg : 0,
                blinkerLeft: blinkerL,
                blinkerRight: blinkerR,
                brakeApplied: brake,
                autopilotState: autopilot,
                latitude: lat.isFinite ? lat : 0,
                longitude: lon.isFinite ? lon : 0,
                headingDeg: heading.isFinite ? heading : 0,
                accelXMps2: accelX.isFinite ? accelX : 0,
                accelYMps2: accelY.isFinite ? accelY : 0,
                accelZMps2: accelZ.isFinite ? accelZ : 0
            )
        }

        return parsedAnyField ? build() : nil
    }

    // MARK: - Memory-Safe ISO-BMFF MP4 Sample Scanner

    public static func parseMP4(at url: URL) throws -> [DashcamSEIFrame] {
        guard let fh = try? FileHandle(forReadingFrom: url) else {
            throw DashcamSEIParseError.unreadableFile
        }
        defer { try? fh.close() }

        let fileSize = (try? fh.seekToEnd()) ?? 0
        guard fileSize >= 16 else { return [] }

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
            return []
        }

        var frames: [DashcamSEIFrame] = []
        frames.reserveCapacity(trackIndex.samples.count)
        let nalLenSize = trackIndex.nalLengthSize

        for sample in trackIndex.samples {
            guard sample.size > nalLenSize + 4,
                  sample.offset + UInt64(sample.size) <= fileSize else {
                continue
            }

            let sampleEnd = sample.offset + UInt64(sample.size)
            var cursor = sample.offset

            while cursor + UInt64(nalLenSize) + 2 <= sampleEnd {
                try fh.seek(toOffset: cursor)
                guard let prefix = try fh.read(upToCount: nalLenSize + 2),
                      prefix.count == nalLenSize + 2 else {
                    break
                }
                var nalLen = 0
                for i in 0..<nalLenSize {
                    nalLen = (nalLen << 8) | Int(prefix[i])
                }
                let nalDataOffset = cursor + UInt64(nalLenSize)
                guard nalLen >= 2, nalDataOffset + UInt64(nalLen) <= sampleEnd else {
                    break
                }

                let firstByte = prefix[nalLenSize]
                let isSEI: Bool
                switch trackIndex.codec {
                case .h264:
                    isSEI = (firstByte & 0x1F) == 6
                case .hevc:
                    let hevcType = (firstByte >> 1) & 0x3F
                    isSEI = (hevcType == 39) || (hevcType == 40)
                }

                if isSEI && nalLen <= 65536 {
                    try fh.seek(toOffset: nalDataOffset)
                    if let nalBytes = try fh.read(upToCount: nalLen),
                       nalBytes.count == nalLen,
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

        return frames
    }

    // MARK: - Event Detection, Lookup, USB Grouping & Built-in Demo

    public static func detectEvents(in frames: [DashcamSEIFrame]) -> [DashcamEventMarker] {
        guard frames.count >= 2 else { return [] }
        var markers: [DashcamEventMarker] = []
        var lastTakeoverTime = -100.0
        var lastBrakeTime = -100.0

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
            }

            if curr.accelXMps2 <= -3.5 && (curr.timestampSec - lastBrakeTime >= 3.0) {
                lastBrakeTime = curr.timestampSec
                markers.append(
                    DashcamEventMarker(
                        id: "brake-\(i)",
                        timestampSec: curr.timestampSec,
                        kind: .hardBrake,
                        summary: String(format: "%.1fs 处重刹减速度 %.1f m/s²", curr.timestampSec, curr.accelXMps2)
                    )
                )
            }
        }

        return markers.sorted { $0.timestampSec < $1.timestampSec }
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

    public static func groupDirectoryClips(urls: [URL]) -> [DashcamEventClipGroup] {
        let mp4s = urls.filter { $0.pathExtension.lowercased() == "mp4" }
        var grouped: [String: [DashcamCameraAngle: URL]] = [:]
        var titles: [String: String] = [:]

        for url in mp4s {
            let stem = url.deletingPathExtension().lastPathComponent
            var matchedAngle: DashcamCameraAngle?
            var prefix = stem

            for angle in DashcamCameraAngle.allCases {
                let suffix = "-\(angle.rawValue)"
                if stem.lowercased().hasSuffix(suffix) {
                    matchedAngle = angle
                    prefix = String(stem.dropLast(suffix.count))
                    break
                }
            }

            let angle = matchedAngle ?? .front
            grouped[prefix, default: [:]][angle] = url
            if titles[prefix] == nil {
                titles[prefix] = formatTeslaTimestampPrefix(prefix)
            }
        }

        return grouped.keys.sorted(by: >).map { key in
            DashcamEventClipGroup(
                id: key,
                displayTitle: titles[key] ?? key,
                cameraURLs: grouped[key] ?? [:]
            )
        }
    }

    public static func demoFrames(durationSec: Double = 36.0) -> [DashcamSEIFrame] {
        let fps = 30.0
        let total = Int(durationSec * fps)
        var out: [DashcamSEIFrame] = []
        out.reserveCapacity(total)

        for i in 0..<total {
            let t = Double(i) / fps
            // 0..18s: FSD cruising + smooth lane change left; 18..22s: FSD braking negotiation + human takeover at 20.5s!
            let isFSD = (t < 20.5) || (t >= 29.0)
            let blinkerL = (t >= 7.0 && t <= 12.5)
            let blinkerR = (t >= 21.0 && t <= 25.0)
            let brake = (t >= 18.8 && t <= 21.4)

            let steering: Double
            if t >= 8.0 && t < 11.5 {
                steering = -24.0 * sin((t - 8.0) / 3.5 * Double.pi)
            } else if t >= 20.5 && t < 24.5 {
                steering = 34.0 * sin((t - 20.5) / 4.0 * Double.pi)
            } else {
                steering = 3.2 * sin(t * 0.7)
            }

            let speedKmh: Double
            if t < 18.5 {
                speedKmh = 68.0 + 4.0 * sin(t * 0.4)
            } else if t < 21.5 {
                speedKmh = max(36.0, 68.0 - (t - 18.5) * 10.5)
            } else {
                speedKmh = min(66.0, 36.5 + (t - 21.5) * 3.8)
            }

            let pedal = brake ? 0.0 : (0.18 + 0.14 * max(0, sin(t * 0.6)))
            let accelX = brake ? -3.9 : 0.4 * cos(t * 0.5)

            out.append(
                DashcamSEIFrame(
                    timestampSec: t,
                    frameSeqNo: UInt64(i + 1),
                    gear: .drive,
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

        return VideoTrackSampleTable(codec: codec, nalLengthSize: nalLengthSize, samples: samples)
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
