import XCTest
@testable import HermesMobile

@MainActor final class HermesOMHClientTests: XCTestCase {
    func testRecordedBoardDetailAndPlanUseTheSelectedProfileAndSession() async throws {
        let client = try Self.client([
            "runs": .body(200, Self.recorded("runs")),
            "run": .body(200, Self.recorded("run")),
            "hud": .body(200, Self.recorded("hud_plan"))
        ])
        let session = "20261020_140200_parent"
        let board = try await client.runs(limit: 17, session: session)
        XCTAssertFalse(board.truncated)
        XCTAssertEqual(board.runs.map(\.run), ["mobile", "old"])
        let run = try XCTUnwrap(board.runs.first)
        XCTAssertEqual(run.session, session)
        XCTAssertEqual(run.counts?.done, 1)
        XCTAssertEqual(run.counts?.total, 5)
        XCTAssertNil(run.verdict)
        XCTAssertNil(run.ended)

        let detail = try await client.run(key: run.key, run: run.run)
        XCTAssertEqual(detail.run.id, run.id)
        XCTAssertEqual(detail.run.verdict, "inconclusive")
        XCTAssertEqual(detail.run.criteria.map(\.id), ["list", "img"])
        XCTAssertEqual(detail.run.verdictReasons.last, "criteria_unobserved:list,img")
        XCTAssertEqual(detail.nodes.map(\.id), ["api", "ui", "copy", "glue", "check"])
        let api = try XCTUnwrap(detail.nodes.first)
        XCTAssertEqual(api.childSession, "child-api")
        XCTAssertEqual(api.model, "gpt-x")
        XCTAssertEqual(api.routeWhy, "head")
        XCTAssertEqual(api.handoff?.present, true)
        XCTAssertTrue(api.handoff?.text?.contains("## Done") == true)
        XCTAssertEqual(api.links.map(\.kind), ["pull_request", "pull_request"])
        XCTAssertEqual(api.links.last?.url, "https://github.com/acme/app/pull/43")
        let ui = try XCTUnwrap(detail.nodes.first { $0.id == "ui" })
        XCTAssertNil(ui.model)
        XCTAssertNil(try XCTUnwrap(ui.attempts.first).ended)
        let parked = try XCTUnwrap(detail.nodes.first { $0.id == "copy" })
        XCTAssertEqual(parked.parked?.parksLeft, 2)
        XCTAssertEqual(parked.attempts.first?.parked?.handle, "ci:run-1")
        XCTAssertEqual(parked.parked?.wakeAt, 1798608262.1946511)
        XCTAssertNil(parked.parked?.wakeAsked)
        XCTAssertEqual(detail.nodes.last?.deps, ["copy", "glue"])

        let hud = try await client.hud(session: session)
        let plan = try XCTUnwrap(hud.todo)
        XCTAssertTrue(plan.shouldShow)
        XCTAssertEqual(plan.counts?.done, 1)
        XCTAssertEqual(plan.counts?.total, 3)
        XCTAssertEqual(plan.items.map(\.state), ["done", "active", "pending"])
        XCTAssertEqual(plan.items.first?.phase, "Prepare")

        let profile = URLQueryItem(name: "profile", value: "research")
        let scope = URLQueryItem(name: "session", value: session)
        try Self.assertGET("runs", [URLQueryItem(name: "limit", value: "17"), scope, profile])
        try Self.assertGET("run", [URLQueryItem(name: "key", value: "20261020_140200_parent-dd12f67441063966"),
                                   URLQueryItem(name: "run", value: "mobile"), profile])
        try Self.assertGET("hud", [scope, profile])
    }

    func testRecordedFailureAndAbsentPlan() async throws {
        let client = try Self.client(["run": .body(200, Self.recorded("run_failed")), "hud": .body(200, Self.recorded("hud"))])
        let detail = try await client.run(key: "20261020_140200_parent-dd12f67441063966", run: "broken")
        XCTAssertTrue(detail.run.isInProgress)
        XCTAssertEqual(detail.run.verdict, "unverified")
        XCTAssertEqual(detail.run.counts?.failed, 1)
        XCTAssertEqual(detail.nodes.first?.attempts.first?.summary, "The parser rejects empty rows")
        let hud = try await client.hud()
        XCTAssertFalse(try XCTUnwrap(hud.todo).shouldShow)
        XCTAssertEqual(hud.dagRuns.map(\.run), ["mobile", "old"])
    }

