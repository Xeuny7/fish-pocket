import SwiftUI
import UniformTypeIdentifiers

enum PetActivity: Int, CaseIterable {
    case resting, thinking, playing, coding, searching, celebrating, waitingForApproval

    var workshopName: String {
        switch self {
        case .resting: "resting"
        case .thinking: "thinking"
        case .playing: "playing"
        case .coding: "coding"
        case .searching: "searching"
        case .celebrating: "celebrating"
        case .waitingForApproval: "waiting"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .resting: "休闲"
        case .thinking: "思考"
        case .celebrating: "完成"
        case .waitingForApproval: "等你确认"
        case .playing: "娱乐"
        case .coding: "敲代码"
        case .searching: "搜索"
        }
    }

    init(call: ToolCall) {
        if ImageGenCard.tools.contains(call.displayName) || call.displayName == "send_voice_message" {
            self = .playing
            return
        }
        switch StepKind(tool: call.name) {
        case .webSearch, .webFetch, .search: self = .searching
        case .commands, .code, .edit, .write: self = .coding
        default: self = .resting
        }
    }
}

enum DeskPetStyle: Equatable {
    case rabbit, kuroCat, custom(StoredDeskPet)

    static let builtIn: [Self] = [.rabbit, .kuroCat]

    var id: String {
        switch self {
        case .rabbit: "rabbit"
        case .kuroCat: "kuroCat"
        case .custom(let pet): pet.id.uuidString
        }
    }

    @MainActor
    init?(id: String, library: DeskPetLibrary) {
        let styles = library.styles
        guard let selected = styles.first(where: { $0.id == id }) ?? styles.first else { return nil }
        self = selected
    }

    var usesKuroCat: Bool {
        switch self {
        case .rabbit: false
        case .kuroCat: true
        case .custom(let pet): pet.workshop != nil
        }
    }

    func dimensions(for side: CGFloat) -> CGSize {
        guard case .custom(let pet) = self else { return CGSize(width: side, height: side) }
        let edge = CGFloat(max(pet.width, pet.height))
        return CGSize(width: side * CGFloat(pet.width) / edge, height: side * CGFloat(pet.height) / edge)
    }

    var title: Text {
        switch self {
        case .rabbit: Text("软耳兔")
        case .kuroCat: Text("KuroCat 小黑猫")
        case .custom(let pet): Text(verbatim: pet.name)
        }
    }

    @MainActor @ViewBuilder
    var thumbnail: some View {
        switch self {
        case .rabbit:
            Image("DeskRabbit-rest").resizable().scaledToFit()
        case .kuroCat:
            Image("DeskKuroCat-rest").resizable().scaledToFit()
        case .custom(let pet):
            CustomDeskPet(pet: pet, thumbnail: true).id(pet.id)
        }
    }

    @MainActor @ViewBuilder
    func sprite(activity: PetActivity, stroke: KuroCatStroke = KuroCatStroke(),
                dragPosition: CGPoint? = nil, supportsDrag: Bool = false) -> some View {
        switch self {
        case .rabbit:
            PetSprite(activity: activity).transition(.identity)
        case .kuroCat:
            if supportsDrag || DeskPetLibrary.shared.keyboard != nil {
                DraggableKuroCat(keyboard: DeskPetLibrary.shared.keyboard, activity: activity, stroke: stroke,
                                 dragPosition: dragPosition)
                    .transition(.identity)
            } else {
                KuroCatSprite(activity: activity, stroke: stroke).transition(.identity)
            }
        case .custom(let pet):
            if pet.workshop != nil, let skin = DeskPetLibrary.shared.skinJSON(for: pet) {
                KuroWorkshopScene(skin: skin, keyboard: DeskPetLibrary.shared.keyboard,
                                  activity: activity.workshopName, stroke: stroke, dragPosition: dragPosition)
                    .id(pet.id).transition(.identity)
            } else {
                CustomDeskPet(pet: pet).id(pet.id).transition(.identity)
            }
        }
    }
}

/// Keep the drag renderer loaded so the first movement can lift the cat immediately.
private struct DraggableKuroCat: View {
    let keyboard: WorkshopKeyboard?
    let activity: PetActivity
    let stroke: KuroCatStroke
    let dragPosition: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ready = false
    @State private var settling = false

