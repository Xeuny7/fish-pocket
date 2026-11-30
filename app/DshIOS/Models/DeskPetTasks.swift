import Foundation
import Observation

struct DeskPetTask: Identifiable, Equatable {
    let session: String
    let destination: Destination

    enum Destination: Equatable {
        case approval(String)
        case result(DeskPetTaskResult)
        case running
    }

    var id: String {
        switch destination {
        case .approval(let id): "\(session):approval:\(id)"
        case .result(let result): "\(session):result:\(result.sequence)"
        case .running: "\(session):running"
        }
    }
}

struct DeskPetTaskResult: Codable, Equatable {
    let sequence: Int
    let turn: Int
    let failed: Bool
    let date: Date
}

@MainActor
@Observable
final class DeskPetTasks {
    static let preferenceKey = "dsh.deskPet.taskReminders"
    private static let storageKey = "dsh.deskPet.taskState"

    private struct State: Codable {
        var awaitingResults: [String: Date] = [:]
        var lastSequence: [String: Int] = [:]
        var unread: [String: DeskPetTaskResult] = [:]
    }

    private var state: State
    private(set) var celebrations: Set<String> = []
    var destination: DeskPetTask?
    @ObservationIgnored private var verification: Task<Void, Never>?
    @ObservationIgnored private var requested = false

    init() {
        state = UserDefaults.standard.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    static var enabled: Bool {
        UserDefaults.standard.bool(forKey: PetDefaults.enabled)
            && (UserDefaults.standard.object(forKey: preferenceKey) as? Bool ?? true)
    }

    func rows(in app: AppModel) -> [DeskPetTask] {
        let approvals = app.approvals.keys.sorted().filter { app.canOpenDeskPetTask($0) }.flatMap { session in
            (app.approvals[session] ?? []).map { DeskPetTask(session: session, destination: .approval($0.id)) }
        }
        let results = state.unread.filter { app.canOpenDeskPetTask($0.key) }.sorted { lhs, rhs in
            if lhs.value.failed != rhs.value.failed { return lhs.value.failed }
            if lhs.value.date != rhs.value.date { return lhs.value.date > rhs.value.date }
            return lhs.key < rhs.key
        }.map { DeskPetTask(session: $0.key, destination: .result($0.value)) }
        let running = app.connected ? app.sessions.values.filter {
            $0.running && (app.approvals[$0.id]?.isEmpty ?? true) && app.canTrackDeskPetResult($0.id)
        }.sorted {
            if $0.updatedAt == $1.updatedAt { return $0.id < $1.id }
            return $0.updatedAt > $1.updatedAt
        }.map { DeskPetTask(session: $0.id, destination: .running) } : []
        return approvals + results + running
    }

    func observeRunning(_ session: String, in app: AppModel, started: Bool = false) {
        guard Self.enabled, app.canTrackDeskPetResult(session),
              started || state.awaitingResults[session] == nil else { return }
        // A new turn invalidates a journal lookup and any unplayed celebration from the previous run.
        if let previous = state.unread[session] {
            celebrations.remove(DeskPetTask(session: session, destination: .result(previous)).id)
        }
        state.awaitingResults[session] = .now
        save()
    }

    func record(_ event: JSON, session: String, in app: AppModel, moreWork: Bool = false) {
        guard Self.enabled, app.canTrackDeskPetResult(session), let sequence = event["seq"].int,
              sequence > (state.lastSequence[session] ?? -1) else { return }
        let data = event["data"]
        let reason = data["reason"]
        let succeeded = reason["kind"].string == "completed"
        let failed = TurnFailure(reason: reason) != nil || reason["kind"].string == "max-tokens"
        state.lastSequence[session] = sequence
        if moreWork {
            state.awaitingResults[session] = state.awaitingResults[session] ?? Self.eventDate(event) ?? .now
        } else {
            state.awaitingResults.removeValue(forKey: session)
        }
        let turn = data["turn"].int ?? 0
        if failed || (succeeded && !moreWork) {
            let result = DeskPetTaskResult(sequence: sequence, turn: turn, failed: failed,
                                           date: Self.eventDate(event) ?? .now)
            if let old = state.unread[session] {
                celebrations.remove(DeskPetTask(session: session, destination: .result(old)).id)
            }
            state.unread[session] = result
            if succeeded {
                celebrations.insert(DeskPetTask(session: session, destination: .result(result)).id)
            }
        }
        save()
    }

    func refresh(in app: AppModel) {
        guard Self.enabled else { return }
        for session in app.sessions.values where session.running {
            observeRunning(session.id, in: app)
        }
        guard app.connected, app.hasLoadedSessionCatalog else { return }
        requested = true
        guard verification == nil else { return }
        verification = Task { [weak self, weak app] in
            guard let self else { return }
            defer {
                self.verification = nil
                // A quick off/on can request a new read before the cancelled read unwinds.
                if Task.isCancelled && self.requested && Self.enabled, let app {
                    self.refresh(in: app)
                }
            }
            guard let app else { return }
            while self.requested && !Task.isCancelled && Self.enabled && app.connected {
                self.requested = false
                let pending = self.state.awaitingResults.sorted { $0.value > $1.value }
                for (session, since) in pending {
                    guard !Task.isCancelled, Self.enabled, app.connected else { return }
                    guard app.canTrackDeskPetResult(session) else {
                        self.state.awaitingResults.removeValue(forKey: session)
                        self.save()
                        continue
                    }
                    await self.verifyStoppedSession(session, since: since, in: app)
                }
            }
        }
    }

    private func verifyStoppedSession(_ session: String, since: Date, in app: AppModel) async {
        let generation = app.generation
        func stillStopped() -> Bool {
            !Task.isCancelled && Self.enabled && app.connected && app.generation == generation
                && app.sessions[session]?.running == false && state.awaitingResults[session] == since
        }
        guard stillStopped() else { return }
        // Status and journal notifications can arrive in different orders.
        for attempt in 0..<3 {
            if attempt > 0 {
                do { try await Task.sleep(for: .milliseconds(300 * attempt)) } catch { return }
            }
            guard stillStopped() else { return }
            let page = try? await app.client.call("session/page", ["request": [
                "address": ["kind": "session", "sessionId": .string(session)], "maxMessages": 8,
            ]])
            guard stillStopped() else { return }
            guard let boundary = page?["records"].array.last(where: {
                let type = $0["event"]["type"].string
                return type == "turn/start" || type == "turn/end"
            }) else { continue }
            let event = boundary["event"]
            guard event["type"].string == "turn/end", let date = Self.eventDate(event),
                  date >= since, let sequence = event["seq"].int else { continue }
            guard sequence > (state.lastSequence[session] ?? -1) else { return }
            let request: JSON = ["sessionId": .string(session)]
            let projections = try? await app.client.call("session/projections", ["request": request])
            guard stillStopped() else { return }
            guard let projections else { continue }
            let inbox = projections["values"]["inbox"]
            let queued = (inbox["next-turn"].array + inbox["next-step"].array).contains {
                $0["source"]["kind"].string == "user" || $0["source"]["kind"].isNull
            }
            record(event, session: session, in: app, moreWork: queued)
            return
        }
    }

    func read(_ task: DeskPetTask) {
        guard case .result(let result) = task.destination, state.unread[task.session] == result else { return }
        state.unread.removeValue(forKey: task.session)
        celebrations.remove(task.id)
        save()
    }

    func consumeCelebration(for id: String) -> Bool {
        celebrations.remove(id) != nil
    }

    func suspend() {
        verification?.cancel()
        requested = false
        celebrations.removeAll()
        state.awaitingResults.removeAll()
        save()
    }

    private func save() {
        let oldest = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        state.unread = state.unread.filter { $0.value.date >= oldest }
        state.awaitingResults = state.awaitingResults.filter { $0.value >= oldest }
        if let data = try? JSONEncoder().encode(state) { UserDefaults.standard.set(data, forKey: Self.storageKey) }
    }

    private static func eventDate(_ event: JSON) -> Date? {
        event["time"].double.map { Date(timeIntervalSince1970: $0 / 1000) }
    }
}

extension AppModel {
    func canOpenDeskPetTask(_ session: String) -> Bool {
        guard !session.isEmpty, !isArchived(session) else { return false }
        if let summary = sessions[session] { return !summary.isSubagent && !summary.migrationRequired }
        return botTeam.route(ofSession: session) != nil
    }

