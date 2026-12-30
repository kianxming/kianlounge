import XCTest
@testable import HermesMobile

@MainActor final class SupportReportTests: XCTestCase {
    private let server = URL(string: "https://hermes.example.com")!

    func testReportNamesTheTestedReleaseOnlyForHermes() {
        let hermes = SupportReport(server: account(server, .hermes, named: "Studio Mac", version: "0.21.4"))
        let hermesLines = hermes.text.components(separatedBy: "\n")
        XCTAssertEqual(hermesLines.first, "OMH support details")
        XCTAssertTrue(hermesLines.contains("Server kind: Hermes"))
        XCTAssertTrue(hermesLines.contains("Server release: 0.21.4"))
        XCTAssertTrue(hermesLines.contains("Tested Hermes release: \(HermesCompatibility.testedVersion)"))

        let webui = SupportReport(server: account(server, .webui, named: "Studio Mac"))
        let webuiLines = webui.text.components(separatedBy: "\n")
        XCTAssertTrue(webuiLines.contains("Server kind: webui"))
        XCTAssertTrue(webuiLines.contains("Server release: unknown"))
        XCTAssertFalse(webui.text.contains("Tested"), webui.text)

        for text in [hermes.text, webui.text] {
            XCTAssertFalse(text.contains("example.com"), text)
            XCTAssertFalse(text.contains("Studio Mac"), text)
        }
    }

    func testReportCarriesOnlyTheActiveServersCurrentAttempt() async throws {
        let connections = HermesConnections(configuration: { HermesHostFixture.configuration { request in
            request.url?.path == "/auth/password-login" ? .json(401, .object(["error": .string("invalid_credentials")])) : nil
        } })
        let saved = BotConnection(id: UUID(), name: "Studio Mac", address: server, username: "operator", password: "secret")
        let http = connections.connection(for: saved, server: server)
        do { try await http.signIn(); XCTFail("The login was refused") } catch {}

        let text = SupportReport(server: account(server, .hermes, named: "Studio Mac", version: "0.21.5"), connections: connections).text
        let lines = text.components(separatedBy: "\n")
        XCTAssertTrue(lines.contains { $0.hasPrefix("Last connection attempt: ") && $0.hasSuffix(" UTC") }, text)
        XCTAssertTrue(lines.contains("Attempt status: Passed"), text)
        XCTAssertTrue(lines.contains("Attempt sign-in: Failed (HTTP 401)"), text)
        XCTAssertTrue(lines.contains("Attempt live handshake: Not checked"), text)
        for secret in ["example.com", "Studio Mac", "operator", "secret"] {
            XCTAssertFalse(text.contains(secret), text)
        }

        let other = SupportReport(server: account(URL(string: "https://other.example.com")!, .hermes), connections: connections)
        XCTAssertFalse(other.text.localizedCaseInsensitiveContains("attempt"), other.text)
        connections.retire(server: server)
        let retired = SupportReport(server: account(server, .hermes, named: "Studio Mac"), connections: connections)
        XCTAssertFalse(retired.text.localizedCaseInsensitiveContains("attempt"), retired.text)
    }
}

final class OMHServiceIsolationTests: XCTestCase {
    func testAppAndExtensionsHaveNoUpstreamServiceAddresses() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let manager = FileManager.default
        guard manager.isReadableFile(atPath: root.appendingPathComponent("HermesMobile/HermesMobileApp.swift").path) else {
            throw XCTSkip("Source tree unavailable")
        }
        let forbidden = ["hermexapp.com", "uzairansar.com", "buymeacoffee.com", "hermex-relay", "workers.dev",
                         "6767006319", "uzairansaruzi", "uzair ansar"]
        let allowed = [
            "HermesMobile/Features/Bots/HermexPushPairing.swift": #"static let installIdentifier = "https://github.com/uzairansaruzi/hermex-push.git/plugin""#,
            "HermesMobile/Features/Screen/ScreenSession.swift": #"static let installIdentifier = "uzairansaruzi/hermex-screen""#,
            "HermesMobile/Features/Settings/SettingsAboutPage.swift": #"Text(String(omh: "OMH is an unofficial fork of Hermex by Uzair Ansar under the MIT licence. It is not made by the oh-my-hermes project."))"#
        ]
        for target in ["HermesMobile", "HermesLiveActivityWidget", "HermesNotificationService", "HermesShareExtension"] {
            let directory = root.appendingPathComponent(target)
            let entries = try XCTUnwrap(manager.enumerator(at: directory, includingPropertiesForKeys: nil))
            var scanned = 0
            for case let file as URL in entries where file.pathExtension == "swift" {
                scanned += 1
                let exception = allowed[String(file.path.dropFirst(root.path.count + 1))]
                let source = try String(contentsOf: file, encoding: .utf8)
                for (index, line) in source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
                    let text = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
                    if text == exception { continue }
                    let lower = text.lowercased()
                    for address in forbidden where lower.contains(address) {
                        XCTFail("\(file.lastPathComponent):\(index + 1) references \(address)")
                    }
                }
            }
            XCTAssertGreaterThan(scanned, 0, target)
        }
    }
}
