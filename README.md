# TeteFSD — 特斯拉 FSD 智驾统计 · CamCut 行车影像工作台 · TeslaMate 原生 iOS 客户端

<p>
  <a href="https://github.com/mymolasses/TeteFSD/releases"><img src="https://img.shields.io/github/v/release/mymolasses/TeteFSD?label=Latest%20Release&color=2563eb" alt="Latest Release" /></a>
  <a href="https://github.com/mymolasses/TeteFSD/actions/workflows/build-ipa.yml"><img src="https://img.shields.io/github/actions/workflow/status/mymolasses/TeteFSD/build-ipa.yml?branch=main&label=Build%20iOS%20IPA" alt="Build iOS IPA" /></a>
  <img src="https://img.shields.io/badge/iOS-16.0%2B-000000?logo=apple" alt="iOS 16.0+" />
  <img src="https://img.shields.io/badge/Tesla-China%20Fleet%20Telemetry-e82127" alt="Tesla China Fleet Telemetry" />
</p>

**TeteFSD** 是一套专为国服 HW4 特斯拉车辆打造的原生态 **iOS 16.0+ SwiftUI 客户端 + Fleet Telemetry 服务端全栈套件**（仓库内已同时包含完整的 iOS 客户端源码 `ios/` 与服务端源码 `server/`）：

- **直连自建 Grafana / TeslaMate 数据源**：秒级查看实时电量、续航、休眠/行驶状态、四轮胎压、车内外温度、充电记录、GCJ-02 纠偏高德轨迹地图与车速变化曲线。
- **三阶段 FSD 统计口径与车机总表显锚点校准（`v1.5.0`）**：
  - 接入特斯拉官方 `SelfDrivingMilesSinceReset` 实时遥测流，每次停车自动计算**单次行程 FSD 实际里程（km）与占比（%）**，触发 **iOS 本地通知 + Bark 锁屏推送**；
  - 针对官方 `MilesSinceReset` 混入开通 FSD 前纯人工里程的痛点，独创 **「车机硬件总表显（Odometer）锚点校准 + 三阶段清晰标注」**，100% 剔除未开通 FSD 之前的历史里程，一眼呈现 **「FSD 启用以来」真实总占比**。
- **内置仿 CamCut 极简行车影像工作台（`v1.4.0`，100% 手机端离线合成）**：
  - 直读特斯拉 U 盘事件目录（最多 6 路 HW4 机位）或单文件 `.mp4`，纯 Swift 零依赖解析车机内嵌 H.264/HEVC `BBBi` SEI Protobuf 16 项遥测元数据；
  - 自动标记 **⚡ FSD 接管点** 与 **⚠ 急刹博弈点**，支持一键截取前后 15 秒精华片段；
  - 支持 **7 种多路机位合并布局预设**（直观列出每个合成槽位的画面位置与对应机位 `.mp4` 文件，支持任意槽位独立换机位）、**「最底下(视频外)」独立外延底栏（0% 遮挡原视频）** + 4 档画面内悬浮位置、**`0% ~ 100%` 状态栏透明度调节**、**FSD/手动双色实时遥测折线图（车速 / 纵向 G 值 / 方向盘转角）** 以及 **3D 阿克曼车辆行驶预计轨迹光毯**，通过 `AVVideoCompositing` 硬件逐帧合成导出高清 `.mp4`。
- **日夜双主题极简设计系统**：支持「跟随系统 / 纯净白昼 / 曜石暗夜」一键切换、按钮级独立内联 Loading 与底部拇指区悬浮轻提示。

---

## 一、下载 IPA 安装包（GitHub Releases）

