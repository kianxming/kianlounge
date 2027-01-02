import XCTest
@testable import HermesMobile

@MainActor final class HermesProjectsTests: XCTestCase {
    private let server = URL(string: "https://hermes.example")!
    private let record = BotConnection(id: UUID(), name: "Mac", address: URL(string: "https://hermes.example")!,
                                       username: "user", password: "secret")
    private let defaults = UserDefaults.ephemeral()

    func testSearchFindsAProjectBeyondThePreviewByPathAndKeepsTheSelectionVisible() {
        let target = ProjectSummary(projectId: "docs", name: "Manuals", color: nil,
                                    hermes: .init(folder: "/work/reference", isAutomatic: true, sessionCount: 1, claimedCount: 1))
        let projects = (1...5).map { ProjectSummary(projectId: "p\($0)", name: "Project \($0)", color: nil) } + [target]
        let list = SessionProjectList()
        XCTAssertFalse(list.visibleProjects(projects, selectedID: nil).contains(target))

        let search = SessionProjectList(isSearching: true, query: " REFERENCE ")
        XCTAssertEqual(search.visibleProjects(projects, selectedID: nil), [target])
        XCTAssertTrue(list.visibleProjects(projects, selectedID: target.projectId).contains(target))
    }

    func testLanesAreTheHostsProjectsWithoutNoProject() async throws {
        let host = BotSocketHost()
        let connection = host.connection(record)
        serve([row("a"), row("b"), row("c")])
        host.always("projects.tree", .init(result: tree([
            node(HermesProjectTree.noProjectID, "Home", path: nil, sessions: ["c"], isNoProject: true),
            node("p_1a2b3c4d", "Launch", path: "/Users/me/launch", sessions: ["a"], color: "#7cb9ff"),
            node("/Users/me/src/app", "app", path: "/Users/me/src/app", sessions: ["b"], isAuto: true)
        ])))
        let list = makeList(connection)

        await list.openHermes()

        XCTAssertEqual(list.projects.map(\.projectId), ["p_1a2b3c4d", "/Users/me/src/app"])
        XCTAssertEqual(list.projects.map(\.name), ["Launch", "app"])
        XCTAssertEqual(list.projects.map(\.color), ["#7cb9ff", nil])
        XCTAssertEqual(list.projects.map(\.hermes), [
            ProjectSummary.Hermes(folder: "/Users/me/launch", isAutomatic: false, sessionCount: 1, claimedCount: 1),
            ProjectSummary.Hermes(folder: "/Users/me/src/app", isAutomatic: true, sessionCount: 1, claimedCount: 1)
        ])
        XCTAssertEqual(lane("p_1a2b3c4d", in: list), ["a"])
        XCTAssertEqual(lane("/Users/me/src/app", in: list), ["b"])
        XCTAssertEqual(list.visibleSessions(searchText: "", selectedProjectID: nil).count, 3)
        XCTAssertEqual(writes(host, ["projects.tree"]), [["profile": .string("default")]])
    }

    func testALanePagesUntilItHoldsEverySessionTheHostNamed() async {
        let host = BotSocketHost()
        let connection = host.connection(record)
        serve((0..<210).map { row("s\($0)", lastActive: Double(1_000 - $0)) })
        host.always("projects.tree", .init(result: tree([node("p_1", "Launch", path: "/Users/me/launch", sessions: ["s5", "s150"])])))
        let list = makeList(connection)
        await list.openHermes()
        XCTAssertEqual(lane("p_1", in: list), ["s5"])
        XCTAssertTrue(list.hermesLaneIsShort("p_1"))

        await list.fillHermesLane("p_1")

        XCTAssertEqual(lane("p_1", in: list), ["s5", "s150"])
        XCTAssertFalse(list.hermesLaneIsShort("p_1"))
        XCTAssertTrue(list.hasMoreSessions, "the list itself goes on")
        XCTAssertEqual(pageOffsets(), [0, 30, 100])
    }

