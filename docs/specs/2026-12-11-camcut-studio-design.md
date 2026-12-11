# TeteFSD CamCut 行车影像工作台设计规格说明书

**日期**：2026-12-11  
**目标平台**：iOS 16.0+（主力验证设备：iPhone 14 Pro Max · iOS 16.2，车辆：Model Y HW4 · 固件 `2026.26.200.11`）

---

## 1. 背景与核心目标 (Intent & Why)

车主希望在 **TeteFSD** 原生 iOS App 内直接读取特斯拉行车记录仪 U 盘（或本地 `.mp4` 视频文件），针对 **FSD 博弈与人工接管片段**进行快速定位、裁剪和带遥测数据的视频合成导出。

核心审美与交互诉求：
- **视觉样式与 CamCut 完全保持一致**：克制、极简、高质感，拒绝花哨赛车仪表盘。
- **三大核心画面叠加要素**：**实时车速（含挡位/转向灯/电门刹车条）**、**FSD 智驾激活/接管状态（含实时旋转方向盘）**、**3D 车辆行驶预计轨迹光毯**。
- **状态栏位置与 CamCut 默认一致（画面最底部），且支持多位置随时切换**：车主可在预览时一键切换状态栏所在位置，导出视频与预览保持 100% 一致。
- **100% 手机端离线本地处理**：零云端上传，保障隐私与导出速度。

---

## 2. 目标边界 (Goals, Non-Goals & Anti-Goals)

### Goals（本次交付范围）
1. **底部新增「影像」标签页**（`MainTabView` 第 5 个 Tab，图标 `video.fill`）。
2. **双入口导入 + 无视频即时预览**：
   - **读取特斯拉 U 盘目录 / 事件文件夹**（`UIDocumentPickerViewController` 目录选择，支持 Security-Scoped Resource 权限访问）：自动扫描 `RecentClips` / `SavedClips` 或单次事件文件夹，按时间戳 `YYYY-MM-DD_HH-MM-SS` 聚合多路机位（`front`、`back`、`left_repeater`、`right_repeater`、`left_pillar`、`right_pillar`），默认以 `front` 为主画面并提取其 SEI 遥测流。
   - **选择单个本地视频文件**（来自「文件」App `.mp4` 或系统相册 `PHPickerViewController`，注意相册须用 `loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier)` 原文件字节读取以保留 MP4 `mdat` 内的原始 SEI NAL 数据，禁止走系统重编码导出）。
   - **内置 FSD 博弈接管演示序列**：未插入 U 盘时也可直接在工作台实时拖动时间轴预览 CamCut 风格状态栏、5 档位置切换与 3D 预计轨迹弯曲/接管变色效果。
3. **纯 Swift 零外部依赖 MP4 SEI Protobuf 解析引擎（`DashcamSEIParser`，位于 `TeteFSDCore`）**：
   - 解析 ISO-BMFF MP4 Box 树（`moov -> trak -> mdia -> minf -> stbl`）：读取 `mdhd` 时间基准、`stsd`（自动识别 H.264 `avc1`/`avcC` 与 HEVC `hvc1`/`hev1`/`hvcC` 的 NAL 长度字节数，默认 4 字节）、`stts`（逐帧时长推算精确时间戳 `pts`）、`stsc` + `stsz` + `stco`/`co64`（定位每一帧在磁盘文件上的精确字节偏移与大小）。
   - **内存安全约束**：通过 `FileHandle` 按帧偏移读取头部 NAL 单元（绝不将整段 100MB+ 视频一次性读入内存，防止 iOS 内存峰值被系统杀进程）。
   - 识别 H.264 SEI NAL（`nal[0] & 0x1F == 6`）与 HEVC Prefix SEI NAL（`(nal[0] >> 1) & 0x3F == 39`），匹配特斯拉 `0x42 ... 0x42 0x69`（`BBBi`）特征头，剥离防竞争字节（`0x00 0x00 0x03 -> 0x00 0x00`），按 Protobuf Wire Format 解码官方 `SeiMetadata` 全部 16 个字段：
     - `version (1)`, `gear_state (2: P/D/R/N)`, `frame_seq_no (3)`
     - `vehicle_speed_mps (4)`, `accelerator_pedal_position (5)`, `steering_wheel_angle (6)`
     - `blinker_on_left (7)`, `blinker_on_right (8)`, `brake_applied (9)`
     - `autopilot_state (10: NONE=0, SELF_DRIVING=1, AUTOSTEER=2, TACC=3)`
     - `latitude_deg (11)`, `longitude_deg (12)`, `heading_deg (13)`
     - `linear_acceleration_mps2_x/y/z (14/15/16)`
