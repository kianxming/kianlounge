import SwiftUI
import XCTest
import UserNotifications
@testable import HermesMobile

@MainActor
final class NotificationOfferTests: XCTestCase {
    private let server = URL(string: "https://a.example.com")!
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "NotificationOfferTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testOffersLocalAlertsWhenTheServerCannotPair() {
        for status: UNAuthorizationStatus in [.notDetermined, .authorized, .provisional] {
            XCTAssertEqual(decide(authorization: status), .localAlerts, "status \(status.rawValue)")
        }
    }

    func testHermesWithoutPushLeavesTheLocalOfferForWebui() async throws {
        let server = URL(string: "https://\(UUID().uuidString).example.com")!
        let store = BotConnectionStore(keychain: InMemoryKeychainStore())
        let connection = BotConnection(id: UUID(), name: "Test", address: server, username: "test", password: "")
        try store.save(connection, server: server)
        let saved = try XCTUnwrap(store.load(server: server))
        XCTAssertEqual(saved, connection)

        let offer = await NotificationOffer.claim(
            server: saved.address, isHermesSession: true,
            defaults: defaults,
            isPushPaired: { _ in false },
            scheduler: SpyResponseCompletionNotificationScheduler(status: .authorized)
        )
        XCTAssertNil(offer)
        let webui = await claim(scheduler: SpyResponseCompletionNotificationScheduler(status: .authorized))
        XCTAssertEqual(webui, .localAlerts)
    }

    func testClaimMarksTheOfferMadeSoItIsAskedOnce() async {
        let scheduler = SpyResponseCompletionNotificationScheduler(status: .notDetermined)

        let first = await claim(scheduler: scheduler, canPair: true)
        let second = await claim(scheduler: scheduler, canPair: true)

        XCTAssertEqual(first, .push)
        XCTAssertTrue(defaults.bool(forKey: "notificationOffer.hasOffered"))
        XCTAssertNil(second)
        XCTAssertEqual(scheduler.requestAuthorizationCallCount, 0)
    }

    func testClaimLeavesTheFlagUnsetWhenThereIsNothingToOffer() async {
        let offer = await claim(scheduler: SpyResponseCompletionNotificationScheduler(status: .denied))

        XCTAssertNil(offer)
        XCTAssertFalse(defaults.bool(forKey: "notificationOffer.hasOffered"))
    }

    func testClaimLeavesTheFlagUnsetWhenTheChatIsGone() async {
        var isOnScreen = true
        let scheduler = SpyResponseCompletionNotificationScheduler(status: .authorized) {
            isOnScreen = false
        }

        let offer = await NotificationOffer.claim(
            server: server, isHermesSession: false,
            defaults: defaults,
            isCurrent: { isOnScreen },
            isPushPaired: { _ in false },
            canPair: { _ in false },
            scheduler: scheduler
        )

        XCTAssertNil(offer)
        XCTAssertFalse(defaults.bool(forKey: "notificationOffer.hasOffered"))
    }

    func testClaimSkipsKeychainReadsThatCannotChangeTheAnswer() async {
        var reads: [String] = []
        func claimCountingReads(status: UNAuthorizationStatus, isPaired: Bool) async -> NotificationOffer.Offer? {
            await NotificationOffer.claim(
                server: server, isHermesSession: false,
                defaults: defaults,
                isPushPaired: { _ in reads.append("pairing"); return isPaired },
                canPair: { _ in reads.append("connection"); return true },
                scheduler: SpyResponseCompletionNotificationScheduler(status: status)
            )
        }

        let denied = await claimCountingReads(status: .denied, isPaired: false)
        XCTAssertNil(denied)
        XCTAssertEqual(reads, [])

        let paired = await claimCountingReads(status: .authorized, isPaired: true)
        XCTAssertNil(paired)
        XCTAssertEqual(reads, ["pairing"])
    }

    func testClaimSkipsThePermissionCheckWhenLocalAlertsAreOn() async {
        defaults.set(true, forKey: ResponseCompletionNotifications.isEnabledKey)
        let scheduler = SpyResponseCompletionNotificationScheduler(status: .authorized)

        let offer = await claim(scheduler: scheduler)

        XCTAssertNil(offer)
        XCTAssertEqual(scheduler.authorizationStatusCallCount, 0)
    }

    private func decide(
        hasOffered: Bool = false,
        localAlertsEnabled: Bool = false,
        authorization: UNAuthorizationStatus = .notDetermined,
        isPaired: Bool = false,
        canPair: Bool = false
    ) -> NotificationOffer.Offer? {
        NotificationOffer.decide(
            hasOffered: hasOffered,
            localAlertsEnabled: localAlertsEnabled,
            authorization: authorization,
            isPaired: isPaired,
            canPair: canPair
        )
    }

    private func claim(
        scheduler: SpyResponseCompletionNotificationScheduler,
        canPair: Bool = false
    ) async -> NotificationOffer.Offer? {
        await NotificationOffer.claim(
            server: server, isHermesSession: false,
            defaults: defaults,
            isPushPaired: { _ in false },
            canPair: { _ in canPair },
            scheduler: scheduler
        )
    }
}

@MainActor
final class OMHChatStripTests: XCTestCase {
    func testSkippedCountGetsItsOwnLineInTheStripAndSheetAtAccessibilitySizes() throws {
        @MainActor func heights(skipped: Int) throws -> (strip: CGFloat, sheet: CGFloat) {
            let plan = try JSONDecoder.snakeCase.decode(OMHPlan.self, from: Data("""
            {"status":"established","counts":{"done":2,"total":3,"skipped":\(skipped)}}
            """.utf8))
            let strip = OMHChatStrip(summary: OMHChatSummary(plan: plan), show: {})
                .environment(\.dynamicTypeSize, .accessibility1)
            let sheet = VStack { OMHPlanSection(plan: plan) }
                .environment(\.dynamicTypeSize, .accessibility1)
            let size = CGSize(width: 1200, height: 2000)
            return (UIHostingController(rootView: strip).sizeThatFits(in: size).height,
                    UIHostingController(rootView: sheet).sizeThatFits(in: size).height)
        }
        let plain = try heights(skipped: 0)
        let skipped = try heights(skipped: 1)
        XCTAssertGreaterThan(skipped.strip, plain.strip)
        XCTAssertGreaterThan(skipped.sheet, plain.sheet)
    }

    func testDeferredReasonUsesTwoLinesUnlessAccessibilityTextIsEnabled() throws {
        @MainActor func height(_ lines: Int, _ size: DynamicTypeSize) throws -> CGFloat {
            let reason = Array(repeating: "Wait", count: lines).joined(separator: "\\n")
            let plan = try JSONDecoder.snakeCase.decode(OMHPlan.self, from: Data("""
            {"status":"established","deferred_reason":"\(reason)"}
            """.utf8))
            let strip = OMHChatStrip(summary: OMHChatSummary(plan: plan), show: {})
                .environment(\.dynamicTypeSize, size)
            return UIHostingController(rootView: strip).sizeThatFits(in: CGSize(width: 390, height: 2000)).height
        }

        let twoLines = try height(2, .large)
        XCTAssertGreaterThan(twoLines, try height(1, .large))
        XCTAssertEqual(try height(3, .large), twoLines)
        XCTAssertGreaterThan(try height(3, .accessibility1), try height(2, .accessibility1))
    }
}
