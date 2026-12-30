import SwiftUI
import UIKit
import XCTest
@testable import HermesMobile

@MainActor final class OMHScreenshotTests: HermesChatTestCase {
    private enum Screen: String, CaseIterable {
        case busy = "board-busy"
        case empty = "board-empty"
        case missing = "board-not-installed"
        case run
        case failed = "run-failed"
        case step
        case stepParked = "step-parked"
        case strip = "chat-strip"
        case sheet = "chat-sheet"

        var requiredElements: Set<OMHLayoutObserver.Element> {
            switch self {
            case .busy: [.summary, .newTask]
            case .empty: [.newTask]
            case .missing: [.notInstalled]
            case .run, .failed, .sheet: [.summary]
            case .step, .stepParked: [.step]
            case .strip: [.strip]
            }
        }
    }

    @MainActor private final class CaptureLayout {
        private var pending: Set<OMHLayoutObserver.Element>
        let ready: XCTestExpectation
        var isReady: Bool { pending.isEmpty }

        init(_ screen: Screen, name: String) {
            pending = screen.requiredElements
            ready = XCTestExpectation(description: "Content laid out for \(name)")
        }

        func record(_ element: OMHLayoutObserver.Element) {
            if pending.remove(element) != nil, isReady { ready.fulfill() }
        }
    }

    private enum Variant: String, CaseIterable {
        case dark, light, ax5
    }

    private let size = CGSize(width: 402, height: 874)
    private let skills = HermesHostFixture.Reply.json(200, .array([
        .object(["name": .string("dag-ulw"), "enabled": .bool(true)])
    ]))

    func testRunSummarySignalsWithoutResizingTheList() async throws {
        let detail = try JSONDecoder.snakeCase.decode(OMHRunDetail.self, from: recorded("run", offset: 0))
        let clock = OMHTestClock()
        let gate = OMHRequestGate()
        let model = OMHScreenModel<OMHRunDetail>(sleep: clock.sleep) {
            await gate.enter()
            return detail
        }
        let capture = CaptureLayout(.run, name: "fixed-height run")
        let placeholder = XCTestExpectation(description: "Placeholder laid out")
        let view = FixedRunRow(model: model, placeholder: placeholder).environment(\.omhDidLayout, capture.record)
        let window = try host(view, phase: ScenePhaseDriver(.active))
        let owner = UUID()
        defer {
            model.disappear(owner)
            window.isHidden = true
            window.rootViewController = nil
        }
        model.appear(owner, active: true)
        await waitUntil("run requested") { gate.calls == 1 }
        await awaitSignal(placeholder)
        await layout(window)
        let initial = collection(in: window)?.contentSize
        XCTAssertFalse(capture.isReady)
        gate.release()
        try await require(capture.ready)
        await layout(window)
        let visible = try XCTUnwrap(collection(in: window))
        XCTAssertEqual(visible.contentSize, try XCTUnwrap(initial))
        XCTAssertFalse(visible.visibleCells.isEmpty)
    }

    private struct FixedRunRow: View {
        let model: OMHScreenModel<OMHRunDetail>
        let placeholder: XCTestExpectation

        var body: some View {
            AppList(rows: .plain) {
                ZStack {
                    if let detail = model.content {
                        OMHRunSummary(run: detail.run, detail: true)
                    } else {
                        Color.clear
                            .onGeometryChange(for: Bool.self) { $0.size.height > 0 } action: { laidOut in
                                if laidOut { placeholder.fulfill() }
                            }
                    }
                }
                .frame(height: 240)
            }
        }
    }