4. **自动识别「FSD 接管与博弈关键点」并支持一键掐头去尾**：
   - 扫描整段视频 SEI 序列，当 `autopilot_state` 从 `SELF_DRIVING` / `AUTOSTEER` 跳变为 `NONE` 时标记 **⚡ 接管点**；当纵向减速度 `<= -3.5 m/s²` 时标记 **⚠ 急刹博弈点**。
   - 在剪辑时间轴上直观打点，并提供 **「一键截取接管前后 15 秒」** 快捷按钮及首尾自由拖拽裁剪滑块（`trimStart` ~ `trimEnd`）。
5. **1:1 复刻 CamCut 极简叠加层 + 5 档状态栏位置随时切换**：
   - **状态栏位置选择器（车主明确指定）**：
     1. **`底部居中`（默认 · 与 CamCut 经典底部状态栏完全一致）**：距离画面底边 `4.5%` 安全边距居中悬浮。
     2. **`底部贴边通栏`**：贴合画面最底部的全宽极简暗色磨砂信息带。
     3. **`顶部居中`**：距离画面顶边 `4.5%` 居中悬浮，完全让出下方路面视野。
     4. **`左下角`**：画面左下角紧凑胶囊。
     5. **`右下角`**：画面右下角紧凑胶囊。
   - **状态栏内部视觉规范**：
     - 半透明深曜石底色 `rgba(14, 16, 21, 0.78)` + `1px` 微光描边 `rgba(255, 255, 255, 0.14)`，等宽圆体数字。
     - 从左至右依次排列：**挡位徽章（`P/R/N/D`）** → **左转向灯（`◀` 激活时翠绿 `#10B981` 闪烁）** → **实时车速（`km/h` 醒目主数字）** → **电门/刹车双态能量条（踩电门向右/向上延展翠绿条，踩刹车亮绯红 `#EF4444`）** → **实时旋转方向盘矢量图标（按 `steering_wheel_angle` 真实角度旋转）+ FSD 状态胶囊（`SELF_DRIVING` 为电光蓝 `FSD`，`AUTOSTEER` 为天蓝 `AP`，`TACC` 为 `ACC`，人工接管瞬间切换为银灰/琥珀提示 `手动`）** → **右转向灯（`▶`）**。
     - 注：`accelerator_pedal_position` 在特斯拉 SEI 中若为 `0.0~1.0` 或 `0.0~100.0`，解析器自适应归一化到 `0.0~1.0`（若最大值 `> 1.5` 则除以 `100.0`）。
   - **3D 车辆行驶预计轨迹光毯（可独立开关，默认开启）**：
     - 基于阿克曼自行车运动学模型计算瞬时曲率 $\kappa = \frac{\tan(\delta / 11.2)}{2.89}$（Model Y 轴距 $L = 2.89\text{ m}$，转向传动比取 $11.2$），前瞻距离随车速动态伸缩 $D \in [10\text{ m}, 38\text{ m}]$。
     - 通过前视相机针孔透视投影映射到画面中下部路面区域（车头近端 `y = 0.91 H` 向远端地平线下方 `y = 0.58 H` 收敛，叠加横向曲率偏移 $\Delta x(z) = \frac{1}{2}\kappa z^2$）。
     - 视觉质感：`FSD` / `AP` 激活时为 **CamCut 同款半透明电光蓝渐变光毯**（近端透明度 `0.38` 向远端平滑衰减至 `0.0`，两侧配 `2px` 高亮边缘导轨线）；**人工接管瞬间（`NONE`）**平滑切换为克制的**银白色半透明轨迹**；踩下刹车（`brake_applied == true`）时近端叠加柔和警示红晕。
   - **多机位盲区小窗 PiP（当从 U 盘目录加载到同时间戳侧后视机位时可选开启）**：
     - 支持一键切换：`仅主视角（默认）` / `左翼子板盲区` / `右翼子板盲区` / `后视`，小窗自动置于不与当前状态栏冲突的角落（圆角描边卡片），主画面也可一键切换任意机位。
