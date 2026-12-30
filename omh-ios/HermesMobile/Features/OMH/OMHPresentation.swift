import SwiftUI

extension String {
    init(omh key: String.LocalizationValue) {
        self.init(localized: key, table: "OMH")
    }
}

struct OMHStatus {
    enum Tone: Equatable {
        case active, waiting, failed, done, neutral

        var color: Color { Color(uiColor: markColor) }
        var wordColor: Color { Color(uiColor: .appStatusText(markColor)) }

        private var markColor: UIColor {
            switch self {
            case .active: .appAccent
            case .waiting: .appWarning
            case .failed: .appDanger
            case .done: .appSuccess
            case .neutral: .appTextSecondary
            }
        }
    }

    let text: String
    let symbol: String
    let tone: Tone

    init(_ text: String, _ symbol: String, _ tone: Tone = .neutral) {
        self.text = text
        self.symbol = symbol
        self.tone = tone
    }

    static func state(_ state: String) -> OMHStatus {
        switch state {
        case "running": OMHStatus(String(omh: "Running"), "play.circle.fill", .active)
        case "paused": OMHStatus(String(omh: "Paused"), "pause.circle.fill", .waiting)
        case "needs_repair": OMHStatus(String(omh: "Needs repair"), "exclamationmark.triangle.fill", .failed)
        case "stopped": OMHStatus(String(omh: "Stopped"), "stop.circle")
        case "cancelled": OMHStatus(String(omh: "Cancelled"), "xmark.circle")
        case "unavailable": OMHStatus(String(omh: "Unavailable"), "minus.circle")
        case "ready": OMHStatus(String(omh: "Ready"), "circle")
        case "waiting": OMHStatus(String(omh: "Waiting"), "clock")
        case "held": OMHStatus(String(omh: "On hold"), "pause.circle", .waiting)
        case "handed_out": OMHStatus(String(omh: "Assigned"), "person.crop.circle", .active)
        case "open": OMHStatus(String(omh: "In progress"), "clock", .active)
        case "returned": OMHStatus(String(omh: "Completed"), "checkmark.circle", .done)
        case "accepted": OMHStatus(String(omh: "Accepted"), "checkmark.circle.fill", .done)
        case "carried": OMHStatus(String(omh: "Carried over"), "arrow.forward.circle")
        case "repaired": OMHStatus(String(omh: "Repaired"), "wrench.and.screwdriver", .done)
        case "failed": OMHStatus(String(omh: "Failed"), "xmark.octagon.fill", .failed)
        case "blocked": OMHStatus(String(omh: "Blocked"), "hand.raised.fill", .waiting)
        case "parked": OMHStatus(String(omh: "Parked"), "clock.fill", .waiting)
        case "superseded": OMHStatus(String(omh: "Superseded"), "arrow.triangle.2.circlepath")
        default: OMHStatus(String(omh: "Unknown status"), "questionmark.circle")
        }
    }

    static func criterion(_ verdict: String?) -> OMHStatus {
        switch verdict {
        case "met": OMHStatus(String(omh: "Met"), "checkmark.circle.fill", .done)
        case "unmet": OMHStatus(String(omh: "Unmet"), "xmark.circle.fill", .failed)
        default: OMHStatus(String(omh: "Not checked"), "questionmark.circle")
        }
    }
}

extension OMHRun {
    var displayTitle: String { title?.nonEmpty ?? run }

    var status: OMHStatus {
        guard state == "done" else { return .state(state) }
        if verdict == "verify_failed", let goalStatus { return goalStatus }
        if verdict == "verified" {
            return OMHStatus(String(omh: "Done"), "checkmark.circle.fill", .done)
        }
        return OMHStatus(String(omh: "Done, not verified"), "checkmark.circle", .done)
    }

    var goalStatus: OMHStatus? {
        switch verdict {
        case "verified": OMHStatus(String(omh: "Verified"), "checkmark.seal.fill", .done)
        case "unverified": OMHStatus(String(omh: "Not verified"), "questionmark.circle")
        case "inconclusive": OMHStatus(String(omh: "Inconclusive"), "questionmark.circle")
        case "verify_failed": OMHStatus(String(omh: "Verification failed"), "xmark.seal.fill", .failed)
        default: nil
        }
    }
}