    var body: some View {
        let dragging = dragPosition != nil
        let showScene = ready && (keyboard != nil || dragging || settling)
        ZStack {
            if !showScene {
                KuroCatSprite(activity: activity, stroke: stroke)
            }
            KuroWorkshopScene(skin: nil, keyboard: keyboard, activity: activity.workshopName, stroke: stroke,
                              animate: keyboard != nil || dragging || settling, dragPosition: dragPosition,
                              onReady: { ready = $0 })
                .opacity(showScene ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .task(id: dragging) {
            if dragging {
                settling = !reduceMotion
            } else if settling {
                do { try await Task.sleep(for: .milliseconds(450)) }
                catch { return }
                settling = false
            }
        }
    }
}

enum PetDefaults {
    static let style = "dsh.deskPet.style"
    static let enabled = "dsh.deskPet.enabled"
    @MainActor
    static var kuroCatSelected: Bool {
        let selected = UserDefaults.standard.string(forKey: style) ?? DeskPetStyle.rabbit.id
        return DeskPetStyle(id: selected, library: .shared)?.usesKuroCat == true
    }

    @MainActor
    static var kuroCatEnabled: Bool {
        UserDefaults.standard.bool(forKey: enabled) && kuroCatSelected
    }
    static let size = "dsh.deskPet.size"
    static let x = "dsh.deskPet.x"
    static let y = "dsh.deskPet.y"
    static let sizes = 44.0...176.0
    static let initialSize = 56.0
}

struct DeskPetObstacles: PreferenceKey {
    static var defaultValue: [Anchor<CGRect>] { [] }

    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    func deskPetObstacle() -> some View {
        anchorPreference(key: DeskPetObstacles.self, value: .bounds) { [$0] }
    }
}

/// Persist a fraction of the travel, and project it onto the nearest clear spot.
private struct PetBounds {
    let area: CGSize
    let dimensions: CGSize
    let obstacles: [CGRect]
    let footprint: CGRect
    private let inset: CGFloat = 8
    private var left: CGFloat { inset + dimensions.width / 2 }
    private var top: CGFloat { inset + dimensions.height / 2 }
    private var dx: CGFloat { max(0, area.width - 2 * left) }
    private var dy: CGFloat { max(0, area.height - 2 * top) }

    var fits: Bool { area.width >= 2 * left && area.height >= 2 * top }

    private func clamp(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(left + dx, max(left, point.x)), y: min(top + dy, max(top, point.y)))
    }

    func center(x: Double, y: Double) -> CGPoint? {
        nearest(CGPoint(x: left + dx * CGFloat(x.isFinite ? x : 0),
                        y: top + dy * CGFloat(y.isFinite ? y : 1)))
    }

    func nearest(_ point: CGPoint) -> CGPoint? {
        let desired = clamp(point)
        let blocked = obstacles.filter { !$0.isEmpty }.map { obstacle in
            let gap: CGFloat = 2
            return CGRect(x: obstacle.minX - footprint.maxX * dimensions.width - gap,
                          y: obstacle.minY - footprint.maxY * dimensions.height - gap,
                          width: obstacle.width + footprint.width * dimensions.width + 2 * gap,
                          height: obstacle.height + footprint.height * dimensions.height + 2 * gap)
        }
        func isClear(_ point: CGPoint) -> Bool {
            !blocked.contains { point.x > $0.minX && point.x < $0.maxX && point.y > $0.minY && point.y < $0.maxY }
        }
        if isClear(desired) { return desired }
        let xs = [desired.x, left, left + dx] + blocked.flatMap { [$0.minX, $0.maxX] }
        let ys = [desired.y, top, top + dy] + blocked.flatMap { [$0.minY, $0.maxY] }
        func distance(_ point: CGPoint) -> CGFloat {
            let x = point.x - desired.x
            let y = point.y - desired.y
            return x * x + y * y
        }
        return xs.flatMap { x in ys.map { y in clamp(CGPoint(x: x, y: y)) } }
            .filter(isClear).min { distance($0) < distance($1) }
    }

    func fractions(at center: CGPoint, x: Double, y: Double) -> (Double, Double) {
        (dx > 0 ? Double((center.x - left) / dx) : x,
         dy > 0 ? Double((center.y - top) / dy) : y)
    }
}

private struct PetHitArea: Shape {
    let footprint: CGRect

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.midX + footprint.minX * rect.width,
                    y: rect.midY + footprint.minY * rect.height,
                    width: footprint.width * rect.width,
                    height: footprint.height * rect.height))
    }
}

