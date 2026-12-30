import SwiftUI

struct OMHStepView: View {
    let model: OMHScreenModel<OMHRunDetail>
    let nodeID: String
    let server: URL
    let profile: String
    var chat: OMHChatActions? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isOMHTheme) private var isOMH
    @Environment(\.markdownTableEdgeFadeColor) private var tableEdgeFadeColor

    var body: some View {
        OMHList(model: model, profile: profile) { detail in
            if let node = detail.nodes.first(where: { $0.id == nodeID }) {
                Section {
                    header(node)
                        .modifier(OMHLayoutObserver(element: .step))
                    OMHChatRows(run: detail.run) {
                        if let session = node.childSession?.nonEmpty {
                            OMHChatButton(server: server, profile: profile, session: session,
                                          title: String(omh: "Open worker chat"), openChat: chat?.openChat)
                        }
                    }
                    if detail.run.canRetry(node), let prepare = chat?.prepare {
                        OMHFollowUpButton(title: String(omh: "Retry this step")) {
                            prepare(OMHFollowUp.retryStep(node.id, in: detail.run.run))
                        }
                    }
                }
                if let parked = node.parked {
                    Section {
                        parking(parked)
                    } header: {
                        OMHHeading(title: String(omh: "Why it paused"))
                    }
                }
                if let handoff = node.handoff, handoff.present {
                    Section {
                        if let text = handoff.text, text.nonEmpty != nil {
                            MarkdownRenderer(content: text)
                                .environment(\.markdownTableEdgeFadeColor, isOMH ? Color(.appAnswerBubble) : tableEdgeFadeColor)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(.appAnswerBubble), in: .rect(cornerRadius: 10))
                        }
                        if handoff.truncated == true {
                            OMHNote(text: String(omh: "Only part of the handoff is shown."))
                        }
                    } header: {
                        OMHHeading(title: String(omh: "Handoff"))
                    }
                }
                if !node.attempts.isEmpty {
                    Section {
                        ForEach(node.attempts, id: \.n) { attempt in
                            attemptRow(attempt, showsParking: node.parked == nil || attempt.n != node.attempts.last?.n)
                        }
                    } header: {
                        OMHHeading(title: String(omh: "Attempts"))
                    }
                }
                let links = node.links.compactMap(OMHRequestLink.init)
                if !links.isEmpty {
                    Section {
                        ForEach(Array(links.enumerated()), id: \.offset) { _, request in
                            Link(destination: request.url) {
                                Text(request.title)
                                    .underline()
                                    .foregroundStyle(Color(.appLink))
                                    .font(AppFont.subheadline().monospacedDigit())
                                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                            }
                            .accessibilityLabel([request.title, request.url.absoluteString].joined(separator: ", "))
                        }
                    } header: {
                        OMHHeading(title: String(omh: "Links"))
                    }
                }
            } else {
                OMHNote(text: String(omh: "This step is no longer available."))
            }
        }
        .monospacedDigit()
        .textSelection(.enabled)
        .navigationTitle(String(omh: "Step"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func header(_ node: OMHNode) -> some View {
        let status = OMHStatus.state(node.state)
        let separator = typeSize.omhMetaSeparator
        return VStack(alignment: .leading, spacing: 5) {
            Text(node.displayLabel).font(AppFont.title3(weight: .semibold))
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                OMHMark(status: status, relativeTo: .footnote)
                status.word(separator: separator).appendingMeta(node.duration(), separator: separator)
                    .appendingMeta(node.roleLabel, separator: separator)
            }
            if let metadata = node.stepMetadata(separator: separator) {
                Text(metadata.text)
                    .foregroundStyle(.appSecondary)
                    .accessibilityLabel(metadata.spoken)
            }
        }
        .font(AppFont.footnote().monospacedDigit())
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private func attemptRow(_ attempt: OMHNode.Attempt, showsParking: Bool) -> some View {
        let status = OMHStatus.state(attempt.state)
        let separator = typeSize.omhMetaSeparator
        let times = [attempt.started.map { String(omh: "Started \(timestamp($0))") },
                     attempt.ended.map { String(omh: "Ended \(timestamp($0))") }]
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                OMHMark(status: status, relativeTo: .subheadline)
                (Text.omhUnit(String(omh: "Attempt \(attempt.n)"), separator: separator).fontWeight(.medium)
                    + Text.omhUnit(" · ", separator: separator) + status.word(separator: separator))
            }
            if attempt.started != nil || attempt.ended != nil {
                Text.omhUnit(times.compactMap { $0 }.joined(separator: " · "), separator: separator)
                    .font(AppFont.caption().monospacedDigit())
                    .foregroundStyle(.appSecondary)
            }
            if let summary = attempt.summary?.nonEmpty {
                Text(summary).font(AppFont.body())
            }
            if let note = attempt.workspaceNote { OMHNote(text: note) }
            if showsParking, let parked = attempt.parked { parking(parked) }
        }
        .font(AppFont.subheadline().monospacedDigit())
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    private func parking(_ parked: OMHNode.Parked) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let handle = parked.handle?.nonEmpty {
                let waiting = String(omh: "Waiting for \(handle)")
                ViewThatFits(in: .horizontal) {
                    if !typeSize.isAccessibilitySize {
                        Text(omh: waiting, code: handle)
                            .fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(handle).monospaced()
                        Text.omhUnit(String(omh: "Waiting"), separator: typeSize.omhMetaSeparator)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(waiting)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: parked.wakeAt == nil ? "clock" : "alarm")
                    .accessibilityHidden(true)
                if let wake = parked.wakeAt {
                    Text(String(omh: "Wakes \(timestamp(wake))"))
                } else {
                    Text(String(omh: "No wake time set"))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func timestamp(_ seconds: TimeInterval) -> String {
        let date = Date(timeIntervalSince1970: seconds)
        return date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
    }
}

extension OMHNode {
    func stepMetadata(separator: String) -> (text: String, spoken: String)? {
        let model = model?.nonEmpty
        if let route = route?.nonEmpty {
            return ((model.map { $0 + separator } ?? "") + route,
                    (model.map { $0 + ", " } ?? "") + String(omh: "Route: \(route)"))
        }
        if let model, let category = category?.nonEmpty {
            return (model + separator + category, model + ", " + category)
        }
        guard let detail = modelOrCategory else { return nil }
        return (detail.omhMetadata(separator: separator), detail.omhSpokenMetadata)
    }

    var modelOrCategory: String? {
        model?.nonEmpty ?? category?.nonEmpty.map { String(omh: "Type · \($0)") }
    }
}

extension OMHNode.Attempt {
    var workspaceNote: String? {
        guard let note = workspace?.nonEmpty else { return nil }
        switch note {
        case "Workspace unobserved (no_workspace).":
            return String(omh: "No work folder was set, so file changes couldn’t be checked.")
        case "Workspace unobserved (remote_backend).":
            return String(omh: "File changes couldn’t be checked on the remote computer.")
        case "Workspace unobserved (workspace_unavailable).":
            return String(omh: "The work folder couldn’t be opened for checking.")
        case "Workspace unobserved (pending).":
            return String(omh: "The file change check is still pending.")
        case "Workspace unobserved (no_baseline).":
            return String(omh: "There’s no reliable earlier record to compare files against.")
        case "Workspace unobserved (workspace_changed).":
            return String(omh: "The folder started or stopped using version control, so files couldn’t be compared.")
        case "Workspace unobserved (file_changed).":
            return String(omh: "A file changed as it was being opened for checking.")
        case "Workspace unobserved (file_limit).":
            return String(omh: "A file was too large to check.")
        case "Workspace unobserved (unsupported_file).":
            return String(omh: "The folder contains a file type that can’t be checked.")
        case "Workspace unobserved (walk_limit).":
            return String(omh: "There were too many file paths to check.")
        case "Workspace unobserved (timeout).":
            return String(omh: "The file change check timed out.")
        case "Workspace unobserved (invalid_path).":
            return String(omh: "A file path wasn’t valid for checking.")
        case "Workspace unobserved (unsafe_path).":
            return String(omh: "A folder pointed elsewhere, so the file check stopped.")
        case "Workspace unobserved (read_failed).":
            return String(omh: "The file changes couldn’t be read.")
        case "Workspace unobserved (record_limit).":
            return String(omh: "There wasn’t enough room to keep the file comparison record.")
        case "Workspace unobserved (invalid_observation).":
            return String(omh: "The file check record was invalid.")
        case "Workspace unobserved (git_limit).":
            return String(omh: "There was too much version history data to check.")
        case "Workspace unobserved (git_failed).":
            return String(omh: "The version history check failed.")
        case "Workspace unobserved (git_output).":
            return String(omh: "The version history data couldn’t be interpreted.")
        case "Workspace unobserved (git_head).":
            return String(omh: "The saved version needed for comparison couldn’t be identified.")
        case "Workspace unobserved (git_filter).":
            return String(omh: "The folder’s file processing settings prevented an automatic check.")
        default: return note
        }
    }
}

private struct OMHRequestLink {
    let url: URL
    let title: String

    init?(_ link: OMHNode.Link) {
        guard let url = URL(string: link.url), let scheme = url.scheme?.lowercased(),
              ["https", "http"].contains(scheme), let host = url.host,
              link.kind == "pull_request" || link.kind == "merge_request" else { return nil }
        self.url = url
        let kind = link.kind == "pull_request" ? String(omh: "Pull request") : String(omh: "Merge request")
        let suffix = url.lastPathComponent
        let number = !suffix.isEmpty && suffix.allSatisfy(\.isNumber) ? " #" + suffix : ""
        title = kind + number + " · " + host
    }
}
