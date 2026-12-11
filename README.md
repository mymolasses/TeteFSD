# TeteFSD — 特斯拉 FSD 智驾统计 + CamCut 行车影像工作台 + TeslaMate 原生 iOS 客户端

专为国服 HW4 特斯拉车辆打造的原生 **iOS 16.0+ SwiftUI 客户端 + Fleet Telemetry 服务端套件**：
- **直连自建 Grafana / TeslaMate 数据源**：实时车况、电量、四轮胎压、历史行程列表、GCJ-02 纠偏高德轨迹地图、车速曲线、充电记录及 **每日/每月/每年/全量 FSD 智驾统计图表**。
- **内置仿 CamCut 极简行车影像工作台（100% 手机端离线处理）**：
  - 直读特斯拉 U 盘多路机位目录（6 路 HW4 机位）或单文件 `.mp4`，纯 Swift 解析车机内嵌 H.264/HEVC `BBBi` SEI Protobuf 遥测流；
  - 自动标记 **⚡ FSD 接管点** 与 **⚠ 急刹博弈点**，支持一键截取前后 15 秒；
  - 支持 **7 种多路机位合并布局预设**（`单主画面 / 右上画中画 / 左上画中画 / 主视+双盲区 / 上下双分屏 / 上主下双三拼 / 2×2 四宫格`）及各槽位机位独立切换；
  - 支持 **「最底下(视频外)」独立外延底栏（0% 画面遮挡）** + 4 种画面内悬浮位置、**`0% ~ 100%` 状态栏透明度调节**、**FSD/手动双色实时遥测折线图（车速 / 纵向 G 值 / 方向盘转角）** 与 **3D 车辆行驶预计轨迹光毯**，逐帧硬件合成导出高清 `.mp4`。
- **接入特斯拉官方 Fleet Telemetry 实时遥测流**：采集 `SelfDrivingMilesSinceReset`、`MilesSinceReset`、`SelfDrivingSoftwareVersion`，新行程结束自动计算 FSD 里程与占比并触发 **iOS 本地通知 + Bark 锁屏推送**。

---

## 目录结构

- `ios/` — **iOS 16.0+ 原生 SwiftUI 工程**
  - `TeteFSD.xcodeproj` — Xcode 工程文件
  - `Sources/TeteFSDCore/` — 核心数据模型、Grafana 列式解析器、GCJ-02 纠偏、MP4 SEI Protobuf 解析、3D 预计轨迹投影与多机位布局引擎（支持 `swift test`）
  - `App/` — 5 大核心标签页（`总览`、`行程`、`充电`、`影像`、`设置`）与 `AVVideoCompositing` 多轨硬件视频导出器
  - `scripts/release_ipa.sh` — 一键打包 `TeteFSD-v<版本号>-b<构建号>.ipa`（支持本地归档与 GitHub Actions CI）
- `.github/workflows/build-ipa.yml` — **GitHub Actions 云端自动测试与 IPA 编译流水线**
- `server/` — **服务端组件（Docker Compose 部署）**
  - `tetefsd-companion` (`app.py`, `fsd_calc.py`, `fleet_provision.py`) — 托管 EC `prime256v1` 公钥、国服 OAuth2 与 Partner 注册、MQTT 遥测落库、行程闭合 FSD 汇总与通知推送
  - `tetefsd-fleet-telemetry` (`tesla/fleet-telemetry:latest`) — 监听 `18443` 端口接收车机双向 TLS Protobuf 遥测流并转发至 `mosquitto:1883`
  - `tetefsd-http-proxy` (`tesla/vehicle-command:latest`) — 使用虚拟钥匙私钥对 `fleet_telemetry_config` 指令做 ECDH 加密签名

---

## 一、GitHub 云端自动编译产出 IPA（GitHub Actions）

本仓库已内置 [`.github/workflows/build-ipa.yml`](.github/workflows/build-ipa.yml) 流水线：
1. 每次推送到 `main` 分支，或在 GitHub 网页端进入 **Actions → Build iOS IPA → Run workflow** 手动触发，云端 `macos-latest` 节点会自动运行单元测试并编译生成 `TeteFSD-v<版本>-b<构建号>.ipa`。
2. 编译完成后，直接在当次 Action 运行页面的 **Artifacts** 区域即可一键下载 `.ipa` 安装包（支持 TrollStore / Asspp / AltStore / SideStore / Sideloadly / Feather 等侧载安装）。
3. 推送 `v*` 标签（如 `v1.4.0`）或手动触发时勾选 **「同时发布 IPA 到 GitHub Releases」**，流水线会自动将 `.ipa` 发布至仓库的 **Releases** 页面。
4. **隐私隔离设计**：代码库中不包含任何私人域名、Token、VIN 或密钥。如需在本地打包时自动预填个人服务器地址与 Token，可在本地创建已被 `.gitignore` 忽略的 `ios/App/Resources/LocalDefaults.plist`（或按需在 GitHub 仓库 `Settings -> Secrets and variables -> Actions` 中配置可选的 `DEFAULT_GRAFANA_URL`、`DEFAULT_GRAFANA_TOKEN`、`DEFAULT_COMPANION_URL`、`DEFAULT_DATASOURCE_UID`、`DEFAULT_VIN`）。

---

## 二、服务端部署与国服 `developer.tesla.cn` 配置步骤

1. 在服务器上复制 `server/.env.example` 为 `server/.env`（`.gitignore` 已忽略，切勿提交），填入你自己的域名 `PUBLIC_DOMAIN`、车辆 `DEFAULT_VIN`、数据库密码与 TLS 证书目录，然后执行 `docker compose up -d`。
2. 登录 **https://developer.tesla.cn** 创建应用：
   - **Allowed Origin**：`https://<你的域名>`
   - **Allowed Redirect URI**：`https://<你的域名>/tesla-fsd/oauth/callback`
   - **公钥验证地址**：`https://<你的域名>/.well-known/appspecific/com.tesla.3p.public-key.pem`
   - 勾选车辆数据、位置与车辆控制相关权限范围，获取 `Client ID` 与 `Client Secret`。
3. 打开 TeteFSD iOS App **「设置」** 页，填入你的 Grafana 地址、API Token、遥测服务地址及开发者凭据，按向导依次完成 **Partner 注册 → 车主账号 OAuth 授权 → 车内虚拟钥匙配对 → 一键开启车辆 FSD 实时遥测**。
