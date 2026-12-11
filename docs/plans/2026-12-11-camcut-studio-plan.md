# CamCut 行车影像工作台 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a native on-device CamCut-style Tesla dashcam SEI telemetry parser, 5-position status bar + 3D projected driving trajectory previewer, FSD takeover trimmer, and hardware `AVVideoCompositing` MP4 exporter inside TeteFSD.

**Architecture:** `TeteFSDCore` owns pure-Swift ISO-BMFF MP4 sample table (`stbl`) indexing, H.264/HEVC `BBBi` SEI NAL extraction, Protobuf `SeiMetadata` wire decoding, takeover event detection, and normalized 3D trajectory ribbon projection. The iOS `App` target shares a single `CoreGraphics` overlay renderer (`CamCutHUDRenderer`) across live `AVPlayer` preview and `AVVideoCompositing` offline frame export so preview and exported `.mp4` match 1:1.

**Tech Stack:** Swift 5.9+, SwiftUI, AVFoundation (`AVMutableComposition`, `AVVideoCompositing`, `AVAssetExportSession`), CoreGraphics, CoreImage (`CIContext`), Photos (`PHPhotoLibrary`), XCTest (`MinimumOSVersion = 16.0`).

**Spec:** `docs/specs/2026-12-11-camcut-studio-design.md`

## Global Constraints

- `IPHONEOS_DEPLOYMENT_TARGET = 16.0` (verified physical device: iPhone 14 Pro Max on iOS 16.2).
- Zero external SPM dependencies (keep Xcode build offline-capable and fast; pure-Swift Protobuf wire decoding for `SeiMetadata` fields 1..16).
- Never load entire `.mp4` `mdat` payloads into memory; walk MP4 sample offsets and length-prefixed NAL headers via `FileHandle`.
- Default status bar position must be `.bottomCenter` (`底部居中`, matching CamCut), with instant switching across `.bottomCenter`, `.bottomBar`, `.topCenter`, `.bottomLeft`, `.bottomRight`.
- Bundle icons stay direct PNG resources (`AppIcon60x60@2x.png`, `AppIcon60x60@3x.png`); add `NSPhotoLibraryAddUsageDescription` to `App/Info.plist`.

## Review Focus

1. **Emulation prevention bytes (`0x00 0x00 0x03`) inside SEI Protobuf floats/doubles:** Encoder-inserted `0x03` bytes after `0x00 0x00` must be stripped before Protobuf decoding so speeds/angles/coordinates never corrupt.
2. **Accelerator pedal scale (`0..1` vs `0..100`):** Firmware payloads emitting `0..100` percentages must auto-normalize to `0.0...1.0` without clipping `0..1` payloads.
3. **Large MP4 memory safety & VCL skipping:** Sample reader must jump over large VCL video slice NALs by reading 4-byte NAL lengths via `FileHandle` rather than buffering entire frames.
4. **Takeover marker debouncing & trim clamping:** Rapid FSD state oscillations within 3 seconds must coalesce into one marker, and the 15-second highlight window `[t - 8, t + 7]` must clamp cleanly to `[0, clipDuration]`.
5. **Trimmed export timestamp offset:** When exporting `[trimStart, trimEnd]`, `AVVideoCompositing` receives `compositionTime` starting at `0.0s`; SEI lookup must add `trimStart` so overlays stay frame-locked to the trimmed clip.

---

### Task 1: Dashcam Models, Protobuf SEI Parser, Takeover Detector & 3D Trajectory Projector (`TeteFSDCore`)

**Files:**
- Create: `ios/Sources/TeteFSDCore/DashcamModels.swift`
- Create: `ios/Sources/TeteFSDCore/DashcamSEIParser.swift`
- Test: `ios/Tests/TeteFSDCoreTests/DashcamSEITests.swift`

**Interfaces:**
- Produces:
  - `DashcamGear`, `DashcamAutopilotState`, `DashcamSEIFrame`, `DashcamStatusBarPosition`, `DashcamCameraAngle`, `DashcamEventClipGroup`, `DashcamEventMarker`, `TrajectoryPoint2D`, `TrajectoryRibbon2D`
  - `DashcamSEIParser.stripEmulationPreventionBytes(_ data: Data) -> Data`
  - `DashcamSEIParser.extractSEIPayload(fromNAL nal: Data) -> Data?`
  - `DashcamSEIParser.decodeProtobufFrame(_ payload: Data, timestampSec: Double) -> DashcamSEIFrame?`
  - `DashcamSEIParser.parseMP4(at url: URL) throws -> [DashcamSEIFrame]`
  - `DashcamSEIParser.detectEvents(in frames: [DashcamSEIFrame]) -> [DashcamEventMarker]`
  - `DashcamSEIParser.nearestFrame(in frames: [DashcamSEIFrame], at timeSec: Double) -> DashcamSEIFrame?`
  - `DashcamSEIParser.groupDirectoryClips(urls: [URL]) -> [DashcamEventClipGroup]`
  - `DashcamSEIParser.demoFrames(durationSec: Double) -> [DashcamSEIFrame]`
  - `DashcamTrajectoryProjector.projectRibbon(for frame: DashcamSEIFrame) -> TrajectoryRibbon2D`