struct DeskPetLayer: View {
    let model: SessionModel
    let obstacles: [Anchor<CGRect>]
    let covered: Bool
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(PetDefaults.enabled) private var enabled = false
    @AppStorage(PetDefaults.style) private var style = "rabbit"

    var body: some View {
        if enabled && scenePhase == .active && !covered,
           let selected = DeskPetStyle(id: style, library: .shared) {
            ActiveDeskPet(model: model, obstacles: obstacles, style: selected)
        }
    }
}

private struct ActiveDeskPet: View {
    let model: SessionModel
    let obstacles: [Anchor<CGRect>]
    let style: DeskPetStyle
    @Environment(AppModel.self) private var app
    @Environment(\.botTimeline) private var bot
    @AppStorage(PetDefaults.size) private var size = PetDefaults.initialSize
    @AppStorage(PetDefaults.x) private var x = 0.0
    @AppStorage(PetDefaults.y) private var y = 1.0
    @Environment(\.layoutDirection) private var layoutDirection
    @Namespace private var canvas
    @GestureState private var drag: DragGesture.Value? = nil
    @State private var celebrating: String?
    @State private var showTasks = false
    @State private var chosenTask: DeskPetTask?
    @AppStorage(DeskPetTasks.preferenceKey) private var taskReminders = true

    private var tasks: [DeskPetTask] {
        taskReminders ? app.deskPetTasks.rows(in: app) : []
    }

    private var approvalCount: Int {
        tasks.filter { if case .approval = $0.destination { return true }; return false }.count
    }

    private var roomRelays: [RoomRelay] {
        guard bot?.room == true else { return [] }
        return model.items.compactMap { item in
            guard case .assistant(let turn, let blocks, _, _) = item,
                  let relay = RoomRelay(blocks: blocks) else { return nil }
            if let end = model.forkBoundary(turn: turn), end <= model.deskPetLiveAfter {
                // A round can still be speaking when its enclosing session is reopened.
                guard app.botTeam.relayRows[relay.call.id]?["active"].bool == true ||
                      app.botTeam.round(relay.call.id) != nil else { return nil }
            }
            return relay
        }
    }

    private var pendingRoomRelays: [RoomRelay] {
        roomRelays.filter { relay in
            guard relay.range != nil, !relay.call.isError else { return false }
            let book = app.botTeam.relayRows[relay.call.id]
            return book == nil || book?["active"].bool == true
        }
    }

    private var working: Bool {
        model.deskPetWorking || !pendingRoomRelays.isEmpty || roomRelays.contains { relay in
            !relay.settled && app.botTeam.round(relay.call.id) != nil
        }
    }

    private var completion: Int? {
        guard !working, let seq = model.deskPetCompletion else { return nil }
        guard bot?.room == true else { return seq }
        guard let last = roomRelays.last, last.settled, !last.call.isError, !last.broken else { return nil }
        let replies = app.botTeam.replies(of: last)
        let incomplete = ["failed", "stopped", "missed", "cut"]
        guard replies.contains(where: { $0["kind"].isNull }),
              !replies.contains(where: { incomplete.contains($0["kind"].string ?? "") }) else { return nil }
        return seq
    }

    private var activity: PetActivity {
        if approvalCount > 0 { return .waitingForApproval }
        guard working else { return celebrating != nil ? .celebrating : .resting }
        var calls: [AssistantBlock] = []
        if case .assistant(_, let blocks, _, nil)? = model.items.last(where: {
            if case .assistant = $0 { return true }
            return false
        }) { calls = blocks }
        return (calls + model.live).reduce(.thinking) { state, block in
            guard case .tool(let call) = block, !call.finished else { return state }
            let activity = PetActivity(call: call)
            return activity.rawValue > state.rawValue ? activity : state
        }
    }

