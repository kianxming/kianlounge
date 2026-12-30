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
            {"key":"a","run":"one","state":"running","updated":20},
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

    func testFollowUpDraftsKeepTheRunAndStepInScope() {
        XCTAssertEqual(OMHFollowUp.continueRun("mobile"),
                       "/dag-ulw Continue run mobile. First check omh_dag action=status run=mobile. Keep its goal, scopes and restrictions, and do not redefine the run.")
        XCTAssertEqual(OMHFollowUp.retryStep("parse", in: "broken"),
                       "/dag-ulw Retry parse in broken. First check omh_dag action=status run=broken. If that node is still an open failure, use omh_dag action=repair with one new repair node and a changed strategy inside the original scope. Do not redefine the run or retry unrelated steps.")
    }
}
