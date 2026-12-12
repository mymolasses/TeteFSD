import SwiftUI
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif

struct SettingsTabView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.openURL) private var openURL
    @AppStorage("tetefsd.themeMode") private var themeModeRaw: String = AppThemeMode.system.rawValue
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    themeCard
                    chargingPriceCard
                    videoExportFormatCard
                    fsdBaselineCard
                    notificationCard
                    fleetWizardCard
                    grafanaCard
                    aboutVersionCard
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(TetePalette.canvas.ignoresSafeArea())
            .navigationTitle("设置")
            .onAppear(perform: syncFromFleetStatus)
            .onChange(of: store.fleetStatus) { _ in
                syncFromFleetStatus()
            }
        }
    }

    private var themeCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("外观与车辆名称")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TetePalette.textPrimary)

            HStack(spacing: 4) {
                ForEach(AppThemeMode.allCases) { mode in
                    let selected = (themeModeRaw == mode.rawValue)
                    Button {
                        withAnimation(.easeOut(duration: 0.22)) {
                            themeModeRaw = mode.rawValue
                        }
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
                return String(format: "家充¥%.2f~%.2f · 快%.1f/超%.1f", schedule.valleyPrice, schedule.sharpPeakPrice, schedule.fastDCPrice, schedule.superchargerPrice)
            }
            return unitPrice.map { String(format: "固定 ¥%.2f/度", $0) } ?? "未设置"
        }()
        let badgeColor: Color = (schedule.isEnabled || unitPrice != nil) ? TetePalette.emerald : TetePalette.textSecondary

        return VStack(alignment: .leading, spacing: 14) {
            collapsibleCardHeader(
                icon: "yensign.circle.fill",
                iconColor: Color.orange,
                title: "充电分时电价与自动计费",
                subtitle: "国网湖北居民充电桩分时电价 + 快充 1.0 / 超充 1.5 自动识别计算",
                badgeText: badgeText,
                badgeColor: badgeColor,
                isExpanded: $expandChargingPrice
            )

            if expandChargingPrice {
                Divider().overlay(TetePalette.hairline)

                // Mode Switch: Smart Time-of-Use + Tier Pricing vs Fixed Uniform Price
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
                            Text("居民家充分时电价（按充电起止时段自动积分计费）")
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

                        HStack(spacing: 8) {
                            dcTariffBox(
                                title: "直流快充",
                                tint: TetePalette.accent,
                                value: $store.chargeTariffSchedule.fastDCPrice
                            )
                            dcTariffBox(
                                title: "超级充电",
                                tint: Color.red,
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

                HStack {
                    Text("提示：系统自动识别交流家充（按跨时段比例精确加权）、直流快充与超充；在「充电」列表中点击任意记录的费用仍可单独修改单价或总费用。")
                        .font(.system(size: 11))
                        .foregroundStyle(TetePalette.textSecondary)
                        .lineSpacing(2)
                    Spacer(minLength: 0)
                }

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
        .surfaceCard(padding: 18)
    }

    private func tariffRateRow(badge: String, tint: Color, slot: String, value: Binding<Double>) -> some View {
        HStack(spacing: 8) {
            Text(badge)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(tint.opacity(0.14), in: Capsule())
            Text(slot)
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(TetePalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            HStack(spacing: 3) {
                Text("¥")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(tint)
                TextField("0.00", value: value, format: .number.precision(.fractionLength(2...4)))
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 13.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(TetePalette.textPrimary)
                    .frame(width: 48)
                Text("/度")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(TetePalette.textSecondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(TetePalette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func dcTariffBox(title: String, tint: Color, value: Binding<Double>) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 6, height: 6)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(TetePalette.textPrimary)
            Spacer(minLength: 2)
            HStack(spacing: 2) {
                Text("¥")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(tint)
                TextField("1.00", value: value, format: .number.precision(.fractionLength(2...4)))
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 13.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(TetePalette.textPrimary)
                    .frame(width: 42)
                Text("/度")
                    .font(.system(size: 10.5))
                    .foregroundStyle(TetePalette.textSecondary)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(TetePalette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(TetePalette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var videoExportFormatCard: some View {
        let spec = currentExportSpec
        return VStack(alignment: .leading, spacing: 14) {
            collapsibleCardHeader(
                icon: "film.stack",
                iconColor: TetePalette.accent,
                title: "影像导出格式与画质",
                subtitle: "查看与设置行车视频合成的封装格式、编码与分辨率",
                badgeText: spec.summaryBadge,
                badgeColor: TetePalette.accent,
                isExpanded: $expandVideoExport
            )

            if expandVideoExport {
                Divider().overlay(TetePalette.hairline)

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
        .surfaceCard(padding: 18)
    }

    private var fsdBaselineCard: some View {
        let resolvedOdo = store.fsdSummary?.fsdActivatedOdometerKm ?? store.fleetStatus?.fsdActivatedOdometerKm
        let currentOdo = store.fsdSummary?.currentOdometerKm ?? store.fleetStatus?.currentOdometerKm
        let badgeText: String = {
            if let resolvedOdo {
                return String(format: "起点 %.0f km", resolvedOdo)
            }
            let trimmed = fsdActivatedDate.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "待设置" : trimmed
        }()

        return VStack(alignment: .leading, spacing: 14) {
            collapsibleCardHeader(
                icon: "flag.checkered",
                iconColor: TetePalette.accent,
                title: "FSD 启用起点校准",
                subtitle: "自动剔除开通前历史里程，还原真实智驾占比",
                badgeText: badgeText,
                badgeColor: TetePalette.accent,
                isExpanded: $expandBaseline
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
        let badgeText = barkConfigured ? "APNs 秒推已就绪" : (store.notificationsAuthorized ? "本地通知已开" : "未授权")
        let badgeColor: Color = barkConfigured ? TetePalette.emerald : (store.notificationsAuthorized ? TetePalette.accent : Color.orange)

        return VStack(alignment: .leading, spacing: 14) {
            collapsibleCardHeader(
                icon: "bell.badge.fill",
                iconColor: badgeColor,
                title: "新行程 FSD 秒级推送",
                subtitle: "挂 P 档驻车自动刷新尾数、结算占比并锁屏推送",
                badgeText: badgeText,
                badgeColor: badgeColor,
                isExpanded: $expandNotification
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
                subtitle: "虚拟钥匙与官方 SelfDrivingMilesSinceReset 订阅",
                badgeText: badgeText,
                badgeColor: badgeColor,
                isExpanded: $expandFleet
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
                title: "Grafana 与服务器连接",
                subtitle: "TeslaMate 数据源与 FSD 遥测伴侣网关配置",
                badgeText: configured ? "已连接" : "待配置",
                badgeColor: badgeColor,
                isExpanded: $expandGrafana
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
        let ver = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.8.3"
        let build = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "23"
        return "v\(ver) (Build \(build))"
    }

    private var aboutVersionCard: some View {
        let fsdVer = store.fsdSummary?.fsdVersion
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("关于 TeteFSD")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                    Text("国服 Fleet Telemetry 智驾统计 · CamCut 行车影像套件")
                        .font(.system(size: 12))
                        .foregroundStyle(TetePalette.textSecondary)
                }
                Spacer()
                Text(appVersionLabel)
                    .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(TetePalette.accentSoft, in: Capsule())
                    .foregroundStyle(TetePalette.accent)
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
        .surfaceCard(padding: 18)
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
        isExpanded: Binding<Bool>
    ) -> some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                isExpanded.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(iconColor.opacity(0.14))
                        .frame(width: 32, height: 32)
                    Image(systemName: icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(iconColor)
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(TetePalette.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(TetePalette.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Text(badgeText)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(badgeColor.opacity(0.14), in: Capsule())
                    .foregroundStyle(badgeColor)

                Image(systemName: isExpanded.wrappedValue ? "chevron.up" : "chevron.down")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(TetePalette.textTertiary)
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