    private func placement(in geometry: GeometryProxy, x: Double) -> (PetBounds, CGPoint)? {
        let unit = style.dimensions(for: 1)
        let available = min((geometry.size.width - 16) / unit.width, (geometry.size.height - 16) / unit.height)
        let preferred = size.isFinite ? min(max(size, PetDefaults.sizes.lowerBound), PetDefaults.sizes.upperBound) : PetDefaults.initialSize
        let side = min(available, CGFloat(preferred))
        let minimumSide: CGFloat = 28
        guard side >= minimumSide else { return nil }
        let blocked = obstacles.map { geometry[$0] }

        // The padded atlas is larger than its visible cat and keyboard across all poses.
        let footprint = style == .kuroCat
            ? CGRect(x: -0.34, y: -0.29, width: 0.68, height: 0.70)
            : CGRect(x: -0.5, y: -0.5, width: 1, height: 1)
        let candidates = [side] + Array(stride(from: (side / 4).rounded(.down) * 4, through: minimumSide, by: -4))
        for candidate in candidates {
            let bounds = PetBounds(area: geometry.size, dimensions: style.dimensions(for: candidate), obstacles: blocked, footprint: footprint)
            if bounds.fits, let center = bounds.center(x: x, y: y) {
                return (bounds, center)
            }
        }
        return nil
    }

