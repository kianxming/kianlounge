import SwiftUI
import XCTest
@testable import HermesMobile

final class OMHModelsTests: XCTestCase {
    func testMetadataSeparatorChangesAtAccessibilitySizes() {
        XCTAssertEqual(DynamicTypeSize.xxxLarge.omhMetaSeparator, " · ")
        XCTAssertEqual(DynamicTypeSize.accessibility1.omhMetaSeparator, "\n")
        XCTAssertEqual(DynamicTypeSize.accessibility5.omhMetaSeparator, "\n")

        let status = "완료 · 검증 안 됨"
        XCTAssertEqual(status.omhMetadata(separator: DynamicTypeSize.large.omhMetaSeparator), "완료 · 검증\u{00A0}안\u{00A0}됨")
        XCTAssertEqual(status.omhMetadata(separator: DynamicTypeSize.accessibility1.omhMetaSeparator), "완료\n검증 안 됨")
        XCTAssertEqual(status.omhSpokenMetadata, "완료, 검증 안 됨")
        XCTAssertEqual(" · ".omhSpokenMetadata, ", ")
    }

    @MainActor func testNotesKeepTheirLinesAndSpacingAtAccessibilitySizes() async {
        @MainActor func height<V: View>(_ view: V, proposed: CGFloat = 2000) -> CGFloat {
            let content = view.environment(\.dynamicTypeSize, .accessibility5)
            return UIHostingController(rootView: content).sizeThatFits(in: CGSize(width: 390, height: proposed)).height
        }
        let lines = "One\nTwo"
        let unpadded = HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "info.circle").fixedSize()
            Text(lines)
        }
        .font(AppFont.footnote())
        let single = height(OMHNote(text: "One").lineLimit(1))
        let double = height(OMHNote(text: lines).lineLimit(1), proposed: single)
        XCTAssertGreaterThan(double, single)
        XCTAssertEqual(double - height(unpadded), 4, accuracy: 0.5)
    }

    @MainActor private func rendered<V: View>(_ view: V) throws -> Data {
        try XCTUnwrap(ImageRenderer(content: view).uiImage?.pngData())
    }

    @MainActor func testResumeInstructionPrecedesChat() async throws {
        let run = try JSONDecoder.snakeCase.decode(OMHRun.self, from: Data("""
        {"key":"a","run":"one","state":"paused"}
        """.utf8))
        let instruction = try XCTUnwrap(run.resumeInstruction)
        let button = OMHChatButton(server: URL(string: "https://hermes.example")!, profile: "default",
                                   session: "one", title: "Chat")
        let rows = VStack(alignment: .leading, spacing: 0) {
            OMHChatRows(run: run) { button }
        }
        let expected = VStack(alignment: .leading, spacing: 0) {
            OMHNote(text: instruction)
            button
        }
        XCTAssertEqual(try rendered(rows.frame(width: 320)), try rendered(expected.frame(width: 320)))
    }

    @MainActor func testShortPickerTitleStaysLeadingWhenTheToolbarOffersExtraWidth() async throws {
        let label = OMHRunPickerLabel(title: "A").environment(\.dynamicTypeSize, .large)
        let narrow = label.frame(width: 44).frame(width: 150, alignment: .leading)
        XCTAssertEqual(try rendered(label.frame(width: 150)), try rendered(narrow))
    }

    func testPickerDisambiguatesOnlyRunsWithTheSameDisplayTitle() throws {
        let runs = try JSONDecoder.snakeCase.decode(OMHRuns.self, from: Data("""
        {"runs":[
            {"key":"a","run":"one","state":"running","title":"Mobile"},
            {"key":"a","run":"two","state":"running","title":" Mobile "},
            {"key":"a","run":"three","state":"running","title":"A very long title that needs to stay intact for VoiceOver"},
            {"key":"a","run":"four","state":"running"}
        ]}
        """.utf8)).runs
        let titles = runs.map { runs.pickerTitle(for: $0) }
        XCTAssertEqual(titles.map { $0.text }, [
            "Mobile · one", "Mobile · two", "A very long title that needs to stay intact for VoiceOver", "four"
        ])
        XCTAssertEqual(titles.map { $0.spoken }, [
            "Mobile, one", "Mobile, two", "A very long title that needs to stay intact for VoiceOver", "four"
        ])
    }

    func testSectionsKeepUnknownStatesAndSortMissingTimesLast() throws {
        let data = Data("""
        {"truncated":true,"runs":[
            {"key":"a","run":"one","state":"done","updated":19},
            {"key":"a","run":"one","state":"running","updated":20},
            {"key":"a","run":"five","state":"running","updated":40},
            {"key":"a","run":"two","state":"done","updated":null},
            {"key":"a","state":"paused"},
            {"key":"b","run":"one","state":"paused","updated":30},
            {"key":"a","run":"three","state":"future","updated":40,"verdict":"future","extra":true},
            {"key":"a","run":"four","state":"needs_repair","updated":25},
            {"key":"a","run":"five","state":"cancelled","updated":50}
        ]}
        """.utf8)
        let board = try JSONDecoder.snakeCase.decode(OMHRuns.self, from: data)
        XCTAssertTrue(board.truncated)
        XCTAssertEqual(Set(board.runs.map(\.id)).count, 6)
        let sections = board.sections
        XCTAssertEqual(sections.inProgress.map(\.state), ["paused", "needs_repair", "running"])
        XCTAssertEqual(sections.recent.map(\.state), ["cancelled", "future", "done"])
        XCTAssertEqual(sections.recent.first { $0.state == "future" }?.verdict, "future")
        XCTAssertNil(sections.recent.last?.updated)
    }

    func testMalformedNodesAndNestedRowsLeaveTheirNeighborsIntact() throws {
        let data = Data("""
        {"run":{"key":"a","run":"one","state":"paused","started":null,
                "criteria":[null,{"id":"a","text":"Check","verdict":"future","evidence":"log"}]},
         "nodes":[
            {"id":"a","layer":null,"state":"future","role":"future",
             "attempts":[{"n":1,"state":"failed"},null,{"n":2,"state":"open"}]},
            {"state":"waiting"},
            {"id":"","state":"waiting"},
            {"id":"b","layer":0,"state":"waiting","links":[false,{"url":"https://example.org","kind":"merge_request"}]}
         ]}
        """.utf8)
        let detail = try JSONDecoder.snakeCase.decode(OMHRunDetail.self, from: data)
        XCTAssertNil(detail.run.started)
        XCTAssertEqual(detail.run.criteria.first?.verdict, "future")
        XCTAssertEqual(detail.run.criteria.first?.evidence, "log")
        XCTAssertEqual(detail.nodes.map(\.id), ["a", "b"])
        let first = try XCTUnwrap(detail.nodes.first)
        XCTAssertNil(first.layer)
        XCTAssertNil(first.model)
        XCTAssertEqual(first.role, "future")
        XCTAssertEqual(first.state, "future")
        XCTAssertEqual(first.attempts.map(\.n), [1, 2])
        XCTAssertEqual(detail.nodes.last?.links.first?.kind, "merge_request")
    }

    func testOnlyOwnNonAbsentPlansWithValidItemsMayBeShown() throws {
        func plan(_ status: String, own: Bool, items: String) throws -> OMHPlan {
            let data = Data("""
            {"status":"\(status)","own_record":\(own),"items":\(items)}
            """.utf8)
            return try JSONDecoder.snakeCase.decode(OMHPlan.self, from: data)
        }
        let items = #"[null,{"text":"Read","state":"done","depth":1}]"#
        XCTAssertFalse(try plan("established", own: false, items: items).shouldShow)
        XCTAssertFalse(try plan("absent", own: true, items: items).shouldShow)
        XCTAssertFalse(try plan("established", own: true, items: "[null]").shouldShow)
        XCTAssertTrue(try plan("all_done", own: true, items: items).shouldShow)
        XCTAssertTrue(try plan("stale", own: true, items: items).shouldShow)

        let data = Data("""
        {"todo":{},"dag_runs":[{"run":"one","state":"running"}],"version":"1"}
        """.utf8)
        let hud = try JSONDecoder.snakeCase.decode(OMHHUD.self, from: data)
        XCTAssertNil(hud.todo)
        XCTAssertEqual(hud.dagRuns.map(\.run), ["one"])
        XCTAssertEqual(hud.version, "1")
    }

    func testOutOfRangeRunAndStepDurationsAreOmitted() throws {
        for end in ["1e20", "9223372036854775808", "-1e20"] {
            let detail = try JSONDecoder.snakeCase.decode(OMHRunDetail.self, from: Data("""
            {"run":{"key":"a","run":"one","state":"done","started":0,"ended":\(end)},
             "nodes":[{"id":"n","state":"accepted","attempts":[{"n":1,"state":"accepted","started":0,"ended":\(end)}]}]}
            """.utf8))
            XCTAssertNil(detail.run.duration())
            XCTAssertNil(try XCTUnwrap(detail.nodes.first).duration())
        }
        XCTAssertEqual(ChatWorkingElapsedFormatter.durationLabel(seconds: 4.5), ChatWorkingElapsedFormatter.label(seconds: 4))
    }

    func testProgressSegmentsStayWithinTotalWithoutCountingRunningTwice() {
        func counts(_ total: Int, _ done: Int, _ out: Int, _ failed: Int) -> OMHRun.Counts {
            OMHRun.Counts(total: total, done: done, running: 1, out: out, failed: failed, parked: nil, waiting: nil)
        }
        let normal = counts(8, 2, 2, 1).segments
        XCTAssertEqual(normal.map { $0.tone }, [.done, .active, .failed])
        XCTAssertEqual(normal.map { $0.fraction }, [0.25, 0.25, 0.125])
        XCTAssertEqual(normal.map { $0.gapAfter }, [true, true, true])
        XCTAssertEqual(counts(3, 1, 0, 2).segments.map { $0.gapAfter }, [true, false])
        XCTAssertEqual(counts(3, 3, 0, 0).segments.map { $0.gapAfter }, [false])
        XCTAssertTrue(counts(0, 1, 1, 1).segments.isEmpty)
        XCTAssertEqual(counts(4, -1, 3, Int.max).segments.map { $0.fraction }, [0.75, 0.25])
        XCTAssertEqual(counts(4, Int.max, Int.max, Int.max).segments.map { $0.fraction }, [1])
    }

    @MainActor func testBoardBarLeavesRoomBetweenAccessibilityTextAndGoal() async throws {
        @MainActor func height(total: Int) throws -> CGFloat {
            let run = try JSONDecoder.snakeCase.decode(OMHRun.self, from: Data("""
            {"key":"a","run":"one","state":"stopped","goal":"Goal","counts":{"total":\(total),"done":0}}
            """.utf8))
            let summary = OMHRunSummary(run: run).environment(\.dynamicTypeSize, .accessibility5)
            return UIHostingController(rootView: summary).sizeThatFits(in: CGSize(width: 1200, height: 2000)).height
        }
        let withoutBar = try height(total: 0)
        XCTAssertEqual(try height(total: 2) - withoutBar, 16, accuracy: 1)
    }

    func testProfileCommandQuotesTheEntireName() {
        XCTAssertEqual(omhInstallCommand(profile: "default"), "omh setup")
        XCTAssertEqual(omhInstallCommand(profile: "research"), "omh apply --profile 'research'")
        XCTAssertEqual(omhInstallCommand(profile: "a'b $(echo x)"), "omh apply --profile 'a'\\''b $(echo x)'")
    }

    func testPausedAndCancelledRunsDoNotOfferRefusedActions() throws {
        for state in ["paused", "cancelled", "running", "needs_repair"] {
            let detail = try JSONDecoder.snakeCase.decode(OMHRunDetail.self, from: Data("""
            {"run":{"key":"a","run":"one","state":"\(state)"},"nodes":[{"id":"n","state":"failed"}]}
            """.utf8))
            let allowed = state == "running" || state == "needs_repair"
            XCTAssertEqual(detail.run.canContinue, allowed)
            XCTAssertEqual(detail.run.canRetry(try XCTUnwrap(detail.nodes.first)), allowed)
            XCTAssertEqual(detail.run.resumeInstruction != nil, state == "paused")
        }
    }

    func testVerdictNotesCountStepsReportsAndRequirementsWithoutExposingIdentifiers() throws {
        let run = try JSONDecoder.snakeCase.decode(OMHRun.self, from: Data("""
        {"key":"a","run":"one","state":"running","verdict_reasons":[
            "verification_open:internal_check","verification_misses:api,copy,glue,ui",
            "criteria_unobserved:list,img","verify_failed:internal_verify","criteria_unmet:internal_goal",
            "handoff_not_checked:first","handoff_not_checked:second","unknown:new"]}
        """.utf8))
        let notes = run.verdictNotes
        XCTAssertEqual(notes.count, 6)
        XCTAssertTrue(notes.contains(String(omh: "Verification isn’t finished yet.")))
        XCTAssertTrue(notes.contains(String(omh: "Results from \(4) steps haven’t been verified yet.")))
        XCTAssertTrue(notes.contains(String(omh: "\(2) requirements haven’t been checked yet.")))
        XCTAssertTrue(notes.contains(String(omh: "\(1) verification steps failed.")))
        XCTAssertTrue(notes.contains(String(omh: "\(1) requirements weren’t met.")))
        XCTAssertTrue(notes.contains(String(omh: "\(2) reports haven’t been reviewed yet.")))
    }

    func testWorkspaceNotesRecognizeOnlyCompleteKnownUnobservedSentences() throws {
        func note(_ sentence: String) throws -> String {
            let attempt = try JSONDecoder.snakeCase.decode(OMHNode.Attempt.self, from: Data("""
            {"n":1,"state":"accepted","workspace":"\(sentence)"}
            """.utf8))
            return try XCTUnwrap(attempt.workspaceNote)
        }
        let reasons = [
            "no_workspace", "remote_backend", "workspace_unavailable", "pending", "no_baseline", "workspace_changed",
            "file_changed", "file_limit", "unsupported_file", "walk_limit", "timeout", "invalid_path", "unsafe_path",
            "read_failed", "record_limit", "invalid_observation", "git_limit", "git_failed", "git_output", "git_head", "git_filter"
        ]
        for reason in reasons {
            let message = try note("Workspace unobserved (\(reason)).")
            XCTAssertFalse(message.contains("Workspace unobserved") || message.contains("(\(reason))"))
        }
        XCTAssertNotEqual(try note("Workspace unobserved (pending)."), try note("Workspace unobserved (no_workspace)."))
        for sentence in [
            "Workspace unobserved (future_reason).", "Workspace unobserved (timeout). More details.",
            "Workspace changed outside active write scopes (1, writer unknown): config.json.",
            "Workspace checked, no changes during this read-only window.", "Workspace not_needed (no_shell)."
        ] {
            XCTAssertEqual(try note(sentence), sentence)
        }
    }

    func testWorkspaceVerificationRoutingAndAttemptOutcomes() throws {
        let detail = try JSONDecoder.snakeCase.decode(OMHRunDetail.self, from: Data("""
        {"run":{"key":"a","run":"one","state":"done","verdict_reasons":[
          "workspace_changes_unverified","criteria_unmet:a,b","verification_open:n","unknown:new"]},
         "nodes":[{"id":"a","state":"interrupted","role":"build","category":"quick","attempts":[
            {"n":1,"state":"retry","workspace":"  config.json  "},{"n":2,"state":"escalated","workspace":" "}]},
            {"id":"b","state":"accepted","category":"quick","route":"fallback"},
            {"id":"v","state":"accepted","role":"verify","category":"quick"},
            {"id":"c","state":"accepted","role":"review","model":"gpt-x","category":"quick"}]}
        """.utf8))
        let node = try XCTUnwrap(detail.nodes.first)
        let category = "quick"
        let separator = DynamicTypeSize.accessibility1.omhMetaSeparator
        let type = String(omh: "Type · \(category)")
        XCTAssertEqual(node.cardDetails, type)
        let verification = try XCTUnwrap(detail.nodes.first { $0.id == "v" })
        XCTAssertEqual(verification.cardDetails, String(omh: "Verification"))
        XCTAssertEqual(verification.stepMetadata(separator: separator)?.spoken, type.omhSpokenMetadata)
        let categoryOnly = try XCTUnwrap(node.stepMetadata(separator: separator))
        XCTAssertEqual(categoryOnly.text, type.replacingOccurrences(of: " · ", with: "\n"))
        XCTAssertEqual(categoryOnly.spoken, type.omhSpokenMetadata)
        let routed = try XCTUnwrap(detail.nodes.first { $0.id == "b" }?.stepMetadata(separator: separator))
        let route = "fallback"
        XCTAssertEqual(routed.text, route)
        XCTAssertEqual(routed.spoken, String(omh: "Route: \(route)"))
        let modeled = try XCTUnwrap(detail.nodes.last)
        XCTAssertEqual(modeled.cardDetails, String(omh: "Review") + " · gpt-x")
        XCTAssertEqual(modeled.stepMetadata(separator: " · ")?.text, "gpt-x · quick")
        XCTAssertEqual(modeled.stepMetadata(separator: separator)?.text, "gpt-x\nquick")
        XCTAssertEqual(modeled.stepMetadata(separator: separator)?.spoken, "gpt-x, quick")
        XCTAssertEqual(node.attempts.compactMap(\.workspaceNote), ["config.json"])
        let notes = detail.run.verdictNotes
        XCTAssertEqual(notes.count, 3)
        XCTAssertTrue(notes.contains { $0.contains("2") })
        XCTAssertFalse(notes.contains { $0.contains("a, b") })
        XCTAssertFalse(notes.contains { $0.contains("_") || $0.contains("unknown") })
        let statuses = ([node.state] + node.attempts.map(\.state)).map { OMHStatus.state($0) }
        XCTAssertEqual(Set(statuses.map(\.text)).count, 3)
        XCTAssertEqual(Set(statuses.map(\.symbol)).count, 3)
        XCTAssertFalse(statuses.contains { $0.symbol == OMHStatus.state("future").symbol })
    }

    func testPlanStatesWorkedCountAndShortenedProjection() throws {
        func plan(_ status: String, reason: String = "", stage: String = "") throws -> OMHPlan {
            try JSONDecoder.snakeCase.decode(OMHPlan.self, from: Data("""
            {"own_record":true,"status":"\(status)","plan_stage":"\(stage)","deferred_reason":"\(reason)",
             "counts":{"done":2,"skipped":1,"total":3,"pending":1,"active":0},
             "items":[{"text":"First","state":"done"},{"text":"Second","state":"done","blocked_reason":"Removed"}]}
            """.utf8))
        }
        let stale = try plan("stale")
        let deferred = try plan("established", reason: "Waiting for data")
        let approval = try plan("established", stage: "awaiting_acceptance")
        let summaries = [stale, deferred, approval].map { OMHChatSummary(plan: $0) }
        XCTAssertEqual(Set(summaries.map { $0.status.text }).count, 3)
        XCTAssertTrue(summaries.allSatisfy { $0.status.tone == .waiting })
        XCTAssertTrue(OMHChatSummary(plan: deferred).spoken.contains("Waiting for data"))
        XCTAssertTrue(stale.shortened)
        XCTAssertTrue(stale.hasOpenWork)
        XCTAssertEqual(stale.worked, 1)
        XCTAssertEqual(stale.skipped, 1)
        XCTAssertNotEqual(stale.items.first?.displayStatus.text, stale.items.last?.displayStatus.text)
        XCTAssertNotEqual(stale.items.first?.displayStatus.symbol, stale.items.last?.displayStatus.symbol)
        XCTAssertTrue(stale.progressText.contains("1"))
        XCTAssertFalse(stale.progressText.contains("2"))
        XCTAssertTrue(summaries.allSatisfy { $0.spoken.contains(stale.progressText.omhSpokenMetadata) })
        XCTAssertFalse(summaries.contains { $0.spoken.contains(" · ") })
    }

    func testFollowUpDraftsKeepTheRunAndStepInScope() {
        XCTAssertEqual(OMHFollowUp.continueRun("mobile"),
                       "/dag-ulw Continue run mobile. First check omh_dag action=status run=mobile. Keep its goal, scopes and restrictions, and do not redefine the run.")
        XCTAssertEqual(OMHFollowUp.retryStep("parse", in: "broken"),
                       "/dag-ulw Retry parse in broken. First check omh_dag action=status run=broken. If that node is still an open failure, use omh_dag action=repair with one new repair node and a changed strategy inside the original scope. Do not redefine the run or retry unrelated steps.")
    }
}
