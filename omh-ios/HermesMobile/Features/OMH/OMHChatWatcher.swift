import Foundation
import Observation

@MainActor @Observable
final class OMHChatWatcher {
    private(set) var client: HermesOMHClient?
    private(set) var session: String?
    private(set) var run: OMHRun?
    private(set) var plan: OMHPlan?

    private let sleep: @MainActor @Sendable (Duration) async throws -> Void
    private let runs: @MainActor (HermesOMHClient, String) async throws -> OMHRuns
    private let hud: @MainActor (HermesOMHClient, String) async throws -> OMHHUD
    var isLoading: Bool { request != nil }
    private var request: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var pending = 0
    @ObservationIgnored private var turnActive = false
    @ObservationIgnored private var foreground = false

    init(sleep: @escaping @MainActor @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         runs: @escaping @MainActor (HermesOMHClient, String) async throws -> OMHRuns = { try await $0.runs(limit: 100, session: $1) },
         hud: @escaping @MainActor (HermesOMHClient, String) async throws -> OMHHUD = { try await $0.hud(session: $1) }) {
        self.sleep = sleep
        self.runs = runs
        self.hud = hud
    }

    func strip(pinned: HermesPlan?) -> OMHChatSummary? {
        if let run { return OMHChatSummary(run: run) }
        guard let plan else { return nil }
        if let pinned, pinned.items.elementsEqual(plan.items, by: { $0.content == $1.text.nonEmpty }) {
            return nil
        }
        return OMHChatSummary(plan: plan)
    }

    func update(client: HermesOMHClient, session: String, turnActive: Bool, foreground: Bool) {
        guard session.nonEmpty != nil else { return leave() }
        let changed = self.session != session || self.client?.http !== client.http || self.client?.profile != client.profile
        let trigger = changed || self.turnActive != turnActive
        guard trigger || self.foreground != foreground else { return }
        if changed {
            leave()
            self.client = client
            self.session = session
        }
        self.turnActive = turnActive
        self.foreground = foreground
        timer?.cancel()
        timer = nil
        if trigger { pending += 1 }
        resume()
    }

    func leave() {
        timer?.cancel()
        timer = nil
        request?.cancel()
        pending = 0
        client = nil
        session = nil
        run = nil
        plan = nil
    }

    private func resume() {
        guard request == nil, let client, let session else { return }
        guard !client.http.omhChatUnavailable, !client.http.isRetired else {
            pending = 0
            run = nil
            plan = nil
            return
        }
        if pending > 0 {
            pending -= 1
            request = Task { [weak self] in
                guard let self else { return }
                if !Task.isCancelled && !client.http.omhChatUnavailable {
                    await self.fetch(client, session)
                }
                self.request = nil
                self.resume()
            }
        } else if turnActive && foreground {
            timer = Task { [weak self, sleep] in
                guard !Task.isCancelled else { return }
                do { try await sleep(.seconds(8)) } catch { return }
                guard !Task.isCancelled, let self else { return }
                self.timer = nil
                self.pending += 1
                self.resume()
            }
        }
    }

    private func fetch(_ client: HermesOMHClient, _ session: String) async {
        do {
            let response = try await runs(client, session)
            try Task.checkCancellation()
            guard !client.http.omhChatUnavailable else { return }
            let responseHUD = try await hud(client, session)
            let todo = responseHUD.todo
            try Task.checkCancellation()
            run = response.sections.inProgress.first
            if let todo, todo.shouldShow, todo.items.contains(where: { $0.state != "done" }) {
                plan = todo
            } else {
                plan = nil
            }
        } catch HermesOMHError.notInstalled, HermesOMHError.tooOld {
            guard !Task.isCancelled else { return }
            client.http.omhChatUnavailable = true
        } catch {}
    }
}
