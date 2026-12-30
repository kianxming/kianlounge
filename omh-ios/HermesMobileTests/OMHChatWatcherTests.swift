import XCTest
@testable import HermesMobile

@MainActor final class OMHChatWatcherTests: XCTestCase {
    func testOpenAndTurnEdgesReadOnceAndOnlyForegroundTurnsScheduleTicks() async throws {
        let client = makeClient()
        let clock = OMHTestClock()
        let runs = try recorded(OMHRuns.self, "runs")
        let hud = try recorded(OMHHUD.self, "hud_plan")
        var reads: [String] = []
        let watcher = OMHChatWatcher(sleep: clock.sleep, runs: { source, session in
            XCTAssertTrue(source.http === client.http)
            XCTAssertEqual(source.profile, client.profile)
            reads.append(session)
            return runs
        }, hud: { _, session in
            reads.append(session)
            return hud
        })
        func update(_ active: Bool, foreground: Bool = true) {
            watcher.update(client: client, session: "chat", turnActive: active, foreground: foreground)
        }
        watcher.update(client: client, session: "", turnActive: true, foreground: true)
        XCTAssertFalse(watcher.isLoading)
        update(false)
        await waitUntil("open") { !watcher.isLoading }
        XCTAssertEqual(reads, ["chat", "chat"])
        XCTAssertTrue(clock.intervals.isEmpty)
        XCTAssertEqual(watcher.run?.run, "mobile")
        XCTAssertEqual(watcher.plan?.items.count, 3)
        update(true)
        update(true)
        await waitUntil("turn start") { clock.intervals.count == 1 }
        XCTAssertEqual(reads.count, 4)
        clock.advance()
        await waitUntil("tick") { clock.intervals.count == 2 }
        XCTAssertEqual(reads.count, 6)
        update(true, foreground: false)
        await waitUntil("background") { clock.cancellations == 1 }
        update(true)
        await waitUntil("foreground") { clock.intervals.count == 3 }
        XCTAssertEqual(reads.count, 6)
        update(false)
        await waitUntil("turn end") { clock.cancellations == 2 && !watcher.isLoading }
        XCTAssertEqual(reads.count, 8)
        update(true)
        await waitUntil("next turn") { clock.intervals.count == 4 }
        watcher.leave()
        await waitUntil("leave") { clock.cancellations == 3 }
        XCTAssertEqual(clock.intervals, Array(repeating: .seconds(8), count: 4))
        XCTAssertEqual(reads.count, 10)
        XCTAssertNil(watcher.strip(pinned: nil))
    }

    func testMissingPluginStopsBothChatsUntilConnectionChanges() async throws {
        let hud = try recorded(OMHHUD.self, "hud")
        let runs = try recorded(OMHRuns.self, "runs")
        for error in [HermesOMHError.notInstalled, .tooOld] {
            let client = makeClient()
            let clock = OMHTestClock()
            var calls = 0
            func makeWatcher() -> OMHChatWatcher {
                OMHChatWatcher(sleep: clock.sleep, runs: { _, _ in
                    calls += 1
                    if calls == 1 { throw error }
                    return runs
                }, hud: { _, _ in hud })
            }
            let first = makeWatcher()
            first.update(client: client, session: "one", turnActive: true, foreground: true)
            await waitUntil("plugin response") { !first.isLoading }
            first.update(client: client, session: "one", turnActive: false, foreground: true)
            let second = makeWatcher()
            second.update(client: client, session: "two", turnActive: true, foreground: true)
            await waitUntil("both stopped") { !first.isLoading && !second.isLoading }
            XCTAssertEqual(calls, 1)
            XCTAssertTrue(clock.intervals.isEmpty)
            second.update(client: makeClient(), session: "two", turnActive: false, foreground: true)
            await waitUntil("new connection") { !second.isLoading }
            XCTAssertEqual(calls, 2)
            XCTAssertNotNil(second.run)
        }
    }

