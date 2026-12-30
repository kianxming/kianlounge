import Observation
import XCTest
@testable import HermesMobile

@MainActor final class OMHScreenModelTests: XCTestCase {
    func testBoardKeepsSectionsAndTruncationAfterFailedRefresh() async throws {
        let data = Data("""
        {"truncated":true,"runs":[
          {"key":"a","run":"first","state":"running","updated":2},
          {"key":"a","run":"last","state":"done"},
          {"key":"a","run":"broken","state":"needs_repair","updated":3},
          {"key":"a","run":"recent","state":"stopped","updated":1},
          {"key":"a","run":"paused","state":"paused","updated":4}
        ]}
        """.utf8)
        let board = OMHBoard(try JSONDecoder.snakeCase.decode(OMHRuns.self, from: data))
        let clock = OMHTestClock()
        var requests = 0
        let model = OMHScreenModel<OMHBoard>(sleep: clock.sleep) {
            requests += 1
            if requests > 1 { throw HermesOMHError.server("failed") }
            return board
        }
        let owner = UUID()
        model.appear(owner, active: true)
        defer { model.disappear(owner) }
        await waitUntil("initial board") { clock.intervals.count == 1 }
        XCTAssertEqual(model.content?.attention.map(\.run), ["paused", "broken"])
        XCTAssertEqual(model.content?.running.map(\.run), ["first"])
        XCTAssertEqual(model.content?.recent.map(\.run), ["recent", "last"])
        XCTAssertEqual(model.content?.truncated, true)
        await model.refresh()
        XCTAssertEqual(model.issue, .failed)
        XCTAssertEqual(model.content?.attention.map(\.run), ["paused", "broken"])
        XCTAssertEqual(model.content?.running.map(\.run), ["first"])
        XCTAssertEqual(model.content?.recent.map(\.run), ["recent", "last"])
    }