    func testALoadMoreDuringTheLaneReadKeepsPagingHeldUntilItsPageLands() async {
        let host = BotSocketHost()
        let connection = host.connection(record)
        serve((0..<100).map { row("s\($0)") }, parksFrom: 100)
        host.always("projects.tree", .init(result: tree([])))
        let list = makeList(connection)
        await list.openHermes()

        host.withhold("projects.tree")
        let lanesAsked = expectation(description: "the reload reads the lanes")
        host.expect(lanesAsked, onNext: "projects.tree")
        let reload = Task { await list.openHermes() }
        await fulfillment(of: [lanesAsked], timeout: 5)
        let parked = expectation(description: "the next page is in flight")
        HermesHostFixture.onPark = { parked.fulfill() }
        let more = Task { await list.loadMoreHermesSessions() }
        await fulfillment(of: [parked], timeout: 5)
        reload.cancel()
        await reload.value

        XCTAssertTrue(list.isLoadingMoreSessions, "the page read is still in flight")
        HermesHostFixture.releaseParked(.json(200, .object(["sessions": .array([])])))
        await more.value
        XCTAssertFalse(list.isLoadingMoreSessions)
        XCTAssertEqual(pageOffsets(), [0, 30, 0, 30, 100])
    }

    func testCreateSendsItsFolderAndADuplicateFolderShowsTheHostsWords() async throws {
        let host = BotSocketHost()
        let connection = host.connection(record)
        serve([row("a", cwd: "/Users/me/launch")])
        host.always("projects.tree", .init(result: tree([])))
        let list = makeList(connection)
        await list.openHermes()
        let refusal = "folder already belongs to project 'launch' (p_1a2b3c4d); switch to it instead of creating a duplicate"
        host.next("projects.create", .init(error: 5063, message: refusal))

        let refused = await list.createHermesProject(named: "Launch", color: "#7cb9ff", folder: "/Users/me/launch/")
        XCTAssertNil(refused)
        XCTAssertEqual(list.projectSheetErrorMessage, refusal)

        host.always("projects.create", .init(result: .object(["project": .object(["id": .string("p_9")])])))
        host.always("projects.tree", .init(result: tree([node("p_9", "Launch", path: "/Users/me/launch", sessions: ["a"])])))
        let created = await list.createHermesProject(named: " Launch ", color: "#7cb9ff", folder: "/Users/me/launch/")

        XCTAssertEqual(created?.folder, "/Users/me/launch")
        XCTAssertNil(list.projectSheetErrorMessage)
        XCTAssertEqual(writes(host, ["projects.create"]).map { $0["primary_path"] }, [.string("/Users/me/launch"), .string("/Users/me/launch")])
        XCTAssertEqual(lane("p_9", in: list), ["a"])
    }

    func testAnOlderLaneReadAnsweringLastKeepsTheCreatedProject() async throws {
        let host = BotSocketHost()
        let connection = host.connection(record)
        serve([row("a", cwd: "/Users/me/launch")])
        host.always("projects.tree", .init(result: tree([])))
        let list = makeList(connection)
        await list.openHermes()

        host.withhold("projects.tree")
        let holding = expectation(description: "the reload's lane read is held")
        host.expect(holding, onNext: "projects.tree")
        let reload = Task { await list.openHermes() }
        await fulfillment(of: [holding], timeout: 5)
        host.allow("projects.tree")
        host.always("projects.create", .init(result: .object(["project": .object(["id": .string("p_9")])])))
        host.always("projects.tree", .init(result: tree([node("p_9", "Launch", path: "/Users/me/launch", sessions: ["a"])])))
        let created = await list.createHermesProject(named: "Launch", color: "#7cb9ff", folder: "/Users/me/launch")
        XCTAssertEqual(created?.folder, "/Users/me/launch")
        XCTAssertEqual(list.projects.map(\.projectId), ["p_9"])
        host.releaseWithheld("projects.tree")
        await reload.value

        XCTAssertEqual(list.projects.map(\.projectId), ["p_9"])
        XCTAssertEqual(lane("p_9", in: list), ["a"])
    }