    func testFailedRefreshPreservesBothResultsUntilNextTrigger() async throws {
        let client = makeClient()
        let clock = OMHTestClock()
        let runs = try recorded(OMHRuns.self, "runs")
        let empty = try decode(OMHRuns.self, #"{"runs":[]}"#)
        let hud = try recorded(OMHHUD.self, "hud_plan")
        let absent = try recorded(OMHHUD.self, "hud")
        var calls = 0
        let watcher = OMHChatWatcher(sleep: clock.sleep, runs: { _, _ in
            calls += 1
            return calls == 1 ? runs : empty
        }, hud: { _, _ in
            if calls == 2 { throw HermesOMHError.server("failed") }
            return calls == 1 ? hud : absent
        })
        watcher.update(client: client, session: "chat", turnActive: false, foreground: true)
        await waitUntil("initial data") { !watcher.isLoading }
        watcher.update(client: client, session: "chat", turnActive: true, foreground: true)
        await waitUntil("failure") { clock.intervals.count == 1 }
        XCTAssertNotNil(watcher.run)
        XCTAssertNotNil(watcher.plan)
        watcher.update(client: client, session: "chat", turnActive: false, foreground: true)
        await waitUntil("retry") { !watcher.isLoading && clock.cancellations == 1 }
        XCTAssertEqual(calls, 3)
        XCTAssertNil(watcher.strip(pinned: nil))
    }

    func testChangingSessionAndLeavingDiscardLateRepliesWithoutOverlap() async throws {
        let client = makeClient()
        let gate = OMHRequestGate()
        let runs = try recorded(OMHRuns.self, "runs")
        let hud = try recorded(OMHHUD.self, "hud_plan")
        let watcher = OMHChatWatcher(runs: { _, _ in runs }, hud: { _, _ in
            await gate.enter()
            return hud
        })
        watcher.update(client: client, session: "old", turnActive: false, foreground: true)
        await waitUntil("old request") { gate.calls == 1 }
        watcher.update(client: client, session: "new", turnActive: false, foreground: true)
        gate.release()
        await waitUntil("new request") { gate.calls == 2 }
        XCTAssertNil(watcher.strip(pinned: nil))
        XCTAssertEqual(gate.peak, 1)
        watcher.leave()
        gate.release()
        await waitUntil("cancelled response") { !watcher.isLoading }
        XCTAssertNil(watcher.strip(pinned: nil))
    }

    func testCancelledPluginErrorCannotDisableTheNextSessionOrLoseQueuedTurns() async throws {
        let client = makeClient()
        let gate = OMHRequestGate()
        let runs = try recorded(OMHRuns.self, "runs")
        let hud = try recorded(OMHHUD.self, "hud_plan")
        var sessions: [String] = []
        let watcher = OMHChatWatcher(runs: { _, key in
            sessions.append(key)
            if key == "old" {
                await gate.enter()
                throw HermesOMHError.tooOld
            }
            return runs
        }, hud: { _, _ in hud })
        watcher.update(client: client, session: "old", turnActive: false, foreground: true)
        await waitUntil("old read") { gate.calls == 1 }
        watcher.update(client: client, session: "new", turnActive: false, foreground: true)
        watcher.update(client: client, session: "new", turnActive: true, foreground: true)
        watcher.update(client: client, session: "new", turnActive: false, foreground: true)
        gate.release()
        await waitUntil("queued reads") { !watcher.isLoading }
        XCTAssertEqual(sessions, ["old", "new", "new", "new"])
        XCTAssertNotNil(watcher.run)
    }

    func testNewestActiveRunWinsAndMatchingPinnedPlanIsShownOnlyOnce() async throws {
        let client = makeClient()
        let mixed = try decode(OMHRuns.self, """
        {"runs":[{"key":"a","run":"old","state":"running","updated":1},
                 {"key":"a","run":"finished","state":"done","updated":4},
                 {"key":"a","run":"repair","state":"needs_repair","updated":3},
                 {"key":"a","run":"paused","state":"paused","updated":2}]}
        """)
        let empty = try decode(OMHRuns.self, #"{"runs":[]}"#)
        let hud = try recorded(OMHHUD.self, "hud_plan")
        let items = try XCTUnwrap(hud.todo).items
        let pinned = try XCTUnwrap(HermesPlan(.object(["todos": .array(items.map {
            .object(["content": .string($0.text)])
        })])))
        let watcher = OMHChatWatcher(runs: { _, key in key == "run" ? mixed : empty }, hud: { _, _ in hud })
        watcher.update(client: client, session: "run", turnActive: false, foreground: true)
        await waitUntil("run") { !watcher.isLoading }
        XCTAssertEqual(watcher.run?.run, "repair")
        XCTAssertNotNil(watcher.strip(pinned: pinned)?.attention)
        watcher.update(client: client, session: "plan", turnActive: false, foreground: true)
        await waitUntil("plan") { !watcher.isLoading }
        XCTAssertNil(watcher.strip(pinned: pinned))
        XCTAssertNotNil(watcher.strip(pinned: nil))
    }

    func testPlanMustBeOwnedPresentAndOpen() async throws {
        let client = makeClient()
        let empty = try decode(OMHRuns.self, #"{"runs":[]}"#)
        let watcher = OMHChatWatcher(runs: { _, _ in empty }, hud: { _, key in
            let status = key == "absent" ? "absent" : "established"
            let state = key == "closed" ? "done" : "pending"
            return try self.decode(OMHHUD.self, """
            {"todo":{"status":"\(status)","own_record":\(key != "other"),"items":[{"text":"Item","state":"\(state)"}]}}
            """)
        })
        for key in ["open", "closed", "other", "absent"] {
            watcher.update(client: client, session: key, turnActive: false, foreground: true)
            await waitUntil("plan response") { !watcher.isLoading }
            XCTAssertEqual(watcher.plan != nil, key == "open")
        }
    }

    func testFollowUpsPreserveExistingDraftAndStartAnEmptyDraft() async {
        let retry = OMHFollowUp.retryStep("step", in: "run")
        let resume = OMHFollowUp.continueRun("run")
        XCTAssertEqual(ReviewCommentComposer.appending(retry, to: "Draft"), "Draft\n\n\(retry)\n")
        XCTAssertEqual(ReviewCommentComposer.appending(resume, to: ""), "\(resume)\n")
    }

    private func makeClient() -> HermesOMHClient {
        let record = BotConnection(id: UUID(), name: "", address: URL(fileURLWithPath: "/"), username: "", password: "")
        return HermesOMHClient(http: HermesConnection(connection: record), profile: "test")
    }

    private func recorded<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/OMH/\(name).json")
        guard let data = try? Data(contentsOf: url) else { throw XCTSkip("Fixture source tree unavailable") }
        return try JSONDecoder.snakeCase.decode(type, from: data)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder.snakeCase.decode(type, from: Data(json.utf8))
    }
}