    func testFailedRunShowsHintWithStepsInsteadOfChat() async throws {
        let data = try recorded("run_failed", offset: 0)
        let detail = try JSONDecoder.snakeCase.decode(OMHRunDetail.self, from: data)
        let configuration = HermesHostFixture.configuration { request in
            request.url?.path == "/api/plugins/omh/run" ? .body(200, data) : nil
        }
        let http = HermesConnection(connection: connection, configuration: configuration)
        let client = HermesOMHClient(http: http, profile: "default")
        let capture = CaptureLayout(.failed, name: "failed run")
        let view = NavigationStack { OMHRunView(server: self.server, client: client, id: detail.run.id) }
            .environment(\.omhDidLayout, capture.record)
        let window = try host(view, phase: ScenePhaseDriver(.active))
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await require(capture.ready)
        await layout(window)
        let list = try XCTUnwrap(collection(in: window))
        let rows = (0..<list.numberOfSections).map { list.numberOfItems(inSection: $0) }.filter { $0 > 0 }
        XCTAssertEqual(rows, [2 + detail.run.verdictNotes.count, 2])
    }

    func testBusyBoardWaitsForTheToolbarAfterRowsAppear() async throws {
        let runs = try recorded("runs", offset: 0)
        let requested = XCTestExpectation(description: "Skills requested")
        HermesHostFixture.onPark = { requested.fulfill() }
        let configuration = HermesHostFixture.configuration { request in
            switch request.url?.path {
            case "/api/plugins/omh/runs": return .body(200, runs)
            case "/api/skills": return .park
            default: return nil
            }
        }
        let http = HermesConnection(connection: connection, configuration: configuration)
        let client = HermesOMHClient(http: http, profile: "default")
        let rows = XCTestExpectation(description: "Board rows laid out")
        rows.assertForOverFulfill = false
        let capture = CaptureLayout(.busy, name: "busy board")
        let board = NavigationStack { OMHBoardView(server: self.server, client: client) }
            .environment(\.omhDidLayout, { element in
                if element == .summary { rows.fulfill() }
                capture.record(element)
            })
        let window = try host(board, phase: ScenePhaseDriver(.active))
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await require(requested)
        try await require(rows)
        XCTAssertFalse(capture.isReady)
        HermesHostFixture.releaseParked(skills)
        try await require(capture.ready)
    }

    func testScreenshots() async throws {
        guard let path = ProcessInfo.processInfo.environment["OMH_SCREENSHOTS"], !path.isEmpty else {
            throw XCTSkip("OMH_SCREENSHOTS is unset")
        }
        continueAfterFailure = true
        XCTAssertEqual(String(omh: "Recent"), "최근 작업",
                       "Expected Korean localization (ko_KR). Continuing screenshot capture.")
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let offset = Date().timeIntervalSince1970 - 1_798_605_112.5605302 - 120
        for screen in Screen.allCases {
            for variant in Variant.allCases {
                let name = "\(screen.rawValue)-\(variant.rawValue).png"
                do {
                    try await capture(screen, variant, scene: scene, offset: offset, file: folder.appendingPathComponent(name))
                } catch {
                    XCTFail("\(name): \(error)")
                }
            }
        }
    }

    private func recorded(_ name: String, offset: TimeInterval) throws -> Data {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/OMH/\(name).json")
        func shifted(_ value: Any) -> Any {
            if let rows = value as? [Any] { return rows.map(shifted) }
            guard var object = value as? [String: Any] else { return value }
            for (key, field) in object {
                if ["started", "updated", "ended", "wake_at", "updated_at"].contains(key),
                   let time = field as? Double {
                    object[key] = time + offset
                } else {
                    object[key] = shifted(field)
                }
            }
            return object
        }
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
        return try JSONSerialization.data(withJSONObject: shifted(json))
    }