    func testProjectCreationFollowsTheSessionAcrossProfiles() async throws {
        let host = BotSocketHost()
        let connection = host.connection(record)
        serve([])
        host.always("profiles.list", .init(result: .object(["profiles": .array([
            .object(["name": .string("default")]), .object(["name": .string("research")])
        ])])))
        host.always("projects.tree", .init(result: tree([])))
        host.always("projects.create", .init(result: .object(["project": .object(["id": .string("p_2")])])))
        host.always("complete.path", .init(result: .object(["items": .array([])])))
        let list = makeList(connection)
        await list.openHermes()
        await list.showAllHermesProfiles()
        let creation = HermesProjectCreation(folder: "d:/", session: HermesSessionRow(id: "a").summary(in: "research"))
        let start = host.requests.count
        _ = await list.completeHermesFolder(creation.folder, profile: creation.session?.profile)
        let saved = await list.createHermesProject(named: "Lab", color: "#7cb9ff", folder: creation.folder, profile: creation.session?.profile)
        XCTAssertEqual(saved?.id, "p_2")
        XCTAssertEqual(saved?.folder, "d:/")
        XCTAssertEqual(writes(host, ["projects.create"]).first?["primary_path"], .string("d:/"))
        for method in ["complete.path", "projects.create", "projects.tree"] {
            let request = try XCTUnwrap(host.requests.dropFirst(start).first { $0["method"].text == method })
            XCTAssertEqual(request["params"]["profile"], .string("research"), method)
        }
        XCTAssertEqual(list.hermesProfile, "default")
        XCTAssertTrue(list.hermesShowsAllProfiles)
    }

    func testRenameAndDeleteChangeOnlyTheProject() async throws {
        let host = BotSocketHost()
        let connection = host.connection(record)
        serve([row("a")])
        host.always("projects.tree", .init(result: tree([node("p_1", "Launch", path: "/Users/me/launch", sessions: ["a"])])))
        host.always("projects.update", .init(result: .object(["project": .object(["id": .string("p_1")])])))
        host.always("projects.delete", .init(result: .object(["projects": .array([]), "active_id": .string("p_1")])))
        let list = makeList(connection)
        await list.openHermes()
        let project = try XCTUnwrap(list.projects.first)

        host.always("projects.tree", .init(result: tree([node("p_1", "Launch v2", path: "/Users/me/launch", sessions: ["a"])])))
        let renamed = await list.rename(project, named: "Launch v2", color: "#f5c542")
        XCTAssertTrue(renamed)
        XCTAssertEqual(list.projects.map(\.name), ["Launch v2"])

        host.always("projects.tree", .init(result: tree([
            node(HermesProjectTree.noProjectID, "Home", path: nil, sessions: ["a"], isNoProject: true)
        ], activeID: "p_1")))
        let deleted = await list.delete(project)

        XCTAssertTrue(deleted)
        XCTAssertEqual(writes(host, ["projects.update", "projects.delete"]), [
            ["profile": .string("default"), "id": .string("p_1"), "name": .string("Launch v2"), "color": .string("#f5c542")],
            ["profile": .string("default"), "id": .string("p_1")]
        ])
        XCTAssertEqual(list.projects, [])
        XCTAssertEqual(list.sessions.map(\.sessionId), ["a"])
        XCTAssertNil(list.sessions.first?.projectId)
    }

    func testMoveNamesTheFolderAndAMissingFolderSaysSo() async throws {
        let host = BotSocketHost()
        let connection = host.connection(record)
        serve([row("a", cwd: "/Users/me/old", profile: "research")])
        host.always("projects.tree", .init(result: tree([])))
        host.next("session.workspace.move", .init(error: 4017, message: "working directory does not exist: /Users/me/gone"))
        let list = makeList(connection)
        await list.openHermes()

        let undo = await list.moveHermesSession(try XCTUnwrap(list.sessions.first), toFolder: "/Users/me/gone", projectID: "p_1")

        XCTAssertNil(undo)
        XCTAssertEqual(list.actionErrorMessage, "Hermes can't find the folder /Users/me/gone, so the session didn't move.")
        XCTAssertEqual(writes(host, ["session.workspace.move"]), [
            ["session_key": .string("a"), "cwd": .string("/Users/me/gone"), "profile": .string("research")]
        ])
    }

