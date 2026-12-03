import SwiftUI
import WatchConnectivity

/// Account access, frequently used settings and tools in the 探索 tab.
struct ExploreTabView: View {
    enum Route: Hashable {
        case account, models, schedules, settings, deskPet
        case miniApps, plugins, connectors, phoneControl, remote, watch, shortcuts, share
    }

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.openSession) private var openSession
    @Binding var path: [Route]
    var onReviseDeskPet: ((StoredDeskPet.CreationOrigin) -> Void)?
    @State private var phoneControl = PhoneControlService()
    @State private var watch = WatchPairing.current
    @State private var miniApps = MiniAppStore.shared
    /// Settings and model settings use the settings appearance, as do pages pushed from them.
    /// it is in: put on just before 设置 is pushed, taken off once the stack is back at this page,
    /// which the look does not change. Never in the same update as a push: before iOS 26 the stack,
    /// shown again just after another tab, pushed 设置 a second time when its look changed with it.
    @State private var settingsLook = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    NavigationLink(value: Route.account) { ExploreAccountRow(account: app.account) }
                }
                .groupedRow()
                Section {
                    settingsLink(.models, "模型设置", .models, detail: "账号、模型、语音、生图和访问模式")
                    settingsLink(.deskPet, "桌宠", .deskPet,
                                 detail: "更换外观、添加宠物、调整大小", detailLineLimit: 1)
                } header: {
                    Text("常用设置").foregroundStyle(Palette.secondary)
                }
                Section {
                    row(.miniApps, Text(MiniAppsPage.tabTitle), .miniApps, "与 AI 共创",
                        status: miniApps.apps.isEmpty ? nil : String(localized: "\(miniApps.apps.count) 个 Mini App"))
                } header: {
                    Text("创作").foregroundStyle(Palette.secondary)
                }
                .groupedRow()
                Section {
                    row(.plugins, Text("插件市场"), .plugins, "查找和安装插件")
                    row(.connectors, Text("连接器"), .connectors, "GitHub、Notion 等服务和本机能力", status: connectorStatus)
                } header: {
                    Text("扩展智能体").foregroundStyle(Palette.secondary)
                }
                .groupedRow()
                Section {
                    settingsLink(.schedules, "自动化", .schedules,
                                 status: app.scheduleCount.map { String(localized: "\($0) 个") })
                    row(.phoneControl, Text("操控手机"), .phoneControl, "让智能体点按其他 App", status: phoneControl.state == .running ? String(localized: "运行中") : nil,
                        live: phoneControl.state == .running)
                    row(.remote, Text("远程控制"), .remote, "在手机上管电脑里的智能体", status: remoteStatus,
                        warns: app.remote.expired)
                    if WCSession.isSupported() {
                        row(.watch, Text("Apple Watch"), .watch, "在手腕上看会话、做确认",
                            status: watch == .installed ? String(localized: "已安装") : nil)
                    }
                } header: {
                    Text("设备").foregroundStyle(Palette.secondary)
                }
                .groupedRow()
                Section {
                    row(.shortcuts, Text("快捷指令"), .shortcuts, "用 Siri 和自动化打开 Bot、Mini App")
                    // Opens over everything: the mark of the links that leave the page.
                    Button { Haptics.tap(); app.webRequest = UUID() } label: {
                        label(Text("网页版"), .web, Text("插件自带的界面在这里打开")) { leavesArrow }
                    }
                    .foregroundStyle(Palette.ink)
                    row(.share, Text("分享 Fish Pocket"), .share, "海报、二维码或链接")
                    // The optional account service controls the entry in its own builds.
                    if AppLinks.showsShop(in: app.fishPocket) {
                        Button {
                            Haptics.tap()
                            if InAppSafari.open(AppLinks.shop) == nil { openURL(AppLinks.shop) }
                        } label: {
                            label(Text(verbatim: "实物小店"), .shop, Text(verbatim: "一碰就打开 App 的 NFC 卡片和挂件")) { leavesArrow }
                        }
                        .foregroundStyle(Palette.ink)
                    }
                } header: {
                    Text("其他").foregroundStyle(Palette.secondary)
                }
                .groupedRow()
                Section {
                    ForEach(SupportLink.all) { link in
                        Link(destination: link.url) {
                            label(Text(link.title), link.glyph, link.detail) { leavesArrow }
                        }
                        .foregroundStyle(Palette.ink)
                        .settlesRating(link.rates)
                    }
                } header: {
                    Text("反馈与社区").foregroundStyle(Palette.secondary)
                } footer: {
                    SupportLink.footer.foregroundStyle(Palette.secondary)
                }
                .groupedRow()
            }
            .groupedList()
            .tabEdgesSoftened()
            .refreshable { await app.account.refreshDetails() }
            .navigationTitle("探索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { open(.settings) } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("设置")
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .account: AccountPage().settingsStyle()
                case .models: ModelSettingsPage().settingsStyle()
                case .schedules: SchedulesView(openSession: openSession.map { open in { open($0) } }).settingsStyle()
                case .miniApps: MiniAppsPage()
                case .plugins: PluginStoreView()
                case .connectors: BotConnectorsPage().settingsStyle()
                case .phoneControl: PhoneControlView().environment(\.systemLists, true)
                case .remote: RemoteControlPage().environment(\.systemLists, true)
                case .watch: WatchSetupPage()
                case .shortcuts: ShortcutsGuidePage()
                case .share: ShareAppPage()
                case .settings: SettingsView(pushed: true).settingsStyle()
                case .deskPet: DeskPetSettingsPage(onRevise: onReviseDeskPet)
                }
            }
            // The rows say whether iCTRL runs and whether the watch has the app; both change while
            // the user is in another app.
            .task { await phoneControl.refresh() }
            .task { await app.fishPocket.loadAppOptions() }
            .task { await app.account.refreshDetails() }
            .onAppear {
                watch = WatchPairing.current
                miniApps.refresh()
            }
            .onChange(of: path.isEmpty) { _, root in
                if root { miniApps.refresh() }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                watch = WatchPairing.current
                Task { await phoneControl.refresh() }
                if path.isEmpty { Task { await app.account.refreshDetails() } }
                Task { await app.fishPocket.loadAppOptions() }
            }
        }
        .featurePage()
        .environment(\.systemLists, settingsLook)
        .onChange(of: path.isEmpty) { _, root in if root { settingsLook = false } }
        .inkTint()
    }

    /// The look first, 设置 or 模型设置 in the next update (`settingsLook`).
    private func open(_ route: Route) {
        settingsLook = true
        // A second tap before it shows pushes nothing more.
        DispatchQueue.main.async { if path.isEmpty { path.append(route) } }
    }

    /// Once signed in: computers online, offline, or the sign-in to renew. Before, the line under
    /// the name already says what it is for.
    private var remoteStatus: String? {
        let remote = app.remote
        return remote.signedIn || remote.expired ? DrawerView.remoteControlNote(remote) : nil
    }

    private var connectorStatus: String? {
        let team = app.botTeam
        let connected = team.status == .ready ? team.connectors.filter { $0["state"].string == "ready" }.count : 0
        return connected > 0 ? String(localized: "\(connected) 个已连接") : nil
    }

    private func row(_ route: Route, _ title: Text, _ icon: ExploreGlyph.Kind, _ detail: LocalizedStringKey,
                     status: String? = nil, warns: Bool = false, live: Bool = false) -> some View {
        NavigationLink(value: route) {
            label(title, icon, Text(detail), status: status, warns: warns) {
                if live {
                    Circle().fill(Palette.running).frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func settingsLink(_ route: Route, _ title: LocalizedStringKey, _ icon: ExploreGlyph.Kind,
                              status: String? = nil, detail: LocalizedStringKey? = nil,
                              detailLineLimit: Int? = nil) -> some View {
        let selected = path.first == route
        return NavigationLink(value: route) {
            entryLabel(Text(title), detail: detail.map { Text($0) }, status: status, warns: false,
                       detailLineLimit: detailLineLimit) {
                ExploreGlyph(kind: icon)
            } trailing: {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.link)
                        .accessibilityHidden(true)
                }
            }
        }
        .groupedRow(highlighted: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The mark of the rows that leave the page: the web version and the links at the foot.
    private var leavesArrow: some View {
        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.faint)
    }

    /// The entry's drawn icon, the name and a line on what it is for, and what it says on the right.
    private func label(_ title: Text, _ icon: ExploreGlyph.Kind, _ detail: Text, status: String? = nil, warns: Bool = false,
                       @ViewBuilder trailing: () -> some View) -> some View {
        entryLabel(title, detail: detail, status: status, warns: warns) {
            ExploreGlyph(kind: icon)
        } trailing: {
            trailing()
        }
    }

    private func entryLabel(_ title: Text, detail: Text?, status: String?, warns: Bool, detailLineLimit: Int? = nil,
                            @ViewBuilder icon: () -> some View, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 14) {
            icon()
            VStack(alignment: .leading, spacing: 4) {
                title.font(.body).foregroundStyle(Palette.ink)
                if let detail {
                    detail.font(.footnote).foregroundStyle(Palette.secondary)
                        .lineLimit(detailLineLimit)
                }
                if let status {
                    Text(status).font(.footnote).foregroundStyle(warns ? Palette.waiting : Palette.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            trailing()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// A snapshot of the official account. AccountPage owns sign-in and wallet actions.
private struct ExploreAccountRow: View {
    let account: AccountModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        layout {
            AccountAvatar(url: avatarURL, size: 46)
            ExploreAccountFlow {
                Text("DeepSeek 账号")
                    .font(.headline)
                    .foregroundStyle(Palette.ink)
                Text(accountStatus)
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                if account.signedIn { balances }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private var avatarURL: URL? {
        guard account.signedIn else { return nil }
        return account.profileValue?["avatarUrl"].string.flatMap(URL.init(string:))
    }

    private var accountStatus: String {
        if account.signedIn {
            if let name = account.displayName, !name.isEmpty { return name }
            return account.profile == nil ? String(localized: "账号资料加载中…") : String(localized: "已登录")
        }
        if account.attemptActive { return String(localized: "正在登录…") }
        if account.streamFailed { return String(localized: "账号状态暂不可用") }
        if account.view == nil { return String(localized: "加载中…") }
        return String(localized: "未登录")
    }

    @ViewBuilder
    private var balances: some View {
        VStack(alignment: .leading, spacing: 4) {
            primaryBalance
            if let amount = formattedWalletAmounts(account.bonusWallets) {
                Text("赠金余额 \(amount)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
            }
        }
    }

    @ViewBuilder
    private var primaryBalance: some View {
        if let amount = formattedWalletAmounts(account.wallets ?? []) {
            Text("充值余额 \(amount)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(Palette.ink)
        } else {
            Text(account.balance == nil ? String(localized: "余额加载中…") : String(localized: "余额暂不可用"))
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
        }
    }
}

/// Keep the account fields in order, wrapping before a field when its full text needs more room.
private struct ExploreAccountFlow: Layout {
    private let spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (size, _) = arrange(subviews, width: proposal.width)
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (_, fields) = arrange(subviews, width: proposal.width ?? bounds.width)
        for (subview, field) in zip(subviews, fields) {
            subview.place(at: CGPoint(x: bounds.minX + field.minX, y: bounds.minY + field.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: field.width, height: nil))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat?) -> (CGSize, [CGRect]) {
        let limit = width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        var fields: [CGRect] = []

        for subview in subviews {
            let ideal = subview.sizeThatFits(.unspecified)
            if x > 0 && x + spacing + ideal.width > limit {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            let fieldWidth = min(ideal.width, limit)
            let size = subview.sizeThatFits(ProposedViewSize(width: fieldWidth, height: nil))
            if x > 0 { x += spacing }
            fields.append(CGRect(x: x, y: y, width: fieldWidth, height: size.height))
            x += fieldWidth
            widest = max(widest, x)
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: widest, height: y + rowHeight), fields)
    }
}
