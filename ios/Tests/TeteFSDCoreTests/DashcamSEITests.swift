import XCTest
@testable import TeteFSDCore

final class DashcamSEITests: XCTestCase {

    // MARK: - Protobuf + H.264 Emulation Prevention Helpers

    private func encodeVarint(_ value: UInt64) -> [UInt8] {
        var v = value
        var out: [UInt8] = []
        while v >= 0x80 {
            out.append(UInt8((v & 0x7F) | 0x80))
            v >>= 7
        }
        out.append(UInt8(v))
        return out
    }

    private func insertEmulationPreventionBytes(_ raw: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        var zeroCount = 0
        for b in raw {
            if zeroCount == 2 && b <= 0x03 {
                out.append(0x03)
                zeroCount = 0
            }
            out.append(b)
            if b == 0x00 {
                zeroCount += 1
            } else {
                zeroCount = 0
            }
        }
        return out
    }

    private func buildSampleSEIProtobuf(
        seq: UInt64,
        gear: Int,
        speedMps: Float,
        pedal: Float,
        steeringDeg: Float,
        blinkerL: Bool = false,
        blinkerR: Bool = false,
        brake: Bool = false,
        autopilot: Int,
        lat: Double = 30.5, // IEEE-754 LE contains 0x00 0x00 0x00 -> triggers emulation prevention!
        lon: Double = 114.25,
        accelX: Double = 0.0
    ) -> [UInt8] {
        var pb: [UInt8] = []
        // 1: version = 1
        pb += encodeVarint((1 << 3) | 0) + encodeVarint(1)
        // 2: gear_state
        pb += encodeVarint((2 << 3) | 0) + encodeVarint(UInt64(gear))
        // 3: frame_seq_no
        pb += encodeVarint((3 << 3) | 0) + encodeVarint(seq)
        // 4: vehicle_speed_mps (float32, wire type 5)
        pb += encodeVarint((4 << 3) | 5)
        withUnsafeBytes(of: speedMps.bitPattern.littleEndian) { pb += Array($0) }
        // 5: accelerator_pedal_position (float32)
        pb += encodeVarint((5 << 3) | 5)
        withUnsafeBytes(of: pedal.bitPattern.littleEndian) { pb += Array($0) }
        // 6: steering_wheel_angle (float32, signed via bitPattern)
        pb += encodeVarint((6 << 3) | 5)
        withUnsafeBytes(of: steeringDeg.bitPattern.littleEndian) { pb += Array($0) }
        // 7, 8, 9: blinkers & brake
        pb += encodeVarint((7 << 3) | 0) + encodeVarint(blinkerL ? 1 : 0)
        pb += encodeVarint((8 << 3) | 0) + encodeVarint(blinkerR ? 1 : 0)
        pb += encodeVarint((9 << 3) | 0) + encodeVarint(brake ? 1 : 0)
        // 10: autopilot_state
        pb += encodeVarint((10 << 3) | 0) + encodeVarint(UInt64(autopilot))
        // 11, 12: lat, lon (double64, wire type 1)
        pb += encodeVarint((11 << 3) | 1)
        withUnsafeBytes(of: lat.bitPattern.littleEndian) { pb += Array($0) }
        pb += encodeVarint((12 << 3) | 1)
        withUnsafeBytes(of: lon.bitPattern.littleEndian) { pb += Array($0) }
        // 14: linear_acceleration_mps2_x
        pb += encodeVarint((14 << 3) | 1)
        withUnsafeBytes(of: accelX.bitPattern.littleEndian) { pb += Array($0) }
        return pb
    }

    private func wrapInH264SEINAL(_ protoBytes: [UInt8]) -> Data {
        // H.264 NAL header 0x06 (SEI), payloadType 0x05, size byte, Tesla 'BBBi' (0x42,0x42,0x42,0x69), RBSP trailing 0x80
        let escaped = insertEmulationPreventionBytes(protoBytes)
        var nal: [UInt8] = [0x06, 0x05, UInt8(min(254, escaped.count + 4)), 0x42, 0x42, 0x42, 0x69]
        nal += escaped
        nal.append(0x80)
        return Data(nal)
    }

    // MARK: - Tests

    func testExtractsAndDecodesSEINALWithEmulationPreventionBytes() {
        let pb = buildSampleSEIProtobuf(
            seq: 42,
            gear: 1, // DRIVE
            speedMps: 20.0, // 72.0 km/h
            pedal: 0.35,
            steeringDeg: -18.5,
            blinkerL: true,
            blinkerR: false,
            brake: false,
            autopilot: 1, // SELF_DRIVING
            lat: 30.5,
            lon: 114.25,
            accelX: 0.8
        )
        let nal = wrapInH264SEINAL(pb)
        let extracted = DashcamSEIParser.extractSEIPayload(fromNAL: nal)
        XCTAssertNotNil(extracted)

        let frame = DashcamSEIParser.decodeProtobufFrame(extracted!, timestampSec: 1.5)
        XCTAssertNotNil(frame)
        XCTAssertEqual(frame?.frameSeqNo, 42)
        XCTAssertEqual(frame?.gear, .drive)
        XCTAssertEqual(frame?.speedKmh ?? 0, 72.0, accuracy: 0.05)
        XCTAssertEqual(frame?.acceleratorPedal ?? 0, 0.35, accuracy: 0.001)
        XCTAssertEqual(frame?.steeringAngleDeg ?? 0, -18.5, accuracy: 0.01)
        XCTAssertEqual(frame?.blinkerLeft, true)
        XCTAssertEqual(frame?.blinkerRight, false)
        XCTAssertEqual(frame?.brakeApplied, false)
        XCTAssertEqual(frame?.autopilotState, .selfDriving)
        XCTAssertEqual(frame?.latitude ?? 0, 30.5, accuracy: 0.00001)
        XCTAssertEqual(frame?.longitude ?? 0, 114.25, accuracy: 0.00001)
    }