    func testAMovedSessionJoinsItsNewLaneAndUndoMovesItBack() async throws {
        let host = BotSocketHost()
        let connection = host.connection(record)
        let before = tree([node("p_1", "Launch", path: "/Users/me/launch", sessions: [])])
        let after = tree([node("p_1", "Launch", path: "/Users/me/launch", sessions: ["a"])])
        serve([row("a", cwd: "/Users/me/old")], membership: .string("p_old"))
        host.always("projects.tree", .init(result: before))
        host.always("session.workspace.move", .init(result: .object([
            "cwd": .string("/Users/me/launch"), "branch": .null, "git_repo_root": .null
        ])))
        let list = makeList(connection)
        await list.openHermes()
        let session = try XCTUnwrap(list.sessions.first)

        let start = HermesHostFixture.requests.count
        host.always("projects.tree", .init(result: after))
        let undo = await list.moveHermesSession(session, toFolder: "/Users/me/launch", projectID: "p_1")
        let previous = try XCTUnwrap(undo)
        await waitUntil("in the lane") { self.lane("p_1", in: list) == ["a"] }
        XCTAssertEqual(previous.folder, "/Users/me/old")
        XCTAssertEqual(previous.projectID, "p_old")

        host.always("projects.tree", .init(result: before))
        serve([row("a", cwd: "/Users/me/launch")], membership: .string("p_1"))
        _ = await list.moveHermesSession(session, toFolder: previous.folder, projectID: previous.projectID)
        await waitUntil("out of the lane") { self.lane("p_1", in: list).isEmpty }

        let patches = try HermesHostFixture.requests.dropFirst(start).filter { $0.httpMethod == "PATCH" }.map {
            try apiTestJSONBody(from: $0)["project_membership"] as? [String: String]
        }
        XCTAssertEqual(patches.compactMap { $0?["project_id"] }, ["p_1", "p_old"])
        XCTAssertEqual(patches.compactMap { $0?["state"] }, ["assigned", "assigned"])
        XCTAssertEqual(writes(host, ["session.workspace.move"]).map { $0["cwd"] }, [.string("/Users/me/launch"), .string("/Users/me/old")])
    }

    func testMembershipFailureAfterMovingTheFolderIsReported() async throws {
        let host = BotSocketHost()
        let connection = host.connection(record)
        serve([row("a", cwd: "/old")], patchStatus: 409)
        host.always("session.workspace.move", .init(result: .object(["cwd": .string("/new")])))
        let list = makeList(connection)
        await list.openHermes()
        let undo = await list.moveHermesSession(try XCTUnwrap(list.sessions.first), toFolder: "/new", projectID: "p_2")
        XCTAssertEqual(writes(host, ["session.workspace.move"]).count, 1)
        XCTAssertNil(undo)
        XCTAssertNotNil(list.actionErrorMessage)
    }

    func testUndoRestoresInferredAndDetachedMembershipWithoutSendingAnID() throws {
        for (id, state) in [(nil as String?, "auto"), ("", "detached")] {
            let request = try HermesREST.updateSession(key: "a", profile: "research", change: .projectMembership(id),
                                                       identity: nil).request(base: server)
            let body = try apiTestJSONBody(from: request)
            XCTAssertEqual(body["profile"] as? String, "research")
            let membership = try XCTUnwrap(body["project_membership"] as? [String: String])
            XCTAssertEqual(membership["state"], state)
            XCTAssertNil(membership["project_id"])
        }
    }

    func testANewProjectFromAMoveMenuCarriesMembershipEvenForTheSameFolder() throws {
        let session = SessionSummary(sessionId: "a", workspace: "/Users/me/launch/app", profile: "default")
        let fromMenu = HermesProjectCreation(folder: "/Users/me/launch/app", session: session)

        XCTAssertNil(HermesProjectCreation(folder: "").move(intoProjectNamed: "Launch", savedOn: "/Users/me/other", projectID: "p_1", isBusy: false))
        XCTAssertEqual(fromMenu.move(intoProjectNamed: "Launch", savedOn: "/Users/me/launch/app", projectID: "p_1", isBusy: false)?.projectID, "p_1")
        XCTAssertEqual(fromMenu.move(intoProjectNamed: "Launch", savedOn: "/Users/me/launch", projectID: "p_1", isBusy: false)?.folder, "/Users/me/launch")
        let move = try XCTUnwrap(fromMenu.move(intoProjectNamed: " Other ", savedOn: "/Users/me/other", projectID: "p_1", isBusy: true))
        XCTAssertEqual(move.session.sessionId, "a")
        XCTAssertEqual(move.folder, "/Users/me/other")
        XCTAssertEqual(move.title, "Move to Other?")
        XCTAssertTrue(move.isBusy)
    }

