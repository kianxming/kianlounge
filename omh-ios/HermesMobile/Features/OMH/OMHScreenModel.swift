import Foundation
import Observation

protocol OMHRefreshContent {
    var hasActiveRun: Bool { get }
}

struct OMHBoard: OMHRefreshContent {
    let attention: [OMHRun]
    let running: [OMHRun]
    let recent: [OMHRun]
    let truncated: Bool

    init(_ response: OMHRuns) {
        let sections = response.sections
        attention = sections.inProgress.filter(\.needsAttention)
        running = sections.inProgress.filter { $0.state == "running" }
        recent = sections.recent
        truncated = response.truncated
    }

    var hasActiveRun: Bool { !attention.isEmpty || !running.isEmpty }
    var isEmpty: Bool { !hasActiveRun && recent.isEmpty }

    static func allowsNewTask(_ response: SkillsResponse) -> Bool {
        response.skills?.contains { $0.name == "dag-ulw" && $0.disabled == false } == true
    }
}

extension OMHRunDetail: OMHRefreshContent {
    var hasActiveRun: Bool { run.isInProgress }
}

@MainActor @Observable
final class OMHScreenModel<Content: OMHRefreshContent> {
    enum Issue: Equatable {
        case notInstalled, tooOld, disappeared, failed
    }

    private(set) var content: Content?
    private(set) var issue: Issue?
    private(set) var canCreateTask = false

    private let onFinished: (@MainActor () -> Void)?
    private let load: @MainActor () async throws -> Content
    private let skills: (@MainActor () async throws -> SkillsResponse)?
    private let sleep: @MainActor @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored private(set) var skillRequest: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var owners: [UUID: Bool] = [:]
    @ObservationIgnored private var retrySkills = false
    private var active: Bool { owners.values.contains(true) }

    init(sleep: @escaping @MainActor @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         skills: (@MainActor () async throws -> SkillsResponse)? = nil,
         onFinished: (@MainActor () -> Void)? = nil,
         load: @escaping @MainActor () async throws -> Content) {
        self.onFinished = onFinished
        self.sleep = sleep
        self.skills = skills
        self.load = load
    }

    func appear(_ id: UUID, active: Bool) {
        updateOwner(id, active)
    }

    func disappear(_ id: UUID) {
        updateOwner(id, nil)
    }

    func setActive(_ value: Bool, for id: UUID) {
        guard owners[id] != nil else { return }
        updateOwner(id, value)
    }

    private func updateOwner(_ id: UUID, _ value: Bool?) {
        let wasActive = active
        owners[id] = value
        guard active != wasActive else { return }
        if active {
            if shouldRefresh { start(checkSkills: true) }
        } else {
            timer?.cancel()
            timer = nil
            request?.cancel()
            skillRequest?.cancel()
            skillRequest = nil
        }
    }

    func refresh() async {
        guard active, !Task.isCancelled else { return }
        start(checkSkills: true)
        await request?.value
    }

    private var shouldRefresh: Bool {
        issue == nil || issue == .failed
    }

    private func start(checkSkills: Bool) {
        guard active, request == nil else { return }
        timer?.cancel()
        timer = nil
        request = Task { [weak self] in
            guard let self else { return }
            if !Task.isCancelled { await self.fetch(checkSkills: checkSkills) }
            self.request = nil
            guard self.active else { return }
            if Task.isCancelled {
                self.start(checkSkills: true)
            } else if self.shouldRefresh {
                self.schedule()
            }
        }
    }

    private func schedule() {
        let interval: Duration = content?.hasActiveRun == true ? .seconds(5) : .seconds(30)
        timer = Task { [weak self, sleep] in
            guard !Task.isCancelled else { return }
            do { try await sleep(interval) } catch { return }
            guard !Task.isCancelled else { return }
            self?.start(checkSkills: false)
        }
    }

    private func fetch(checkSkills: Bool) async {
        do {
            let response = try await load()
            try Task.checkCancellation()
            let needsSkills = checkSkills || retrySkills || content == nil
            content = response
            issue = nil
            if !response.hasActiveRun { onFinished?() }
            if needsSkills, let skills, skillRequest == nil {
                skillRequest = Task { [weak self] in
                    guard !Task.isCancelled else { return }
                    let response = try? await skills()
                    guard !Task.isCancelled, let self else { return }
                    self.skillRequest = nil
                    self.retrySkills = response == nil
                    if let response { self.canCreateTask = OMHBoard.allowsNewTask(response) }
                }
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            switch error as? HermesOMHError {
            case .notInstalled: issue = .notInstalled
            case .tooOld: issue = .tooOld
            case .notFound, .server("unknown run"):
                guard Content.self == OMHRunDetail.self else {
                    issue = .failed
                    return
                }
                issue = .disappeared
                onFinished?()
            default:
                issue = .failed
                return
            }
            skillRequest?.cancel()
            skillRequest = nil
            content = nil
            canCreateTask = false
        }
    }
}