- [ ] **Step 1: Write failing unit tests in `ios/Tests/TeteFSDCoreTests/DashcamSEITests.swift`** covering:
  1. `BBBi` SEI NAL extraction + `0x00 0x00 0x03` emulation-prevention stripping + Protobuf decoding of all `SeiMetadata` fields (`speed`, `gear`, `steering`, `pedal`, `blinkers`, `brake`, `SELF_DRIVING`).
  2. Synthetic ISO-BMFF `.mp4` (`ftyp` + `moov`/`stbl` + `mdat` with H.264 SEI NAL + dummy VCL slice) end-to-end `parseMP4(at:)` verification + `0..100` pedal normalization.
  3. FSD takeover (`SELF_DRIVING -> NONE`) & hard-brake event detection with 3s debounce + `nearestFrame` binary search.
  4. 3D trajectory ribbon projection symmetry at `0°`, right-bend at `+28°`, left-bend at `-28°`, and `isAutonomous` / `isBraking` state flags.
  5. TeslaCam USB filename grouping (`2026-12-11_15-30-12-front.mp4`, `-left_repeater.mp4`, `-back.mp4`).
- [ ] **Step 2: Run `swift test` and verify RED failure.**
- [ ] **Step 3: Implement `DashcamModels.swift` and `DashcamSEIParser.swift`.**
- [ ] **Step 4: Run `swift test` and verify GREEN pass.**

---

### Task 2: CoreGraphics CamCut HUD & 3D Trajectory Renderer + Custom `AVVideoCompositing` Exporter

**Files:**
- Create: `ios/App/CamCutHUDRenderer.swift`
- Create: `ios/App/CamCutVideoExporter.swift`
- Modify: `ios/App/Info.plist` (add `NSPhotoLibraryAddUsageDescription`)

**Interfaces:**
- Consumes: `DashcamSEIFrame`, `DashcamStatusBarPosition`, `DashcamTrajectoryProjector`, `DashcamSEIParser.nearestFrame`
- Produces:
  - `CamCutHUDRenderer.drawOverlays(in ctx: CGContext, canvasSize: CGSize, frame: DashcamSEIFrame?, position: DashcamStatusBarPosition, showTrajectory: Bool)`
  - `CamCutHUDRenderer.pipFrame(in canvasSize: CGSize, avoiding position: DashcamStatusBarPosition, aspect: CGFloat) -> CGRect`
  - `CamCutVideoExporter.exportCompositedVideo(mainURL: URL, pipURL: URL?, trimStart: Double, trimEnd: Double, seiFrames: [DashcamSEIFrame], statusBarPosition: DashcamStatusBarPosition, showTrajectory: Bool, onProgress: @Sendable @escaping (Double) -> Void) async throws -> URL`
  - `CamCutVideoExporter.saveToPhotoLibrary(videoURL: URL) async throws`

- [ ] **Step 1: Implement `CamCutHUDRenderer.swift`** (3D perspective gradient ribbon + edge rails + 5-position frosted dark pill status bar with gear, blinkers, tabular km/h speed, throttle/brake bar, rotating steering wheel vector, and FSD/AP/Manual badge).
- [ ] **Step 2: Implement `CamCutVideoExporter.swift`** (`CamCutCompositionInstruction`, `CamCutVideoCompositor: AVVideoCompositing` adding `trimStart` offset to `compositionTime`, and Photo Library saver) + add `NSPhotoLibraryAddUsageDescription` to `App/Info.plist`.

---

### Task 3: CamCut Studio UI Tab (`CamCutTabView`) & Xcode Project Integration

**Files:**
- Create: `ios/App/CamCutTabView.swift`
- Modify: `ios/App/MainTabView.swift`
- Modify: `ios/TeteFSD.xcodeproj/project.pbxproj`

**Interfaces:**
- Consumes: `DashcamSEIParser`, `CamCutHUDRenderer`, `CamCutVideoExporter`, `TetePalette`, `AppStore.showToast`
- Produces: 5th Tab `"影像"` (`video.fill`) supporting USB folder import, single file/photo import, built-in FSD takeover demo playback, timeline scrubber with `⚡ 接管点` jump & `一键截取接管前后 15s`, 5-position status bar switcher, 3D trajectory toggle, multi-cam PiP switcher, and hardware MP4 export + share sheet.

- [ ] **Step 1: Implement `CamCutTabView.swift` and wire into `MainTabView.swift` + `project.pbxproj` (bump version to `1.3.0` Build `5`).**
- [ ] **Step 2: Compile Release `iphoneos` target via `xcodebuild` to verify zero compile errors on iOS 16.0 deployment target.**

---

### Task 4: Interactive HTML Prototype Sync, Independent Code Review & Versioned iCloud IPA Release

**Files:**
- Modify: `design-prototype.html`
- Output: `ios/build/TeteFSD-v1.3.0-b5.ipa`

- [ ] **Step 1: Upgrade `tetefsd_prototype.html` (and sync `design-prototype.html`)** with the new 5th **「影像」** tab showcasing live animated 3D curved FSD trajectory ribbon, takeover simulation, and live 5-position status bar switching (`底部居中 / 底部通栏 / 顶部居中 / 左下角 / 右下角`).
- [ ] **Step 2: Run fresh reviewer subagent against all new/modified Swift files & `Review Focus` checklist; fix any Critical/Important findings with RED→GREEN tests.**
- [ ] **Step 3: Run `swift test` and `./scripts/release_ipa.sh` to archive `TeteFSD-v1.3.0-b5.ipa` into iCloud Drive `TeteFSD/`.**
