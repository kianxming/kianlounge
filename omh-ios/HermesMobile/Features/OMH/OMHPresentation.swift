import SwiftUI

extension String {
    init(omh key: String.LocalizationValue) {
        self.init(localized: key, table: "OMH")
    }
}

struct OMHStatus {
    enum Tone: Equatable {
        case active, waiting, failed, done, neutral

        var color: Color {
            switch self {
            case .active: Color(.appAccent)
            case .waiting: Color(uiColor: .systemYellow)
            case .failed: Color(uiColor: .systemRed)
            case .done: Color(uiColor: .systemGreen)
            case .neutral: Color(.appTextSecondary)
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
        case "waiting": OMHStatus(String(omh: "Waiting"), "clock", .waiting)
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

    var assigned: String? {
        guard let out, out > 0 else { return nil }
        return String(omh: "\(out) assigned steps")
    }
}

struct OMHBadge: View {
    let status: OMHStatus

    var body: some View {
        Label {
            Text(status.text).foregroundStyle(.appPrimary)
        } icon: {
            Image(systemName: status.symbol).foregroundStyle(status.tone.color)
        }
        .font(AppFont.subheadline(weight: .semibold))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(status.tone.color.opacity(0.12), in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.text)
    }
}

struct OMHProgress: View {
    let counts: OMHRun.Counts

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                let total = max(1, counts.total)
                let done = min(total, max(0, counts.done))
                let out = min(total - done, max(0, counts.out ?? 0))
                let failed = min(total - done - out, max(0, counts.failed ?? 0))
                let unit = proxy.size.width / CGFloat(total)
                HStack(spacing: 0) {
                    OMHStatus.Tone.done.color.frame(width: unit * CGFloat(done))
                    OMHStatus.Tone.active.color.frame(width: unit * CGFloat(out))
                    OMHStatus.Tone.failed.color.frame(width: unit * CGFloat(failed))
                    Color(.appFill)
                }
                .clipShape(Capsule())
            }
            .frame(height: 7)
            .accessibilityHidden(true)
            Text(counts.progressText)
                .font(AppFont.subheadline(weight: .medium).monospacedDigit())
            if let assigned = counts.assigned {
                Label(assigned, systemImage: "person.crop.circle")
                    .font(AppFont.caption())
                    .foregroundStyle(.appSecondary)
            }
        }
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
        guard detail || run.verdict == "verify_failed" || run.verdict == "verified" else { return nil }
        if run.state == "done", run.verdict == "unverified" { return nil }
        return run.goalStatus
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let failures = run.counts?.failures {
                OMHBadge(status: OMHStatus(failures, "xmark.octagon.fill", .failed))
            }
            if let verdict, verdict.tone == .failed { OMHBadge(status: verdict) }
            OMHBadge(status: run.status)
            Text(run.displayTitle)
                .font(detail ? AppFont.title2(weight: .bold) : AppFont.headline())
                .fixedSize(horizontal: false, vertical: true)
            if let goal {
                Text(goal)
                    .font(AppFont.subheadline())
                    .foregroundStyle(.appSecondary)
                    .lineLimit(detail || typeSize.isAccessibilitySize ? nil : 1)
            }
            if let verdict, verdict.tone != .failed { OMHBadge(status: verdict) }
            if let counts = run.counts { OMHProgress(counts: counts) }
            if let time {
                Label(time, systemImage: "clock")
                    .font(AppFont.caption())
                    .foregroundStyle(.appSecondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary)
    }

    private var spokenSummary: String {
        let parts: [String?] = [run.displayTitle, run.status.text, run.counts?.failures, goal,
                                verdict?.text, run.counts?.progressText, run.counts?.assigned, time]
        return parts.compactMap { $0 }.joined(separator: ", ")
    }
}
