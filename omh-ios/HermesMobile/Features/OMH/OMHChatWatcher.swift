import Foundation
import Observation

@MainActor @Observable
final class OMHChatWatcher {
    private(set) var client: HermesOMHClient?
    private(set) var session: String?
    private(set) var activeRuns: [OMHRun] = []
    var run: OMHRun? { activeRuns.first }
    private var ownPlan: OMHPlan?
    var plan: OMHPlan? { run != nil || ownPlan?.hasOpenWork == true ? ownPlan : nil }

    private let sleep: @MainActor @Sendable (Duration) async throws -> Void
    private let runs: @MainActor (HermesOMHClient, String) async throws -> OMHRuns
    private let hud: @MainActor (HermesOMHClient, String) async throws -> OMHHUD
    var isLoading: Bool { request != nil }
    private var request: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var pending = 0
    @ObservationIgnored private var turnID: String?
    @ObservationIgnored private var sheetID: UUID?
    @ObservationIgnored private var finished = Set<OMHRun.ID>()
    @ObservationIgnored private var foreground = false

    init(sleep: @escaping @MainActor @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         runs: @escaping @MainActor (HermesOMHClient, String) async throws -> OMHRuns = { try await $0.runs(limit: 100, session: $1) },
         hud: @escaping @MainActor (HermesOMHClient, String) async throws -> OMHHUD = { try await $0.hud(session: $1) }) {
        self.sleep = sleep
        self.runs = runs
        self.hud = hud
    }

    func strips(pinned: HermesPlan?) -> (omh: OMHChatSummary?, hermes: HermesPlan?) {
        let sameItems = pinned.map { plan?.hasSameItems(as: $0) == true } ?? false
        if let run { return (OMHChatSummary(run: run), sameItems ? nil : pinned) }
        guard let plan else { return (nil, pinned) }
        if sameItems, let pinned, plan.matches(pinned) { return (nil, pinned) }
        return (OMHChatSummary(plan: plan), sameItems ? nil : pinned)
    }

    func openSheet() -> OMHChatPresentation {
        let selection = OMHChatPresentation(runs: activeRuns)
        sheetID = selection.id
        finished.removeAll()
        return selection
    }

    func plan(for selection: OMHChatPresentation) -> OMHPlan? {
        guard sheetID == selection.id else { return nil }
        return selection.runs.isEmpty ? plan : ownPlan
    }

    func finishedRun(_ id: OMHRun.ID, in selection: OMHChatPresentation) {
        guard sheetID == selection.id, finished.insert(id).inserted else { return }
        refresh()
    }

    func dismissSheet() {
        guard sheetID != nil else { return }
        sheetID = nil
        if finished.isEmpty { refresh() }
    }

    private func refresh() {
        timer?.cancel()
        timer = nil
        pending = max(pending, 1)
        resume()
    }

    func update(client: HermesOMHClient, session: String, turnID: String?, foreground: Bool) {
        guard session.nonEmpty != nil else { return leave() }
        let changed = self.session != session || self.client?.http !== client.http || self.client?.profile != client.profile
        guard changed || self.turnID != turnID || self.foreground != foreground else { return }
        if changed {
            leave()
            self.client = client
            self.session = session
            pending = 1
        } else if self.turnID != turnID {
            if self.foreground && foreground {
                pending += self.turnID != nil && turnID != nil ? 2 : 1
            } else {
                pending = 1
            }
        }
        self.turnID = turnID
        self.foreground = foreground
        timer?.cancel()
        timer = nil
        if !foreground {
            if request != nil || pending > 0 { pending = 1 }
            request?.cancel()
            return
        }
        resume()
    }

    func leave() {
        timer?.cancel()
        timer = nil
        request?.cancel()
        pending = 0
        client = nil
        session = nil
        activeRuns = []
        ownPlan = nil
        sheetID = nil
    }

    private func resume() {
        guard foreground, request == nil, let client, let session else { return }
        guard !client.http.unavailableOMHProfiles.contains(client.profile), !client.http.isRetired else {
            pending = 0
            activeRuns = []
            ownPlan = nil
            return
        }
        if pending > 0 {
            pending -= 1
            request = Task { [weak self] in
                guard let self else { return }
                if !Task.isCancelled && !client.http.unavailableOMHProfiles.contains(client.profile) {
                    await self.fetch(client, session)
                }
                self.request = nil
                self.resume()
            }
        } else if turnID != nil {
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
            let active = response.sections.inProgress
            activeRuns = active.filter(\.needsChatAttention) + active.filter { !$0.needsChatAttention }
        } catch HermesOMHError.notInstalled, HermesOMHError.tooOld {
            guard !Task.isCancelled else { return }
            client.http.unavailableOMHProfiles.insert(client.profile)
            return
        } catch {}
        guard !Task.isCancelled, foreground, !client.http.unavailableOMHProfiles.contains(client.profile) else { return }
        do {
            let todo = try await hud(client, session).todo
            try Task.checkCancellation()
            ownPlan = todo?.shouldShow == true ? todo : nil
        } catch HermesOMHError.notFound {
            guard !Task.isCancelled else { return }
            client.http.unavailableOMHProfiles.insert(client.profile)
        } catch {}
    }
}

private extension OMHPlan {
    func hasSameItems(as pinned: HermesPlan) -> Bool {
        guard items.count == pinned.items.count || (shortened && counts?.total == pinned.items.count) else {
            return false
        }
        return items.elementsEqual(pinned.items.prefix(items.count)) { $0.text.nonEmpty == $1.content }
    }

    func matches(_ pinned: HermesPlan) -> Bool {
        guard status == "established", deferredReason == nil, planStage != "awaiting_acceptance",
              !shortened, skipped == 0, worked == pinned.completedCount else { return false }
        return items.elementsEqual(pinned.items) { item, other in
            guard item.phase?.nonEmpty == nil, item.blockedReason?.nonEmpty == nil else { return false }
            switch (item.state, other.status) {
            case ("pending", "pending"), ("active", "in_progress"), ("done", "completed"): return true
            default: return false
            }
        }
    }
}
