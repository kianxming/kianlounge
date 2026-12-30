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
        XCTAssertTrue(counts(0, 1, 1, 1).segments.isEmpty)
        XCTAssertEqual(counts(4, -1, 3, Int.max).segments.map { $0.fraction }, [0.75, 0.25])
        XCTAssertEqual(counts(4, Int.max, Int.max, Int.max).segments.map { $0.fraction }, [1])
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

    func testWorkspaceVerificationRoutingAndAttemptOutcomes() throws {
        let detail = try JSONDecoder.snakeCase.decode(OMHRunDetail.self, from: Data("""
        {"run":{"key":"a","run":"one","state":"done","verdict_reasons":[
          "workspace_changes_unverified","criteria_unmet:a,b","verification_open:n","unknown:new"]},
         "nodes":[{"id":"a","state":"interrupted","category":"quick","attempts":[
            {"n":1,"state":"retry","workspace":"  config.json  "},{"n":2,"state":"escalated","workspace":" "}]},
            {"id":"b","state":"accepted","category":"quick","route":"fallback"}]}
        """.utf8))
        let node = try XCTUnwrap(detail.nodes.first)
        XCTAssertEqual(node.displayRoute, "quick")
        XCTAssertEqual(detail.nodes.last?.displayRoute, "fallback")
        XCTAssertEqual(node.attempts.compactMap(\.workspaceNote), ["config.json"])
        let notes = detail.run.verdictNotes
        XCTAssertEqual(notes.count, 3)
        XCTAssertTrue(notes.contains { $0.contains("a, b") })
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