    private func badgeCenter(near center: CGPoint, bounds: PetBounds) -> CGPoint? {
        let radius: CGFloat = 22
        guard bounds.area.width >= 2 * radius, bounds.area.height >= 2 * radius else { return nil }
        let footprint = bounds.footprint
        let pet = CGRect(x: center.x + footprint.minX * bounds.dimensions.width,
                         y: center.y + footprint.minY * bounds.dimensions.height,
                         width: footprint.width * bounds.dimensions.width,
                         height: footprint.height * bounds.dimensions.height)
        let upper = min(max(radius, pet.minY - radius + 4), bounds.area.height - radius)
        let lower = min(max(radius, pet.maxY + radius - 4), bounds.area.height - radius)
        let trailing = layoutDirection == .rightToLeft ? pet.minX : pet.maxX
        let leading = layoutDirection == .rightToLeft ? pet.maxX : pet.minX
        let dragCenter = pet.insetBy(dx: pet.width / 4, dy: pet.height / 4)
        for y in [upper, lower] {
            for edge in [trailing, leading] {
                let x = min(max(radius, edge), bounds.area.width - radius)
                let tap = CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)
                if !tap.intersects(dragCenter), !bounds.obstacles.contains(where: { $0.intersects(tap) }) {
                    return CGPoint(x: x, y: y)
                }
            }
        }
        return nil
    }

    private func dragTarget(_ value: DragGesture.Value, origin: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + value.translation.width, y: origin.y + value.translation.height)
    }

    var body: some View {
        GeometryReader { geometry in
            let physicalX = layoutDirection == .rightToLeft ? 1 - x : x
            if let (bounds, origin) = placement(in: geometry, x: physicalX) {
                let current = activity
                let center = drag.flatMap { bounds.nearest(dragTarget($0, origin: origin)) } ?? origin
                let dragPosition = drag.map { value in
                    CGPoint(x: value.translation.width / bounds.dimensions.width,
                            y: value.translation.height / bounds.dimensions.height)
                }
                style.sprite(activity: current, stroke: model.composer.kuroCatStroke,
                             dragPosition: dragPosition, supportsDrag: true)
                    .frame(width: bounds.dimensions.width, height: bounds.dimensions.height)
                    .contentShape(PetHitArea(footprint: bounds.footprint))
                    .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named(canvas))
                        .updating($drag) { value, state, _ in state = value }
                        .onEnded { value in
                            guard let end = bounds.nearest(dragTarget(value, origin: origin)) else { return }
                            let (nextX, nextY) = bounds.fractions(at: end, x: physicalX, y: y)
                            x = layoutDirection == .rightToLeft ? 1 - nextX : nextX
                            y = nextY
                        })
                    .accessibilityLabel(Text("桌宠"))
                    .accessibilityValue(Text(current.title))
                    .position(center)
                if drag == nil, let first = tasks.first, let badge = badgeCenter(near: center, bounds: bounds) {
                    taskBadge(first).position(badge)
                }
            }
        }
        .coordinateSpace(name: canvas)
        .task(id: pendingRoomRelays.map { $0.call.id }) {
            while !Task.isCancelled {
                let pending = pendingRoomRelays
                guard !pending.isEmpty else { return }
                for relay in pending {
                    guard !Task.isCancelled else { return }
                    await app.botTeam.loadRows(of: relay, roomId: model.sessionId)
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task(id: celebrationCandidate) {
            guard let candidate = celebrationCandidate else { return }
            // Give a simultaneous approval or next turn a chance to take precedence.
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard !Task.isCancelled, celebrationCandidate == candidate else { return }
            if candidate.hasPrefix("local:"), let seq = completion {
                guard model.consumeDeskPetCompletion(seq) else { return }
            } else {
                guard app.deskPetTasks.consumeCelebration(for: candidate) else { return }
                if let seq = completion { _ = model.consumeDeskPetCompletion(seq) }
            }
            celebrating = candidate
        }
        .task(id: celebrating) {
            guard let celebrating else { return }
            do { try await Task.sleep(for: .seconds(RabbitMotion.hop.duration)) } catch { return }
            if self.celebrating == celebrating { self.celebrating = nil }
        }
        .onChange(of: working || approvalCount > 0 || drag != nil || showTasks) { _, blocked in
            if blocked { celebrating = nil }
        }
        .sheet(isPresented: $showTasks, onDismiss: openChosenTask) {
            SheetStack {
                List(tasks) { task in
                    Button {
                        chosenTask = task
                        showTasks = false
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: task.symbol)
                                .foregroundStyle(task.tint)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: app.title(of: task.session))
                                    .foregroundStyle(Palette.ink)
                                    .lineLimit(2)
                                HStack(spacing: 6) {
                                    Text(verbatim: app.deskPetTaskSource(task.session)).lineLimit(1)
                                    Text("·").accessibilityHidden(true)
                                    Text(task.statusTitle)
                                }
                                .font(.caption)
                                .foregroundStyle(Palette.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .groupedList()
                .navigationTitle("桌宠任务提醒")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { showTasks = false } }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .onChange(of: tasks.isEmpty) { _, empty in if empty { showTasks = false } }
    }

    private var celebrationCandidate: String? {
        guard !working, approvalCount == 0, drag == nil, !showTasks, celebrating == nil else { return nil }
        if taskReminders, let task = tasks.first(where: { app.deskPetTasks.celebrations.contains($0.id) }) {
            return task.id
        }
        if (!taskReminders || bot?.room == true), let seq = completion, model.hasDeskPetCompletion(seq) {
            return "local:\(seq)"
        }
        return nil
    }

    private func openChosenTask() {
        guard let chosenTask else { return }
        self.chosenTask = nil
        app.openDeskPetTask(chosenTask)
    }

    private func taskBadge(_ first: DeskPetTask) -> some View {
        Button {
            if tasks.count == 1 { app.openDeskPetTask(first) }
            else { showTasks = true }
        } label: {
            Group {
                if approvalCount > 0 {
                    Text(approvalCount > 99 ? "99+" : String(approvalCount))
                        .font(.caption2.weight(.bold).monospacedDigit())
                } else {
                    Image(systemName: first.symbol)
                        .font(.caption.weight(.semibold))
                }
            }
            .foregroundStyle(first.tint)
            .frame(minWidth: 24, minHeight: 24)
            .padding(.horizontal, approvalCount > 99 ? 4 : 0)
            .background(Palette.field, in: Capsule())
            .overlay { Capsule().strokeBorder(first.tint.opacity(0.65)) }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("桌宠任务提醒"))
        .accessibilityValue(Text(first.statusTitle))
    }
}

private extension DeskPetTask {
    var statusTitle: LocalizedStringKey {
        switch destination {
        case .approval: "等你确认"
        case .result(let result): result.failed ? "失败" : "已完成"
        case .running: "运行中"
        }
    }

    var symbol: String {
        switch destination {
        case .approval: "exclamationmark"
        case .result(let result): result.failed ? "exclamationmark.circle.fill" : "circle.fill"
        case .running: "ellipsis"
        }
    }

    var tint: Color {
        switch destination {
        case .approval: Palette.waiting
        case .result(let result): result.failed ? Palette.removed : Palette.icon
        case .running: Palette.icon
        }
    }
}

struct DeskPetSettingsPage: View {
    private let onCreate: (() -> Void)?
    @Environment(AppModel.self) private var app

    init(onCreate: (() -> Void)? = nil) {
        self.onCreate = onCreate
    }
    @State private var choosingFile = false
    @State private var importing = false
    @AppStorage(PetDefaults.enabled) private var enabled = false
    @AppStorage(DeskPetTasks.preferenceKey) private var taskReminders = true
    @AppStorage(PetDefaults.style) private var style = "rabbit"
    @AppStorage(PetDefaults.size) private var size = PetDefaults.initialSize
    @AppStorage(PetDefaults.x) private var x = 0.0
    @AppStorage(PetDefaults.y) private var y = 1.0

    var body: some View {
        let selected = DeskPetStyle(id: style, library: .shared)
        List {
            Section {
                Toggle("显示桌宠", isOn: Binding(get: { enabled && selected != nil }, set: { enabled = $0 }))
                    .disabled(selected == nil)
                Toggle("任务提醒", isOn: $taskReminders)
                    .disabled(!enabled || selected == nil)
            }
            .groupedRow()
            Section("桌宠外观") {
                if DeskPetLibrary.shared.styles.isEmpty {
                    Text("还没有桌宠，可从工坊下载或导入。")
                        .foregroundStyle(Palette.secondary)
                } else {
                    DeskPetGallery(style: $style, enabled: $enabled)
                }
            }
            .groupedRow()
            Section {
                NavigationLink {
                    KuroWorkshopView()
                } label: {
                    actionLabel("KuroCat 工坊", icon: "paintpalette")
                }
                Button { choosingFile = true } label: {
                    actionLabel("导入宠物", icon: "square.and.arrow.down", enabled: !importing)
                }
                .disabled(importing)
                Button {
                    onCreate?()
                    app.newSessionRequest = NewSessionRequest(draft: DeskPetCreation.draft, createsDeskPet: true)
                } label: {
                    actionLabel("用 AI 创建宠物", icon: "sparkles", enabled: !app.workspaces.isEmpty)
                }
                .disabled(app.workspaces.isEmpty)
            }
            .groupedRow()
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("大小")
                    Slider(value: $size, in: PetDefaults.sizes, step: 4) { Text("大小") }
                        .tint(Palette.link)
                }
                Button("重置位置") { x = 0; y = 1 }
            } footer: {
                Text("桌宠显示在本机会话和 Bot 聊天中。拖动它可改变位置。")
            }
            .groupedRow()
            if enabled, let selected {
                Section {
                    HStack {
                        Spacer(minLength: 0)
                        selected.sprite(activity: .resting)
                            .frame(width: CGFloat(size), height: CGFloat(size))
                            .accessibilityHidden(true)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8)
                }
                .groupedRow()
            }
        }
        .groupedList()
        .inkTint()
        .navigationTitle("桌宠")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: DeskPetLibrary.importTypes) { result in
            importing = true
            Task {
                defer { importing = false }
                do {
                    try await DeskPetLibrary.shared.importFile(result.get())
                    app.showToast(String(localized: "宠物已加入桌宠外观"))
                } catch {
                    if (error as NSError).code != NSUserCancelledError {
                        app.showToast(error.localizedDescription, tone: .warning)
                    }
                }
            }
        }
    }

    private func actionLabel(_ title: LocalizedStringKey, icon: String, enabled: Bool = true) -> some View {
        Label(title, systemImage: icon)
            .foregroundStyle(enabled ? Palette.icon : Palette.secondary)
    }
}

