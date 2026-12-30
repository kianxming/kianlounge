import SwiftUI

struct OMHRunView: View {
    let server: URL
    let client: HermesOMHClient
    let plan: OMHPlan?
    let chat: OMHChatActions?
    @State private var model: OMHScreenModel<OMHRunDetail>

    init(server: URL, client: HermesOMHClient, id: OMHRun.ID,
         plan: OMHPlan? = nil, chat: OMHChatActions? = nil) {
        self.plan = plan
        self.chat = chat
        self.server = server
        self.client = client
        _model = State(initialValue: OMHScreenModel<OMHRunDetail> {
            try await client.run(key: id.key, run: id.run)
        })
    }

    var body: some View {
        OMHList(model: model, plan: plan) { detail in
            Section {
                OMHRunSummary(run: detail.run, detail: true)
                if detail.run.isInProgress, let prepare = chat?.prepare {
                    OMHFollowUpButton(title: String(omh: "Continue this run")) {
                        prepare(OMHFollowUp.continueRun(detail.run.run))
                    }
                }
                if let session = detail.run.session?.nonEmpty, session != chat?.session {
                    OMHChatButton(server: server, profile: client.profile, session: session,
                                  title: String(omh: "Open chat"), openChat: chat?.openChat)
                }
            }
            if !detail.run.criteria.isEmpty {
                Section {
                    ForEach(detail.run.criteria) { criterion in
                        VStack(alignment: .leading, spacing: 6) {
                            OMHBadge(status: .criterion(criterion.verdict))
                            Text(criterion.text)
                            if let evidence = criterion.evidence?.nonEmpty {
                                Text(evidence).font(AppFont.subheadline()).foregroundStyle(.appSecondary)
                            }
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text(String(omh: "What counts as done"))
                }
            }
            steps(detail)
        }
        .navigationTitle(String(omh: "Run"))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func steps(_ detail: OMHRunDetail) -> some View {
        let nodes = detail.nodes.filter { $0.state != "superseded" }
        let layers = Dictionary(grouping: nodes, by: \.layer)
        let order = layers.keys.sorted { ($0 ?? Int.max) < ($1 ?? Int.max) }
        let replaced = detail.nodes.filter { $0.state == "superseded" }
        let labels = Dictionary(detail.nodes.map { ($0.id, $0.displayLabel) }, uniquingKeysWith: { first, _ in first })
        ForEach(Array(order.enumerated()), id: \.element) { index, layer in
            Section {
                ForEach(layers[layer] ?? []) { node in
                    step(node, labels: labels)
                }
            } header: {
                VStack(alignment: .leading, spacing: 4) {
                    if index == 0 {
                        Text(String(omh: "Steps"))
                    } else if layer != nil {
                        Label(String(omh: "Next"), systemImage: "arrow.down")
                    }
                    if layer == nil {
                        Text(String(omh: "Other steps"))
                    } else if (layers[layer]?.count ?? 0) > 1 {
                        Label(String(omh: "In parallel"), systemImage: "arrow.triangle.branch")
                    }
                }
            }
        }
        if !replaced.isEmpty {
            Section {
                DisclosureGroup {
                    ForEach(replaced) { node in
                        step(node, labels: labels)
                    }
                } label: {
                    Text(String(omh: "Superseded steps")).frame(minHeight: 44)
                }
            }
        }
    }

    private func step(_ node: OMHNode, labels: [String: String]) -> some View {
        NavigationLink {
            OMHStepView(model: model, nodeID: node.id, server: server, profile: client.profile, chat: chat)
        } label: {
            OMHStepRow(node: node, labels: labels)
        }
    }
}

extension OMHNode {
    var displayLabel: String { label?.nonEmpty ?? id }

    var roleLabel: String? {
        switch role {
        case "verify": String(omh: "Verification")
        case "review": String(omh: "Review")
        default: nil
        }
    }

    func duration(now: TimeInterval = Date().timeIntervalSince1970) -> String? {
        guard let start = attempts.first?.started, let last = attempts.last else { return nil }
        guard last.ended != nil || state == "running" || state == "handed_out" || last.state == "open" else {
            return nil
        }
        let end = last.ended ?? now
        guard end >= start else { return nil }
        return ChatWorkingElapsedFormatter.label(seconds: end - start)
    }
}

private struct OMHStepRow: View {
    let node: OMHNode
    let labels: [String: String]

    var body: some View {
        let status = OMHStatus.state(node.state)
        let details = [node.roleLabel, node.model?.nonEmpty, node.duration()].compactMap { $0 }.joined(separator: " · ")
        let dependencies = node.deps.map { labels[$0] ?? $0 }.joined(separator: ", ")
        let after = dependencies.isEmpty ? nil : String(omh: "After \(dependencies)")
        VStack(alignment: .leading, spacing: 6) {
            OMHBadge(status: status)
            Text(node.displayLabel).font(AppFont.headline())
            if !details.isEmpty {
                Text(details).font(AppFont.subheadline()).foregroundStyle(.appSecondary)
            }
            if let after {
                Label(after, systemImage: "arrow.turn.down.right")
                    .font(AppFont.caption()).foregroundStyle(.appSecondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([node.displayLabel, status.text, details.nonEmpty, after].compactMap { $0 }.joined(separator: ", "))
    }
}

struct OMHChatButton: View {
    let server: URL
    let profile: String
    let session: String
    let title: String
    var openChat: ((URL) -> Void)? = nil

    var body: some View {
        Button {
            let destination = HermesSessionDestination(server: server, profile: profile, key: session)
            guard let url = HermesDeepLink.sessionURL(for: destination) else { return }
            if let openChat {
                openChat(url)
            } else {
                AppIntentRouter.shared.requestDeepLink(url)
            }
        } label: {
            Label(title, systemImage: "bubble.left.and.bubble.right")
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }
}
