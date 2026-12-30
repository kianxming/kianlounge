import Foundation

@MainActor
final class SessionListCardGreeting {
    static let shared = SessionListCardGreeting()
    private var hasGreeted = false

    enum Phase { case neutral, blink, hop, glanceDown, curious, happy }

    func play(
        reduceMotion: Bool,
        wait: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        display: (Phase) -> Void
    ) async {
        guard !Task.isCancelled else { return }
        display(.neutral)
        let shouldGreet = !hasGreeted
        hasGreeted = true
        guard !reduceMotion else { return }
        do {
            if shouldGreet {
                let steps: [(pause: Duration, phase: Phase)] = [
                    (.milliseconds(250), .blink),
                    (.milliseconds(150), .neutral),
                    (.milliseconds(120), .hop),
                    (.milliseconds(180), .neutral),
                    (.milliseconds(220), .blink),
                    (.milliseconds(150), .neutral)
                ]
                for step in steps {
                    try await wait(step.pause)
                    try Task.checkCancellation()
                    display(step.phase)
                }
            }
            let gestures: [(phase: Phase, hold: Duration)] = [
                (.blink, .milliseconds(180)),
                (.glanceDown, .milliseconds(650)),
                (.curious, .milliseconds(700)),
                (.blink, .milliseconds(180)),
                (.happy, .milliseconds(650)),
                (.glanceDown, .milliseconds(650))
            ]
            var pause = Duration.milliseconds(3500)
            while !Task.isCancelled {
                for gesture in gestures {
                    try await wait(pause)
                    try Task.checkCancellation()
                    display(gesture.phase)
                    try await wait(gesture.hold)
                    try Task.checkCancellation()
                    display(.neutral)
                    pause = .milliseconds(3500) - gesture.hold
                }
            }
        } catch {
        }
    }
}