    func testBrowsingAWorkspaceKeepsTheCurrentFolderSeparateFromItsChildren() {
        let rows = WorkspacePickerRows(
            workspaceRoots: [],
            current: "~/Maps",
            suggestions: ["~/Maps", "~/Maps/Trails/", "~/Maps/Trails"],
            query: "~/Maps/",
            allowsCustomPath: true
        )

        XCTAssertEqual(rows.current?.path, "~/Maps")
        XCTAssertNil(rows.custom)
        XCTAssertEqual(rows.suggestions.map(\.path), ["~/Maps/Trails/"])
        XCTAssertEqual(WorkspacePickerRows.parent(of: "~/Maps/Trails/"), "~/Maps/")
        XCTAssertNil(WorkspacePickerRows.parent(of: "~/"))

        let parent = WorkspacePickerRows(
            workspaceRoots: [], current: "~/Maps", suggestions: ["~/Maps/", "~/Notes/"], query: "~/", allowsCustomPath: true
        )
        XCTAssertNil(parent.current)
        XCTAssertEqual(parent.suggestions.map(\.path), ["~/Maps/", "~/Notes/"])
    }

    func testBrowsingHostFoldersUsesTheTypedSeparatorAndStopsAtTheRoot() {
        let listing = BotJSON.object(["items": .array([
            .object(["display": .string("새 자료/"), "meta": .string("dir")]),
            .object(["display": .string("기록.txt"), "meta": .string("")])
        ])])
        for (root, separator) in [("C:\\", "\\"), ("d:/", "/"), ("/", "/")] {
            let parent = root + "내 작업" + separator
            let folder = parent + "새 자료" + separator
            XCTAssertTrue(HermesFolderCompletion.completes(parent))
            XCTAssertEqual(HermesFolderCompletion.suggestions(from: listing, typed: parent + "새").folders, [folder])
            XCTAssertEqual(WorkspacePickerRow(path: folder).title, "새 자료")
            XCTAssertEqual(WorkspacePickerRows.parent(of: folder), parent)
            XCTAssertEqual(WorkspacePickerRows.parent(of: parent), root)
            XCTAssertNil(WorkspacePickerRows.parent(of: root))
            XCTAssertEqual(HostPath.folderPrefix(String(folder.dropLast())), folder)
        }
        XCTAssertFalse(HermesFolderCompletion.completes("C:relative"))
        XCTAssertFalse(HermesFolderCompletion.completes("C:/내 작업\nnext"))
    }

    func testFolderSuggestionsAreTheHostsFoldersUnderTheTypedParent() {
        let listing = BotJSON.object(["items": .array([
            .object(["text": .string("../src/"), "display": .string("src/"), "meta": .string("dir")]),
            .object(["text": .string("../.git/"), "display": .string(".git/"), "meta": .string("dir")]),
            .object(["text": .string("../notes.md"), "display": .string("notes.md"), "meta": .string("")])
        ])])
        let hidden = BotJSON.object(["items": .array([
            .object(["text": .string("../.git/"), "display": .string(".git/"), "meta": .string("dir")])
        ])])

        XCTAssertEqual(HermesFolderCompletion.suggestions(from: listing, typed: "~/"), .init(folders: ["~/src/"]))
        XCTAssertEqual(
            HermesFolderCompletion.suggestions(from: hidden, typed: "/Users/me/.g"), .init(folders: ["/Users/me/.git/"])
        )
        XCTAssertEqual(HermesFolderCompletion.suggestions(from: hidden, typed: "~/"), .init())
    }

    func testAFullListingOfHiddenEntriesAsksForMoreOfTheName() {
        let hiddenHome = BotJSON.object(["items": .array((0..<30).map { index in
            .object(["text": .string("~/.cache\(index)/"), "display": .string(".cache\(index)/"), "meta": .string("dir")])
        })])

        XCTAssertEqual(HermesFolderCompletion.suggestions(from: hiddenHome, typed: "~/"), .init(needsMoreTyping: true))
        XCTAssertEqual(
            HermesFolderCompletion.suggestions(from: hiddenHome, typed: "~/.c"), .init(folders: (0..<30).map { "~/.cache\($0)/" })
        )
    }