private struct CustomDeskPet: View {
    let pet: StoredDeskPet
    var thumbnail = false
    @State private var image: UIImage?

    var body: some View {
        Color.clear.overlay {
            if let image { Picture(image: image, contentMode: .fit) }
        }
        .task(id: pet.id) {
            let url = DeskPetLibrary.shared.imageURL(for: pet)
            let preview = thumbnail
            let picture = await Task.detached(priority: .userInitiated) {
                DeskPetLibrary.picture(at: url, thumbnail: preview)
            }.value
            if !Task.isCancelled { image = picture }
        }
    }
}

private enum RabbitMotion: String {
    case blink, look, hop, code, search

    var frameCount: Int {
        switch self {
        case .blink: 9
        case .look: 39
        case .hop: 25
        case .code: 37
        case .search: 49
        }
    }

    var duration: TimeInterval { Double(frameCount) / PetAtlas.framesPerSecond }
}

private struct PetSprite: View {
    let activity: PetActivity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var activeMotion: RabbitMotion? {
        switch activity {
        case .resting: nil
        case .thinking, .waitingForApproval: .look
        case .playing, .celebrating: .hop
        case .coding: .code
        case .searching: .search
        }
    }

    var body: some View {
        Group {
            if reduceMotion || scenePhase != .active {
                StillRabbit(pose: activeMotion == .look ? "right" : (activeMotion?.rawValue ?? "rest"))
            } else {
                ZStack {
                    Group {
                        if activity == .celebrating {
                            CelebratingRabbit()
                        } else if let activeMotion {
                            RepeatingRabbit(motion: activeMotion)
                        } else {
                            IdleRabbit()
                        }
                    }
                    .id(activity)
                    .transition(.opacity)
                }
                .animation(.easeInOut(duration: 0.16), value: activity)
            }
        }
    }
}