extension OMHRun.Counts {
    var progressText: String {
        let steps = String(omh: "\(total) steps")
        return String(omh: "\(done.formatted()) of \(steps)")
    }

    var failures: String? {
        guard let failed, failed > 0 else { return nil }
        return String(omh: "\(failed) failed steps")
    }

    var waitingText: String? {
        guard let waiting, waiting > 0 else { return nil }
        return String(omh: "\(waiting) waiting")
    }

    var assigned: String? {
        guard let out, out > 0 else { return nil }
        return String(omh: "\(out) assigned steps")
    }
}

struct OMHMark: View {
    let status: OMHStatus
    let run: Bool
    @ScaledMetric private var scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spinning = false

    init(status: OMHStatus, run: Bool = false, relativeTo style: Font.TextStyle) {
        self.status = status
        self.run = run
        _scale = ScaledMetric(wrappedValue: 1, relativeTo: style)
    }

    var body: some View {
        Text(Image(systemName: "circle"))
            .fixedSize()
            .hidden()
            .frame(width: run ? 13 * scale : nil)
            .overlay { mark }
            .foregroundStyle(status.tone.color)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var mark: some View {
        if status.tone == .active {
            Circle().trim(from: 0, to: 0.75)
                .stroke(style: StrokeStyle(lineWidth: 2 * scale, lineCap: .round))
                .frame(width: 9 * scale, height: 9 * scale)
                .padding(scale)
                .rotationEffect(.degrees(spinning ? 360 : 0))
                .animation(spinning ? .linear(duration: 0.9).repeatForever(autoreverses: false) : nil, value: spinning)
                .onAppear { spinning = !reduceMotion }
                .onChange(of: reduceMotion) { _, reduced in spinning = !reduced }
                .onDisappear { spinning = false }
        } else if run {
            Circle().frame(width: 8 * scale, height: 8 * scale)
        } else {
            Image(systemName: status.symbol)
        }
    }
}

extension OMHStatus {
    func word(separator: String) -> Text {
        Text.omhUnit(text, separator: separator).foregroundColor(tone.wordColor)
    }
}

extension DynamicTypeSize {
    var omhMetaSeparator: String { isAccessibilitySize ? "\n" : " · " }
}

extension String {
    func omhMetadata(separator: String) -> String {
        if separator == "\n" { return replacingOccurrences(of: " · ", with: separator) }
        return components(separatedBy: " · ")
            .map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }
            .joined(separator: separator)
    }

    var omhSpokenMetadata: String { replacingOccurrences(of: " · ", with: ", ") }
}

extension Text {
    static func omhUnit(_ value: String, separator: String) -> Text {
        Text(value.omhMetadata(separator: separator)).accessibilityLabel(Text(value.omhSpokenMetadata))
    }

    init(omh message: String, code: String) {
        guard let range = message.range(of: code, options: .backwards) else {
            self = Text(message)
            return
        }
        self = Text(String(message[..<range.lowerBound])) + Text(code).monospaced()
            + Text(String(message[range.upperBound...]))
    }

    func appendingMeta(_ value: String?, separator: String, color: Color = Color(.appTextSecondary)) -> Text {
        guard let value = value?.nonEmpty else { return self }
        return self + Text.omhUnit(" · ", separator: separator).foregroundColor(Color(.appTextSecondary))
            + Text.omhUnit(value, separator: separator).foregroundColor(color)
    }
}

struct OMHHeading: View {
    let title: String

