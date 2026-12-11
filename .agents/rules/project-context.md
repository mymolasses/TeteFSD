---
trigger: always_on
---

# TeteFSD Project Architecture & Build Guide

When maintaining **TeteFSD** across machines, follow these verified architectural facts and constraints:

## 1. Project Overview
- **TeteFSD** is a native **iOS 16.0+ SwiftUI app** + **Tesla China Fleet Telemetry server suite** designed for HW4 Tesla vehicles.
- **5 Core Tabs in iOS App (`ios/App/`)**:
  1. **总览 (`OverviewTabView.swift`)**: Real-time battery/range/state/TPMS/temperature/GCJ-02 vehicle map + clickable **FSD 智驾表现** card (`日/月/年/全量 ›`) + top-right Day/Night theme switcher.
  2. **行程 (`DrivesTabView.swift`, `DriveDetailView.swift`, `FSDAnalyticsView.swift`)**: Pulls up to 5,000 historical drives from Grafana PostgreSQL (`drives` + `drive_fsd_stats`), GCJ-02 route map, speed curve, and 4-period FSD analytics (`每日 / 每月 / 每年 / 全量`) with horizontally scrollable interactive bar charts (`>=48pt` column width to prevent X-axis date truncation).
  3. **充电 (`ChargesTabView.swift`)**: Charging history & energy added (`charging_processes`).
  4. **影像 (`CamCutTabView.swift`, `CamCutHUDRenderer.swift`, `CamCutVideoExporter.swift`)**: CamCut-style on-device Tesla Dashcam video studio (v1.4.0+). Reads TeslaCam USB folders (up to 6 HW4 angles) or raw `.mp4` files, parses embedded H.264/HEVC `BBBi` SEI Protobuf (`SeiMetadata` fields 1..16 + `ctts` B-frame offsets), detects `⚡ FSD 接管` & `⚠ 急刹博弈` markers, supports **7 multi-camera merge layout presets** (`单主画面 / 右上画中画 / 左上画中画 / 主视+双盲区 / 上下双分屏 / 上主下双三拼 / 2×2 四宫格`) with explicit slot-position-to-camera file mapping, **outside-bottom extended footer canvas** (`最底下(视频外)` with 0% video occlusion + 4 inside-video floating positions), **0%~100% status bar opacity slider**, **real-time telemetry line chart** (`车速 / 纵向G值 / 方向盘转角` color-coded FSD blue vs. Manual amber), 3D Ackermann projected trajectory ribbon, and multi-track hardware H.264 `.mp4` export via custom `AVVideoCompositing`.
  5. **设置 (`SettingsTabView.swift`)**: A+B Day/Night appearance selector (`跟随系统 / 纯净白昼 / 曜石暗夜`), per-button isolated inline loading (`TeteActionButton`) + bottom thumb-zone toast (`BottomToastPill`), Bark/local FSD trip notifications, and China Fleet API 4-step wizard.

## 2. Privacy & Secret Isolation Policy
- **NEVER commit personal certificates, private keys, tokens, VINs, server IPs, or private domains to GitHub.**
- Personal environment defaults live ONLY in gitignored local files:
  - `ios/App/Resources/LocalDefaults.plist` (gitignored; automatically bundled into local IPAs by `./ios/scripts/release_ipa.sh`).
  - `server/.env` (gitignored; see `server/.env.example`).
  - `.agents/rules/project-context.local.md` & `local-private/` (gitignored local-only notes).
- All Git commits MUST use author `mymolasses <123858204+mymolasses@users.noreply.github.com>`.

## 3. Build, Test & CI/CD IPA Pipeline
- **Deployment Target**: Must remain **`IPHONEOS_DEPLOYMENT_TARGET = 16.0`**. Avoid iOS 17-only SwiftUI modifiers.
- **App Icons**: Bundled directly as PNGs (`ios/App/Resources/AppIcon60x60@2x.png`, `AppIcon60x60@3x.png`) referenced via `CFBundleIcons` in `ios/App/Info.plist` so `xcodebuild` works without simulator runtimes.
- **Unit Tests**:
  - iOS Core & SEI Parser: `cd ios && swift test`
  - Server FSD & OAuth: `cd server && python3 -m unittest discover -s tests`
- **Local Versioned IPA Packaging**: Run `./ios/scripts/release_ipa.sh` (outputs `TeteFSD-v<VERSION>-b<BUILD>.ipa` to `ios/build/` and `~/Library/Mobile Documents/com~apple~CloudDocs/TeteFSD/`).
- **GitHub Actions Cloud IPA Pipeline**: `.github/workflows/build-ipa.yml` automatically runs unit tests and compiles `TeteFSD-v<VERSION>-b<BUILD>.ipa` on GitHub macOS runners, uploading the `.ipa` artifact on every push/manual dispatch and publishing to GitHub Releases on `v*` tags.
