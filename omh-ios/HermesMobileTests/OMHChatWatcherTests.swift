import XCTest
@testable import HermesMobile

@MainActor final class OMHChatWatcherTests: HermesChatTestCase {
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
            watcher.update(client: client, session: "chat", turnID: active ? "one" : nil, foreground: foreground)
        }
        watcher.update(client: client, session: "", turnID: "one", foreground: true)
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
        XCTAssertNil(watcher.strips(pinned: nil).omh)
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
            first.update(client: client, session: "one", turnID: "one", foreground: true)
            await waitUntil("plugin response") { !first.isLoading }
            first.update(client: client, session: "one", turnID: nil, foreground: true)
            let second = makeWatcher()
            second.update(client: client, session: "two", turnID: "one", foreground: true)
            await waitUntil("both stopped") { !first.isLoading && !second.isLoading }
            XCTAssertEqual(calls, 1)
            XCTAssertTrue(clock.intervals.isEmpty)
            second.update(client: makeClient(), session: "two", turnID: nil, foreground: true)
            await waitUntil("new connection") { !second.isLoading }
            XCTAssertEqual(calls, 2)
            XCTAssertNotNil(second.run)
        }
    }

    func testOnlyTheFailedPartKeepsItsPreviousResult() async throws {
        let client = makeClient()
        let clock = OMHTestClock()
        let runs = try recorded(OMHRuns.self, "runs")
        let empty = try decode(OMHRuns.self, #"{"runs":[]}"#)
        let hud = try recorded(OMHHUD.self, "hud_plan")
        let absent = try recorded(OMHHUD.self, "hud")
        var calls = 0
        let watcher = OMHChatWatcher(sleep: clock.sleep, runs: { _, _ in
            calls += 1
            if calls == 3 { throw HermesOMHError.server("runs failed") }
            return calls == 1 ? runs : empty
        }, hud: { _, _ in
            if calls == 2 { throw HermesOMHError.server("failed") }
            return calls == 1 ? hud : absent
        })
        watcher.update(client: client, session: "chat", turnID: nil, foreground: true)
        await waitUntil("initial data") { !watcher.isLoading }
        watcher.update(client: client, session: "chat", turnID: "one", foreground: true)
        await waitUntil("failure") { clock.intervals.count == 1 }
        XCTAssertNil(watcher.run)
        XCTAssertNotNil(watcher.plan)
        watcher.update(client: client, session: "chat", turnID: nil, foreground: true)
        await waitUntil("retry") { !watcher.isLoading && clock.cancellations == 1 }
        XCTAssertEqual(calls, 3)
        XCTAssertNil(watcher.strips(pinned: nil).omh)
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
        watcher.update(client: client, session: "old", turnID: nil, foreground: true)
        await waitUntil("old request") { gate.calls == 1 }
        watcher.update(client: client, session: "new", turnID: nil, foreground: true)
        gate.release()
        await waitUntil("new request") { gate.calls == 2 }
        XCTAssertEqual(watcher.run?.run, "mobile")
        XCTAssertNil(watcher.plan)
        XCTAssertEqual(gate.peak, 1)
        watcher.leave()
        gate.release()
        await waitUntil("cancelled response") { !watcher.isLoading }
        XCTAssertNil(watcher.strips(pinned: nil).omh)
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
        watcher.update(client: client, session: "old", turnID: nil, foreground: true)
        await waitUntil("old read") { gate.calls == 1 }
        watcher.update(client: client, session: "new", turnID: nil, foreground: true)
        watcher.update(client: client, session: "new", turnID: "one", foreground: true)
        watcher.update(client: client, session: "new", turnID: nil, foreground: true)
        gate.release()
        await waitUntil("queued reads") { !watcher.isLoading }
        XCTAssertEqual(sessions, ["old", "new", "new", "new"])
        XCTAssertNotNil(watcher.run)
    }

    func testAttentionWinsAndEveryActiveRunIsSelectableWithOneStrip() async throws {
        let client = makeClient()
        let mixed = try decode(OMHRuns.self, """
        {"runs":[{"key":"a","run":"latest","state":"running","updated":5},
                 {"key":"a","run":"old","state":"running","updated":0},
                 {"key":"a","run":"partial","state":"running","updated":1,"counts":{"total":3,"done":1,"failed":1}},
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
        watcher.update(client: client, session: "run", turnID: nil, foreground: true)
        await waitUntil("run") { !watcher.isLoading }
        XCTAssertEqual(watcher.run?.run, "repair")
        XCTAssertNotNil(watcher.strips(pinned: pinned).omh?.attention)
        XCTAssertNil(watcher.strips(pinned: pinned).hermes)
        let sheet = watcher.openSheet()
        XCTAssertEqual(sheet.runs.map(\.run), ["repair", "paused", "partial", "latest", "old"])
        let older = try XCTUnwrap(sheet.runs.selectedRun(.init(key: "a", run: "old")))
        XCTAssertTrue(older.canContinue)
        XCTAssertTrue(OMHFollowUp.continueRun(older.run).contains("run=old"))
        watcher.update(client: client, session: "plan", turnID: nil, foreground: true)
        await waitUntil("plan") { !watcher.isLoading }
        XCTAssertNotNil(watcher.strips(pinned: pinned).omh)
        XCTAssertNil(watcher.strips(pinned: pinned).hermes)
        XCTAssertNotNil(watcher.strips(pinned: nil).omh)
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
            watcher.update(client: client, session: key, turnID: nil, foreground: true)
            await waitUntil("plan response") { !watcher.isLoading }
            XCTAssertEqual(watcher.plan != nil, key == "open")
        }
    }

    func testDirectHUD404StopsOnlyThisProfileOnThisConnection() async throws {
        let client = makeClient()
        let clock = OMHTestClock()
        let board = try recorded(OMHRuns.self, "runs")
        let hud = try recorded(OMHHUD.self, "hud_plan")
        var calls: [String] = []
        func watcher() -> OMHChatWatcher {
            OMHChatWatcher(sleep: clock.sleep, runs: { source, _ in
                calls.append(source.profile)
                return board
            }, hud: { source, _ in
                if source.profile == client.profile { throw HermesOMHError.notFound }
                return hud
            })
        }
        let first = watcher()
        first.update(client: client, session: "a", turnID: "turn", foreground: true)
        await waitUntil("missing HUD") { !first.isLoading }
        XCTAssertNil(first.run)
        let second = watcher()
        second.update(client: client, session: "b", turnID: "turn", foreground: true)
        await waitUntil("same profile") { !second.isLoading }
        let other = HermesOMHClient(http: client.http, profile: "work")
        second.update(client: other, session: "b", turnID: nil, foreground: true)
        await waitUntil("other profile") { !second.isLoading }
        XCTAssertEqual(calls, [client.profile, "work"])
        XCTAssertTrue(clock.intervals.isEmpty)
        XCTAssertNotNil(second.run)
        XCTAssertNotNil(second.plan)
    }

    func testConsecutiveTurnsAndBackgroundCoalescing() async throws {
        let client = makeClient()
        let gate = OMHRequestGate()
        let clock = OMHTestClock()
        let runs = try recorded(OMHRuns.self, "runs")
        let hud = try recorded(OMHHUD.self, "hud_plan")
        var reads: [String] = []
        let watcher = OMHChatWatcher(sleep: clock.sleep, runs: { _, _ in
            reads.append("runs")
            if reads.count == 1 { await gate.enter() }
            return runs
        }, hud: { _, _ in
            reads.append("hud")
            return hud
        })
        defer { watcher.leave() }
        func update(_ turn: String?, _ foreground: Bool) {
            watcher.update(client: client, session: "chat", turnID: turn, foreground: foreground)
        }
        update(nil, false)
        XCTAssertFalse(watcher.isLoading)
        update(nil, true)
        await waitUntil("initial read") { gate.calls == 1 }
        update("a", true)
        update("a", false)
        update("b", false)
        gate.release()
        await waitUntil("background") { !watcher.isLoading }
        XCTAssertEqual(reads, ["runs"])
        update("resumed", true)
        await waitUntil("deferred read") { clock.intervals.count == 1 }
        XCTAssertEqual(reads, ["runs", "runs", "hud"])
        update("c", true)
        await waitUntil("both boundaries") { clock.intervals.count == 2 }
        XCTAssertEqual(reads, ["runs", "runs", "hud", "runs", "hud", "runs", "hud"])
    }

    func testSheetRefreshesOnceOnDismissalOrTerminalDetail() async throws {
        let client = makeClient()
        let board = try recorded(OMHRuns.self, "runs")
        let empty = try decode(OMHRuns.self, #"{"runs":[]}"#)
        let hud = try decode(OMHHUD.self, """
        {"todo":{"own_record":true,"status":"all_done","items":[{"text":"Ship","state":"done"}]}}
        """)
        let key = try XCTUnwrap(board.runs.first?.key)
        let done = try decode(OMHRunDetail.self, """
        {"run":{"key":"\(key)","run":"mobile","state":"done"},"nodes":[]}
        """)
        for outcome in ["dismiss", "done", "gone"] {
            let clock = OMHTestClock()
            var calls = 0
            let watcher = OMHChatWatcher(sleep: clock.sleep, runs: { _, _ in
                calls += 1
                return calls == 1 ? board : empty
            }, hud: { _, _ in hud })
            watcher.update(client: client, session: "chat", turnID: nil, foreground: true)
            await waitUntil("active run") { !watcher.isLoading }
            let sheet = watcher.openSheet()
            let id = try XCTUnwrap(sheet.runs.first?.id)
            if outcome != "dismiss" {
                let detail = OMHScreenModel<OMHRunDetail>(sleep: clock.sleep, onFinished: {
                    watcher.finishedRun(id, in: sheet)
                }) {
                    if outcome == "gone" { throw HermesOMHError.notFound }
                    return done
                }
                let owner = UUID()
                detail.appear(owner, active: true)
                await waitUntil("terminal detail") { detail.issue == .disappeared || detail.content != nil }
                await waitUntil("terminal refresh") { !watcher.isLoading }
                XCTAssertNil(watcher.run)
                XCTAssertNil(watcher.plan)
                XCTAssertEqual(watcher.plan(for: sheet)?.status, "all_done")
                await detail.refresh()
                detail.disappear(owner)
            }
            watcher.dismissSheet()
            XCTAssertNil(watcher.plan(for: sheet))
            await waitUntil("sheet closed") { !watcher.isLoading }
            XCTAssertEqual(calls, 2)
            XCTAssertNil(watcher.run)
        }
    }

    func testMatchingPlanPrefersExtraInformationAndKeepsDistinctPlans() async throws {
        let client = makeClient()
        let empty = try decode(OMHRuns.self, #"{"runs":[]}"#)
        let pinned = try XCTUnwrap(HermesPlan(.object(["todos": .array([.object(["content": .string("Deploy")])])])))
        let watcher = OMHChatWatcher(runs: { _, _ in empty }, hud: { _, key in
            let status = key == "stale" ? "stale" : "established"
            let state = key == "active" ? "active" : "pending"
            let text = key == "different" ? "Build" : "Deploy"
            let extra = key == "blocked" ? #","blocked_reason":"Wait""# : key == "phase" ? #","phase":"Launch""# : ""
            return try self.decode(OMHHUD.self, """
            {"todo":{"own_record":true,"status":"\(status)","items":[{"text":"\(text)","state":"\(state)"\(extra)}]}}
            """)
        })
        for key in ["same", "blocked", "phase", "active", "stale", "different"] {
            watcher.update(client: client, session: key, turnID: nil, foreground: true)
            await waitUntil("plan") { !watcher.isLoading }
            let strips = watcher.strips(pinned: pinned)
            XCTAssertEqual(strips.omh != nil, key != "same", key)
            XCTAssertEqual(strips.hermes != nil, key == "same" || key == "different", key)
        }
    }

    func testShortenedPlanWithOnlyDoneRowsStillShowsInsteadOfTheFullPinnedCopy() async throws {
        let empty = try decode(OMHRuns.self, #"{"runs":[]}"#)
        let hud = try decode(OMHHUD.self, """
        {"todo":{"own_record":true,"status":"established","counts":{"total":2,"done":1,"pending":1,"active":0},
                 "items":[{"text":"Build","state":"done"}]}}
        """)
        let pinned = try XCTUnwrap(HermesPlan(.object(["todos": .array([
            .object(["content": .string("Build"), "status": .string("completed")]),
            .object(["content": .string("Deploy")])
        ])])))
        let watcher = OMHChatWatcher(runs: { _, _ in empty }, hud: { _, _ in hud })
        watcher.update(client: makeClient(), session: "chat", turnID: nil, foreground: true)
        await waitUntil("shortened plan") { !watcher.isLoading }
        XCTAssertNotNil(watcher.strips(pinned: pinned).omh)
        XCTAssertNil(watcher.strips(pinned: pinned).hermes)
        XCTAssertEqual(watcher.plan?.shortened, true)
    }

    func testFinishedPlanSurvivesWithARunAndRunsFailureDoesNotBlockHUD() async throws {
        let client = makeClient()
        let board = try recorded(OMHRuns.self, "runs")
        let done = try decode(OMHHUD.self, """
        {"todo":{"own_record":true,"status":"all_done","items":[{"text":"Ship","state":"done"}]}}
        """)
        let hud = try recorded(OMHHUD.self, "hud_plan")
        var calls = 0
        let watcher = OMHChatWatcher(runs: { _, _ in
            calls += 1
            if calls > 1 { throw HermesOMHError.server("failed") }
            return board
        }, hud: { _, _ in calls == 1 ? done : hud })
        watcher.update(client: client, session: "chat", turnID: nil, foreground: true)
        await waitUntil("finished plan") { !watcher.isLoading }
        XCTAssertEqual(watcher.plan?.status, "all_done")
        _ = watcher.openSheet()
        watcher.dismissSheet()
        await waitUntil("updated plan") { !watcher.isLoading }
        XCTAssertEqual(watcher.run?.run, "mobile")
        XCTAssertEqual(watcher.plan?.status, "established")
    }

    func testQuotedTaskStaysFirstEvenBeforeTheSkillIsKnown() {
        let quote = ComposerQuote(text: "Evidence")
        for line in [OMHFollowUp.newTask + "Ship the board", OMHFollowUp.continueRun("task") + " Check first."] {
            let draft = ComposerDraftContent(text: line, quotes: [quote])
            let submission = OMHFollowUp.submission(draft, isHermesSession: true)
            XCTAssertEqual(submission.command, line + "\n\n> Evidence")
            XCTAssertEqual(submission.message, line + "\n\n> Evidence")
            XCTAssertEqual(OMHFollowUp.submission(draft, isHermesSession: false).message, "> Evidence\n\n" + line)
        }
        for line in ["/help", "/dag-ulw-extra", "Notes\n/dag-ulw task"] {
            let submission = OMHFollowUp.submission(ComposerDraftContent(text: line, quotes: [quote]), isHermesSession: true)
            XCTAssertNil(submission.command)
            XCTAssertEqual(submission.message, "> Evidence\n\n" + line)
        }
    }

    func testPreparedCommandsDispatchWithTheOriginalDraftExactlyOnce() async throws {
        let original = "Keep the API.\n\nDo not deploy."
        let retry = OMHFollowUp.retryStep("step", in: "run")
        let resume = OMHFollowUp.continueRun("run")
        let first = OMHFollowUp.preparing(OMHFollowUp.newTask, over: original)
        let board = OMHFollowUp.preparing(OMHFollowUp.newTask, over: first)
        XCTAssertEqual(board, "/dag-ulw\n\n" + original)
        let prepared = OMHFollowUp.preparing(resume, over: board)
        XCTAssertEqual(prepared, resume + "\n\n" + original)
        let draft = OMHFollowUp.preparing(retry, over: prepared)
        XCTAssertEqual(OMHFollowUp.preparing(retry, over: draft), retry + "\n\n" + original)
        XCTAssertEqual(OMHFollowUp.preparing(resume, over: retry), resume)
        XCTAssertEqual(OMHFollowUp.preparing(resume, over: "/dag-ulw custom"), resume + "\n\n/dag-ulw custom")
        let host = BotSocketHost()
        host.answerIdleChat()
        host.always("commands.catalog", .init(result: .object(["skills": .object(["/dag-ulw": .object([:])])])))
        host.always("command.dispatch", .init(result: try recording("slash-commands")["command.dispatch demo-skill"]))
        host.always("prompt.submit", .init(result: .object(["status": .string("streaming")])))
        let http = host.connection(connection, rest: { request in
            guard request.url?.path == "/api/sessions/tip/messages" else { return nil }
            return .json(200, .object(["messages": .array([])]))
        })
        let (turn, model) = await open(conversation(BotClient(http: http)))
        await waitUntil("skill catalog") { !turn.slashCommands.catalog.skills.isEmpty }
        XCTAssertEqual(OMHFollowUp.slashDraft(ComposerDraftContent(text: draft, quotes: [])), draft)
        let quote = ComposerQuote(text: "Evidence")
        XCTAssertNil(OMHFollowUp.slashDraft(ComposerDraftContent(text: "/help", quotes: [quote])))
        let command = try XCTUnwrap(OMHFollowUp.slashDraft(ComposerDraftContent(text: draft, quotes: [quote])))
        _ = await model.runHermesSlashCommand(command)
        let commands = host.requests.filter { $0["method"].text == "command.dispatch" }
        XCTAssertEqual(commands.count, 1)
        let params = try XCTUnwrap(commands.first)["params"]
        XCTAssertEqual(params["name"].text, "dag-ulw")
        XCTAssertEqual(params["arg"].text, String(retry.dropFirst(OMHFollowUp.newTask.count)) + "\n\n" + original + "\n\n> Evidence")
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
