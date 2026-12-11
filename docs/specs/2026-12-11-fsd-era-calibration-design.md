# TeteFSD 三阶段 FSD 统计口径与表显锚点校准设计说明书 (v1.5.0)

**日期**：2026-12-11  
**状态**：车主已确认（方案 A · 表显锚点 + 三阶段清晰标注一体式方案）

---

## 1. 背景与解决的核心问题 (Intent & Why)

特斯拉官方 Fleet Telemetry 仅实时推送车机累计计数器（`SelfDrivingMilesSinceReset` 与 `MilesSinceReset`），存在两个客观数据痛点：
1. **无历史单程回溯**：开启实时遥测之前的历史行程没有逐段 FSD 明细，只有开启遥测后的新行程才能通过行程首尾总表差值算出每段 FSD 里程与占比。
2. **官方总表分母混入未开通 FSD 前的里程**：车机 `MilesSinceReset` 往往从数月前固件升级时开始累计，把车主**正式开通/启用 FSD 之前**的大量纯人工里程算进了分母，导致直接用 `SelfDrivingMilesSinceReset / MilesSinceReset` 算出的占比严重失真偏低。

核心目标：
- **一眼看清「FSD 启用以来」真实总占比**：以车主启用 FSD 当天的**车机硬件总表显 (`Odometer`)** 为分母起点（`当前总表显 − 启用起点总表显`），**100% 剔除未开通 FSD 之前的里程**，同时规避历史断流漏记行程导致的分母偏小问题。
- **以后每一段新行程都能看到独立 FSD 占比与通知**。
- **全界面清晰标注并解释三个时期的数据口径**：**① 未开通 FSD**、**② 已开通 FSD · 未开启遥测**、**③ 已开启 FSD 实时遥测**。

---

## 2. 方案选型 (Approaches)

- **方案 A（车主已选定）：表显锚点 + 三阶段清晰标注一体式方案**
  - 总览主卡片直接展示「FSD 启用以来」真实总占比与总里程，并在卡片内嵌三阶段构成明细条；行程列表与详情自动按时间轴标注三阶段标签与口径说明；设置页支持查看/微调「FSD 启用日期与起点总表显」（留空表显时服务端自动按启用日期从数据库反查历史表显）。
- **方案 B（未采用）：总表卡片与新遥测行程卡片完全拆分为两张独立卡片**
  - 开启遥测初期第二张卡片全为 0，视觉焦点分散且无法把历史总表与后续新增平滑衔接。

---

## 3. 三阶段口径定义与计算规则

设：
- $T_{\text{fsd}}$：FSD 启用时间点（如某日 `00:00` 本地时间），对应车机硬件起点总表显 $O_{\text{fsd}}$（单位 `km`）；
- $T_{\text{tel}}$：首次收到车机 Fleet Telemetry 遥测流的时间点，对应首条采样 FSD 累计里程 $F_{\text{base}}$；
- $O_{\text{now}}$：当前车机最新硬件总表显（取实时遥测 `Odometer` 与数据库最新 `positions.odometer` 的最新值）；
- $F_{\text{counter}}$：当前车机上报 `SelfDrivingMilesSinceReset × 1.609344`；
- $D_{\text{tracked}}, F_{\text{tracked}}, N_{\text{tracked}}$：`drive_fsd_stats` 中开启遥测后已闭合单程的累计总里程、累计 FSD 里程与段数。

则：
1. **FSD 启用以来总行驶里程**：
   $$D_{\text{since}} = \max\bigl(D_{\text{tracked}},\; O_{\text{now}} - O_{\text{fsd}}\bigr)$$
2. **FSD 启用以来累计智驾里程**（兼顾未来车机重置 Trip 计数器的保底保护）：
   $$F_{\text{since}} = \min\Bigl(D_{\text{since}},\; \max\bigl(F_{\text{counter}},\; F_{\text{base}} + F_{\text{tracked}}\bigr)\Bigr)$$
3. **三阶段拆分展示**：
   - **阶段 ① 未开通 FSD（$< T_{\text{fsd}}$）**：完全不计入 $D_{\text{since}}$ 与占比分母；行程列表标为 `未开通 FSD`；统计页自动过滤该阶段旧行程。
   - **阶段 ② 已开通 FSD · 未开启遥测（$[T_{\text{fsd}}, T_{\text{tel}})$ 且无单程遥测记录）**：总表校准里程为 $D_{\text{untracked}} = \max(0, D_{\text{since}} - D_{\text{tracked}})$、智驾里程 $F_{\text{untracked}} = \max(0, F_{\text{since}} - F_{\text{tracked}})$；行程列表标为 `未开遥测 · 计入总表`。
   - **阶段 ③ 已开启实时遥测（$\ge T_{\text{tel}}$ 或已有单程遥测记录）**：逐段精确展示 `FSD XX.X% · X.X km` 并推送停车通知。

---

## 4. 边界与约束 (Constraints & Anti-Goals)

- **隐私隔离硬约束**：GitHub 仓库源码与测试严禁硬编码个人服务器 IP、域名、VIN 或私人配置；车主个人默认启用日期与表显仅存于服务器数据库 `fsd_app_config` 与本地 gitignore 的 `LocalDefaults.plist`。
- **iOS 兼容性**：严格保持 `IPHONEOS_DEPLOYMENT_TARGET = 16.0`。