6. **逐帧硬件视频合成导出引擎（车主已选定方案 A）**：
   - 基于 `AVFoundation` 自定义 `CamCutVideoCompositor: NSObject, AVVideoCompositing` + `CoreGraphics` 共享渲染器（`CamCutHUDRenderer`）。
   - 实时预览与离线导出复用**同一套 `CoreGraphics` 绘制代码**，确保预览与导出的字号比例、轨迹曲率、颜色渐变 100% 一致。
   - 支持导出 `1080p` H.264 `.mp4` 并自动写入系统相册（在 `App/Info.plist` 补充 `NSPhotoLibraryAddUsageDescription`）以及唤起系统分享面板，导出过程显示精确百分比进度条。

### Non-Goals（非本次目标）
- 不做 6 路机位同时同屏拼接墙（避免手机端同时硬解 6 路高清流导致发热降频与内存溢出；采用「主画面 + 可选 1 路盲区画中画」兼顾博弈变道展示与秒级导出）。
- 不做跨多段视频的复杂多轨非线性剪辑（聚焦单段 60 秒切片内的接管点自动定位与精准区间裁剪导出；后续如有需要再扩展跨段合并）。

### Anti-Goals（明确禁止）
- 禁止使用 `AVAssetExportSession` 默认重编码来读取相册原视频（会丢失 SEI NAL 元数据）。
- 禁止一次性把整段 `.mp4` 读入内存 Buffer。
- 禁止偏离既有 A+B 日夜双模式极简设计语言。

---

## 3. 技术方案选型记录 (Approaches)

- **方案 A（已选定）：`AVFoundation` 自定义 `AVVideoCompositing` 逐帧硬件合成**
  - 按每帧精确 `compositionTime` 二分查找对应 `SeiMetadata`，在 `CVPixelBuffer` 上通过 `CoreGraphics` 矢量绘制 3D 弯曲轨迹光毯、可选盲区 PiP 帧与选定位置的状态栏。帧级零漂移，iOS 16.2 兼容性最佳。
- **方案 B（已淘汰）：`AVVideoCompositionCoreAnimationTool` 图层关键帧烘焙**
  - 无法在 iOS 16 上稳定承载每秒 36 帧动态弯曲的 3D 透视路径动画及渐变切换，且预览与导出需维护两套渲染逻辑。

---

## 4. 车主已拍板决策与留给实现者的细节

### 车主已拍板决策
1. 核心场景聚焦 **FSD 博弈与接管片段展示**。
2. 画面叠加要素严格对齐 **CamCut 极简风格**：车速（含基础驾驶信号）、FSD 状态、3D 车辆行驶预计轨迹。
3. 合成引擎采用 **方案 A（`AVVideoCompositing` 逐帧合成）**。
4. 状态栏默认位于**画面最底部**（对齐 CamCut），并提供**多位置切换选项**供随时切换。

### 留给实现者的工程细节（Builder Calls）
- MP4 Box 解析支持 32 位 `stco` 与 64 位 `co64` 偏移表，兼容大于 4GB 或不同封装参数的切片。
- 当导入老固件（`< 2025.44`）或无 SEI 数据的普通视频时，界面友好提示「未检测到车机内嵌 SEI 遥测流」，仍允许预览裁剪或开启演示遥测预览，绝不崩溃。
- 同步更新侧边栏 HTML 交互原型（`tetefsd_prototype.html` 与 `design-prototype.html`），使其也能完整体验 CamCut「影像」页、3D 轨迹弯曲动画、接管点跳转与 5 档状态栏位置实时切换。