    func testFolderChoicesAreCurrentThenProjectsThenRecentFolders() {
        let projects = HermesProjectTree(reply: tree([
            node("p_launch", "Launch", path: "/Users/me/launch", sessions: []),
            node("/Users/me/src/app", "app", path: "/Users/me/src/app", sessions: [], isAuto: true),
            node("p_notes", "Notes", path: "/Users/me/notes", sessions: []),
            node(HermesProjectTree.noProjectID, "Home", path: nil, sessions: [], isNoProject: true)
        ]))
        let recent = [
            HermesSessionRow(id: "a", cwd: "/Users/me/src/app", profile: "work"),
            HermesSessionRow(id: "b", cwd: "/Users/me/launch", profile: "work"),
            HermesSessionRow(id: "c", cwd: "/Users/me/elsewhere", profile: "default"),
            HermesSessionRow(id: "d", cwd: "/Users/me/src/app", profile: "work"),
            HermesSessionRow(id: "e", profile: "work"),
            HermesSessionRow(id: "f", cwd: "/tmp/scratch")
        ]

        XCTAssertEqual(
            HermesFolderCompletion.choices(current: "/Users/me/notes", projects: projects, sessions: recent, profile: "work"),
            ["/Users/me/notes", "/Users/me/launch", "/Users/me/src/app", "/tmp/scratch"]
        )
        XCTAssertEqual(HermesFolderCompletion.choices(current: nil, projects: nil, sessions: [], profile: "work"), [],
                       "a host that answers nothing offers nothing")
    }

    private func makeList(_ connection: HermesConnection) -> SessionListViewModel {
        SessionListViewModel(server: server, unreadStore: SessionUnreadStore(defaults: defaults), hermes: HermesSessionListSource(
            connection: record, profile: "default", makeWire: { _ in BotClient(http: connection) }, preferences: defaults,
            changeDebounce: .zero, statusPollInterval: .seconds(3600), reconnectDelays: [.seconds(3600)]
        ))
    }

    private func serve(_ rows: [BotJSON], parksFrom parked: Int = .max, membership: BotJSON = .null, patchStatus: Int = 200) {
        _ = HermesHostFixture.configuration { request in
            if request.url?.path == "/api/sessions/a", let row = rows.first {
                if request.httpMethod == "PATCH" { return .json(patchStatus, .object([:])) }
                return .json(200, .object(["cwd": row["cwd"], "project_id": membership]))
            }
            if let empty = HermesHostFixture.emptyScheduledPage(request) { return empty }
            guard request.httpMethod == "GET", let url = request.url, url.path == "/api/sessions" else { return nil }
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            let number = { (name: String) in items?.first { $0.name == name }?.value.flatMap(Int.init) ?? 0 }
            if number("offset") >= parked { return .park }
            return .json(200, .object(["sessions": .array(Array(rows.dropFirst(number("offset")).prefix(number("limit"))))]))
        }
    }

    private func pageOffsets() -> [Int] {
        HermesHostFixture.requests.filter { $0.url?.path == "/api/sessions" && HermesHostFixture.emptyScheduledPage($0) == nil }.compactMap { request in
            let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems
            guard items?.contains(URLQueryItem(name: "archived", value: "only")) != true else { return nil }
            return items?.first { $0.name == "offset" }?.value.flatMap(Int.init)
        }
    }

    private func row(_ id: String, lastActive: Double = 100, cwd: String? = nil, profile: String = "default") -> BotJSON {
        var fields: [String: BotJSON] = ["id": .string(id), "last_active": .number(lastActive), "profile": .string(profile)]
        if let cwd { fields["cwd"] = .string(cwd) }
        return .object(fields)
    }

    private func tree(_ nodes: [BotJSON], activeID: String? = nil) -> BotJSON {
        .object(["projects": .array(nodes), "active_id": activeID.map(BotJSON.string) ?? .null,
                 "scoped_session_ids": .array(nodes.flatMap { $0["sessionIds"].list ?? [] })])
    }

    private func node(_ id: String, _ label: String, path: String?, sessions: [String], color: String? = nil,
                      isAuto: Bool = false, isNoProject: Bool = false) -> BotJSON {
        .object([
            "id": .string(id), "label": .string(label), "path": path.map(BotJSON.string) ?? .null,
            "color": color.map(BotJSON.string) ?? .null, "icon": .null, "isAuto": .bool(isAuto),
            "isNoProject": .bool(isNoProject), "sessionCount": .number(Double(sessions.count)), "lastActive": .number(100),
            "totalTokens": .number(0), "totalCostUsd": .number(0), "repos": .array([]), "previewSessions": .array([]),
            "sessionIds": .array(sessions.map(BotJSON.string))
        ])
    }

    private func lane(_ projectID: String, in list: SessionListViewModel) -> [String] {
        list.visibleSessions(searchText: "", selectedProjectID: projectID).compactMap(\.sessionId)
    }

    private func writes(_ host: BotSocketHost, _ methods: Set<String>) -> [[String: BotJSON]] {
        host.requests.filter { methods.contains($0["method"].text ?? "") }.compactMap { $0["params"].fields }
    }
}