    var body: some View {
        Text(title)
            .font(AppFont.sectionCaption)
            .tracking(0.7)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(.appSecondary)
            .textCase(nil)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

struct OMHCheckRow: View {
    let status: OMHStatus
    let text: String
    let note: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            OMHMark(status: status, relativeTo: .subheadline)
            VStack(alignment: .leading, spacing: 3) {
                Text(text).appendingMeta(status.text, separator: typeSize.omhMetaSeparator)
                    .foregroundStyle(.appPrimary)
                if let note = note?.nonEmpty {
                    Text(note).font(AppFont.footnote()).foregroundStyle(.appSecondary)
                }
            }
        }
        .font(AppFont.subheadline())
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

struct OMHActionLabel: View {
    let title: String
    var systemImage: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage).accessibilityHidden(true)
            }
            Text(title)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(AppFont.subheadline(weight: .medium))
        .foregroundStyle(.appPrimary)
        .padding(.horizontal, 14)
        .padding(.vertical, typeSize.isAccessibilitySize ? 8 : 0)
        .frame(minWidth: 44, minHeight: 44)
        .background(Color(.appSurface), in: .rect(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color(.appSeparatorStrong), lineWidth: 1)
        }
        .contentShape(Rectangle())
    }
}

struct OMHRunSummary: View {
    let run: OMHRun
    var detail = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var time: String? {
        if detail {
            guard let start = run.started else { return nil }
            let end = run.ended ?? (run.isInProgress ? Date().timeIntervalSince1970 : run.updated)
            guard let end else { return nil }
            let length = ChatWorkingElapsedFormatter.label(seconds: end - start)
            return run.ended == nil ? String(omh: "Elapsed \(length)") : String(omh: "Total time \(length)")
        }
        return run.updated.map { Date(timeIntervalSince1970: $0).formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)) }
    }

    private var goal: String? {
        guard let goal = run.goal?.nonEmpty, detail || goal != run.displayTitle else { return nil }
        return goal
    }

    private var verdict: OMHStatus? {
        guard detail, let verdict = run.goalStatus, verdict.text != run.status.text else { return nil }
        if run.state == "done", run.verdict == "unverified" { return nil }
        return verdict
    }

    private var showsFraction: Bool { !detail && !typeSize.isAccessibilitySize }

    private var meta: Text {
        let counts = run.counts
        let separator = typeSize.omhMetaSeparator
        let progress = run.status.word(separator: separator)
            .appendingMeta(showsFraction ? nil : counts?.progressText, separator: separator)
        if detail {
            return progress.appendingMeta(counts?.failures, separator: separator, color: OMHStatus.Tone.failed.wordColor)
                .appendingMeta(counts?.waitingText, separator: separator)
                .appendingMeta(time, separator: separator)
        }
        return progress.appendingMeta(counts?.assigned, separator: separator)
            .appendingMeta(counts?.failures, separator: separator, color: OMHStatus.Tone.failed.wordColor)
            .appendingMeta(time, separator: separator)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            if !detail {
                OMHMark(status: run.status, run: true, relativeTo: .body)
                    .font(AppFont.body())
            }
            VStack(alignment: .leading, spacing: detail ? 6 : 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(run.displayTitle)
                        .font(detail ? AppFont.title3(weight: .semibold) : AppFont.body(weight: .medium))
                        .foregroundStyle(.appPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if showsFraction, let counts = run.counts {
                        Text(verbatim: "\(counts.done)/\(counts.total)")
                            .font(AppFont.caption().monospacedDigit())
                            .foregroundStyle(.appSecondary)
                            .fixedSize()
                            .accessibilityHidden(true)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if detail { OMHMark(status: run.status, run: true, relativeTo: .footnote) }
                    meta
                }
                .font(AppFont.footnote().monospacedDigit())
                if let verdict {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        OMHMark(status: verdict, relativeTo: .footnote)
                        verdict.word(separator: typeSize.omhMetaSeparator)
                    }
                    .font(AppFont.footnote())
                }
                if let goal {
                    Text(goal)
                        .font(AppFont.subheadline())
                        .foregroundStyle(.appSecondary)
                        .lineLimit(detail || typeSize.isAccessibilitySize ? nil : 1)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, detail ? 6 : 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary)
    }

    private var spokenSummary: String {
        let parts: [String?] = [run.displayTitle, run.status.text.omhSpokenMetadata, run.counts?.failures, goal,
                                verdict?.text, run.counts?.progressText, detail ? nil : run.counts?.assigned,
                                detail ? run.counts?.waitingText : nil, time]
        return parts.compactMap { $0 }.joined(separator: ", ")
    }
}
