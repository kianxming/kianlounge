import SwiftUI

struct OMHStepView: View {
    let model: OMHScreenModel<OMHRunDetail>
    let nodeID: String
    let server: URL
    let profile: String
    var chat: OMHChatActions? = nil

    var body: some View {
        OMHList(model: model) { detail in
            if let node = detail.nodes.first(where: { $0.id == nodeID }) {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        OMHBadge(status: .state(node.state))
                        Text(node.displayLabel).font(AppFont.title2(weight: .bold))
                        if let role = node.roleLabel { Text(role) }
                        if let model = node.model?.nonEmpty {
                            Label(model, systemImage: "cpu")
                        }
                        if let route = node.route?.nonEmpty {
                            Label(String(omh: "Route: \(route)"), systemImage: "arrow.triangle.branch")
                        }
                    }
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                    if node.state == "failed", let prepare = chat?.prepare {
                        OMHFollowUpButton(title: String(omh: "Retry this step")) {
                            prepare(OMHFollowUp.retryStep(node.id, in: detail.run.run))
                        }
                    }
                    if let session = node.childSession?.nonEmpty {
                        OMHChatButton(server: server, profile: profile, session: session,
                                      title: String(omh: "Open worker chat"), openChat: chat?.openChat)
                    }
                }
                if let parked = node.parked {
                    Section {
                        parking(parked)
                    } header: {
                        Text(String(omh: "Parked"))
                    }
                }
                if !node.attempts.isEmpty {
                    Section {
                        ForEach(node.attempts, id: \.n) { attempt in
                            attemptRow(attempt, showsParking: node.parked == nil || attempt.n != node.attempts.last?.n)
                        }
                    } header: {
                        Text(String(omh: "Attempts"))
                    }
                }
                if let handoff = node.handoff, handoff.present {
                    Section {
                        if let text = handoff.text, text.nonEmpty != nil {
                            MarkdownRenderer(content: text)
                        }
                        if handoff.truncated == true {
                            OMHNote(text: String(omh: "Only part of the handoff is shown."))
                        }
                    } header: {
                        Text(String(omh: "Handoff"))
                    }
                }
                ForEach(Array(node.links.enumerated()), id: \.offset) { _, link in
                    if let url = URL(string: link.url), let scheme = url.scheme?.lowercased(),
                       ["https", "http"].contains(scheme), url.host != nil,
                       link.kind == "pull_request" || link.kind == "merge_request" {
                        Link(destination: url) {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(link.kind == "pull_request" ? String(omh: "Pull request") : String(omh: "Merge request"),
                                      systemImage: "arrow.up.right.square")
                                Text(link.url).font(AppFont.caption()).foregroundStyle(.appSecondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            } else {
                OMHNote(text: String(omh: "This step is no longer available."))
            }
        }
        .textSelection(.enabled)
        .navigationTitle(String(omh: "Step"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func attemptRow(_ attempt: OMHNode.Attempt, showsParking: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(String(omh: "Attempt \(attempt.n)")).font(AppFont.headline())
            OMHBadge(status: .state(attempt.state))
            if let start = attempt.started {
                Label(String(omh: "Started \(timestamp(start))"), systemImage: "play.circle")
            }
            if let end = attempt.ended {
                Label(String(omh: "Ended \(timestamp(end))"), systemImage: "stop.circle")
            }
            if let summary = attempt.summary?.nonEmpty {
                Text(summary).font(AppFont.body())
            }
            if showsParking, let parked = attempt.parked { parking(parked) }
        }
        .font(AppFont.subheadline())
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    private func parking(_ parked: OMHNode.Parked) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let handle = parked.handle?.nonEmpty {
                Label(String(omh: "Waiting for \(handle)"), systemImage: "hourglass")
            }
            if let wake = parked.wakeAt {
                Label(String(omh: "Wakes \(timestamp(wake))"), systemImage: "alarm")
            } else {
                Label(String(omh: "No wake time set"), systemImage: "clock")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func timestamp(_ seconds: TimeInterval) -> String {
        Date(timeIntervalSince1970: seconds).formatted(date: .abbreviated, time: .standard)
    }
}
