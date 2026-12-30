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
    }

    private enum Variant: String, CaseIterable {
        case dark, light, ax5
    }

    private let size = CGSize(width: 402, height: 874)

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
        let parked = XCTestExpectation(description: file.lastPathComponent)
        HermesHostFixture.onPark = { parked.fulfill() }
        let missing = HermesHostFixture.Reply.json(404, .object(["detail": .string("Not Found")]))
        let skills = HermesHostFixture.Reply.json(200, .array([
            .object(["name": .string("dag-ulw"), "enabled": .bool(true)])
        ]))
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
            hud = .park
        }
        let configuration = HermesHostFixture.configuration { request in
            switch request.url?.path {
            case "/api/plugins/omh/runs": return screen == .busy ? .park : runs
            case "/api/plugins/omh/hud": return hud
            case "/api/plugins/omh/run": return .park
            case "/api/skills": return screen == .empty ? .park : skills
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

        func mount<V: View>(_ view: V) {
            window.rootViewController = UIHostingController(rootView: view
                .appRootFont()
                .environment(\.scenePhase, .active)
                .environment(\.dynamicTypeSize, variant == .ax5 ? .accessibility5 : .large)
                .transaction { $0.disablesAnimations = true })
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
        }

        let reply: HermesHostFixture.Reply
        let minimumRows: Int
        switch screen {
        case .busy, .empty, .missing:
            mount(NavigationStack { OMHBoardView(server: server, client: client) })
            reply = screen == .empty ? skills : runs
            minimumRows = screen == .busy ? 3 : 1
        case .run, .failed, .step, .stepParked:
            let data = try recorded(screen == .failed ? "run_failed" : "run", offset: offset)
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
            reply = .body(200, data)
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
                let visible = XCTestExpectation(description: "Chat strip laid out")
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
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { bounds in
                                if bounds.width > 0 && bounds.height > 0 { visible.fulfill() }
                            }
                        }
                    }
                    .navigationTitle(summary.title)
                    .navigationBarTitleDisplayMode(.inline)
                })
                try await require(visible)
                try await save(window, to: file)
                return
            }
            mount(OMHChatSheet(server: server, client: client, session: session, runs: board.sections.inProgress,
                               plan: plan, prepare: { _ in }, onFinished: { _ in }, openChat: { _ in }))
            reply = .body(200, try recorded("run", offset: offset))
            minimumRows = plan.items.count + (plan.title?.nonEmpty == nil ? 0 : 1) + 3
        }

        try await require(parked)
        await layout(window)
        let list = try XCTUnwrap(collection(in: window))
        let initial = list.contentSize
        let changed = XCTestExpectation(description: "Loaded rows for \(file.lastPathComponent)")
        let observation = list.observe(\.contentSize, options: [.new]) { list, _ in
            Task { @MainActor in
                let count = (0..<list.numberOfSections).reduce(0) { $0 + list.numberOfItems(inSection: $1) }
                if count >= minimumRows && list.contentSize != initial && !list.visibleCells.isEmpty {
                    changed.fulfill()
                }
            }
        }
        defer { observation.invalidate() }
        HermesHostFixture.releaseParked(reply)
        try await require(changed)
        try await save(window, to: file)
    }

    private func require(_ signal: XCTestExpectation) async throws {
        let result = await XCTWaiter().fulfillment(of: [signal], timeout: 5)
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

    private func save(_ window: UIWindow, to file: URL) async throws {
        await layout(window)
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