    func testParsesSyntheticMP4FileAndNormalizesPercentagePedalAndDetectsTakeover() throws {
        // Build a valid minimal ISO-BMFF MP4 with 3 video samples @ 1.0s each (timescale 1000, delta 1000):
        // Frame 0 (t=0s): FSD active, pedal=45.0 (0..100 scale!)
        // Frame 1 (t=1s): FSD active, pedal=30.0
        // Frame 2 (t=2s): Manual takeover (autopilot=0) + hard brake (accelX = -4.2)
        func be32(_ v: UInt32) -> Data {
            var big = v.bigEndian
            return Data(bytes: &big, count: 4)
        }
        func box(_ type: String, _ payload: Data) -> Data {
            let size = UInt32(8 + payload.count)
            return be32(size) + type.data(using: .ascii)! + payload
        }
        func fullBox(_ type: String, version: UInt8 = 0, _ body: Data) -> Data {
            return box(type, Data([version, 0, 0, 0]) + body)
        }

        let nals: [Data] = [
            wrapInH264SEINAL(buildSampleSEIProtobuf(seq: 1, gear: 1, speedMps: 22.0, pedal: 45.0, steeringDeg: 4.0, autopilot: 1)),
            wrapInH264SEINAL(buildSampleSEIProtobuf(seq: 2, gear: 1, speedMps: 21.0, pedal: 30.0, steeringDeg: 12.0, autopilot: 1)),
            wrapInH264SEINAL(buildSampleSEIProtobuf(seq: 3, gear: 1, speedMps: 16.0, pedal: 0.0, steeringDeg: -22.0, brake: true, autopilot: 0, accelX: -4.2))
        ]
        // Append a dummy 2048-byte VCL slice NAL (type 1) to every sample to verify VCL skipping
        let dummyVCL = Data([0x41]) + Data(repeating: 0xAA, count: 2047)
        let samples: [Data] = nals.map { sei in
            be32(UInt32(sei.count)) + sei + be32(UInt32(dummyVCL.count)) + dummyVCL
        }

        let ftyp = box("ftyp", "isom".data(using: .ascii)! + be32(0x200) + "isommp42".data(using: .ascii)!)

        // Build stbl children (we compute stco offset after knowing moov size)
        let hdlr = fullBox("hdlr", be32(0) + "vide".data(using: .ascii)! + Data(repeating: 0, count: 12))
        let mdhd = fullBox("mdhd", be32(0) + be32(0) + be32(1000) + be32(3000) + be32(0)) // timescale=1000
        let avc1Payload = Data(repeating: 0, count: 78) + box("avcC", Data([1, 0x64, 0, 0x1F, 0xFF])) // lengthSizeMinusOne = 3 -> 4 bytes
        let stsd = fullBox("stsd", be32(1) + box("avc1", avc1Payload))
        let stts = fullBox("stts", be32(1) + be32(3) + be32(1000)) // 3 samples, delta=1000 => 0s, 1s, 2s
        let stsc = fullBox("stsc", be32(1) + be32(1) + be32(3) + be32(1)) // chunk 1 has all 3 samples
        var stszBody = be32(0) + be32(UInt32(samples.count))
        for s in samples { stszBody += be32(UInt32(s.count)) }
        let stsz = fullBox("stsz", stszBody)

        func makeMoov(chunkOffset: UInt32) -> Data {
            let stco = fullBox("stco", be32(1) + be32(chunkOffset))
            let stbl = box("stbl", stsd + stts + stsc + stsz + stco)
            let minf = box("minf", stbl)
            let mdia = box("mdia", mdhd + hdlr + minf)
            let trak = box("trak", mdia)
            return box("moov", trak)
        }

        let placeholderMoov = makeMoov(chunkOffset: 0)
        let mdatHeaderSize = 8
        let firstSampleOffset = UInt32(ftyp.count + placeholderMoov.count + mdatHeaderSize)
        let finalMoov = makeMoov(chunkOffset: firstSampleOffset)
        var mdatPayload = Data()
        for s in samples { mdatPayload += s }
        let mdat = box("mdat", mdatPayload)

        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("test_dashcam_\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: tmpURL) }
        try (ftyp + finalMoov + mdat).write(to: tmpURL)

        let parsed = try DashcamSEIParser.parseMP4(at: tmpURL)
        XCTAssertEqual(parsed.count, 3)
        XCTAssertEqual(parsed[0].timestampSec, 0.0, accuracy: 0.001)
        XCTAssertEqual(parsed[1].timestampSec, 1.0, accuracy: 0.001)
        XCTAssertEqual(parsed[2].timestampSec, 2.0, accuracy: 0.001)
        // Pedal 45.0 -> auto-normalized to 0.45
        XCTAssertEqual(parsed[0].acceleratorPedal, 0.45, accuracy: 0.001)
        XCTAssertEqual(parsed[1].acceleratorPedal, 0.30, accuracy: 0.001)
        XCTAssertEqual(parsed[2].autopilotState, .none)
        XCTAssertTrue(parsed[2].brakeApplied)

        // Detect takeover & hard brake markers
        let events = DashcamSEIParser.detectEvents(in: parsed)
        XCTAssertTrue(events.contains(where: { $0.kind == .takeover && abs($0.timestampSec - 2.0) < 0.01 }))
        XCTAssertTrue(events.contains(where: { $0.kind == .hardBrake && abs($0.timestampSec - 2.0) < 0.01 }))

        // Nearest frame binary search
        XCTAssertEqual(DashcamSEIParser.nearestFrame(in: parsed, at: 0.9)?.frameSeqNo, 2)
        XCTAssertEqual(DashcamSEIParser.nearestFrame(in: parsed, at: 12.0)?.frameSeqNo, 3)
    }

    func test3DTrajectoryRibbonProjectsSteeringCurvatureAndAutopilotState() {
        let straightFSD = DashcamSEIFrame(
            timestampSec: 0, frameSeqNo: 1, gear: .drive, speedMps: 20,
            acceleratorPedal: 0.2, steeringAngleDeg: 0, blinkerLeft: false, blinkerRight: false,
            brakeApplied: false, autopilotState: .selfDriving, latitude: 0, longitude: 0,
            headingDeg: 0, accelXMps2: 0, accelYMps2: 0, accelZMps2: 0
        )
        let straightRibbon = DashcamTrajectoryProjector.projectRibbon(for: straightFSD)
        XCTAssertTrue(straightRibbon.isAutonomous)
        XCTAssertFalse(straightRibbon.isBraking)
        // Must start strictly flush at yNorm = 1.0 (very bottom of video frame, zero blank gap!)
        XCTAssertEqual(straightRibbon.centerLine.first?.yNorm ?? 0, 1.0, accuracy: 0.0001)
        XCTAssertEqual(straightRibbon.leftEdge.first?.yNorm ?? 0, 1.0, accuracy: 0.0001)
        XCTAssertEqual(straightRibbon.rightEdge.first?.yNorm ?? 0, 1.0, accuracy: 0.0001)
        XCTAssertEqual(straightRibbon.centerLine.last?.xNorm ?? 0, 0.5, accuracy: 0.001)

        var rightTurn = straightFSD
        rightTurn.steeringAngleDeg = 35.0
        let rightRibbon = DashcamTrajectoryProjector.projectRibbon(for: rightTurn)
        XCTAssertGreaterThan(rightRibbon.centerLine.last?.xNorm ?? 0.5, 0.52)

        var leftTurnManualBrake = straightFSD
        leftTurnManualBrake.steeringAngleDeg = -35.0
        leftTurnManualBrake.autopilotState = .none
        leftTurnManualBrake.brakeApplied = true
        let leftRibbon = DashcamTrajectoryProjector.projectRibbon(for: leftTurnManualBrake)
        XCTAssertLessThan(leftRibbon.centerLine.last?.xNorm ?? 0.5, 0.48)
        XCTAssertFalse(leftRibbon.isAutonomous)
        XCTAssertTrue(leftRibbon.isBraking)
        var sharpLeft = straightFSD
        sharpLeft.steeringAngleDeg = -160.0
        let sharpRibbon = DashcamTrajectoryProjector.projectRibbon(for: sharpLeft)
        // Verify start width matches 38.0% physical 1.92m vehicle body width invariant on sharp turns (never narrows at start!)
        // and follows true 3D road perspective (start width > far width, far width >= 16% so it never pinches into a sharp cone)
        let straightStartW = straightRibbon.rightEdge.first!.xNorm - straightRibbon.leftEdge.first!.xNorm
        let straightEndW = straightRibbon.rightEdge.last!.xNorm - straightRibbon.leftEdge.last!.xNorm
        let sharpStartW = sharpRibbon.rightEdge.first!.xNorm - sharpRibbon.leftEdge.first!.xNorm
        let sharpEndOrthogonalW = hypot(
            sharpRibbon.rightEdge.last!.xNorm - sharpRibbon.leftEdge.last!.xNorm,
            sharpRibbon.rightEdge.last!.yNorm - sharpRibbon.leftEdge.last!.yNorm
        )
        XCTAssertEqual(straightStartW, 0.396, accuracy: 0.002)
        XCTAssertEqual(sharpStartW, straightStartW, accuracy: 0.001)
        XCTAssertGreaterThan(straightStartW, straightEndW)
        XCTAssertGreaterThan(sharpStartW, sharpEndOrthogonalW)
        XCTAssertGreaterThan(straightEndW, 0.16)
        XCTAssertGreaterThan(sharpEndOrthogonalW, 0.18)
        XCTAssertEqual(straightRibbon.chevronMode, .none)

        // Verify large-angle intersection / full-lock turn curves naturally (noticeably more than 35°, yet strictly bounded < 0.22 so it never over-hooks off the road!)
        var bigIntersectionTurn = straightFSD
        bigIntersectionTurn.steeringAngleDeg = 320.0
        let bigTurnRibbon = DashcamTrajectoryProjector.projectRibbon(for: bigIntersectionTurn)
        let gentleDeflection = (rightRibbon.centerLine.last?.xNorm ?? 0.5) - 0.5
        let bigDeflection = (bigTurnRibbon.centerLine.last?.xNorm ?? 0.5) - 0.5
        XCTAssertGreaterThan(bigDeflection, 0.14)
        XCTAssertLessThan(bigDeflection, 0.22)
        XCTAssertGreaterThan(bigDeflection, gentleDeflection * 3.5)

        // Verify deceleration inverted triangle / chevron mode (▼)
        var decelFrame = straightFSD
        decelFrame.accelXMps2 = -2.2
        let decelRibbon = DashcamTrajectoryProjector.projectRibbon(for: decelFrame)
        XCTAssertEqual(decelRibbon.chevronMode, .decelerating)
        XCTAssertGreaterThan(decelRibbon.chevronIntensity, 0.65)

        // Verify acceleration upright triangle / chevron mode (▲)
        var accelFrame = straightFSD
        accelFrame.accelXMps2 = 1.8
        accelFrame.acceleratorPedal = 0.45
        let accelRibbon = DashcamTrajectoryProjector.projectRibbon(for: accelFrame)
        XCTAssertEqual(accelRibbon.chevronMode, .accelerating)
        XCTAssertGreaterThan(accelRibbon.chevronIntensity, 0.60)
    }

    func testGroupsTeslaCamUSBDirectoryClipsByTimestampPrefix() {
        let urls = [
            URL(fileURLWithPath: "/Volumes/TESLACAM/SavedClips/2026-12-11_15-30-12-front.mp4"),
            URL(fileURLWithPath: "/Volumes/TESLACAM/SavedClips/2026-12-11_15-30-12-left_repeater.mp4"),
            URL(fileURLWithPath: "/Volumes/TESLACAM/SavedClips/2026-12-11_15-30-12-right_repeater.mp4"),
            URL(fileURLWithPath: "/Volumes/TESLACAM/SavedClips/2026-12-11_15-29-12-front.mp4")
        ]
        let groups = DashcamSEIParser.groupDirectoryClips(urls: urls)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].id, "2026-12-11_15-30-12")
        XCTAssertEqual(groups[0].cameraURLs.count, 3)
        XCTAssertNotNil(groups[0].cameraURLs[.front])
        XCTAssertNotNil(groups[0].cameraURLs[.leftRepeater])
    }

    func testProto3OmittedParkGearDefaultsToParkAndSurvives64BitHighVarint() {
        // Build Protobuf omitting field 2 (GEAR_PARK = 0 in proto3) + negative varint (-1 = 10-byte 0xFF..0x01) on field 10
        var pb: [UInt8] = []
        pb += encodeVarint((1 << 3) | 0) + encodeVarint(1) // version = 1 (field 2 omitted -> must be .park!)
        pb += encodeVarint((3 << 3) | 0) + encodeVarint(99)
        // Field 10 with 64-bit all-ones varint (UInt64.max, negative int32 in proto wire format)
        pb += encodeVarint((10 << 3) | 0) + [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01]

        let decoded = DashcamSEIParser.decodeProtobufFrame(Data(pb), timestampSec: 0.5)
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.gear, .park)
        XCTAssertEqual(decoded?.autopilotState, DashcamAutopilotState.none)
    }

    func testHEVCTrackSkips0x26IDRSliceWithFakeBBBiAndAppliesCTTSAndDebouncesTakeover() throws {
        func be32(_ v: UInt32) -> Data {
            var big = v.bigEndian
            return Data(bytes: &big, count: 4)
        }
        func beSigned32(_ v: Int32) -> Data {
            be32(UInt32(bitPattern: v))
        }
        func box(_ type: String, _ payload: Data) -> Data {
            be32(UInt32(8 + payload.count)) + type.data(using: .ascii)! + payload
        }
        func fullBox(_ type: String, version: UInt8 = 0, _ body: Data) -> Data {
            box(type, Data([version, 0, 0, 0]) + body)
        }
        func wrapInHEVCSEINAL(_ protoBytes: [UInt8]) -> Data {
            // HEVC Prefix SEI: nal_unit_type = 39 -> byte0 = (39 << 1) = 0x4E, byte1 = 0x01
            let escaped = insertEmulationPreventionBytes(protoBytes)
            var nal: [UInt8] = [0x4E, 0x01, 0x05, UInt8(min(254, escaped.count + 4)), 0x42, 0x42, 0x42, 0x69]
            nal += escaped
            nal.append(0x80)
            return Data(nal)
        }

        // Fake HEVC IDR_W_RADL slice (type 19 -> firstByte = 0x26, where 0x26 & 0x1F == 6!) containing bogus 'BBBi' with speed=99 m/s!
        let bogusPB = buildSampleSEIProtobuf(seq: 999, gear: 1, speedMps: 99.0, pedal: 0.5, steeringDeg: 0, autopilot: 1)
        let fakeHEVCIDR = Data([0x26, 0x01, 0x05, 0x20, 0x42, 0x42, 0x42, 0x69]) + Data(bogusPB) + Data([0x80])

        // 4 samples in decode order with ctts version 1 reordering:
        // Sample 0: DTS=0, CTS=0    => PTS=0.0s (seq 10, FSD)
        // Sample 1: DTS=1000, CTS=1000 => PTS=2.0s (seq 12, FSD -> Manual takeover #2 within 1s of PTS=1.0s => must debounce!)
        // Sample 2: DTS=2000, CTS=-1000 => PTS=1.0s (seq 11, Manual takeover #1)
        // Sample 3: DTS=3000, CTS=-1500 => PTS=1.5s (seq 115, FSD brief re-engage)
        let realSEIs: [Data] = [
            wrapInHEVCSEINAL(buildSampleSEIProtobuf(seq: 10, gear: 1, speedMps: 20.0, pedal: 0.4, steeringDeg: 0, autopilot: 1)),
            wrapInHEVCSEINAL(buildSampleSEIProtobuf(seq: 12, gear: 1, speedMps: 18.0, pedal: 0.2, steeringDeg: 5, autopilot: 0)),
            wrapInHEVCSEINAL(buildSampleSEIProtobuf(seq: 11, gear: 1, speedMps: 19.0, pedal: 0.0, steeringDeg: -4, autopilot: 0)),
            wrapInHEVCSEINAL(buildSampleSEIProtobuf(seq: 115, gear: 1, speedMps: 18.5, pedal: 0.3, steeringDeg: 2, autopilot: 1))
        ]

        // Put fakeHEVCIDR BEFORE realSEI in every sample! If parser doesn't distinguish HEVC vs H.264, it will decode speed=99 m/s!
        let samples: [Data] = realSEIs.map { sei in
            be32(UInt32(fakeHEVCIDR.count)) + fakeHEVCIDR + be32(UInt32(sei.count)) + sei
        }

        let ftyp = box("ftyp", "isom".data(using: .ascii)! + be32(0x200) + "isomhvc1".data(using: .ascii)!)
        let hdlr = fullBox("hdlr", be32(0) + "vide".data(using: .ascii)! + Data(repeating: 0, count: 12))
        let mdhd = fullBox("mdhd", be32(0) + be32(0) + be32(1000) + be32(4000) + be32(0))
        var hvcCPayload = Data(repeating: 0, count: 22)
        hvcCPayload[21] = 0xFF // 4-byte NAL length
        let hvc1Payload = Data(repeating: 0, count: 78) + box("hvcC", hvcCPayload)
        let stsd = fullBox("stsd", be32(1) + box("hvc1", hvc1Payload))
        let stts = fullBox("stts", be32(1) + be32(4) + be32(1000))
        // ctts version 1: 4 entries: 0, +1000, -1000, -1500
        var cttsBody = be32(4)
        for offsetVal: Int32 in [0, 1000, -1000, -1500] {
            cttsBody.append(be32(1))
            cttsBody.append(beSigned32(offsetVal))
        }
        let ctts = fullBox("ctts", version: 1, cttsBody)
        let stsc = fullBox("stsc", be32(1) + be32(1) + be32(4) + be32(1))
        var stszBody = be32(0) + be32(UInt32(samples.count))
        for s in samples { stszBody += be32(UInt32(s.count)) }
        let stsz = fullBox("stsz", stszBody)

        func makeMoov(chunkOffset: UInt32) -> Data {
            let stco = fullBox("stco", be32(1) + be32(chunkOffset))
            let stbl = box("stbl", stsd + stts + ctts + stsc + stsz + stco)
            return box("moov", box("trak", box("mdia", mdhd + hdlr + box("minf", stbl))))
        }

        let placeholder = makeMoov(chunkOffset: 0)
        let firstOffset = UInt32(ftyp.count + placeholder.count + 8)
        let moov = makeMoov(chunkOffset: firstOffset)
        var mdatBody = Data()
        for s in samples { mdatBody += s }
        let mp4 = ftyp + moov + box("mdat", mdatBody)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hevc_ctts_\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try mp4.write(to: url)

        let frames = try DashcamSEIParser.parseMP4(at: url)
        XCTAssertEqual(frames.count, 4)
        // Must be sorted by PTS = [0.0, 1.0, 1.5, 2.0] and must NOT have speed 99 m/s from fake 0x26 IDR!
        XCTAssertEqual(frames.map(\.frameSeqNo), [10, 11, 115, 12])
        XCTAssertEqual(frames[0].speedMps, 20.0, accuracy: 0.01)
        // Pedal 0.4 must stay 0.4 (not divided by 100!)
        XCTAssertEqual(frames[0].acceleratorPedal, 0.4, accuracy: 0.001)

        // Rapid oscillations at PTS 1.0s and PTS 2.0s (< 3.0s apart) must debounce to exactly 1 takeover marker!
        let events = DashcamSEIParser.detectEvents(in: frames)
        let takeovers = events.filter { $0.kind == .takeover }
        XCTAssertEqual(takeovers.count, 1)
        XCTAssertEqual(takeovers[0].timestampSec, 1.0, accuracy: 0.01)
    }

    func testOutsideBottomCanvasLayoutExtendsBelowVideoWithEvenDimensions() {
        let outside = DashcamCanvasLayout.compute(videoWidth: 1448, videoHeight: 938, position: .outsideBottom)
        XCTAssertTrue(DashcamStatusBarPosition.outsideBottom.isOutsideVideo)
        XCTAssertEqual(outside.videoWidth, 1448)
        XCTAssertEqual(outside.videoHeight, 938)
        XCTAssertGreaterThan(outside.footerHeight, 80)
        XCTAssertEqual(outside.footerHeight % 2, 0)
        XCTAssertEqual(outside.canvasHeight, 938 + outside.footerHeight)
        XCTAssertEqual(outside.canvasHeight % 2, 0)

        let inside = DashcamCanvasLayout.compute(videoWidth: 1448, videoHeight: 938, position: .bottomCenter)
        XCTAssertFalse(DashcamStatusBarPosition.bottomCenter.isOutsideVideo)
        XCTAssertEqual(inside.footerHeight, 0)
        XCTAssertEqual(inside.canvasHeight, 938)
    }

    func testTimeSeriesSamplerSlicesTrimWindowAndTracksPlayheadAndMetrics() {
        let demo = DashcamSEIParser.demoFrames(durationSec: 36.0)
        // Trim around the 20.5s takeover: [12.0s ... 27.0s], playhead at 19.5s (halfway => progress = 0.5)
        let speedSeries = DashcamTimeSeriesSampler.sample(
            frames: demo,
            trimStart: 12.0,
            trimEnd: 27.0,
            currentTime: 19.5,
            metric: .speed,
            maxPoints: 60
        )
        XCTAssertFalse(speedSeries.points.isEmpty)
        XCTAssertLessThanOrEqual(speedSeries.points.count, 60)
        XCTAssertEqual(speedSeries.playheadXNorm, 0.5, accuracy: 0.01)
        // Contains both autonomous (before 20.5s) and manual (after 20.5s) points
        XCTAssertTrue(speedSeries.points.contains(where: { $0.isAutonomous }))
        XCTAssertTrue(speedSeries.points.contains(where: { !$0.isAutonomous }))
        XCTAssertTrue(speedSeries.currentValueText.contains("km/h"))
        XCTAssertNil(speedSeries.zeroLineYNorm)

        let gSeries = DashcamTimeSeriesSampler.sample(
            frames: demo,
            trimStart: 12.0,
            trimEnd: 27.0,
            currentTime: 19.5,
            metric: .gForce,
            maxPoints: 60
        )
        XCTAssertNotNil(gSeries.zeroLineYNorm)
        XCTAssertTrue(gSeries.currentValueText.contains("G"))
    }

    func testMultiCamLayoutPresetsProvideSlotLabelsRectsAndSmartCameraDefaults() {
        let available: [DashcamCameraAngle] = [.front, .back, .leftRepeater, .rightRepeater, .leftPillar, .rightPillar]

        // 1. Top-Main + Bottom-Pair (3 slots, 2/3 top + 1/3 bottom pair => preserves 100% uncropped camera aspect a / 1.5)
        let triSlots = DashcamMultiCamLayout.topMainBottomPair.slots
        XCTAssertEqual(triSlots.count, 3)
        XCTAssertEqual(triSlots.map(\.positionTitle), ["上方主画面", "左下分屏", "右下分屏"])
        let triAssign = DashcamMultiCamLayout.topMainBottomPair.defaultAssignments(availableAngles: available)
        XCTAssertEqual(triAssign, [.front, .leftRepeater, .rightRepeater])
        let triAspect = DashcamMultiCamLayout.topMainBottomPair.stageAspectRatio(singleCameraAspect: 1.5)
        XCTAssertEqual(triAspect, 1.0, accuracy: 0.01)
        XCTAssertEqual(DashcamMultiCamLayout.splitTopBottom.stageAspectRatio(singleCameraAspect: 1.54), 0.77, accuracy: 0.01)

        // 2. Quad Grid (4 slots, 2x2 => preserves singleCameraAspect)
        let quadSlots = DashcamMultiCamLayout.quadGrid.slots
        XCTAssertEqual(quadSlots.count, 4)
        XCTAssertEqual(quadSlots.map(\.positionTitle), ["左上画面", "右上画面", "左下画面", "右下画面"])
        let quadAssign = DashcamMultiCamLayout.quadGrid.defaultAssignments(availableAngles: available)
        XCTAssertEqual(quadAssign, [.front, .back, .leftRepeater, .rightRepeater])
        XCTAssertEqual(DashcamMultiCamLayout.quadGrid.stageAspectRatio(singleCameraAspect: 1.54), 1.54, accuracy: 0.001)
    }

    func testBottomDockedMultiMetricCanvasLayoutAndCSVSelection() {
        let parsed = DashcamChartMetric.parseCSV("speed,gForce,throttle")
        XCTAssertEqual(parsed, [.gForce, .speed, .throttle])
        XCTAssertEqual(DashcamChartMetric.encodeCSV(parsed), "gForce,speed,throttle")
        XCTAssertEqual(DashcamGear.drivingStripOrder, [.drive, .reverse])

        // Single cam (1080 x 700 uncropped 1448:938) + 2 stacked lanes -> videoHeight stays 700 uncropped, chart expands so total canvas is 1080 x 1920 (9:16)!
        let stackedGeo = DashcamCanvasLayout.compute(
            videoWidth: 1080,
            videoHeight: 700,
            position: .outsideBottom,
            bottomChartLaneCount: 2,
            bottomChartMode: .stackedLanes,
            layout: .single
        )
        XCTAssertEqual(stackedGeo.videoWidth, 1080)
        XCTAssertEqual(stackedGeo.videoHeight, 700) // Uncropped original video height preserved!
        XCTAssertGreaterThan(stackedGeo.statusBarHeight, 80)
        XCTAssertGreaterThan(stackedGeo.bottomChartHeight, 800)
        XCTAssertEqual(stackedGeo.statusBarHeight % 2, 0)
        XCTAssertEqual(stackedGeo.bottomChartHeight % 2, 0)
        XCTAssertEqual(stackedGeo.canvasHeight, 1920)
        XCTAssertEqual(Double(stackedGeo.canvasWidth) / Double(stackedGeo.canvasHeight), 9.0 / 16.0, accuracy: 0.005)

        // Vertical split layout (上下双分屏 1080 x 1400 uncropped!) + 2 bottom charts -> videoHeight stays 1400 uncropped, chart fills remaining height to 1080 x 1920 (9:16)!
        let verticalSplitGeo = DashcamCanvasLayout.compute(
            videoWidth: 1080,
            videoHeight: 1400,
            position: .outsideBottom,
            bottomChartLaneCount: 2,
            bottomChartMode: .stackedLanes,
            layout: .splitTopBottom
        )
        XCTAssertEqual(verticalSplitGeo.canvasWidth, 1080)
        XCTAssertEqual(verticalSplitGeo.videoHeight, 1400) // Both top & bottom 1080x700 cameras 100% uncropped!
        XCTAssertEqual(verticalSplitGeo.canvasHeight, 1920)
        XCTAssertEqual(Double(verticalSplitGeo.canvasWidth) / Double(verticalSplitGeo.canvasHeight), 9.0 / 16.0, accuracy: 0.005)

        // Single cam (1080 x 700) + overlaid single bottom chart (1 effective lane) -> clean 3:4 (1080 x 1440) mobile portrait with uncropped video!
        let overlaidGeo = DashcamCanvasLayout.compute(
            videoWidth: 1080,
            videoHeight: 700,
            position: .outsideBottom,
            bottomChartLaneCount: 2,
            bottomChartMode: .overlaidSingle,
            layout: .single
        )
        XCTAssertEqual(overlaidGeo.videoHeight, 700)
        XCTAssertEqual(overlaidGeo.canvasHeight, 1440)
        XCTAssertLessThan(overlaidGeo.bottomChartHeight, stackedGeo.bottomChartHeight)
        XCTAssertEqual(overlaidGeo.bottomChartHeight % 2, 0)

        let demo = DashcamSEIParser.demoFrames(durationSec: 36.0)
        let slices = DashcamTimeSeriesSampler.sampleMultiple(
            frames: demo,
            trimStart: 10.0,
            trimEnd: 28.0,
            currentTime: 16.0,
            metrics: [.gForce, .speed, .throttle]
        )
        XCTAssertEqual(slices.count, 3)
        XCTAssertEqual(slices[0].metric, .gForce)
        XCTAssertEqual(slices[1].metric, .speed)
        XCTAssertEqual(slices[2].metric, .throttle)
        XCTAssertFalse(slices[2].points.isEmpty)

        // Verify export format spec defaults & summary badges
        let defaultSpec = DashcamExportFormatSpec()
        XCTAssertEqual(defaultSpec.container, .mp4)
        XCTAssertEqual(defaultSpec.codec, .h264)
        XCTAssertEqual(defaultSpec.resolution, .hd1080p)
        XCTAssertEqual(defaultSpec.summaryBadge, "MP4 · H.264 · 1080P")

        let hevc2kSpec = DashcamExportFormatSpec(container: .mov, codec: .hevc, resolution: .qhd2k)
        XCTAssertEqual(hevc2kSpec.summaryBadge, "MOV · HEVC · 2K")
        XCTAssertEqual(hevc2kSpec.resolution.maxPixelEdge, 2560.0, accuracy: 0.1)
    }

    func testTeslaCamUSBScannerClassifiesSavedSentryRecentAndSeparatesMultipleEvents() {
        let urls: [URL] = [
            // macOS AppleDouble junk file (must be ignored!)
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/SavedClips/2026-12-12_10-05-30/._2026-12-12_10-04-00-front.mp4"),

            // Saved Event #1 (2 segments x 4 cameras, trigger at 10:05:25 => 2nd segment 10-05-00 is trigger segment!)
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/SavedClips/2026-12-12_10-05-30/2026-12-12_10-04-00-front.mp4"),
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/SavedClips/2026-12-12_10-05-30/2026-12-12_10-04-00-back.mp4"),
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/SavedClips/2026-12-12_10-05-30/2026-12-12_10-05-00-front.MP4"),
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/SavedClips/2026-12-12_10-05-30/2026-12-12_10-05-00-back.MP4"),
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/SavedClips/2026-12-12_10-05-30/2026-12-12_10-05-00-left_repeater.MP4"),
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/SavedClips/2026-12-12_10-05-30/2026-12-12_10-05-00-right_repeater.MP4"),

            // Saved Event #2 (separate independent saved event earlier in the morning!)
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/SavedClips/2026-12-12_08-20-10/2026-12-12_08-19-50-front.mp4"),
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/SavedClips/2026-12-12_08-20-10/2026-12-12_08-19-50-left_pillar.mp4"),
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/SavedClips/2026-12-12_08-20-10/2026-12-12_08-19-50-right_pillar.mp4"),

            // Sentry Event #1
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/SentryClips/2026-12-11_22-15-08/2026-12-11_22-14-05-front.mp4"),
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/SentryClips/2026-12-11_22-15-08/2026-12-11_22-15-05-front.mp4"),
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/SentryClips/2026-12-11_22-15-08/2026-12-11_22-15-05-back.mp4"),

            // RecentClips: Session A (14:00 & 14:01 consecutive) + 2-hour parking gap + Session B (16:30) => must split into 2 separate Recent events!
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/RecentClips/2026-12-12_14-00-00-front.mp4"),
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/RecentClips/2026-12-12_14-00-00-back.mp4"),
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/RecentClips/2026-12-12_14-01-00-front.mp4"),
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/RecentClips/2026-12-12_16-30-00-front.mp4"),
            URL(fileURLWithPath: "/Volumes/TESLA/TeslaCam/RecentClips/2026-12-12_16-30-00-left_repeater.mp4")
        ]

        let saved1JSON = """
        {"timestamp":"2026-12-12T10:05:25","city":"武汉市","street":"晴川大道","reason":"user_interaction_honk"}
        """.data(using: .utf8)!
        let sentry1JSON = """
        {"timestamp":"2026-12-11T22:15:08","city":"武汉市","reason":"sentry_aware_object_detection"}
        """.data(using: .utf8)!

        let events = DashcamSEIParser.scanTeslaCamUSB(
            urls: urls,
            eventJSONByFolder: [
                "/Volumes/TESLA/TeslaCam/SavedClips/2026-12-12_10-05-30": saved1JSON,
                "/Volumes/TESLA/TeslaCam/SentryClips/2026-12-11_22-15-08": sentry1JSON
            ]
        )

        // Expect 5 separated events total: 2 Saved + 1 Sentry + 2 Recent sessions!
        XCTAssertEqual(events.count, 5)
        XCTAssertEqual(events.filter { $0.category == .saved }.count, 2)
        XCTAssertEqual(events.filter { $0.category == .sentry }.count, 1)
        XCTAssertEqual(events.filter { $0.category == .recent }.count, 2)

        // Newest overall is Recent Session B (16:30)
        XCTAssertEqual(events.first?.category, .recent)
        XCTAssertEqual(events.first?.segments.count, 1)
        XCTAssertEqual(events.first?.maxCameraCount, 2)

        // Saved Event #1 has 2 segments, max 4 cameras, honk metadata & auto-pinpoints 10-05-00 trigger segment!
        let saved1 = events.first(where: { $0.id == "saved::2026-12-12_10-05-30" })
        XCTAssertNotNil(saved1)
        XCTAssertEqual(saved1?.segments.count, 2)
        XCTAssertEqual(saved1?.maxCameraCount, 4)
        XCTAssertTrue(saved1?.subtitle.contains("鸣笛触发保存") == true)
        XCTAssertTrue(saved1?.subtitle.contains("武汉市") == true)
        XCTAssertEqual(saved1?.defaultSegment?.timestampKey, "2026-12-12_10-05-00")

        // Sentry Event #1 pinpoints 22-15-05 trigger segment
        let sentry1 = events.first(where: { $0.id == "sentry::2026-12-11_22-15-08" })
        XCTAssertEqual(sentry1?.defaultSegment?.timestampKey, "2026-12-11_22-15-05")
        XCTAssertTrue(sentry1?.subtitle.contains("哨兵移动目标") == true)
    }

    func testProportionalChevronOpacityScalesSmoothlyWithAccelDecelDegree() {
        func makeFrame(speedMps: Double = 14.0, accel: Double, brake: Bool = false, pedal: Double = 0.0) -> DashcamSEIFrame {
            DashcamSEIFrame(
                timestampSec: 1.0, frameSeqNo: 1, gear: .drive, speedMps: speedMps,
                acceleratorPedal: pedal, steeringAngleDeg: 0, blinkerLeft: false, blinkerRight: false,
                brakeApplied: brake, autopilotState: .selfDriving, latitude: 0, longitude: 0,
                headingDeg: 0, accelXMps2: accel, accelYMps2: 0, accelZMps2: 0,
                longitudinalMotionMps2: accel
            )
        }

        // 1. Gentle vs medium vs hard deceleration must scale monotonically from translucent (~10%) up to full (100%)
        let gentleRegen = DashcamTrajectoryProjector.resolveChevronState(for: makeFrame(accel: -0.40))
        let mediumBrake = DashcamTrajectoryProjector.resolveChevronState(for: makeFrame(accel: -1.50))
        let strongBrake = DashcamTrajectoryProjector.resolveChevronState(for: makeFrame(accel: -2.70))
        let emergencyBrake = DashcamTrajectoryProjector.resolveChevronState(for: makeFrame(accel: -3.60))

        XCTAssertEqual(gentleRegen.mode, .decelerating)
        XCTAssertLessThan(gentleRegen.intensity, 0.22)
        XCTAssertGreaterThan(mediumBrake.intensity, gentleRegen.intensity + 0.20)
        XCTAssertGreaterThan(strongBrake.intensity, mediumBrake.intensity + 0.20)
        XCTAssertEqual(emergencyBrake.intensity, 1.0, accuracy: 0.001)

        // Feather-light brake pedal without strong G-force stays delicate (< 0.20) instead of jumping to high opacity
        let featherPedal = DashcamTrajectoryProjector.resolveChevronState(for: makeFrame(accel: -0.10, brake: true))
        XCTAssertEqual(featherPedal.mode, .decelerating)
        XCTAssertLessThan(featherPedal.intensity, 0.20)

        // 2. Gentle vs medium vs brisk acceleration scales monotonically
        let gentleAccel = DashcamTrajectoryProjector.resolveChevronState(for: makeFrame(accel: 0.38))
        let mediumAccel = DashcamTrajectoryProjector.resolveChevronState(for: makeFrame(accel: 1.45))
        let briskAccel = DashcamTrajectoryProjector.resolveChevronState(for: makeFrame(accel: 3.10))

        XCTAssertEqual(gentleAccel.mode, .accelerating)
        XCTAssertLessThan(gentleAccel.intensity, 0.22)
        XCTAssertGreaterThan(mediumAccel.intensity, gentleAccel.intensity + 0.22)
        XCTAssertEqual(briskAccel.intensity, 1.0, accuracy: 0.001)
    }

    func testReverseGearRoutesTrajectoryToRearCameraAndFlipsOpticalCurveAndNegativeSpeed() {
        // 1. Negative speedMps in R gear reports positive km/h speed
        let revFrameLeftWheel = DashcamSEIFrame(
            timestampSec: 2.0, frameSeqNo: 10, gear: .reverse, speedMps: -1.25,
            acceleratorPedal: 0.1, steeringAngleDeg: -180.0, blinkerLeft: false, blinkerRight: false,
            brakeApplied: false, autopilotState: .selfDriving, latitude: 0, longitude: 0,
            headingDeg: 0, accelXMps2: 0, accelYMps2: 0, accelZMps2: 0
        )
        XCTAssertEqual(revFrameLeftWheel.speedKmh, 4.5, accuracy: 0.01)

        // In un-mirrored rear trunk camera (back.mp4), turning steering wheel left (<0) swings rear bumper toward driver's left = right side (+X > 0.5) of rear image
        let revRibbon = DashcamTrajectoryProjector.projectRibbon(for: revFrameLeftWheel)
        XCTAssertGreaterThan(revRibbon.centerLine.last?.xNorm ?? 0.5, 0.54)

        // 2. Slot target routing across layouts in D vs R gear
        // Single front-only layout: D -> slot 0, R -> nil (never draws forward ribbon on front windshield while reversing!)
        let singleSlots = DashcamMultiCamLayout.single.slots
        XCTAssertEqual(DashcamTrajectoryTargetResolver.targetSlotIndex(gear: .drive, slots: singleSlots, slotAngles: [.front]), 0)
        XCTAssertNil(DashcamTrajectoryTargetResolver.targetSlotIndex(gear: .reverse, slots: singleSlots, slotAngles: [.front]))
        XCTAssertEqual(DashcamTrajectoryTargetResolver.targetSlotIndex(gear: .reverse, slots: singleSlots, slotAngles: [.back]), 0)

        // PiP Top-Right (slot 0 = front base, slot 1 = back PiP): D -> slot 0 (front), R -> slot 1 (rear PiP!)
        let pipSlots = DashcamMultiCamLayout.pipTopRight.slots
        XCTAssertEqual(DashcamTrajectoryTargetResolver.targetSlotIndex(gear: .drive, slots: pipSlots, slotAngles: [.front, .back]), 0)
        XCTAssertEqual(DashcamTrajectoryTargetResolver.targetSlotIndex(gear: .reverse, slots: pipSlots, slotAngles: [.front, .back]), 1)

        // Quad 2x2 Grid (slot 0 = front, slot 1 = back, slot 2 = left, slot 3 = right): D -> slot 0, R -> slot 1
        let quadSlots = DashcamMultiCamLayout.quadGrid.slots
        let quadAngles: [DashcamCameraAngle] = [.front, .back, .leftRepeater, .rightRepeater]
        XCTAssertEqual(DashcamTrajectoryTargetResolver.targetSlotIndex(gear: .drive, slots: quadSlots, slotAngles: quadAngles), 0)
        XCTAssertEqual(DashcamTrajectoryTargetResolver.targetSlotIndex(gear: .reverse, slots: quadSlots, slotAngles: quadAngles), 1)
    }

    func testHW4CameraFrameIMULongitudinalAxisAutoCalibrationIgnoresLateralTurnG() {
        // Simulate 36 frames (1.0s..2.0s) of real Tesla HW4 camera IMU where field 14 (accelX) is pure lateral cornering G (+3.0 m/s²)
        // while vehicle is decelerating from 15 m/s -> 12 m/s (dv/dt = -2.0 m/s²) and field 15 (accelY) = +2.0 m/s² (-longitudinal)!
        var hw4Frames: [DashcamSEIFrame] = []
        for i in 0..<36 {
            let t = Double(i) / 36.0
            let v = 15.0 - 2.2 * t
            hw4Frames.append(
                DashcamSEIFrame(
                    timestampSec: t, frameSeqNo: UInt64(i), gear: .drive, speedMps: v,
                    acceleratorPedal: 0, steeringAngleDeg: 95.0, blinkerLeft: false, blinkerRight: false,
                    brakeApplied: false, autopilotState: .selfDriving, latitude: 0, longitude: 0,
                    headingDeg: 0,
                    accelXMps2: 3.10, // Lateral right-turn G on HW4 field 14!
                    accelYMps2: 2.20, // Inverted longitudinal braking G on HW4 field 15!
                    accelZMps2: 0.1
                )
            )
        }
        DashcamSEIParser.populateSmoothedLongitudinalMotion(&hw4Frames)
        let midFrame = hw4Frames[24]
        XCTAssertLessThan(midFrame.longitudinalMotionMps2 ?? 0, -1.5)
        let chev = DashcamTrajectoryProjector.resolveChevronState(for: midFrame)
        XCTAssertEqual(chev.mode, .decelerating)
    }

    func testMultiSegmentTimelineStitchingLiveRecordingTimestampAndIntegratedFooterLayout() {
        let tz = TimeZone(secondsFromGMT: 8 * 3600)!
        let d1 = TeslaFirmwareFSDMapper.parseDashcamTimestamp("2026-12-12_20-50-34", timeZone: tz)
        let d2 = TeslaFirmwareFSDMapper.parseDashcamTimestamp("2026-12-12_20-51-34", timeZone: tz)
        XCTAssertNotNil(d1)
        XCTAssertNotNil(d2)

        let f1 = [
            DashcamSEIFrame(timestampSec: 0.0, frameSeqNo: 1, gear: .drive, speedMps: 10, acceleratorPedal: 0.2, steeringAngleDeg: 0, blinkerLeft: false, blinkerRight: false, brakeApplied: false, autopilotState: .selfDriving, latitude: 0, longitude: 0, headingDeg: 0, accelXMps2: 0, accelYMps2: 0, accelZMps2: 0),
            DashcamSEIFrame(timestampSec: 59.5, frameSeqNo: 2, gear: .drive, speedMps: 11, acceleratorPedal: 0.2, steeringAngleDeg: 0, blinkerLeft: false, blinkerRight: false, brakeApplied: false, autopilotState: .selfDriving, latitude: 0, longitude: 0, headingDeg: 0, accelXMps2: 0, accelYMps2: 0, accelZMps2: 0)
        ]
        let f2 = [
            DashcamSEIFrame(timestampSec: 0.0, frameSeqNo: 3, gear: .drive, speedMps: 11, acceleratorPedal: 0.2, steeringAngleDeg: 0, blinkerLeft: false, blinkerRight: false, brakeApplied: false, autopilotState: .selfDriving, latitude: 0, longitude: 0, headingDeg: 0, accelXMps2: 0, accelYMps2: 0, accelZMps2: 0),
            DashcamSEIFrame(timestampSec: 9.3, frameSeqNo: 4, gear: .drive, speedMps: 9, acceleratorPedal: 0.0, steeringAngleDeg: 18, blinkerLeft: false, blinkerRight: false, brakeApplied: true, autopilotState: .none, latitude: 0, longitude: 0, headingDeg: 0, accelXMps2: -2.0, accelYMps2: 0, accelZMps2: 0)
        ]

        let stitched = DashcamSEIParser.stitchSegmentSEI(segments: [
            (segmentID: "seg1", durationSec: 60.0, clipStartDate: d1, frames: f1),
            (segmentID: "seg2", durationSec: 60.0, clipStartDate: d2, frames: f2)
        ])

        XCTAssertEqual(stitched.totalDurationSec, 120.0, accuracy: 0.01)
        XCTAssertEqual(stitched.timelines.count, 2)
        XCTAssertEqual(stitched.combinedFrames.count, 4)
        // Takeover in 2nd segment (local 9.3s) is shifted seamlessly to 69.3s on the unified timeline!
        let markers = DashcamSEIParser.detectEvents(in: stitched.combinedFrames)
        XCTAssertEqual(markers.first(where: { $0.kind == .takeover })?.timestampSec ?? 0, 69.3, accuracy: 0.01)

        // Live ticking recording clock across Minute 1 -> Minute 2 seam
        let clockAt15s = DashcamSEIParser.resolveLiveRecordingDate(at: 15.0, timelines: stitched.timelines)
        let clockAt69s = DashcamSEIParser.resolveLiveRecordingDate(at: 69.0, timelines: stitched.timelines)
        XCTAssertEqual(TeslaFirmwareFSDMapper.formatRecordingTimestamp(clockAt15s!, timeZone: tz), "2026-12-12 20:50:49")
        XCTAssertEqual(TeslaFirmwareFSDMapper.formatRecordingTimestamp(clockAt69s!, timeZone: tz), "2026-12-12 20:51:43")

        // Integrated metadata strip expands outside-bottom footer with even dimensions while keeping videoHeight 100% uncropped
        let baseGeo = DashcamCanvasLayout.compute(videoWidth: 1448, videoHeight: 938, position: .outsideBottom, hasIntegratedMetadataStrip: false)
        let metaGeo = DashcamCanvasLayout.compute(videoWidth: 1448, videoHeight: 938, position: .outsideBottom, hasIntegratedMetadataStrip: true)
        XCTAssertEqual(metaGeo.videoHeight, 938)
        XCTAssertGreaterThan(metaGeo.statusBarHeight, baseGeo.statusBarHeight + 40)
        XCTAssertEqual(metaGeo.canvasHeight % 2, 0)

        // Outside-Top dedicated header bar (.outsideTop) adds even topHeaderHeight with 0% video crop and preserves 9:16 portrait ratio with bottom charts
        XCTAssertTrue(DashcamWatermarkPosition.outsideTop.isOutsideTop)
        let topHdrGeo = DashcamCanvasLayout.compute(
            videoWidth: 1448,
            videoHeight: 938,
            position: .bottomCenter,
            hasOutsideTopHeader: true
        )
        XCTAssertGreaterThan(topHdrGeo.topHeaderHeight, 40)
        XCTAssertEqual(topHdrGeo.topHeaderHeight % 2, 0)
        XCTAssertEqual(topHdrGeo.videoHeight, 938)
        XCTAssertEqual(topHdrGeo.statusBarHeight, 0)
        XCTAssertEqual(topHdrGeo.canvasHeight, topHdrGeo.topHeaderHeight + 938)

        let topHdrPortraitGeo = DashcamCanvasLayout.compute(
            videoWidth: 1080,
            videoHeight: 700,
            position: .bottomCenter,
            bottomChartLaneCount: 2,
            hasOutsideTopHeader: true
        )
        XCTAssertEqual(topHdrPortraitGeo.canvasHeight, 1920)
        XCTAssertEqual(topHdrPortraitGeo.topHeaderHeight + topHdrPortraitGeo.videoHeight + topHdrPortraitGeo.bottomChartHeight, 1920)

        // If local real DemoClips exist (local development workspace), verify end-to-end USB scan, strided SEI parsing, R->D shift, takeover & zero-GPS scrubbing!
        let localDemoDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("App/Resources/DemoClips/SavedClips", isDirectory: true)
        if FileManager.default.fileExists(atPath: localDemoDir.path),
           let enumItems = FileManager.default.enumerator(at: localDemoDir, includingPropertiesForKeys: nil) {
            var mp4s: [URL] = []
            var jsons: [String: Data] = [:]
            for case let u as URL in enumItems {
                if u.pathExtension.lowercased() == "mp4" {
                    mp4s.append(u)
                } else if u.lastPathComponent == "event.json", let d = try? Data(contentsOf: u) {
                    jsons[u.deletingLastPathComponent().standardizedFileURL.path] = d
                }
            }
            let sampleEvents = DashcamSEIParser.scanTeslaCamUSB(urls: mp4s, eventJSONByFolder: jsons)
            XCTAssertEqual(sampleEvents.count, 3)

            // Verify bundled real showcase clips parse full SEI frames, strided parser extracts exact moov duration, cover Reverse R + Left/Right Blinkers + Brake + Accelerator + FSD Takeover, and have GPS scrubbed to 0!
            for targetName in ["2026-11-21_11-41-56-front.mp4", "2026-12-12_21-51-59-front.mp4", "2026-12-12_20-50-34-front.mp4"] {
                if let clipFront = mp4s.first(where: { $0.lastPathComponent == targetName }) {
                    let fullParsed = try? DashcamSEIParser.parseMP4WithDuration(at: clipFront, sampleStride: 1)
                    let stridedParsed = try? DashcamSEIParser.parseMP4WithDuration(at: clipFront, sampleStride: 5)
                    let frames = fullParsed?.frames ?? []
                    let stridedFrames = stridedParsed?.frames ?? []
                    XCTAssertGreaterThan(frames.count, 350, "Expected >350 SEI frames in \(targetName)")
                    XCTAssertGreaterThan(fullParsed?.durationSec ?? 0, 10.0)
                    XCTAssertEqual(fullParsed?.durationSec ?? 0, stridedParsed?.durationSec ?? -1, accuracy: 0.05)
                    XCTAssertLessThan(stridedFrames.count, frames.count / 3)
                    XCTAssertTrue(frames.allSatisfy { $0.latitude == 0 && $0.longitude == 0 }, "GPS must be scrubbed to 0 in \(targetName)")
                }
            }

            if let parkingFront = mp4s.first(where: { $0.lastPathComponent == "2026-12-12_21-51-59-front.mp4" }),
               let parkingFrames = try? DashcamSEIParser.parseMP4(at: parkingFront) {
                let ops = Set(DashcamSEIParser.detectEvents(in: parkingFrames).map(\.kind))
                XCTAssertTrue(ops.contains(.reverseGear))
                XCTAssertTrue(ops.contains(.turnLeft))
                XCTAssertTrue(ops.contains(.brakePedal))
                XCTAssertTrue(ops.contains(.takeover))
            }
        }

        // Also verify procedural demoFrames & operation coordinate detector cover Reverse, FSD Engage, Left/Right Blinkers, Brake, Accel, and Takeover!
        let demo = DashcamSEIParser.demoFrames(durationSec: 36.0)
        let demoOps = Set(DashcamSEIParser.detectEvents(in: demo).map(\.kind))
        XCTAssertTrue(demoOps.contains(.reverseGear))
        XCTAssertTrue(demoOps.contains(.fsdEngage))
        XCTAssertTrue(demoOps.contains(.turnLeft))
        XCTAssertTrue(demoOps.contains(.turnRight))
        XCTAssertTrue(demoOps.contains(.brakePedal))
        XCTAssertTrue(demoOps.contains(.accelPedal))
        XCTAssertTrue(demoOps.contains(.takeover))
    }
}