    private func capture(_ screen: Screen, _ variant: Variant, scene: UIWindowScene,
                         offset: TimeInterval, file: URL) async throws {
        defer { HermesHostFixture.reset() }
        let missing = HermesHostFixture.Reply.json(404, .object(["detail": .string("Not Found")]))
        let runs: HermesHostFixture.Reply
        switch screen {
        case .empty: runs = .json(200, .object(["runs": .array([])]))
        case .missing: runs = missing
        case .busy:
            let list = try JSONSerialization.jsonObject(with: recorded("runs", offset: offset))
            let failed = try JSONSerialization.jsonObject(with: recorded("run_failed", offset: offset))
            var board = try XCTUnwrap(list as? [String: Any])
            var rows = try XCTUnwrap(board["runs"] as? [[String: Any]])
            rows.append(try XCTUnwrap((failed as? [String: Any])?["run"] as? [String: Any]))
            rows[0]["counts"] = ["done": 2, "out": 1, "failed": 1, "total": 5]
            board["runs"] = rows
            runs = .body(200, try JSONSerialization.data(withJSONObject: board))
        case .strip, .sheet: runs = .body(200, try recorded("runs", offset: offset))
        default: runs = missing
        }
        let hud: HermesHostFixture.Reply
        if screen == .sheet || screen == .strip {
            let data = try recorded("hud_plan", offset: offset)
            var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            var todo = try XCTUnwrap(payload["todo"] as? [String: Any])
            todo["plan_stage"] = "awaiting_acceptance"
            payload["todo"] = todo
            hud = .body(200, try JSONSerialization.data(withJSONObject: payload))
        } else {
            hud = missing
        }
        let runData: Data?
        switch screen {
        case .run, .failed, .step, .stepParked, .sheet:
            runData = try recorded(screen == .failed ? "run_failed" : "run", offset: offset)
        default:
            runData = nil
        }
        let skills = self.skills
        let configuration = HermesHostFixture.configuration { request in
            switch request.url?.path {
            case "/api/plugins/omh/runs": return runs
            case "/api/plugins/omh/hud": return hud
            case "/api/plugins/omh/run": return runData.map { .body(200, $0) }
            case "/api/skills": return skills
            default: return nil
            }
        }
        let server = self.server
        let http = HermesConnection(connection: connection, configuration: configuration)
        let client = HermesOMHClient(http: http, profile: "default")
        let window = UIWindow(windowScene: scene)
        let previous = scene.windows.first(where: \.isKeyWindow)
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKey()
        }
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = variant == .light ? .light : .dark
        window.traitOverrides.preferredContentSizeCategory = variant == .ax5 ? .accessibilityExtraExtraExtraLarge : .large
        window.tintColor = .appAccent

        let capture = CaptureLayout(screen, name: file.lastPathComponent)
        func mount<V: View>(_ view: V) {
            window.rootViewController = UIHostingController(rootView: view
                .appRootFont()
                .environment(\.scenePhase, .active)
                .environment(\.omhDidLayout, capture.record)
                .environment(\.dynamicTypeSize, variant == .ax5 ? .accessibility5 : .large)
                .transaction { $0.disablesAnimations = true })
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
        }