    func testRecordedUnknownRunIsAnErrorEvenWithHTTP200() async throws {
        let client = try Self.client(["run": .body(200, Self.recorded("run_unknown"))])
        await XCTAssertThrowsErrorAsync(try await client.run(key: "key", run: "unknown"), HermesOMHError.server("unknown run"))
        XCTAssertEqual(HermesHostFixture.count("/api/plugins/omh/hud"), 0)
    }

    func testMissingBoardProbesTheSameSessionOnceForAnOlderPlugin() async throws {
        let client = try Self.client(["runs": Self.missing, "hud": .body(200, Self.recorded("hud"))])
        await XCTAssertThrowsErrorAsync(try await client.runs(limit: 5, session: "chat+one"), HermesOMHError.tooOld)
        try Self.assertGET("hud", [URLQueryItem(name: "session", value: "chat+one"), URLQueryItem(name: "profile", value: "research")])
    }

    func testTwoMissingRoutesMeanThePluginIsNotInstalled() async throws {
        let client = Self.client(["runs": Self.missing, "hud": Self.missing])
        await XCTAssertThrowsErrorAsync(try await client.runs(limit: 5), HermesOMHError.notInstalled)
        let profile = URLQueryItem(name: "profile", value: "research")
        try Self.assertGET("runs", [URLQueryItem(name: "limit", value: "5"), profile])
        try Self.assertGET("hud", [profile])
    }

    func testFailedProbeDoesNotIdentifyThePlugin() async {
        let client = Self.client(["runs": Self.missing, "hud": .body(503, Data())])
        await XCTAssertThrowsErrorAsync(try await client.runs(limit: 5), BotFailure.rejected(503))
        XCTAssertEqual(HermesHostFixture.count("/api/plugins/omh/hud"), 1)
    }

    func testProbeChecksTheErrorBodyBeforeReportingAnOlderPlugin() async {
        let client = Self.client(["runs": Self.missing, "hud": .json(200, .object(["error": .string("failed")]))])
        await XCTAssertThrowsErrorAsync(try await client.runs(limit: 5), HermesOMHError.server("failed"))
        XCTAssertEqual(HermesHostFixture.count("/api/plugins/omh/hud"), 1)
    }

    func testDirectMissingHUDAndDetailDoNotProbe() async {
        let client = Self.client(["hud": Self.missing, "run": Self.missing])
        await XCTAssertThrowsErrorAsync(try await client.run(key: "key", run: "mobile"), HermesOMHError.notFound)
        await XCTAssertThrowsErrorAsync(try await client.hud(session: "chat"), HermesOMHError.notFound)
        XCTAssertEqual(HermesHostFixture.count("/api/plugins/omh/hud"), 1)
    }

    func testNullAndEmptyErrorsAllowSuccess() async throws {
        let client = Self.client([
            "runs": .json(200, .object(["error": .null, "runs": .array([])])),
            "hud": .json(200, .object(["error": .string(""), "todo": .null]))
        ])
        let board = try await client.runs(limit: 5)
        let hud = try await client.hud()
        XCTAssertTrue(board.runs.isEmpty)
        XCTAssertNil(hud.todo)
    }

    private static let missing = HermesHostFixture.Reply.json(404, .object(["detail": .string("Not Found")]))

    private static func recorded(_ name: String) throws -> Data {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/OMH/\(name).json")
        guard let data = try? Data(contentsOf: file) else {
            throw XCTSkip("Could not read \(file.path); the source tree is not present (physical device or remote runner).")
        }
        return data
    }

    private static func client(_ replies: [String: HermesHostFixture.Reply]) -> HermesOMHClient {
        let configuration = HermesHostFixture.configuration { request in
            guard let url = request.url, url.path.hasPrefix("/api/plugins/omh/") else { return nil }
            return replies[url.lastPathComponent]
        }
        let record = BotConnection(id: UUID(), name: "Host", address: URL(string: "https://hermes.example")!,
                                   username: "user", password: "secret")
        return HermesOMHClient(http: HermesConnection(connection: record, configuration: configuration), profile: "research")
    }

    private static func assertGET(_ endpoint: String, _ expected: [URLQueryItem]) throws {
        let requests = HermesHostFixture.requests.filter { $0.url?.path == "/api/plugins/omh/\(endpoint)" }
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.httpMethod, "GET")
        let query = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(query, expected)
    }
}