private struct CelebratingRabbit: View {
    @State private var start = Date()

    var body: some View {
        RabbitPlayback(motion: .hop, start: start, repeats: false)
            .overlay(alignment: .topTrailing) {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.link)
                    .accessibilityHidden(true)
            }
    }
}

private struct StillRabbit: View {
    var pose = "rest"

    var body: some View {
        Image("DeskRabbit-\(pose)")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
    }
}

private struct RepeatingRabbit: View {
    let motion: RabbitMotion
    @State private var start = Date()

    var body: some View {
        RabbitPlayback(motion: motion, start: start, repeats: true)
    }
}

/// Schedule occasional motion only while the sprite is visible.
private struct IdleRabbit: View {
    private struct Playback {
        let motion: RabbitMotion
        let start: Date
    }

    @State private var playback: Playback?

    var body: some View {
        Group {
            if let playback {
                RabbitPlayback(motion: playback.motion, start: playback.start, repeats: false)
            } else {
                StillRabbit()
            }
        }
        .task { await animate() }
    }

    @MainActor
    private func animate() async {
        guard !Task.isCancelled else { return }
        playback = nil
        let actions: [(RabbitMotion, ClosedRange<Double>)] = [
            (.blink, 2.2...3.5), (.look, 2.8...4.2), (.hop, 3.8...5.5)
        ]
        do {
            while !Task.isCancelled {
                for (motion, pause) in actions {
                    try await Task.sleep(for: .seconds(Double.random(in: pause)))
                    try Task.checkCancellation()
                    playback = Playback(motion: motion, start: Date())
                    try await Task.sleep(for: .seconds(motion.duration))
                    try Task.checkCancellation()
                    playback = nil
                }
            }
        } catch {
            // The view disappeared or another activity took its place.
        }
    }
}

private struct RabbitPlayback: View {
    let motion: RabbitMotion
    let start: Date
    let repeats: Bool

    var body: some View {
        PetAtlas(asset: "DeskRabbit-motion-\(motion.rawValue)", frameCount: motion.frameCount,
                 start: start, repeats: repeats)
    }
}

private struct PetAtlas: View {
    static let framesPerSecond = 24.0
    let asset: String
    let frameCount: Int
    let start: Date
    let repeats: Bool
    var key: KuroCatKey? = nil

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / Self.framesPerSecond)) { tick in
            let elapsed = max(0, tick.date.timeIntervalSince(start)) * Self.framesPerSecond
            let phase = repeats ? elapsed.truncatingRemainder(dividingBy: Double(frameCount)) : elapsed
            let frame = Int(min(Double(frameCount - 1), phase))
            Canvas { context, size in
                let side = min(size.width, size.height)
                let viewport = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2,
                                      width: side, height: side)
                let columns = key.map { KuroCatKey.rows[$0.row].count } ?? Int(ceil(sqrt(Double(frameCount))))
                let rows = key == nil ? (frameCount + columns - 1) / columns : frameCount
                let column = key?.slot ?? frame % columns
                let row = key == nil ? frame / columns : frame
                let atlas = CGRect(x: viewport.minX - CGFloat(column) * side,
                                   y: viewport.minY - CGFloat(row) * side,
                                   width: CGFloat(columns) * side,
                                   height: CGFloat(rows) * side)
                var clipped = context
                clipped.clip(to: Path(viewport))
                let spriteSheet = clipped.resolve(Image(asset).interpolation(.high))
                clipped.draw(spriteSheet, in: atlas)
            }
        }
    }
}

