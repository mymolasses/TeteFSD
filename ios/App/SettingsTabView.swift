import SwiftUI
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

struct SettingsTabView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.openURL) private var openURL
    @AppStorage("tetefsd.themeMode") private var themeModeRaw: String = AppThemeMode.system.rawValue
    @AppStorage("tetefsd.syncAppIconWithTheme") private var syncAppIconWithTheme: Bool = true
    @AppStorage(DashcamExportFormatSpec.containerStorageKey) private var exportContainerRaw: String = DashcamExportContainer.mp4.rawValue
    @AppStorage(DashcamExportFormatSpec.codecStorageKey) private var exportCodecRaw: String = DashcamExportCodec.h264.rawValue
    @AppStorage(DashcamExportFormatSpec.resolutionStorageKey) private var exportResolutionRaw: String = DashcamExportResolution.hd1080p.rawValue

    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var vin = AppStore.bundledLocalDefault("DefaultVIN")
    @State private var barkURL = ""
    @State private var fsdActivatedDate = AppStore.bundledLocalDefault("DefaultFSDActivatedDate")
    @State private var fsdActivatedOdometer = ""
    @State private var showAdvancedCredentials = false
    @State private var expandChargingPrice = false
    @State private var expandBaseline = false
    @State private var expandVideoExport = false
    @State private var expandNotification = false
    @State private var expandFleet = false
    @State private var expandGrafana = false
    @State private var didInitExpansion = false
    @State private var showChangelogSheet = false
    @State private var pendingScrollTarget: String? = nil
    @State private var scrolledDistance: CGFloat = 0
    @State private var currentAltIconName: String? = nil

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(spacing: 16) {
                            UnifiedTabHeaderRow(title: "设置") {
                                EmptyView()
                            } trailing: {
                                Button {
                                    #if os(iOS)
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    #endif
                                    showChangelogSheet = true
                                } label: {
                                    UnifiedHeaderCapsuleLabel(icon: "clock.arrow.circlepath", title: "更新记录")
                                }
                                .buttonStyle(PressableScaleStyle())
                            }

                            // Reversed order as requested, with FSD 启用起点校准 placed at the very bottom:
                            aboutVersionCard
                            grafanaCard.id("settings-grafana")
                            fleetWizardCard.id("settings-fleet")
                            notificationCard.id("settings-notify")
                            videoExportFormatCard.id("settings-export")
                            chargingPriceCard.id("settings-tariff")
                            themeCard
                            fsdBaselineCard.id("settings-baseline")
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                        .padding(.bottom, 76)
                    }
                    .modifier(ReliableScrollOffsetModifier(scrolledY: $scrolledDistance))
                    .onChange(of: pendingScrollTarget) { target in
                        guard let target else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                scrollProxy.scrollTo(target, anchor: target == "settings-baseline" ? .bottom : .center)
                            }
                            pendingScrollTarget = nil
                        }
                    }
                }
                .background(TetePalette.canvas.ignoresSafeArea())

                PinnedCollapsedTabBar(title: "设置", scrolledDistance: scrolledDistance) {
                    Button {
                        #if os(iOS)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        #endif
                        showChangelogSheet = true
                    } label: {
                        UnifiedHeaderCapsuleLabel(icon: "clock.arrow.circlepath", title: "更新记录", compact: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showChangelogSheet) {
                AppChangelogSheet(currentVersionLabel: appVersionLabel)
            }
            .onAppear {
                syncFromFleetStatus()
                #if os(iOS)
                currentAltIconName = AppIconThemeManager.currentAlternateIconName
                #endif
            }
            .onChange(of: store.fleetStatus) { _ in
                syncFromFleetStatus()
            }
        }
    }

    private var themeCard: some View {
        return VStack(alignment: .leading, spacing: 14) {
            Text("外观、桌面图标与车辆名称")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TetePalette.textPrimary)

            HStack(spacing: 4) {
                ForEach(AppThemeMode.allCases) { mode in
                    let selected = (themeModeRaw == mode.rawValue)
                    Button {
                        #if os(iOS)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        #endif
                        withAnimation(.easeOut(duration: 0.22)) {
                            themeModeRaw = mode.rawValue
                        }
                        #if os(iOS)
                        if syncAppIconWithTheme {
                            AppIconThemeManager.apply(for: mode, onApplied: { name in
                                currentAltIconName = name
                            }, onError: { err in
                                store.showToast("切换桌面图标失败：\(err)", isError: true)
                            })
                        }
                        #endif
                    } label: {
                        Text(mode.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(selected ? TetePalette.textPrimary : TetePalette.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                Group {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(TetePalette.card)
                                    }
                                }
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 13, style: .continuous))

            #if os(iOS)
            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: 7) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        AppIconThemeManager.apply(alternateName: nil, onApplied: { name in
                            currentAltIconName = name
                        }, onError: { err in
                            store.showToast("切换桌面图标失败：\(err)", isError: true)
                        })
                    } label: {
                        FSDAppIconMiniPreview(
                            isDark: true,
                            size: 32,
                            isSelected: currentAltIconName == nil
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        AppIconThemeManager.apply(alternateName: "AppIconLight", onApplied: { name in
                            currentAltIconName = name
                        }, onError: { err in
                            store.showToast("切换桌面图标失败：\(err)", isError: true)
                        })
                    } label: {
                        FSDAppIconMiniPreview(
                            isDark: false,
                            size: 32,
                            isSelected: currentAltIconName == "AppIconLight"
                        )
                    }
                    .buttonStyle(.plain)
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    Text("桌面图标随主题联动")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text("默认曜石黑 · 切白昼/暗夜同步换标")
                        .font(.system(size: 11))
                        .foregroundStyle(TetePalette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Toggle("", isOn: $syncAppIconWithTheme)
                    .labelsHidden()
                    .tint(TetePalette.accent)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onChange(of: syncAppIconWithTheme) { enabled in
                if enabled {
                    let mode = AppThemeMode(rawValue: themeModeRaw) ?? .system
                    AppIconThemeManager.apply(for: mode, onApplied: { name in
                        currentAltIconName = name
                    }, onError: { err in
                        store.showToast("切换桌面图标失败：\(err)", isError: true)
                    })
                }
            }
            #endif

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("自定义车辆显示名称（首页与视频水印同步生效）")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(TetePalette.textSecondary)
                    Spacer()
                    if !store.customCarName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("恢复原名") {
                            store.customCarName = ""
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(TetePalette.accent)
                        .buttonStyle(.plain)
                    }
                }
                TextField(store.overview?.carName ?? "Model Y", text: $store.customCarName)
                    .font(.system(size: 14))
                    .foregroundStyle(TetePalette.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
        }
        .surfaceCard(padding: 18)
    }

    private var currentExportSpec: DashcamExportFormatSpec {
        DashcamExportFormatSpec(
            container: DashcamExportContainer(rawValue: exportContainerRaw) ?? .mp4,
            codec: DashcamExportCodec(rawValue: exportCodecRaw) ?? .h264,
            resolution: DashcamExportResolution(rawValue: exportResolutionRaw) ?? .hd1080p
        )
    }

    private var chargingPriceCard: some View {
        let schedule = store.chargeTariffSchedule
        let unitPrice = store.defaultChargeUnitPrice
        let badgeText: String = {
            if schedule.isEnabled {
                return String(format: "分时 ¥%.2f起", schedule.valleyPrice)
            }
            return unitPrice.map { String(format: "¥%.2f/度", $0) } ?? "未设置"
        }()
        let badgeColor: Color = (schedule.isEnabled || unitPrice != nil) ? TetePalette.emerald : TetePalette.textSecondary

        return VStack(alignment: .leading, spacing: 14) {
            collapsibleCardHeader(
                icon: "yensign.circle.fill",
                iconColor: TetePalette.price,
                title: "充电电价与计费",
                subtitle: "家充分时电价与快充/超充自动计费",
                badgeText: badgeText,
                badgeColor: badgeColor,
                isExpanded: $expandChargingPrice,
                scrollID: "settings-tariff"
            )

            if expandChargingPrice {
                Divider().overlay(TetePalette.hairline)
                ChargingTariffEditorSection()
            }
        }
        .surfaceCard(padding: 18)
    }

    private var videoExportFormatCard: some View {
        let spec = currentExportSpec
        let compactBadge = "\(spec.container.shortBadge) · \(spec.resolution.rawValue.uppercased())"
        return VStack(alignment: .leading, spacing: 14) {
            collapsibleCardHeader(
                icon: "film.stack",
                iconColor: TetePalette.accent,
                title: "影像导出格式",
                subtitle: "封装容器、硬件编码与输出分辨率",
                badgeText: compactBadge,
                badgeColor: TetePalette.accent,
                isExpanded: $expandVideoExport,
                scrollID: "settings-export"
            )

            if expandVideoExport {
                Divider().overlay(TetePalette.hairline)
                VideoExportFormatEditorSection()
            }
        }
        .surfaceCard(padding: 18)
    }

    private var fsdBaselineCard: some View {
        let resolvedOdo = store.fsdSummary?.fsdActivatedOdometerKm ?? store.fleetStatus?.fsdActivatedOdometerKm
        let currentOdo = store.fsdSummary?.currentOdometerKm ?? store.fleetStatus?.currentOdometerKm
        let badgeText: String = {
            if let resolvedOdo {
                return String(format: "起点 %.0fkm", resolvedOdo)
            }
            let trimmed = fsdActivatedDate.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "待设置" : trimmed
        }()

        return VStack(alignment: .leading, spacing: 14) {
            collapsibleCardHeader(
                icon: "flag.checkered",
                iconColor: TetePalette.accent,
                title: "FSD 启用起点校准",
                subtitle: "剔除开通前里程，还原真实占比",
                badgeText: badgeText,
                badgeColor: TetePalette.accent,
                isExpanded: $expandBaseline,
                scrollID: "settings-baseline"
            )

            if expandBaseline {
                Divider().overlay(TetePalette.hairline)

                recessedField(title: "FSD 正式启用日期 (YYYY-MM-DD)", placeholder: "例如 2026-11-21", text: $fsdActivatedDate)
                recessedField(
                    title: "启用起点车机总表显 (km，留空自动按日期从数据库反查)",
                    placeholder: resolvedOdo.map { String(format: "已自动匹配 %.2f km", $0) } ?? "留空自动反查",
                    text: $fsdActivatedOdometer
                )

                if let resolvedOdo, let currentOdo {
                    Text(String(format: "当前车机总表显 %.2f km − 启用起点 %.2f km = 启用后总行驶 %.2f km", currentOdo, resolvedOdo, max(0, currentOdo - resolvedOdo)))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(TetePalette.textSecondary)
                }

                TeteActionButton(title: "保存 FSD 统计起点", variant: .secondary) {
                    try await saveCredentialsAction()
                }
            }
        }
        .surfaceCard(padding: 18)
    }

    private var notificationCard: some View {
        let savedBark = store.fleetStatus?.barkURL ?? ""
        let trimmedBark = barkURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let barkConfigured = !savedBark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let badgeText = barkConfigured ? "秒推已就绪" : (store.notificationsAuthorized ? "本地通知" : "未授权")
        let badgeColor: Color = barkConfigured ? TetePalette.emerald : (store.notificationsAuthorized ? TetePalette.accent : Color.orange)

        return VStack(alignment: .leading, spacing: 14) {
            collapsibleCardHeader(
                icon: "bell.badge.fill",
                iconColor: badgeColor,
                title: "行程 FSD 秒级推送",
                subtitle: "驻车自动结算占比并锁屏推送",
                badgeText: badgeText,
                badgeColor: badgeColor,
                isExpanded: $expandNotification,
                scrollID: "settings-notify"
            )

            if expandNotification {
                Divider().overlay(TetePalette.hairline)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "bolt.badge.clock.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(TetePalette.accent)
                            .padding(.top, 1)
                        Text("为什么锁屏关闭 App 后需要 Bark 才能秒推：商业上架 App 拥有苹果官方 APNs 远程唤醒证书，而侧载签名的 IPA 在锁屏约 30 秒后会被 iOS 冻结后台长连接。绑定免费的 App Store「Bark」地址后，服务端挂 P 档即走苹果官方 APNs 通道 1 秒锁屏弹窗，点击通知直达 TeteFSD「行程」页。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(TetePalette.textSecondary)
                            .lineSpacing(2.8)
                    }

                    Button {
                        if let url = URL(string: "https://apps.apple.com/cn/app/bark-customed-notifications/id1403753865") {
                            openURL(url)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.forward.app.fill")
                                .font(.system(size: 12))
                            Text("去 App Store 获取 Bark（免费开源 · 复制地址填入下方）")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(TetePalette.accent)
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                recessedField(title: "Bark 锁屏秒推地址（强烈推荐）", placeholder: "https://api.day.app/你的Key", text: $barkURL)

                if trimmedBark != savedBark {
                    TeteActionButton(title: "保存 Bark 秒推地址", variant: .primary) {
                        try await saveCredentialsAction()
                    }
                }

                TeteActionButton(title: "发送测试行程 FSD 通知", variant: .secondary) {
                    await store.sendTestNotification()
                }
            }
        }
        .surfaceCard(padding: 18)
    }

    private var fleetWizardCard: some View {
        let flt = store.fleetStatus
        let doneSteps = [
            flt?.hasClientSecret == true,
            flt?.partnerRegistered == true,
            flt?.oauthConnected == true,
            flt?.keyPaired == true
        ].filter { $0 }.count
        let fleetReady = (flt?.telemetryConfigured == true) || (doneSteps == 4)
        let badgeText = (flt?.telemetryConfigured == true) ? "遥测已激活" : "\(doneSteps)/4 已就绪"
        let badgeColor: Color = fleetReady ? TetePalette.emerald : TetePalette.accent

        return VStack(alignment: .leading, spacing: 16) {
            collapsibleCardHeader(
                icon: "antenna.radiowaves.left.and.right",
                iconColor: badgeColor,
                title: "国服 Fleet 实时遥测",
                subtitle: "虚拟钥匙配对与智驾里程订阅",
                badgeText: badgeText,
                badgeColor: badgeColor,
                isExpanded: $expandFleet,
                scrollID: "settings-fleet"
            )

            if expandFleet {
                Divider().overlay(TetePalette.hairline)

                HStack {
                    Text("接入状态清单")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(TetePalette.textSecondary)
                    Spacer()
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) {
                            showAdvancedCredentials.toggle()
                        }
                    } label: {
                        Text(showAdvancedCredentials ? "收起凭据" : "凭据参数")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(TetePalette.accent)
                    }
                    .buttonStyle(.plain)
                }

                VStack(spacing: 10) {
                    statusCheckRow(label: "1. 域名公钥与 7 项车队权限", ok: flt?.hasClientSecret == true, statusText: (flt?.hasClientSecret == true) ? "已就绪" : "待配置")
                    Divider().overlay(TetePalette.hairline)
                    statusCheckRow(label: "2. 国服 Partner 域名注册", ok: flt?.partnerRegistered == true, statusText: (flt?.partnerRegistered == true) ? "已注册" : "待注册")
                    Divider().overlay(TetePalette.hairline)
                    statusCheckRow(label: "3. 车主账号 OAuth 授权", ok: flt?.oauthConnected == true, statusText: (flt?.oauthConnected == true) ? "已授权" : "待授权")
                    Divider().overlay(TetePalette.hairline)
                    statusCheckRow(label: "4. 车机虚拟钥匙写入", ok: flt?.keyPaired == true, statusText: (flt?.keyPaired == true) ? "已配对" : "待车内配对")
                }
                .padding(14)
                .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                if showAdvancedCredentials {
                    VStack(spacing: 10) {
                        recessedField(title: "Client ID", placeholder: "developer.tesla.cn Client ID", text: $clientID)
                        recessedSecureField(
                            title: "Client Secret",
                            placeholder: (flt?.hasClientSecret == true) ? "已保存在服务器，留空不修改" : "输入 Client Secret",
                            text: $clientSecret
                        )
                        recessedField(title: "车辆 VIN", placeholder: "LRW...", text: $vin)

                        TeteActionButton(title: "保存凭据并注册 Partner", variant: .secondary) {
                            do {
                                try await saveCredentialsAction()
                                try await store.companion.registerPartner(config: store.config)
                                await store.refreshAll()
                                store.showToast("凭据已保存且国服域名注册成功")
                            } catch {
                                store.showToast(error.localizedDescription, isError: true)
                                throw error
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                VStack(spacing: 10) {
                    TeteActionButton(
                        title: "授权特斯拉国服车主账号",
                        doneBadge: flt?.oauthConnected == true,
                        variant: .secondary
                    ) {
                        do {
                            let url = try await store.companion.fetchOAuthAuthorizeURL(config: store.config)
                            openURL(url)
                        } catch {
                            store.showToast(error.localizedDescription, isError: true)
                            throw error
                        }
                    }

                    HStack(spacing: 10) {
                        TeteActionButton(
                            title: "车内配对虚拟钥匙",
                            doneBadge: flt?.keyPaired == true,
                            variant: .secondary
                        ) {
                            let fallbackDomain: String = {
                                let localDom = AppStore.bundledLocalDefault("DefaultDomain")
                                if !localDom.isEmpty { return localDom }
                                if let host = URL(string: store.config.companionURL)?.host, !host.isEmpty {
                                    return host
                                }
                                return ""
                            }()
                            let raw = flt?.virtualKeyURL ?? (fallbackDomain.isEmpty ? "" : "https://www.tesla.cn/_ak/\(fallbackDomain)")
                            if !raw.isEmpty, let url = URL(string: raw) {
                                openURL(url)
                            } else {
                                store.showToast("请先配置 FSD 遥测服务域名", isError: true)
                            }
                        }

                        TeteActionButton(title: "刷新钥匙", variant: .secondary) {
                            struct KeyNotPaired: Error {}
                            do {
                                let paired = try await store.companion.checkKeyPaired(config: store.config)
                                await store.refreshAll()
                                store.showToast(
                                    paired ? "车机虚拟钥匙已配对成功" : "尚未检测到钥匙，请坐进车内连蓝牙配对",
                                    isError: !paired
                                )
                                if !paired {
                                    throw KeyNotPaired()
                                }
                            } catch is KeyNotPaired {
                                throw KeyNotPaired()
                            } catch {
                                store.showToast(error.localizedDescription, isError: true)
                                throw error
                            }
                        }
                        .frame(width: 112)
                    }

                    TeteActionButton(
                        title: "一键开启车辆 FSD 实时遥测",
                        doneBadge: flt?.telemetryConfigured == true,
                        variant: .primary
                    ) {
                        do {
                            try await store.companion.enableVehicleTelemetry(config: store.config)
                            await store.refreshAll()
                            store.showToast("车辆 FSD 实时遥测已成功开启")
                        } catch {
                            store.showToast(error.localizedDescription, isError: true)
                            throw error
                        }
                    }
                }

                Text("配对虚拟钥匙时请坐在车内、关闭手机 VPN，并保持 Tesla App 手机钥匙蓝牙处于已连接状态；若车机连接了自定义 DNS/防火墙，请放行你的遥测服务域名。")
                    .font(.system(size: 12))
                    .foregroundStyle(TetePalette.textSecondary)
                    .lineSpacing(3)
            }
        }
        .surfaceCard(padding: 18)
    }

    private var grafanaCard: some View {
        let configured = store.config.isConfigured
        let badgeColor: Color = configured ? TetePalette.emerald : Color.orange

        return VStack(alignment: .leading, spacing: 14) {
            collapsibleCardHeader(
                icon: "server.rack",
                iconColor: badgeColor,
                title: "Grafana 数据连接",
                subtitle: "TeslaMate 数据源与遥测网关",
                badgeText: configured ? "已连接" : "待配置",
                badgeColor: badgeColor,
                isExpanded: $expandGrafana,
                scrollID: "settings-grafana"
            )

            if expandGrafana {
                Divider().overlay(TetePalette.hairline)

                recessedField(title: "Grafana 地址", placeholder: "https://grafana.example.com", text: $store.config.grafanaURL)
                recessedSecureField(title: "API Token", placeholder: "glsa_...", text: $store.config.grafanaToken)
                recessedField(title: "FSD 遥测服务地址", placeholder: "https://telemetry.example.com/tesla-fsd", text: $store.config.companionURL)

                TeteActionButton(title: "测试连接并同步数据", variant: .secondary) {
                    do {
                        let msg = try await store.grafana.testConnection(config: store.config)
                        await store.refreshAll()
                        store.startSSEListener()
                        store.showToast(msg)
                    } catch {
                        store.showToast(error.localizedDescription, isError: true)
                        throw error
                    }
                }
            }
        }
        .surfaceCard(padding: 18)
    }

    private var appVersionLabel: String {
        let ver = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.9.6"
        let build = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "36"
        return "v\(ver) (Build \(build))"
    }

    private var aboutVersionCard: some View {
        let fsdVer = store.fsdSummary?.fsdVersion
        return Button {
            #if os(iOS)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
            showChangelogSheet = true
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(TetePalette.accentSoft)
                            .frame(width: 36, height: 36)
                        Image(systemName: "sparkles")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(TetePalette.accent)
                    }

                    VStack(alignment: .leading, spacing: 3.5) {
                        HStack(spacing: 6) {
                            Text("关于 TeteFSD")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(TetePalette.textPrimary)
                            Text("更新记录")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(TetePalette.emerald)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(TetePalette.emerald.opacity(0.14), in: Capsule())
                        }
                        Text("查看近期版本更新与修改记录")
                            .font(.system(size: 11.8))
                            .foregroundStyle(TetePalette.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    HStack(alignment: .center, spacing: 5) {
                        Text(appVersionLabel)
                            .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(TetePalette.accentSoft, in: Capsule())
                            .foregroundStyle(TetePalette.accent)
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(TetePalette.textTertiary)
                    }
                }

                if let fsdVer, !fsdVer.isEmpty {
                    let formatted = fsdVer.hasPrefix("202") ? "固件 \(fsdVer)" : (fsdVer.lowercased().hasPrefix("v") ? "FSD \(fsdVer)" : "FSD v\(fsdVer)")
                    Divider().overlay(TetePalette.hairline)
                    HStack {
                        Text("当前绑定车辆智驾版本")
                            .font(.system(size: 12.5))
                            .foregroundStyle(TetePalette.textSecondary)
                        Spacer()
                        Text(formatted)
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(TetePalette.textPrimary)
                    }
                }
            }
            .contentShape(Rectangle())
            .surfaceCard(padding: 18)
        }
        .buttonStyle(PressableScaleStyle())
    }

    private func statusCheckRow(label: String, ok: Bool, statusText: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(TetePalette.textSecondary)
            Spacer()
            HStack(spacing: 4) {
                if ok {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                }
                Text(statusText)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(ok ? TetePalette.emerald : TetePalette.textTertiary)
        }
    }

    private func recessedField(title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(TetePalette.textSecondary)
            TextField(placeholder, text: text)
                .font(.system(size: 14))
                .foregroundStyle(TetePalette.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
    }

    private func recessedSecureField(title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(TetePalette.textSecondary)
            SecureField(placeholder, text: text)
                .font(.system(size: 14))
                .foregroundStyle(TetePalette.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
    }

    private func collapsibleCardHeader(
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String,
        badgeText: String,
        badgeColor: Color,
        isExpanded: Binding<Bool>,
        scrollID: String? = nil
    ) -> some View {
        Button {
            let willExpand = !isExpanded.wrappedValue
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                isExpanded.wrappedValue.toggle()
            }
            if willExpand, let scrollID {
                pendingScrollTarget = scrollID
            }
        } label: {
            HStack(alignment: .center, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(iconColor.opacity(0.14))
                        .frame(width: 36, height: 36)
                    Image(systemName: icon)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(iconColor)
                }

                VStack(alignment: .leading, spacing: 3.5) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)

                    Text(subtitle)
                        .font(.system(size: 11.8))
                        .foregroundStyle(TetePalette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(alignment: .center, spacing: 5) {
                    Text(badgeText)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 3.5)
                        .background(badgeColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(badgeColor)
                        .fixedSize(horizontal: true, vertical: false)

                    Image(systemName: isExpanded.wrappedValue ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(TetePalette.textTertiary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func syncFromFleetStatus() {
        if !didInitExpansion {
            didInitExpansion = true
            if !store.config.isConfigured {
                expandGrafana = true
            }
        }
        guard let flt = store.fleetStatus else { return }
        if clientID.isEmpty { clientID = flt.clientID }
        if !flt.vin.isEmpty { vin = flt.vin }
        if barkURL.isEmpty { barkURL = flt.barkURL }
        if let act = flt.fsdActivatedDate, !act.isEmpty {
            fsdActivatedDate = act
        }
    }

    private func saveCredentialsAction() async throws {
        do {
            _ = try await store.companion.saveFleetConfig(
                config: store.config,
                clientID: clientID,
                clientSecret: clientSecret,
                vin: vin,
                barkURL: barkURL,
                fsdActivatedDate: fsdActivatedDate.trimmingCharacters(in: .whitespacesAndNewlines),
                fsdActivatedOdometerKm: fsdActivatedOdometer.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            clientSecret = ""
            await store.refreshAll()
            store.showToast("配置已保存并更新 FSD 统计起点")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
            throw error
        }
    }
}

struct ChargingTariffEditorSection: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        let schedule = store.chargeTariffSchedule
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        store.chargeTariffSchedule.isEnabled = true
                    }
                } label: {
                    Text("智能分时 + 快/超充")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(schedule.isEnabled ? Color.white : TetePalette.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(schedule.isEnabled ? TetePalette.emerald : TetePalette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        store.chargeTariffSchedule.isEnabled = false
                    }
                } label: {
                    Text("统一固定单价")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(!schedule.isEnabled ? Color.white : TetePalette.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(!schedule.isEnabled ? TetePalette.accent : TetePalette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            if schedule.isEnabled {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("家充分时电价（按充电时段自动计费）")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(TetePalette.textSecondary)
                        Spacer()
                        if schedule != .hubeiStateGridDefault {
                            Button("恢复默认") {
                                store.chargeTariffSchedule = .hubeiStateGridDefault
                                store.showToast("已恢复国网湖北居民分时 + 快1.0/超1.5默认电价")
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(TetePalette.accent)
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(spacing: 6) {
                        tariffRateRow(
                            badge: "谷段",
                            tint: TetePalette.emerald,
                            slot: "23:00 - 次日07:00",
                            value: $store.chargeTariffSchedule.valleyPrice
                        )
                        tariffRateRow(
                            badge: "平段",
                            tint: TetePalette.accent,
                            slot: "07:00 - 17:00",
                            value: $store.chargeTariffSchedule.flatPrice
                        )
                        tariffRateRow(
                            badge: "峰段",
                            tint: Color.orange,
                            slot: "17:00-20:00 / 22:00-23:00",
                            value: $store.chargeTariffSchedule.peakPrice
                        )
                        tariffRateRow(
                            badge: "尖段",
                            tint: Color.red,
                            slot: "20:00 - 22:00",
                            value: $store.chargeTariffSchedule.sharpPeakPrice
                        )
                    }

                    Text("公共直流桩默认单价（元 / 度）")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(TetePalette.textSecondary)
                        .padding(.top, 4)

                    VStack(spacing: 6) {
                        tariffRateRow(
                            badge: "快充",
                            tint: TetePalette.accent,
                            slot: "第三方公共直流快充桩",
                            value: $store.chargeTariffSchedule.fastDCPrice
                        )
                        tariffRateRow(
                            badge: "超充",
                            tint: Color.red,
                            slot: "特斯拉超级充电站",
                            value: $store.chargeTariffSchedule.superchargerPrice
                        )
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("全局统一充电单价（元 / kWh）")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(TetePalette.textSecondary)
                        Spacer()
                        if !store.defaultChargeUnitPriceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("清空单价") {
                                store.defaultChargeUnitPriceText = ""
                            }
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(TetePalette.accent)
                            .buttonStyle(.plain)
                        }
                    }

                    TextField("例如 0.58（所有未单独改价记录统一按此单价计算）", text: $store.defaultChargeUnitPriceText)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .foregroundStyle(TetePalette.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("计费电量基准")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(TetePalette.textPrimary)
                HStack(spacing: 6) {
                    ForEach(ChargeBillingBasis.allCases) { basis in
                        let selected = (store.chargeBillingBasis == basis)
                        Button {
                            #if os(iOS)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            #endif
                            store.chargeBillingBasis = basis
                        } label: {
                            Text(basis.title)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(selected ? Color.white : TetePalette.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(selected ? TetePalette.accent : TetePalette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Text("提示：系统自动识别交流家充（按跨时段比例精确加权）、直流快充与超充；在「充电」列表中点击任意记录的费用仍可单独修改单价或总费用。")
                .font(.system(size: 11))
                .foregroundStyle(TetePalette.textSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            if !store.chargeCostOverrides.isEmpty {
                Button {
                    store.chargeCostOverrides = [:]
                    store.showToast("已恢复全部单笔自定义费用为自动计费")
                } label: {
                    Text("已自定义 \(store.chargeCostOverrides.count) 笔记录费用 · 点击全部恢复自动计费")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.orange)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func tariffRateRow(badge: String, tint: Color, slot: String, value: Binding<Double>) -> some View {
        HStack(spacing: 8) {
            Text(badge)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(tint.opacity(0.14), in: Capsule())
                .fixedSize(horizontal: true, vertical: false)

            Text(slot)
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(TetePalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 6)

            HStack(alignment: .center, spacing: 3) {
                Text("¥")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(tint)
                    .fixedSize(horizontal: true, vertical: false)
                TextField("0.00", value: value, format: .number.precision(.fractionLength(2...4)))
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 13.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(TetePalette.textPrimary)
                    .frame(width: 50)
                Text("/度")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(TetePalette.textSecondary)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 8.5)
            .padding(.vertical, 5)
            .background(TetePalette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct VideoExportFormatEditorSection: View {
    @AppStorage(DashcamExportFormatSpec.containerStorageKey) private var exportContainerRaw: String = DashcamExportContainer.mp4.rawValue
    @AppStorage(DashcamExportFormatSpec.codecStorageKey) private var exportCodecRaw: String = DashcamExportCodec.h264.rawValue
    @AppStorage(DashcamExportFormatSpec.resolutionStorageKey) private var exportResolutionRaw: String = DashcamExportResolution.hd1080p.rawValue

    private var spec: DashcamExportFormatSpec {
        DashcamExportFormatSpec(
            container: DashcamExportContainer(rawValue: exportContainerRaw) ?? .mp4,
            codec: DashcamExportCodec(rawValue: exportCodecRaw) ?? .h264,
            resolution: DashcamExportResolution(rawValue: exportResolutionRaw) ?? .hd1080p
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("当前生效导出规格")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(TetePalette.textSecondary)
                Text(spec.detailDescription)
                    .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(TetePalette.textPrimary)
                Text("保留记录仪原片帧率（~36fps）、音轨及 FastStart 流媒体秒开元数据。")
                    .font(.system(size: 11))
                    .foregroundStyle(TetePalette.textTertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                Text("1. 视频封装文件格式")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(TetePalette.textPrimary)
                HStack(spacing: 6) {
                    ForEach(DashcamExportContainer.allCases) { item in
                        let selected = (spec.container == item)
                        Button {
                            exportContainerRaw = item.rawValue
                        } label: {
                            Text(item.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(selected ? Color.white : TetePalette.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(selected ? TetePalette.accent : TetePalette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text(spec.container.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(TetePalette.textSecondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("2. 视频硬件编码格式")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(TetePalette.textPrimary)
                HStack(spacing: 6) {
                    ForEach(DashcamExportCodec.allCases) { item in
                        let selected = (spec.codec == item)
                        Button {
                            exportCodecRaw = item.rawValue
                        } label: {
                            Text(item.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(selected ? Color.white : TetePalette.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(selected ? TetePalette.accent : TetePalette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text(spec.codec.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(TetePalette.textSecondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("3. 输出分辨率画质")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(TetePalette.textPrimary)
                HStack(spacing: 6) {
                    ForEach(DashcamExportResolution.allCases) { item in
                        let selected = (spec.resolution == item)
                        Button {
                            exportResolutionRaw = item.rawValue
                        } label: {
                            Text(item.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(selected ? Color.white : TetePalette.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(selected ? TetePalette.accent : TetePalette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text(spec.resolution.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(TetePalette.textSecondary)
            }
        }
    }
}

struct VideoExportSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VideoExportFormatEditorSection()
                        .surfaceCard(padding: 18)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            .background(TetePalette.canvas.ignoresSafeArea())
            .navigationTitle("视频导出格式与画质设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .font(.system(size: 15, weight: .semibold))
                }
            }
        }
    }
}

struct ChargingPriceSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ChargingTariffEditorSection()
                        .surfaceCard(padding: 18)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            .background(TetePalette.canvas.ignoresSafeArea())
            .navigationTitle("充电电价查看与设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .font(.system(size: 15, weight: .semibold))
                }
            }
        }
    }
}

private struct AppChangelogEntry: Identifiable {
    let version: String
    let build: String
    let subtitle: String
    let isLatest: Bool
    let highlights: [String]
    var id: String { version }
}

private struct AppChangelogSheet: View {
    @Environment(\.dismiss) private var dismiss
    let currentVersionLabel: String

    private let entries: [AppChangelogEntry] = [
        AppChangelogEntry(
            version: "v2.0.1",
            build: "Build 41",
            subtitle: "轨迹地图升级原生 Metal GPU 纯矢量渲染 · 彻底根除缩放瞬间变粗与低清像素感",
            isLatest: true,
            highlights: [
                "全面重构为 Apple VectorKit 原生 Metal GPU 纯矢量多层轨迹引擎（MKMultiPolylineRenderer · shouldRasterize = false）：彻底淘汰旧版自定义 MKOverlayRenderer 的 CPU 瓦片位图缓存（CATiledLayer），双指捏合缩小或放大地图的每一帧均以 120Hz 3x 视网膜矢量实时光栅化，彻底消除缩放瞬间的轨迹变粗膨胀与低清马赛克像素感。",
                "全局底衬合并与匝道加减速平滑细分：将所有轨迹的双层护城河描边置于全部彩虹色芯底层统一矢量绘制，消除多段重叠路口处的白边切割感与半透明圆头接缝暗点；对加减速跨度路段自动细分插值，确保 38 档反转彩虹车速光谱丝滑过渡。",
                "四档跨尺度视野线宽自适应：按街区、城际、省域、全国四档视野跨度自动收敛轨迹与护城河线宽比例，缩放到省市大视野时轨迹依然纤细清晰不糊成团。"
            ]
        ),
        AppChangelogEntry(
            version: "v2.0.0",
            build: "Build 40",
            subtitle: "反转方案 4 无级彩虹车速轨迹（最快翠绿）· 四档地图风格一键切换 · 双层护城河反差描边与行进方向箭头",
            isLatest: false,
            highlights: [
                "全新无级连续彩虹车速轨迹与光谱图例（反转方案 4，高速最快段采用极速翡翠绿）：将实时车速（0 ~ 110+ km/h）细分为 40 档连续高饱和光谱插值——由低速拥堵「烈焰绯红」经市区「亮琥珀橙 / 明快琥珀金」、快速路「皇家宝蓝 / 深海蔚蓝 / 极光青碧」丝滑渐变至高速最快「极速鲜翠绿」，左下角同步配备 0 ~ 110+ km/h 连续彩虹渐变图例胶囊。",
                "新增四档地图底图风格切换（默认「极简浅灰」）：单程详情、多段行程汇总与首页车辆位置地图右上角均新增底图风格菜单（极简浅灰 / 暗夜深邃 / 标准彩色 / 卫星实景），全站联动记忆；默认极简浅灰底图自动淡化绿地公园与干扰 POI 标签，彻底消除轨迹与地图绿地撞色重合。",
                "双层护城河高反差隔离描边 + 行进方向微箭头 + 百段轨迹极速渲染：为轨迹外侧定制自适应双层反差护城河（浅色/卫星底图采用炭黑柔影+纯白隔离环，暗夜底图采用曜石黑外环+亮银内缘），无论何种底图均清晰悬浮；沿线自动叠加避让起终点的纯白行进方向微箭头（›），并引入屏幕空间亚像素顶点抽稀与速度分桶合批，40+ 段万点轨迹流畅瞬绘。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.9.9",
            build: "Build 39",
            subtitle: "地图精简为纯粹实时车速路线 · 区间 FSD 汇总卡片与展开大图全面补齐区间时间展示",
            isLatest: false,
            highlights: [
                "精简地图为纯粹的五档实时车速渐变路线：鉴于特斯拉云端仅推送 1 英里累计里程表、不含秒级 FSD 开关状态，彻底移除单程详情与多段行程汇总地图中的 FSD 路线着色、手动接管估算标点与展开列表，地图界面回归清爽纯粹的实时车速路线与极速锚点。",
                "「区间 FSD 汇总」卡片新增区间时间胶囊：与单程详情卡片 1:1 呼应，在「区间 FSD 汇总」标题右侧清晰展示当前统计区间起止时间（智能适配单日、多日与自定义精确时分格式），右侧 2×2 矩阵同步展示 0.01 km 精度里程与段数耗时。",
                "展开地图「大图」时同步展示行程/区间时间：在单程详情与多段汇总页点击「大图」放大地图时，地图左上角自动浮现半透明时间胶囊，且下方统计卡片顶栏时间亦保持同屏可见，查看大图或截图时时间信息一目了然。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.9.8",
            build: "Build 38",
            subtitle: "多段行程汇总 1:1 均衡重构 · 全站里程精确至 0.01 km · 地图接管文字/圆点开关与点击气泡 · 接管列表折叠 & 分包配对零误报校准",
            isLatest: false,
            highlights: [
                "重构「多段行程路线与智驾汇总」卡片 1:1 对齐单程详情：升级为左侧大字号占比+版本胶囊、右侧等高 2×2 内嵌遥测矩阵（智驾里程 / 已遥测或区间总计 / 手动接管 / 累计耗时），并将全站单程、多程、列表与总览里程统一精确到小数点后两位（0.01 km）。",
                "地图新增「💬 接管提示 ⇄ ● 仅标点」切换开关与点击详情气泡：单程详情与多段汇总地图左上角均支持一键隐藏悬浮文字气泡；关闭后在橙色高亮接管路段上仅保留精巧的白环橙芯标点，手指点击任意圆点即可弹出接管阶段、时刻、持续时长与精确距离气泡。",
                "手动接管汇总支持一键「展开 / 收起」：单程详情与多段汇总默认以单行汇总展示「共 X 处手动接管 · 累计时长与里程」，点击即可展开或收起逐条接管明细并支持一键地图聚焦定位。",
                "彻底根除假接管、0m 幽灵记录与地库泊车漏定（ManualTakeoverLocator v2）：新增 1 英里双主题 MQTT 分包（MilesSinceReset 与 SelfDrivingMilesSinceReset 间隔到达）成对合并、车机唤醒 (0,0) 脏包过滤、25 米硬件浮点噪声硬下限、红绿灯常规驻车剔除及终点地下车库离线泊车尾段延展，精准还原真实接管位置。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.9.7",
            build: "Build 37",
            subtitle: "行程详情新增 FSD 着色切换 · 全场景地图手动接管高对比高亮与时长气泡 · FSD 统计卡片 1:1 左右均衡重构",
            isLatest: false,
            highlights: [
                "行程详情地图新增「FSD着色 ⇄ 车速着色」一键秒切：单点零延迟切换轨迹着色模式，已记录 FSD 遥测的行程默认开启 FSD 着色，并配备右上角全览复位与展开大图按钮。",
                "全场景 FSD 地图手动接管重点标出与接管时长气泡：针对高占比智驾行程中极短手动接管路段（如数十米泊车或路口介入）难以辨识的问题，结合遥测表显采样与运动学轨迹定位引擎，在单段详情与多段汇总地图的蓝色 FSD 路径之上叠加纯白分隔外环 + 烈焰橙高对比轨迹 + 靶心雷达锚点，并悬浮标注「⚠ 接管 XX秒 · XXm」气泡。",
                "重构「FSD 智驾统计」左右对称均衡布局 & 接管时长说明条：将左侧大字号占比与版本胶囊，与右侧等高 2×2 内嵌数据矩阵（智驾里程 / 全程总计 / 手动接管 / 耗时·电量）1:1 对称排布，彻底消除右侧空白感；进度条保底高亮手动接管橙色尾段，并新增可交互手动接管时刻、时长与距离说明栏（点击「定位路段」直接放大聚焦至地图接管位置）。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.9.6",
            build: "Build 36",
            subtitle: "375pt/393pt 全屏零截断回归修复 · 行程详情 FSD 统计双栏对齐重排 · 首页车名与固件双行舒展布局",
            isLatest: false,
            highlights: [
                "修复「行程详情」FSD 智驾统计标题被 HStack 均分截断问题：升级为纯粹的「左标题 ↔ 右起止时间」双栏顶栏，将 FSD 版本号胶囊下移至左侧大字号百分比正下方，与右侧里程及接管/时长/电量双行严格水平呼应。",
                "修复锁定屏幕真实宽度后首页车名、通行效率与数据网格的潜在截断：将首页固件版本号移至车名正下方状态行（与同步时间、FSD 版本号同行并排），精简通行效率与 15 项 3×5 数据矩阵标签，并通过本地 375pt / 393pt 双视口渲染回归测试验证全屏 0 省略号。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.9.5",
            build: "Build 35",
            subtitle: "修复首页横向溢出放大问题 · 行程详情 FSD 统计新增起止时间与精简排版 · 默认桌面图标升级曜石黑款",
            isLatest: false,
            highlights: [
                "修复首页「总览」在 5 种车辆状态同时出现时横向撑宽放大的问题：将「近 24 小时车辆状态」图例升级为自适应流式换行布局（FlowHStackLayout），并为首页滚动容器锁定物理屏幕视口宽度，彻底杜绝内容撑出屏幕左右边缘。",
                "重构「行程详情」页面与 FSD 智驾统计卡片：在「FSD 智驾统计」标题右侧新增行程日期与起止时间胶囊（展开地图大图时亦可一眼查看完整行程时间），将起止路线提炼为行程统计顶部全宽时间线并优化为对称 3×5 精简数据矩阵（消除重复地址格）。",
                "默认桌面图标升级为「曜石黑底 + 纯白方向盘」：安装包默认主图标改为暗夜黑色款，同时完整保留白昼（白底蓝盘）与暗夜（黑底白盘）双主题切换逻辑。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.9.4",
            build: "Build 34",
            subtitle: "全新现代极简 FSD 智驾方向盘双主题桌面图标 · 支持随系统日夜与 App 外观联动切换",
            isLatest: false,
            highlights: [
                "全新设计现代极简 FSD 智驾方向盘图标（4096×4096 矢量超采样）：白昼版采用「苹果陶瓷霜白底 + 电光蓝精雕方向盘」，暗夜版采用「1:1 等大对称曜石纯黑底 + 纯白方向盘」，日夜切换零位移跳动。",
                "支持双重主题图标切换：适配 iOS 18 / iOS 26 原生双外观桌面图标（跟随系统深浅色桌面无感自动切换），并在「设置 → 外观、桌面图标与车辆名称」中支持随白昼/暗夜主题联动或点选切换桌面图标。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.9.3",
            build: "Build 33",
            subtitle: "精简首页「最近一次行程」标题、今日胶囊与单程摘要 · 彻底消除文字截断与折行",
            isLatest: false,
            highlights: [
                "精简首页「最近一次行程」标题与今日胶囊：将过长的 9 字标题精简为与下方对称的「最近一次行程」，右上角升级为单行不折行的「今日X段 · X.Xkm ›」快捷跳转胶囊（去除与上方今日看板重复的 FSD% 叠加），标题与胶囊均 100% 完整展示。",
                "优化最近行程单程时间与均速排版：统一精简为「MM/dd HH:mm · XX分 · 均速XXkm/h」与紧凑「FSD 100%」徽标，彻底消除「均速 16 k...」尾部截断。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.9.2",
            build: "Build 32",
            subtitle: "地图左上角精简为单按钮零延迟切换 · 多段汇总每日分布图 X 轴防截断滑动重构",
            isLatest: false,
            highlights: [
                "地图左上角精简为单按钮秒切：将左上角两个并列着色按钮收敛为单个紧凑胶囊（FSD着色 ⇄ 车速着色），保留高优先级防吞点击与 GPU 原位重绘，单点即切不卡顿、不遮挡地图。",
                "修复多段汇总「区间每日里程与 FSD 分布」X 轴日期截断：升级为横向可滑动防截断堆叠柱状图（每列固定 ≥46pt 宽、自动滚至最新日期、支持点选柱体查看单日里程与 FSD 占比），彻底告别 11... / 1... 截断。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.9.1",
            build: "Build 31",
            subtitle: "快充超充单价行修复 · 多段行程紧凑筛选栏 · 充电卡片右上角清爽标签",
            isLatest: false,
            highlights: [
                "修复电价设置中快充/超充单价显示不全：将直流快充与超级充电改为与家充分时一致的全宽对齐输入行，彻底解决双列挤压导致「¥」与「/度」被截断折行的问题。",
                "紧凑化多段行程顶部日期筛选区：统一缩小快捷日期 Tab、日期步进与统计范围胶囊字号及内边距，默认收起大号系统起止时间选择器（点击「自定义 / 精确时分」按需展开并按比例缩放），整体比例协调清爽。",
                "优化充电记录卡片顶栏视觉：移出右上角突兀的单价文字，改为与行程卡片一致的「左上起止时间 ↔ 右上桩型分时胶囊」，将度电单价自然归入地址下方的电量时长辅助信息行。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.9.0",
            build: "Build 30",
            subtitle: "地图双色模式零延迟切换 · 充电卡片紧凑成对重构 · 设置页图标居中与文案精简",
            isLatest: false,
            highlights: [
                "地图「FSD着色 / 车速着色」零延迟单点即切：升级为双段并列高优先级触控胶囊（彻底消除 MKMapView 与滚动手势吞点击现象），切换模式时直接重绘 GPU 轨迹渲染层，无需重复点击。",
                "充电记录卡片双层紧凑重构 & 编辑圆标居中对齐：顶部独立展示分时标签、起止时间与单价；下方左侧展示 1~2 行详细地址与电量/时长，右侧将 +kWh 与 ¥金额紧凑成对排布（多行地址不再撑开空白间隙），金额旁升级为 100% 垂直居中的编辑圆标。",
                "设置页全卡片图标垂直居中 & 精简一行文案：将设置页全部折叠卡片升级为左图标、中双行文案、右状态胶囊三列严格垂直居中排版，并精简电价计费等过长标题与副标题，告别折行拥挤。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.8.9",
            build: "Build 29",
            subtitle: "看板日期步进与日历直达 · 无行程日一键跳最近出行 · 看板跳对应日期轨迹 · 修复汇总明细重叠",
            isLatest: false,
            highlights: [
                "今日看板右上角升级「‹ / 日历 / ›」日期切换器：替换易被误认为复制的双框图标，支持逐日往前/往后翻查任意历史日期，点击日历可一键直达最近有行程的日期或自选任意日期，查看历史日期时支持一键「回今日」。",
                "当日/昨日无行程智能引导：若今日或昨日均未出行，看板底部自动提供「跳至最近出行日（含段数与里程）」一键快捷入口，不再出现连续空白页。",
                "看板点击精准跳转所选日期轨迹：修复从昨日或历史日期看板点击「FSD 智驾 / 当日轨迹」仍默认显示今天的问题，点击哪一天即精准打开对应日期的多段行程路线汇总。",
                "修复多段行程汇总底部卡片重叠：将「地图定位」按钮移入行程进度条下方的独立分隔操作栏，彻底消除与蓝色 FSD 进度条的重叠。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.8.8",
            build: "Build 28",
            subtitle: "充电三行严密对齐与暖橙价格 · 首页/底栏图标标题对齐 · 行程按年月筛选 · 安装包瘦身 75%",
            isLatest: false,
            highlights: [
                "充电卡片三行严密对齐 & 暖琥珀橙专属价格色：重构充电记录卡片为顶/中/底三行对称网格，无论地址单行或两行折行，分时标签与 +kWh、地址与电量百分比、时间段与金额均 100% 水平平齐；金额统一升级为高辨识度暖琥珀橙配色。",
                "首页各板块与底栏 Tab 图标标题对齐：统一首页所有板块为 22×22pt 居中圆标 + 16pt 粗体标题垂直轴线对齐（含最近一次补能三行对齐），并将底部「行程」Tab 升级为左右对称车道图标。",
                "行程记录新增按年/按月筛选：支持一键按年份、月份与 FSD 阶段组合筛选历史行程，并联动展示所选年/月的总里程、段数、时长与遥测 FSD 统计。",
                "IPA 安装包大幅瘦身 ~75% & 内置案例仅预览模式：采用 HEVC (hvc1) + B 帧分层码率与无损 SEI 遥测重封装，保持手机端高清预览锐度的同时将安装包由 ~81MB 压缩至 ~21MB；内置案例明确设为仅提供实时预览、不提供导出。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.8.7",
            build: "Build 27",
            subtitle: "特特管家同款今日看板与 24h 状态流 · 五大 Tab 顶栏高度与右侧设置平齐统一",
            isLatest: false,
            highlights: [
                "新增「今日看板」与「近 24 小时车辆状态」：首页支持一键切换今日/昨日用车看板（总里程、时长、能耗 Wh/km、耗电量 kWh、驾驶次数），并直连 TeslaMate 状态流绘制近 24 小时连续行驶/充电/在线/休眠彩色时间轴。",
                "五大 Tab 顶栏高度与右侧按钮平齐统一：统一总览、行程、充电、影像、设置五大标签页顶部大标题高度（30pt Bold）、同行水平居中操作按钮及下滑悬浮毛玻璃标题栏。",
                "影像页右上角新增「导出设置」& 充电价格电光蓝高亮：行车影像右上角新增导出格式与画质快捷设置弹窗；充电列表金额文字升级为醒目电光蓝。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.8.6",
            build: "Build 26",
            subtitle: "转弯轨迹自然曲率精调 · iOS 26 滚动顶栏标题 · 影像设置分类折叠 · 充电页电价快捷入口",
            isLatest: false,
            highlights: [
                "转弯轨迹曲率精调：基于 Model Y 14.3:1 实际转向比与车体圆弧路径重构，消除底端斜跳与大转角过度外甩，使中小弯与打满方向均贴合真实行车路径。",
                "iOS 18 / iOS 26 滚动悬浮标题修复：采用系统原生 onScrollGeometryChange 引擎级滚动偏移追踪，总览与行程页下滑后稳定浮现居中毛玻璃标题栏。",
                "充电页细节与快捷电价设置：去除充电列表金额胶囊底色，与上方 +kWh 度数保持一致无底色对齐排版；充电页右上角新增「电价设置」快捷查看与编辑按钮。",
                "影像页与设置页体验重构：将影像页下方繁多参数归类为「多路机位布局 / 状态栏与轨迹 / 时间与版本水印 / 遥测走势图」四大可折叠分组（支持一键全部展开/收起）；彻底修复设置页副标题截断与底部卡片展开自动滚入可视区。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.8.5",
            build: "Build 25",
            subtitle: "大角度转弯阿克曼真实轨迹 · 纯文字无底色透明 HUD · 轻踩电门高亮 · 960p 高清内置案例",
            isLatest: false,
            highlights: [
                "大角度转弯真实 3D 轨迹校准：重构为 Model Y 2.89m 轴距阿克曼运动学 + 针孔地面透视模型，解决大方向盘转角路口拐弯/掉头时轨迹弯曲度不足的问题，法向等宽延展不缩窄。",
                "纯文字无底色透明状态栏：去除透明模式下「自动驾驶」胶囊底色与暗条，升级为 CoreGraphics 矢量字形外轮廓描边 + 高纯度电光蓝字芯，零背景框依然在强光白天下锐利清晰。",
                "轻踩电门高灵敏视觉反馈：优化加速踏板在 1%~12% 轻踩巡航区间的翡翠绿边框发光、腔体变色与非线性液位高度显示，轻微点电门亦一目了然。",
                "960×624 高码率高清重制内置案例：彻底解决低码率夜间转弯画面模糊花屏问题，内置多机位实车样例画质大幅提升。",
                "总览、行程与充电细节打磨：充实首页最近行程右侧「FSD/全程里程 + 电量变化」与最近补能左侧「分时档位 + 完整时段时长」；统一充电列表度数与金额字号；为首页与行程页补齐下滑毛玻璃悬浮标题栏。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.8.4",
            build: "Build 24",
            subtitle: "昼间透明状态栏高对比增强 · 转向灯闪烁 · 进度条操作坐标轴 · 实车全动作案例",
            isLatest: false,
            highlights: [
                "白昼透明状态栏强化：物理像素多向实心黑边 + 柔化暗影衬底 +「自动驾驶」深海蓝微胶囊衬托，强光天空下依然清晰锐利。",
                "转向灯真实闪烁动效：未打灯保持静态灰；开启转向灯后按实车 ~1.5Hz 节律在「高亮翠绿」与「半透明绿」之间平滑交替闪烁。",
                "进度条操作时间坐标轴：在视频预览进度条正下方绘制对齐时间标尺，精准标注 R 倒车、左右转向、踩刹车、踩电门、开启智驾与接管坐标点，点击直接跳帧定位。",
                "精选 U 盘实车多机位案例：升级内置白昼左右转+刹停接管+踩电门、倒车入库 R↔D 切档、跨分钟 FSD 自动倒车掉头三大实车样例。",
                "界面排版与设置页重构：充电页右侧纵向排布「度数 → 电量百分比 → 大字号金额」；修复总览页最近行程/补能截断与行程页「多段汇总」标题同行对齐；倒序重排设置页并将 FSD 起点置于底部，新增本版本记录页。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.8.3",
            build: "Build 23",
            subtitle: "国网湖北家充分时电价自动积分 · 充电年月筛选 · 完整中文详细地址",
            isLatest: false,
            highlights: [
                "内置国网湖北居民充电桩分时电价（谷 0.43 / 平 0.58 / 峰 0.68 / 尖 0.78 元/度）及快充 1.00、超充 1.50 默认电价，跨时段家充按重叠时长自动精确加权计费。",
                "充电记录页新增「年份 + 月份」双排一键筛选条与家充/快充/超充分项统计。",
                "行程与充电全面升级结构化中文详细地址（市区县 + 街道 + 路名门牌 + 商场/小区 POI 地标）。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.8.2",
            build: "Build 22",
            subtitle: "单笔充电费用双向互算 · 悬浮状态栏贴边 · 分段双层序号卡",
            isLatest: false,
            highlights: [
                "点击任意充电记录费用支持「改单价自动算总价 / 改总价自动反算单价」双向实时联动编辑。",
                "优化悬浮状态栏贴边距离与顶中「时间在最上 → 状态栏在下」无遮挡层级。",
                "百段视频多选网格升级为上层 #序号 + 下层大字号时间戳双层卡片，首页新增车机同款 FSD 蓝色方向盘图标。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.8.1",
            build: "Build 21",
            subtitle: "画面外最上方时间顶栏 · 无上限多段视频连选 · 总览双口径切换",
            isLatest: false,
            highlights: [
                "影像水印新增「画面外最上方」独立曜石黑时间/版本顶栏（0% 遮挡原画面），机位角标移至左上角。",
                "解除多段视频拼接 8 段上限，新增按小时筛选、三列滚动网格与两步「区间连选」。",
                "首页总览新增「车机 FSD 总里程 / 遥测后统计里程」一键切换开关。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.8.0",
            build: "Build 20",
            subtitle: "多段行程路线与 FSD 区间汇总地图 · 跨分钟无缝拼接剪辑",
            isLatest: false,
            highlights: [
                "新增「多段行程路线与 FSD 区间汇总」页，支持每日/近七天/近一月/当月与精确时分筛选，批量绘制合并轨迹与区间智驾统计。",
                "支持跨分钟多段 1 分钟记录仪视频与逐帧 SEI 遥测流无缝拼接剪辑导出。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.7.0 ~ v1.7.3",
            build: "Build 16-19",
            subtitle: "U 盘全目录智能归类 · FSD 加减速流光三角 · 倒车后视轨迹切换",
            isLatest: false,
            highlights: [
                "直读特斯拉 U 盘自动识别手动保存、哨兵模式与最近连续行程，自动聚合 6 路 HW4 机位。",
                "新增车机同款加减速正/倒三角动态流光（透明度随加减速强度自适应），挂 R 倒车档时轨迹自动切入后视镜头。",
                "新增充电功率/电压/电流曲线详情页、18 项行程统计 Bento 面板与红绿灯「通行效率」评分分析。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.6.0 ~ v1.6.5",
            build: "Build 10-15",
            subtitle: "1:1 CamCut 驾驶状态栏 · FSD 彩虹之路光毯 · 底部独立走势图",
            isLatest: false,
            highlights: [
                "复刻 CamCut 中心方向盘、D/R 档位、转向灯及等高防滑纹制动/加速踏板状态栏。",
                "新增 1:1 车机实际车身等宽 3D「FSD 彩虹之路」轨迹光毯与视频外下方多指标叠加/分栏遥测走势图。"
            ]
        ),
        AppChangelogEntry(
            version: "v1.4.0 ~ v1.5.2",
            build: "Build 6-9",
            subtitle: "三阶段 FSD 表显锚点校准 · 国服 Fleet 秒级推送 · 离线 SEI 视频合成",
            isLatest: false,
            highlights: [
                "独创车机总表显锚点校准与三阶段 FSD 统计口径，自动剔除开通 FSD 前历史里程，停车秒推 FSD 占比通知。",
                "内置纯 Swift H.264/HEVC BBBi SEI 遥测解析器与 AVVideoCompositing 多机位硬件视频合成器。"
            ]
        )
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("当前安装版本")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(TetePalette.textSecondary)
                            Text(currentVersionLabel)
                                .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(TetePalette.accent)
                        }
                        Spacer()
                        Image(systemName: "sparkles.rectangle.stack.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(TetePalette.accent)
                    }
                    .surfaceCard(padding: 16)

                    ForEach(entries) { entry in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .center, spacing: 8) {
                                Text(entry.version)
                                    .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(entry.isLatest ? TetePalette.accent : TetePalette.textPrimary)

                                Text(entry.build)
                                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(entry.isLatest ? TetePalette.accent : TetePalette.textSecondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(entry.isLatest ? TetePalette.accentSoft : TetePalette.subtle, in: Capsule())

                                if entry.isLatest {
                                    Text("当前最新")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(TetePalette.emerald)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(TetePalette.emerald.opacity(0.14), in: Capsule())
                                }
                                Spacer()
                            }

                            Text(entry.subtitle)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(TetePalette.textPrimary)

                            Divider().overlay(TetePalette.hairline)

                            VStack(alignment: .leading, spacing: 7) {
                                ForEach(Array(entry.highlights.enumerated()), id: \.offset) { _, line in
                                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                                        Circle()
                                            .fill(entry.isLatest ? TetePalette.accent : TetePalette.emerald)
                                            .frame(width: 5, height: 5)
                                            .offset(y: -1)
                                        Text(line)
                                            .font(.system(size: 12))
                                            .foregroundStyle(TetePalette.textSecondary)
                                            .lineSpacing(2.5)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                        .surfaceCard(padding: 16)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            .background(TetePalette.canvas.ignoresSafeArea())
            .navigationTitle("版本更新记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .font(.system(size: 15, weight: .semibold))
                }
            }
        }
    }
}