    func testClockTracksActivityAndStopsWhenHiddenOrInBackground() async throws {
        let active = OMHBoard(try recorded(OMHRuns.self, "runs"))
        let empty = OMHBoard(try JSONDecoder.snakeCase.decode(OMHRuns.self, from: Data(#"{"runs":[]}"#.utf8)))
        let clock = OMHTestClock()
        var requests = 0
        let model = OMHScreenModel<OMHBoard>(sleep: clock.sleep) {
            requests += 1
            return requests == 2 ? empty : active
        }
        let owner = UUID()
        model.appear(owner, active: false)
        await model.refresh()
        XCTAssertEqual(requests, 0)
        model.setActive(true, for: owner)
        await waitUntil("first delay") { clock.intervals.count == 1 }
        XCTAssertEqual(clock.intervals, [.seconds(5)])
        clock.advance()
        await waitUntil("empty board") { clock.intervals.count == 2 }
        XCTAssertEqual(model.content?.isEmpty, true)
        XCTAssertEqual(clock.intervals.last, .seconds(30))
        model.setActive(false, for: owner)
        await waitUntil("background cancels timer") { clock.cancellations == 1 }
        await model.refresh()
        XCTAssertEqual(requests, 2)
        model.setActive(true, for: owner)
        await waitUntil("foreground reload") { clock.intervals.count == 3 }
        XCTAssertEqual(clock.intervals.last, .seconds(5))
        model.disappear(owner)
        await waitUntil("hidden cancels timer") { clock.cancellations == 2 }
        model.setActive(true, for: owner)
        await model.refresh()
        XCTAssertEqual(requests, 3)
    }

    func testRunAndStepShareRefreshThroughCancelledSwipe() async throws {
        let detail = try recorded(OMHRunDetail.self, "run_failed")
        let clock = OMHTestClock()
        let gate = OMHRequestGate()
        var requests = 0
        let model = OMHScreenModel<OMHRunDetail>(sleep: clock.sleep) {
            requests += 1
            if requests == 1 { await gate.enter() }
            return detail
        }
        let run = UUID()
        let step = UUID()
        model.appear(run, active: true)
        await waitUntil("run loading") { gate.calls == 1 }
        model.appear(step, active: true)
        model.disappear(run)
        gate.release()
        await waitUntil("step timer") { clock.intervals.count == 1 }
        XCTAssertEqual(requests, 1)
        model.appear(run, active: true)
        model.disappear(run)
        clock.advance()
        await waitUntil("step still refreshing") { clock.intervals.count == 2 }
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(clock.cancellations, 0)
        await model.refresh()
        XCTAssertEqual(requests, 3)
        await waitUntil("pull rescheduled") { clock.intervals.count == 3 && clock.cancellations == 1 }
        model.disappear(step)
        await waitUntil("last owner gone") { clock.cancellations == 2 }
        await model.refresh()
        XCTAssertEqual(requests, 3)
    }

    func testHeldSkillsDoNotBlockBoardTimerOrPull() async throws {
        let board = OMHBoard(try recorded(OMHRuns.self, "runs"))
        let clock = OMHTestClock()
        let gate = OMHRequestGate()
        var loads = 0
        var reads = 0
        let model = OMHScreenModel<OMHBoard>(sleep: clock.sleep, skills: {
            reads += 1
            if reads == 1 { await gate.enter() }
            let skill = SkillSummary(name: "dag-ulw", category: nil, description: nil, path: nil, disabled: false)
            return SkillsResponse(skills: [skill])
        }) {
            loads += 1
            return board
        }
        let owner = UUID()
        model.appear(owner, active: true)
        defer { model.disappear(owner) }
        await waitUntil("skill request") { gate.calls == 1 }
        await waitUntil("board timer") { clock.intervals.count == 1 }
        guard !clock.intervals.isEmpty else { return gate.release() }
        clock.advance()
        await waitUntil("timed refresh") { clock.intervals.count == 2 }
        let pulled = XCTestExpectation(description: "pull completed while skills are pending")
        let pull = Task {
            await model.refresh()
            pulled.fulfill()
        }
        await awaitSignal(pulled, timeout: 5)
        XCTAssertEqual(loads, 3)
        let scheduled = model.skillRequest
        gate.release()
        await pull.value
        await scheduled?.value
        XCTAssertEqual(reads, 1)
        await waitUntil("button enabled") { model.canCreateTask }
    }

    func testFailedSkillReadKeepsButtonUntilNextTickRetries() async throws {
        let board = OMHBoard(try recorded(OMHRuns.self, "runs"))
        let clock = OMHTestClock()
        let failed = XCTestExpectation(description: "skill request failed")
        var reads = 0
        let model = OMHScreenModel<OMHBoard>(sleep: clock.sleep, skills: {
            reads += 1
            if reads == 2 {
                failed.fulfill()
                throw HermesOMHError.server("failed")
            }
            let skill = SkillSummary(name: "dag-ulw", category: nil, description: nil, path: nil, disabled: reads > 2)
            return SkillsResponse(skills: [skill])
        }) { board }
        let owner = UUID()
        model.appear(owner, active: true)
        defer { model.disappear(owner) }
        await waitUntil("enabled") { clock.intervals.count == 1 && model.canCreateTask }
        XCTAssertTrue(model.canCreateTask)
        await model.refresh()
        await awaitSignal(failed, timeout: 5)
        await waitUntil("failed skill read") { clock.intervals.count == 2 }
        XCTAssertTrue(model.canCreateTask)
        clock.advance()
        await waitUntil("disabled") { clock.intervals.count == 3 && !model.canCreateTask }
        XCTAssertFalse(model.canCreateTask)
        clock.advance()
        await waitUntil("regular tick") { clock.intervals.count == 4 }
        await model.skillRequest?.value
        XCTAssertEqual(reads, 3)
    }

    func testStepDurationRequiresProgressOrKnownEnd() async throws {
        func duration(_ state: String, _ attempt: String, now: TimeInterval = 20) throws -> String? {
            let data = Data("""
            {"id":"a","state":"\(state)","attempts":[{"n":1,"state":"\(attempt)","started":10}]}
            """.utf8)
            return try JSONDecoder.snakeCase.decode(OMHNode.self, from: data).duration(now: now)
        }
        XCTAssertNil(try duration("done", "closed"))
        XCTAssertNil(try duration("running", "open", now: 9))
        for (state, attempt) in [("running", "closed"), ("handed_out", "closed"), ("paused", "open")] {
            XCTAssertEqual(try duration(state, attempt), ChatWorkingElapsedFormatter.label(seconds: 10))
        }
    }

    func testWrongRunOrInvalidNodesKeepsLastDetailUntilValidEmptyList() async throws {
        defer { HermesHostFixture.reset() }
        let previous = try recorded(OMHRunDetail.self, "run")
        let id = previous.run.id
        let record = BotConnection(id: UUID(), name: "Host", address: URL(string: "https://hermes.example")!,
                                   username: "user", password: "fixture")
        let configuration = HermesHostFixture.configuration { _ in nil }
        let client = HermesOMHClient(http: HermesConnection(connection: record, configuration: configuration), profile: "test")
        let clock = OMHTestClock()
        var initial = true
        let model = OMHScreenModel<OMHRunDetail>(sleep: clock.sleep) {
            if initial {
                initial = false
                return previous
            }
            return try await client.run(key: id.key, run: id.run)
        }
        let owner = UUID()
        model.appear(owner, active: true)
        defer { model.disappear(owner) }
        await waitUntil("last good detail") { clock.intervals.count == 1 }
        func reply(_ key: String, _ run: String, _ nodes: String) {
            let body = Data("""
            {"run":{"key":"\(key)","run":"\(run)","state":"running"}\(nodes)}
            """.utf8)
            _ = HermesHostFixture.configuration { request in
                request.url?.path == "/api/plugins/omh/run" ? .body(200, body) : nil
            }
        }
        let empty = #","nodes":[]"#
        for (key, run, nodes) in [("other", id.run, empty), (id.key, "other", empty), (id.key, id.run, ""),
                                  (id.key, id.run, #","nodes":{}"#), (id.key, id.run, #","nodes":null"#)] {
            reply(key, run, nodes)
            await model.refresh()
            XCTAssertEqual(model.issue, .failed)
            XCTAssertEqual(model.content?.run.id, id)
            XCTAssertEqual(model.content?.nodes.map(\.id), previous.nodes.map(\.id))
        }
        reply(id.key, id.run, empty)
        await model.refresh()
        XCTAssertNil(model.issue)
        XCTAssertEqual(model.content?.nodes.count, 0)
    }

    func testMissingOrOldPluginStopsAutomaticRefresh() async {
        for error in [HermesOMHError.notInstalled, .tooOld] {
            var requests = 0
            let clock = OMHTestClock()
            let model = OMHScreenModel<OMHBoard>(sleep: clock.sleep) {
                requests += 1
                throw error
            }
            let owner = UUID()
            model.appear(owner, active: true)
            await waitUntil("plugin state") { model.issue != nil }
            XCTAssertEqual(model.issue, error == .tooOld ? .tooOld : .notInstalled)
            model.setActive(false, for: owner)
            model.setActive(true, for: owner)
            model.disappear(owner)
            XCTAssertTrue(clock.intervals.isEmpty)
            XCTAssertEqual(requests, 1)
        }
    }

    func testRunDisappearsOnUnknownRunOrMissingDetail() async throws {
        let detail = try recorded(OMHRunDetail.self, "run_failed")
        for error in [HermesOMHError.server("unknown run"), .notFound] {
            let clock = OMHTestClock()
            var requests = 0
            let model = OMHScreenModel<OMHRunDetail>(sleep: clock.sleep) {
                requests += 1
                if requests == 1 { return detail }
                throw error
            }
            let owner = UUID()
            model.appear(owner, active: true)
            await waitUntil("run needs repair") { clock.intervals.count == 1 }
            XCTAssertEqual(clock.intervals, [.seconds(5)])
            clock.advance()
            await waitUntil("run gone") { model.issue == .disappeared }
            XCTAssertNil(model.content)
            model.disappear(owner)
        }
    }

    func testCancelledReplyCannotReplaceDataOrOverlapTheNextRequest() async throws {
        let board = OMHBoard(try recorded(OMHRuns.self, "runs"))
        let gate = OMHRequestGate()
        let clock = OMHTestClock()
        let model = OMHScreenModel<OMHBoard>(sleep: clock.sleep) {
            await gate.enter()
            return board
        }
        let owner = UUID()
        model.appear(owner, active: true)
        defer { model.disappear(owner) }
        await waitUntil("request held") { gate.calls == 1 }
        let pulling = XCTestExpectation(description: "pull while loading")
        let pull = Task {
            pulling.fulfill()
            await model.refresh()
        }
        await awaitSignal(pulling)
        XCTAssertEqual(gate.calls, 1)
        model.disappear(owner)
        model.appear(owner, active: true)
        gate.release()
        await waitUntil("replacement held") { gate.calls == 2 }
        XCTAssertNil(model.content)
        XCTAssertEqual(gate.peak, 1)
        gate.release()
        await pull.value
        await waitUntil("replacement published") { model.content != nil }
        XCTAssertEqual(gate.calls, 2)
        XCTAssertEqual(model.content?.running.map(\.run), ["mobile", "old"])
    }

    func testOnlyExplicitlyEnabledDagSkillAllowsDraft() async {
        func allows(_ name: String, disabled: Bool?) -> Bool {
            let skill = SkillSummary(name: name, category: nil, description: nil, path: nil, disabled: disabled)
            return OMHBoard.allowsNewTask(SkillsResponse(skills: [skill]))
        }
        XCTAssertTrue(allows("dag-ulw", disabled: false))
        XCTAssertFalse(allows("dag-ulw", disabled: true))
        XCTAssertFalse(allows("dag-ulw", disabled: nil))
        XCTAssertFalse(allows("other", disabled: false))
    }

    func testOnlyStackedParallelLayersHaveOneVisibleCaption() async throws {
        let nodes = try recorded(OMHRunDetail.self, "run").nodes
        let wide = OMHGraphRow.rows(nodes, pairs: true)
        XCTAssertEqual(wide.filter(\.showsParallelCaption).flatMap(\.nodes).map(\.id), ["api"])
        let lastParallel = try XCTUnwrap(wide.first { $0.nodes.first?.id == "copy" })
        let next = try XCTUnwrap(wide.first { $0.nodes.first?.id == "glue" })
        let first = try XCTUnwrap(wide.first)
        XCTAssertEqual(lastParallel.spacing(after: first, links: [[]]), 10)
        XCTAssertEqual(next.spacing(after: lastParallel, links: [[]]), 20)
        XCTAssertEqual(next.spacing(after: first, links: [["api"]]), 34)
        let pair = Array(nodes.prefix(2))
        XCTAssertFalse(OMHGraphRow.rows(pair, pairs: true).contains(where: \.showsParallelCaption))
        XCTAssertEqual(OMHGraphRow.rows(pair, pairs: false).map(\.showsParallelCaption), [true, false])
    }

    func testDrawnDependenciesOmitAmbiguousCrossings() async {
        let above = ["a", "b"]
        XCTAssertEqual(omhDrawnDependencies(above: above, below: [["b"], ["a"]]), [[], []])
        XCTAssertEqual(omhDrawnDependencies(above: above, below: [above, ["a"]]), [["a"], []])
        XCTAssertEqual(omhDrawnDependencies(above: above, below: [["b"], above]), [[], ["b"]])
        XCTAssertEqual(omhDrawnDependencies(above: above, below: [above, above]), [above, above])
        XCTAssertEqual(omhDrawnDependencies(above: above, below: [["b", "c"], []]), [["b"], []])
    }

    func testFinishedRunRequiresAnExplicitVerifiedVerdict() async throws {
        let runs = try JSONDecoder.snakeCase.decode(OMHRuns.self, from: Data("""
        {"runs":[
          {"key":"a","run":"a","state":"done"},
          {"key":"a","run":"b","state":"done","verdict":"inconclusive"},
          {"key":"a","run":"c","state":"done","verdict":"verify_failed"},
          {"key":"a","run":"d","state":"done","verdict":"unverified"},
          {"key":"a","run":"e","state":"done","verdict":"verified"}
        ]}
        """.utf8))
        XCTAssertEqual(runs.runs.map { $0.status.text }, [
            "Done, not verified", "Done, not verified", "Verification failed", "Done, not verified", "Done"
        ])
        XCTAssertEqual(runs.runs[2].status.tone, .failed)
        XCTAssertEqual(runs.runs.last?.goalStatus?.text, "Verified")
    }

    func testKoreanOMHTableIsInTheApplicationBundle() async throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "ko", ofType: "lproj"))
        let korean = try XCTUnwrap(Bundle(path: path))
        XCTAssertEqual(korean.localizedString(forKey: "New OMH task", value: nil, table: "OMH"), "새 OMH 작업")
        XCTAssertEqual(korean.localizedString(forKey: "Done, not verified", value: nil, table: "OMH"), "완료 · 검증 안 됨")
        let record = korean.localizedString(forKey: "There wasn’t enough room to keep the file comparison record.",
                                            value: nil, table: "OMH")
        XCTAssertTrue(record.contains("제한 크기"))
        let timeout = korean.localizedString(forKey: "The file change check timed out.", value: nil, table: "OMH")
        XCTAssertTrue(timeout.contains("제한 시간"))
    }

    private func recorded<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/OMH/\(name).json")
        guard let data = try? Data(contentsOf: url) else { throw XCTSkip("Fixture source tree unavailable") }
        return try JSONDecoder.snakeCase.decode(type, from: data)
    }
}

@MainActor @Observable final class OMHTestClock {
    private(set) var intervals: [Duration] = []
    private(set) var cancellations = 0
    private var pending: [Int: CheckedContinuation<Void, Error>] = [:]

    var sleep: @MainActor @Sendable (Duration) async throws -> Void {
        { [self] duration in
            self.intervals.append(duration)
            let id = self.intervals.count
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    self.pending[id] = continuation
                }
            } onCancel: {
                Task { @MainActor in
                    if let wait = self.pending.removeValue(forKey: id) {
                        self.cancellations += 1
                        wait.resume(throwing: CancellationError())
                    }
                }
            }
        }
    }

    func advance() {
        guard let wait = pending.removeValue(forKey: intervals.count) else { return XCTFail("No pending timer") }
        wait.resume()
    }
}

@MainActor @Observable final class OMHRequestGate {
    private(set) var calls = 0
    private(set) var peak = 0
    private var held: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        calls += 1
        await withCheckedContinuation { continuation in
            held.append(continuation)
            peak = max(peak, held.count)
        }
    }

    func release() {
        guard !held.isEmpty else { return XCTFail("No pending request") }
        held.removeFirst().resume()
    }
}