struct DraftDeskPet: View {
    let stroke: KuroCatStroke
    @AppStorage(PetDefaults.enabled) private var enabled = false
    @AppStorage(PetDefaults.style) private var style = "rabbit"
    @AppStorage(PetDefaults.size) private var size = PetDefaults.initialSize

    var body: some View {
        if enabled, let selected = DeskPetStyle(id: style, library: .shared) {
            selected.sprite(activity: .resting, stroke: stroke)
                .frame(width: CGFloat(min(size, 72)), height: CGFloat(min(size, 72)))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 12)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }
}

private enum KuroMotion: String {
    case idle, left, right, think, search, hop

    var frameCount: Int {
        switch self {
        case .left, .right: 10
        case .idle, .think, .search: 36
        case .hop: 25
        }
    }
}

private struct KuroCatSprite: View {
    let activity: PetActivity
    let stroke: KuroCatStroke
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var tap: KuroCatKey?
    @State private var keyLabel: String?
    @State private var tapStart = Date()
    @State private var pendingKeys: [KuroCatKey] = []

    var body: some View {
        Group {
            if reduceMotion || scenePhase != .active {
                Image("DeskKuroCat-rest").resizable().interpolation(.high).scaledToFit()
            } else if let tap {
                PetAtlas(asset: "DeskKuroCat-keys-\(tap.row)", frameCount: KuroCatKey.frames,
                         start: tapStart, repeats: false, key: tap)
            } else {
                KuroCatActivity(activity: activity).id(activity)
            }
        }
        .overlay {
            GeometryReader { geometry in
                if scenePhase == .active, let keyLabel {
                    let side = min(geometry.size.width, geometry.size.height)
                    Text(verbatim: keyLabel)
                        .font(.system(size: min(10, side * 0.22), weight: .bold, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(Palette.ink)
                        .frame(width: side * 0.34, height: side * 0.24)
                        .background(Palette.field, in: RoundedRectangle(cornerRadius: 4))
                        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.stroke) }
                        .position(x: geometry.size.width / 2 + side * 0.17, y: geometry.size.height / 2 - side * 0.17)
                }
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
        .onChange(of: stroke.revision) { previous, revision in
            guard scenePhase == .active else { return }
            pendingKeys.append(contentsOf: stroke.keys.suffix(revision &- previous))
            if pendingKeys.count > 64 { pendingKeys.removeFirst(pendingKeys.count - 64) }
            if tap == nil || Date().timeIntervalSince(tapStart) >= 0.085 { playNextKey() }
        }
        .task(id: tapStart) {
            guard keyLabel != nil else { return }
            do {
                try await Task.sleep(for: .milliseconds(85))
                try Task.checkCancellation()
                if !pendingKeys.isEmpty {
                    playNextKey()
                    return
                }
                try await Task.sleep(for: .milliseconds(165))
                try Task.checkCancellation()
                tap = nil
                try await Task.sleep(for: .milliseconds(350))
                try Task.checkCancellation()
                keyLabel = nil
            } catch { }
        }
    }

    private func playNextKey() {
        guard !pendingKeys.isEmpty else { return }
        let key = pendingKeys.removeFirst()
        tapStart = Date()
        tap = key
        keyLabel = key.label
    }
}

private struct KuroCatActivity: View {
    let activity: PetActivity
    @State private var start = Date()

    private var motion: KuroMotion {
        switch activity {
        case .resting: .idle
        case .thinking, .waitingForApproval: .think
        case .coding: .left
        case .searching: .search
        case .playing, .celebrating: .hop
        }
    }

    var body: some View {
        PetAtlas(asset: "DeskKuroCat-\(motion.rawValue)", frameCount: motion.frameCount,
                 start: start, repeats: activity != .celebrating)
            .overlay(alignment: .topTrailing) {
                if activity == .celebrating {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.link)
                        .accessibilityHidden(true)
                }
            }
    }
}