前往本仓库 **[Releases 页面](https://github.com/mymolasses/TeteFSD/releases)** 即可直接下载各版本编译好的纯净 `.ipa` 安装包（如 `TeteFSD-v1.6.2-b12.ipa`、`TeteFSD-v1.6.1-b11.ipa`）：

- **侧载安装**：支持通过 **TrollStore（巨魔）**、**Asspp**、**AltStore / SideStore**、**Sideloadly**、**Feather / ESign** 等工具自签或直装至 iOS 16.0+ 真机。
- **Xcode 源码编译安装**：克隆仓库后双击打开 `ios/TeteFSD.xcodeproj`，在 `Signing & Capabilities` 中选择你的个人 Apple ID Team 即可连真机编译运行。
- **GitHub Actions 云端自动编译**：每次推送 `main` 分支或新版本号时，[`.github/workflows/build-ipa.yml`](.github/workflows/build-ipa.yml) 会自动运行双端单元测试、编译 `.ipa` 并自动发布/更新对应版本的 GitHub Release。

---

## 二、仓库目录结构（客户端 + 服务端全栈源码）

```text
TeteFSD/
├── ios/                                # iOS 16.0+ 原生 SwiftUI 客户端工程
│   ├── TeteFSD.xcodeproj               # Xcode 工程配置
│   ├── Sources/TeteFSDCore/            # 核心库：Grafana 列式解析、GCJ-02 纠偏、三阶段 FSD 聚合、MP4 SEI 解析与多机位布局引擎
│   ├── App/                            # 5 大标签页（总览 / 行程 / 充电 / 影像 / 设置）与多轨 AVVideoCompositing 硬件视频导出器
│   ├── Tests/TeteFSDCoreTests/         # 纯 Swift 核心与 SEI 遥测单元测试（swift test）
│   └── scripts/release_ipa.sh          # 本地与 CI 通用版本化 IPA 打包脚本
├── server/                             # 服务端完整源码（部署在你的服务器上，与现有 TeslaMate 共享网络）
│   ├── app.py                          # Python aiohttp 伴侣网关：公钥托管、国服 OAuth2、Partner 注册、MQTT 落库、三阶段表显校准与通知推送
│   ├── fsd_calc.py                     # FSD 里程差值计算、表显锚点三阶段融合算法与 Fleet Telemetry v1.3 订阅配置生成
│   ├── fleet_provision.py              # EC prime256v1 密钥对自动生成、国服虚拟钥匙链接与配对结果校验
│   ├── docker-compose.yml              # 一键编排 fsd-companion + 官方 tesla/fleet-telemetry + 官方 tesla/vehicle-command
│   ├── fleet-telemetry-config.json     # 18443 端口双向 TLS 遥测接收与 Mosquitto MQTT 转发配置
│   ├── Dockerfile & requirements.txt   # 伴侣服务容器构建文件
│   ├── .env.example                    # 服务端环境变量模板（真实 .env 与私钥仅保存在你自己的服务器本地）
│   └── tests/                          # 服务端 FSD 算法与国服 OAuth/钥匙校验单元测试
├── .github/workflows/build-ipa.yml     # GitHub Actions 云端测试、编译 IPA 与自动发布 Release 流水线
└── docs/                               # 架构设计规格书与实施计划
```

---

## 三、三阶段 FSD 统计口径说明（`v1.5.0`）

针对特斯拉官方接口仅推送累计计数器、不回溯历史单程明细的限制，TeteFSD 将全量行程与里程严格划分为三个清晰阶段：

| 阶段 | 时间范围 | 列表标签 | 统计与分母处理规则 |
| :--- | :--- | :--- | :--- |
| **① 未开通 FSD 期** | `< FSD 正式启用日` | `未开通 FSD` | **100% 从 FSD 占比分母与统计图表中剔除**，绝不让开通前的纯人工里程稀释智驾占比 |
| **② 已开通 · 未开遥测期** | `启用日 ~ 首次开启遥测前` | `未开遥测 · 计入总表` | 官方无历史单程明细；通过 **`当前车机总表显 − 启用起点总表显`** 精确还原该阶段总行驶里程并计入「FSD 启用以来」总占比 |
| **③ 已开启实时遥测期** | `≥ 开启实时遥测时刻` | `FSD XX.X% · X.X km` | 每次停车通过首尾总表差值精确计算**单次行程 FSD 里程与占比**，自动推送通知并生成每日/每月趋势图 |

---

## 四、服务端部署与国服 Fleet API 接入指南

1. **启动服务端容器（`server/`）**：
   - 将 `server/` 目录放到运行 TeslaMate 的服务器上，复制 `server/.env.example` 为 `server/.env`（`.gitignore` 已忽略，切勿提交私钥或密码），填入你的域名 `PUBLIC_DOMAIN`、数据库密码与 TLS 证书目录；
   - 将 Nginx 的 `/.well-known/appspecific/com.tesla.3p.public-key.pem` 与 `/tesla-fsd/` 反向代理至 `127.0.0.1:18090`，并放行服务器 `18443/tcp` 端口（供车机 mTLS 直连 `fleet-telemetry`）；
   - 执行 `docker compose up -d --build` 启动三个容器。
2. **申请特斯拉中国开发者凭据（`developer.tesla.cn`）**：
   - 登录 **https://developer.tesla.cn** 创建应用，填写你的域名与回调地址 `https://<你的域名>/tesla-fsd/oauth/callback`，勾选车辆数据、位置与车辆指令相关权限，获取 `Client ID` 与 `Client Secret`。
3. **在 TeteFSD iOS App「设置」页一键完成绑定**：
   - 填入 Grafana 地址、API Token、遥测服务地址及可选的 **FSD 正式启用日期**（留空起点表显即可自动从 TeslaMate 历史表显反查）；
   - 按向导依次点击 **保存凭据并注册 Partner → 授权国服车主账号 → 车内蓝牙配对虚拟钥匙（配对时请确保车机直连蜂窝网络以向特斯拉云端同步钥匙表） → 一键开启车辆 FSD 实时遥测**。

---

## 五、版本更新记录 (Changelog)

- **`v1.6.2` (Build 12)**：
  - **100% 保持原记录仪画面比例不裁切 & 动态拉伸底部走势图适配手机比例**：常规画面保持原行车记录仪视频比例完全不变；当走势图置于画面最下方或采用上下多机位分布时，严格保持每路监控画面自身原始比例零裁切，通过动态计算下方走势图高度使整体成片自动契合 `9:16` / `3:4` 手机竖屏比例；
  - **车机级 3D 透视「彩虹之路」贴底零留白优化**：轨迹起点精确贴齐视频画面最底边（`yNorm = 1.0`，消除底部空白间隙），升级为 `1/z` 透视均匀采样、特斯拉 7 色高透霓虹光谱与中央全息高光脊线，完整呈现车机同款贴地流动七彩光毯；
  - **1:1 复刻特斯拉原厂防滑竖纹双踏板图标**：按原厂样图重绘右侧**带斜上渐隐连杆的宽幅圆底防滑纹刹车踏板**与**带顶部渐隐短杆的竖向防滑纹加速踏板**，显著加宽踏板尺寸并拉开双踏板间距；
  - **首页本地快照秒开缓存、口径说明默认折叠与设置页版本号展示**：本地持久化缓存最近一次车况总览、FSD 汇总与行程列表，冷启动 App 零空白秒出数据并后台静默刷新；总览、行程列表、行程详情及智驾统计页的 FSD 口径说明默认折叠隐藏（点击展开全部）；「设置」页底部新增当前 App 版本号（`v1.6.2 Build 12`）与车端 FSD 版本卡片。
- **`v1.6.1` (Build 11)**：
  - **1:1 像素级复刻 CamCut 居中方向盘状态栏**：将实时旋转**方向盘严格置于状态栏正中央（50%）**，左右紧邻对称排布车速（`47 KM/H`）与精简无框状态字（`自动驾驶` / `手动驾驶`），紧贴外侧对称排布**同款圆角实心左右转向灯箭头**（随车速位数变化零跳动）；最左侧精简为仅展示行驶态 **`D / R` 双档位**（生效档位蓝/红描边高亮），最右侧 1:1 还原 **CamCut 弯杆梯形刹车踏板图标** + **竖向渐进充能电门条**；
  - **还原真实车机 FSD 纵向流动「彩虹之路」**：修正彩虹光毯色带方向，改为与特斯拉车机 FSD 原生彩蛋完全一致的**沿车道行驶方向（由近端车头向前方远端地平线）纵向七彩光谱渐变**，随行驶向前丝滑流动并向地平线自然消隐，减速制动零相位跳变；
  - **上下分布布局自适应 `9:16` / `3:4` 智能手机竖屏比例**：当选择「上下双分屏」、「上主下双三拼」或叠加下方独立遥测走势图等上下分布构图时，自动将**视频 + 状态栏 + 底部走势图**整体总成片画布锁定为符合手机观看习惯的 **`9:16`（`1080×1920` 手机全屏）或 `3:4` 竖屏比例**，同时新增「智能手机比例 / 固定 9:16 竖屏」一键切换并优化 App 内竖屏预览框高度展示。
- **`v1.6.0` (Build 10)**：
  - **修复切换机位与布局时暂停画面变形/轨迹错位 Bug**：重构 `OverlayCanvasUIView` 为 `contentMode = .redraw` + 基于实时 `bounds` 比例动态划分画布，并为多路 `AVPlayerItem` 增加 `readyToPlay` 帧精确自动对齐与同机位句柄复用，暂停态切换任意布局或机位零拉伸、零黑块；
  - **仿 CamCut 原版全档位 + 双踏板 + 转向灯状态栏**：完整列出 **`P / R / N / D` 全档位条**（当前生效档位高亮发光）、汽车级块状**左右转向灯**（激活亮绿光）、车速、实时旋转方向盘 + FSD 状态胶囊，以及右侧独立的**宽幅刹车踏板**（踩下亮红光）与**竖向电门加速踏板**（按开度自下而上动态充能亮绿条）；
  - **新增 FSD「彩虹之路」3D 轨迹光毯**：在经典电光蓝之外新增特斯拉彩蛋同款 **「FSD 彩虹之路」** 七彩透视轨迹带（FSD 激活时点亮七彩曲面并向地平线渐变消隐，接管时自动切回银白）；
  - **新增最下方独立全宽多选叠加走势图（仿 CamCut 全宽图表 3D）**：支持将遥测走势图放置在**视频与状态栏最下方独立黑色画布区**（0% 画面遮挡），支持**多选勾选 `纵向 G值`、`车速 km/h`、`方向盘转角`、`电门/刹车` 叠加展示**（提供「上下分栏堆叠（仿 CamCut 原版）」与「单图多线叠加」两种模式），预览与导出视频 100% 所见即所得。
- **`v1.5.2` (Build 9)**：
  - **极简行程详情 FSD 卡片**：移除地面驻车刷齐尾数后冗余重复的双口径对照框，恢复单一核心 FSD 占比与实际里程极简展示（仅在地库弱网暂未刷出尾数时自动显示单行校准提示）；
  - **明确「每日 / 每月 / 每年」与「全量」遥测起算口径说明**：在 `FSD 智驾表现` 页按当前选中维度动态展示口径说明——明确「每日 / 每月 / 每年」的 FSD 占比严格从开启实时遥测时刻后的已遥测行程起算（同月/同年未开遥测期里程单独列示不稀释分母），并在卡片与汇总列表中同步标注 `已遥测 X.X km（全期 X.X km）`，而「全量」页融合车机硬件总表展示启用以来的完整占比。
- **`v1.5.1` (Build 8)**：
  - **驻车自动刷出子英里硬件尾数 & 双口径 FSD 算法对照**：结束行程时自动触发车端遥测重同步以拉取不足 1 英里缓存尾数，并同时计算 **① 主口径「成对增量比校准（`ΔFSD累计表 ÷ Δ车机行驶总表`）」** 与 **② 对照口径「车机原始增量直算（`ΔFSD累计表 ÷ GPS全程`）」**，在行程详情页直观展示双口径对比、表显采样覆盖率与详细口径说明，同时过滤车机休眠唤醒瞬态 `0` 跳变噪点；
  - **三级 FSD 版本号自动解析**：支持优先读取实时 `SelfDrivingSoftwareVersion`、其次提取 Fleet API `release_notes` 版本说明、再按国服/全球固件分支映射表自动匹配 FSD 版本（如 `2026.26.200.11 → FSD v14.3.8`）；
  - **修复行程详情页右上角徽标回退问题**：已记录实时遥测的行程统一展示蓝色 `FSD vX.Y.Z` 或 `实时遥测已记录` 胶囊，不再在缺少版本号时误显示 `未开遥测 · 计入总表`；
  - **挂 P 档秒级结算与 Bark 官方 APNs 锁屏秒推直达**：服务端监听 MQTT `ShiftStateP` 立即唤醒结算；新增 `tetefsd://drives` 深链点击直达「行程」页、iOS 切后台 25 秒长连接宽限期保活及设置页 Bark 免费官方 APNs 秒推一键引导。
- **`v1.5.0` (Build 7)**：
  - 新增 **车机硬件总表显（Odometer）锚点校准** 与 **三阶段 FSD 统计口径**（`未开通 FSD` / `未开遥测 · 计入总表` / `已开启实时遥测`），彻底剔除开通 FSD 之前的历史里程；
  - 总览卡片新增三阶段构成拆解条，行程列表新增 `全部 / 开通FSD后 / 含单程遥测` 筛选与三阶段胶囊标签，行程详情与统计页新增完整口径说明，设置页支持自由校准 FSD 启用日期与起点表显。
- **`v1.4.0` (Build 6)**：
  - CamCut 影像工作台新增 **7 种 U 盘多路机位合并布局预设**（`单主画面 / 右上画中画 / 左上画中画 / 主视+双盲区 / 上下双分屏 / 上主下双三拼 / 2×2 四宫格`）及槽位位置 ↔ 机位视频文件映射切换；
  - 新增 **「最底下(视频外)」独立外延画布底栏（0% 遮挡原视频画面）**、**`0% ~ 100%` 状态栏背景不透明度滑块**，以及 **FSD 电光蓝 / 接管琥珀橙双色实时遥测折线图**（车速 / 纵向 G 值 / 方向盘转角 + 同步发光游标）；
  - 新增 GitHub Actions 云端自动测试与 IPA 编译流水线。
- **`v1.3.0` (Build 5)**：首发仿 CamCut 行车影像工作台（纯 Swift H.264/HEVC `BBBi` SEI Protobuf 解析、接管点/急刹点自动标记与一键 15s 裁剪、5 档位置状态栏、3D 预计轨迹光毯、`AVVideoCompositing` 硬件导出）。
- **`v1.2.0 ~ v1.2.1` (Build 3–4)**：新增 `FSD 智驾表现` 二级下钻页（`每日 / 每月 / 每年 / 全量` 四维聚合分析与横向可滚动防截断交互式柱状图）。
- **`v1.1.0` (Build 2)**：全新白昼/暗夜双主题极简设计系统、按钮独立内联 Loading 与底部拇指区悬浮轻提示。
