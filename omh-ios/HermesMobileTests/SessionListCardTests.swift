import XCTest
@testable import HermesMobile

@MainActor
final class SessionListCardTests: XCTestCase {
    func testADismissedPluginUpdateStaysHiddenUntilANewerVersionIsOfferedOnThatServer() throws {
        let defaults = UserDefaults.ephemeral()
        let serverA = URL(string: "https://a.example.com")!
        let serverB = URL(string: "https://b.example.com")!
        let loaded = try XCTUnwrap(HermexPluginVersion("0.7.2"))
        let offers = HermexPushUpdateOffers(defaults: defaults)
        offers.record(.newer(loaded: loaded, target: "aaa111"), for: serverA)
        offers.record(.newer(loaded: loaded, target: "aaa111"), for: serverB)

        offers.dismiss(try XCTUnwrap(offers.cardOffer(for: serverA)), for: serverA)

        XCTAssertNil(offers.cardOffer(for: serverA))
        XCTAssertNotNil(offers.offer(for: serverA), "Settings still badges a dismissed update")
        XCTAssertNotNil(offers.cardOffer(for: serverB), "Dismissing on one server leaves another's card")

        let relaunched = HermexPushUpdateOffers(defaults: defaults)
        relaunched.record(.newer(loaded: loaded, target: "aaa111"), for: serverA)
        XCTAssertNil(relaunched.cardOffer(for: serverA), "The dismissal outlives the launch")
        relaunched.record(.available(loaded: loaded), for: serverA)
        XCTAssertNotNil(relaunched.cardOffer(for: serverA), "Falling below this build's minimum is a new offer")
        relaunched.record(.newer(loaded: loaded, target: "bbb222"), for: serverA)
        XCTAssertNotNil(relaunched.cardOffer(for: serverA), "A newer plugin brings the card back")
    }

    func testReducedMotionSchedulesNothingAndConsumesWelcome() async {
        let greeting = SessionListCardGreeting()
        var frames: [SessionListCardGreeting.Phase] = []
        await greeting.play(reduceMotion: true, wait: { _ in XCTFail("No motion should be scheduled") }, display: { frames.append($0) })
        XCTAssertEqual(frames, [.neutral])
        frames = []
        await greeting.play(reduceMotion: false, wait: { duration in
            XCTAssertEqual(duration, .milliseconds(3500), "Enabling motion resumes idle, not the welcome")
            throw CancellationError()
        }, display: { frames.append($0) })
        XCTAssertEqual(frames, [.neutral])
    }
}