    func deskPetTaskSource(_ session: String) -> String {
        switch botTeam.route(ofSession: session) {
        case .bot(let id): botTeam.bot(id)?.name ?? String(localized: "Bot")
        case .room(let id): botTeam.rooms.first(where: { $0.id == id })?.name ?? String(localized: "群聊")
        default: String(localized: "本机")
        }
    }

    func canTrackDeskPetResult(_ session: String) -> Bool {
        // A group relay ends before its members answer. Its live animation follows the relay book.
        guard canOpenDeskPetTask(session) else { return false }
        if case .room? = botTeam.route(ofSession: session) { return false }
        return true
    }

    func openDeskPetTask(_ task: DeskPetTask) {
        guard canOpenDeskPetTask(task.session) else { return }
        if case .approval(let id) = task.destination,
           approvals[task.session]?.contains(where: { $0.id == id }) != true { return }
        deskPetTasks.destination = task
        if let route = botTeam.route(ofSession: task.session) {
            switch route {
            case .bot(let id) where botTeam.bot(id)?.sessionId == task.session:
                botTeam.openRequest = BotOpenRequest(route: route)
                return
            case .room(let id) where botTeam.rooms.first(where: { $0.id == id })?.sessionId == task.session:
                botTeam.openRequest = BotOpenRequest(route: route)
                return
            default: break
            }
        }
        open(session: task.session)
    }
}