        let minimumRows: Int?
        switch screen {
        case .busy, .empty, .missing:
            mount(NavigationStack { OMHBoardView(server: server, client: client) })
            minimumRows = screen == .busy ? 3 : 1
        case .run, .failed, .step, .stepParked:
            let data = try XCTUnwrap(runData)
            let detail = try JSONDecoder.snakeCase.decode(OMHRunDetail.self, from: data)
            let isStep = screen == .step || screen == .stepParked
            let key = detail.run.id
            let model = OMHScreenModel<OMHRunDetail> {
                try await client.run(key: key.key, run: key.run)
            }
            mount(NavigationStack(path: .constant([screen.rawValue])) {
                Color.clear.navigationTitle(isStep ? String(omh: "Run") : String(omh: "OMH"))
                    .navigationDestination(for: String.self) { _ in
                        if isStep {
                            OMHStepView(model: model, nodeID: screen == .step ? "api" : "copy",
                                        server: server, profile: client.profile)
                        } else {
                            OMHRunView(server: server, client: client, id: key)
                        }
                    }
            })
            minimumRows = isStep ? (screen == .step ? 6 : 3) : 3 + detail.run.criteria.count
        case .strip, .sheet:
            let board = try await client.runs(limit: 100)
            let run = try XCTUnwrap(board.sections.inProgress.first)
            let session = try XCTUnwrap(run.session)
            let response = try await client.hud(session: session)
            let plan = try XCTUnwrap(response.todo)
            if screen == .strip {
                let summary = OMHChatSummary(plan: plan)
                let prompt = ChatMessage(role: "user", content: "지금 어디까지 됐어?", timestamp: nil, messageId: "prompt")
                let answer = ChatMessage(role: "assistant", content: "목록 연결을 마치고 보드를 그리고 있어요.",
                                         timestamp: nil, messageId: "answer")
                mount(NavigationStack {
                    ZStack(alignment: .bottom) {
                        Color(.appCanvas).ignoresSafeArea()
                        ScrollView {
                            VStack(spacing: 14) {
                                OMHChatStrip(summary: summary, show: {})
                                MessageBubbleView(message: prompt, transcriptMediaCacheNamespace: "omh-strip")
                                MessageBubbleView(message: answer, transcriptMediaCacheNamespace: "omh-strip")
                            }
                            .padding(16)
                            .modifier(OMHLayoutObserver(element: .strip))
                        }
                    }
                    .navigationTitle(summary.title)
                    .navigationBarTitleDisplayMode(.inline)
                })
                minimumRows = nil
            } else {
                mount(OMHChatSheet(server: server, client: client, session: session, runs: board.sections.inProgress,
                                   plan: plan, prepare: { _ in }, onFinished: { _ in }, openChat: { _ in }))
                minimumRows = plan.items.count + (plan.title?.nonEmpty == nil ? 0 : 1) + 3
            }
        }

        try await require(capture.ready)
        try await save(window, to: file, minimumRows: minimumRows)
    }

    private func require(_ signal: XCTestExpectation) async throws {
        let result = await XCTWaiter().fulfillment(of: [signal], timeout: 30)
        guard result == .completed else {
            throw NSError(domain: "OMHScreenshotTests", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: signal.expectationDescription])
        }
    }

    private func collection(in view: UIView) -> UICollectionView? {
        if let list = view as? UICollectionView { return list }
        for child in view.subviews {
            if let list = collection(in: child) { return list }
        }
        return nil
    }

    private func layout(_ window: UIWindow) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            CATransaction.begin()
            CATransaction.setCompletionBlock { continuation.resume() }
            window.setNeedsLayout()
            window.layoutIfNeeded()
            CATransaction.commit()
        }
    }

    private func save(_ window: UIWindow, to file: URL, minimumRows: Int?) async throws {
        await layout(window)
        if let minimumRows {
            let list = try XCTUnwrap(collection(in: window))
            let count = (0..<list.numberOfSections).reduce(0) { $0 + list.numberOfItems(inSection: $1) }
            guard count >= minimumRows, !list.visibleCells.isEmpty else {
                return XCTFail("\(file.lastPathComponent) expected \(minimumRows)+ rows, got \(count) with \(list.visibleCells.count) visible")
            }
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.preferredRange = .standard
        format.opaque = true
        var drawn = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            drawn = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        guard drawn else { return XCTFail("Drawing failed for \(file.lastPathComponent)") }
        let pixels = try XCTUnwrap(image.cgImage)
        guard pixels.width == 1206, pixels.height == 2622 else {
            return XCTFail("\(file.lastPathComponent) expected 1206x2622, got \(pixels.width)x\(pixels.height)")
        }
        let data = try XCTUnwrap(pixels.dataProvider?.data)
        defer { withExtendedLifetime(data) {} }
        let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
        let stride = pixels.bitsPerPixel / 8
        let varied = (0..<pixels.height).contains { row in
            let start = bytes.advanced(by: row * pixels.bytesPerRow)
            return (0..<pixels.width).contains { column in
                memcmp(bytes, start.advanced(by: column * stride), stride) != 0
            }
        }
        guard varied else { return XCTFail("Flat image for \(file.lastPathComponent)") }
        try XCTUnwrap(image.pngData()).write(to: file, options: .atomic)
        FileHandle.standardError.write(Data("Saved \(file.lastPathComponent)\n".utf8))
    }
}
