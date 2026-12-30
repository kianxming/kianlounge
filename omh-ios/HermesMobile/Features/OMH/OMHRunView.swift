import SwiftUI

struct OMHRunView: View {
    let server: URL
    let client: HermesOMHClient
    let plan: OMHPlan?
    let chat: OMHChatActions?
    @State private var model: OMHScreenModel<OMHRunDetail>
    @State private var selection: String?
    @State private var wide = false
    @Environment(\.dynamicTypeSize) private var typeSize

    init(server: URL, client: HermesOMHClient, id: OMHRun.ID,
         plan: OMHPlan? = nil, chat: OMHChatActions? = nil, onFinished: (@MainActor () -> Void)? = nil) {
        self.plan = plan
        self.chat = chat
        self.server = server
        self.client = client
        _model = State(initialValue: OMHScreenModel<OMHRunDetail>(onFinished: onFinished) {
            try await client.run(key: id.key, run: id.run)
        })
    }

    var body: some View {
        OMHList(model: model, profile: client.profile, plan: plan) { detail in
            Section {
                OMHRunSummary(run: detail.run, detail: true)
                ForEach(Array(detail.run.verdictNotes.enumerated()), id: \.offset) { _, note in
                    OMHNote(text: note)
                }
                OMHChatRows(run: detail.run) {
                    if let session = detail.run.session?.nonEmpty, session != chat?.session {
                        OMHChatButton(server: server, profile: client.profile, session: session,
                                      title: String(omh: "Open chat"), openChat: chat?.openChat)
                    }
                }
                if detail.run.canContinue, let prepare = chat?.prepare {
                    OMHFollowUpButton(title: String(omh: "Continue this run")) {
                        prepare(OMHFollowUp.continueRun(detail.run.run))
                    }
                }
            }
            if !detail.run.criteria.isEmpty {
                Section {
                    ForEach(detail.run.criteria) { criterion in
                        OMHCheckRow(status: .criterion(criterion.verdict), text: criterion.text, note: criterion.evidence)
                            .padding(.vertical, 3)
                    }
                } header: {
                    OMHHeading(title: String(omh: "What counts as done"))
                }
            }
            steps(detail)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 340 } action: { wide = $0 }
        .navigationDestination(item: $selection) { id in
            OMHStepView(model: model, nodeID: id, server: server, profile: client.profile, chat: chat)
        }
        .navigationTitle(String(omh: "Run"))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func steps(_ detail: OMHRunDetail) -> some View {
        let nodes = detail.nodes.filter { $0.state != "superseded" }
        let replaced = detail.nodes.filter { $0.state == "superseded" }
        let labels = Dictionary(detail.nodes.map { ($0.id, $0.displayLabel) }, uniquingKeysWith: { first, _ in first })
        if !nodes.isEmpty {
            Section {
                if nodes.contains(where: { $0.state == "failed" }) {
                    Text(String(omh: "Tap the failed step to see what went wrong."))
                        .font(AppFont.footnote())
                        .foregroundStyle(.appSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 8)
                }
                OMHGraph(nodes: nodes, labels: labels, pairs: wide && !typeSize.isAccessibilitySize) { selection = $0 }
            } header: {
                OMHHeading(title: String(omh: "Steps"))
            }
        }
        if !replaced.isEmpty {
            DisclosureGroup {
                ForEach(replaced) { node in
                    Button {
                        selection = node.id
                    } label: {
                        OMHStepRow(node: node, labels: labels)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                }
            } label: {
                Text(String(omh: "Superseded steps")).frame(minHeight: 44)
            }
        }
    }
}

func omhDrawnDependencies(above: [String], below: [[String]]) -> [[String]] {
    let links = below.map { $0.filter(above.contains) }
    guard above.count == 2, links.count == 2,
          links[0].contains(above[1]), links[1].contains(above[0]),
          !links[0].contains(above[0]) || !links[1].contains(above[1]) else { return links }
    return links.enumerated().map { index, parents in
        parents.filter { $0 == above[index] }
    }
}

struct OMHGraphRow {
    let nodes: [OMHNode]
    let parallel: Bool
    var showsParallelCaption = false
    var other = false

    func spacing(after previous: OMHGraphRow?, links: [[String]]) -> CGFloat {
        guard let previous else { return 0 }
        if links.contains(where: { !$0.isEmpty }) { return 34 }
        if previous.parallel && previous.nodes.first?.layer != nodes.first?.layer { return 20 }
        return other ? 16 : 10
    }

    static func rows(_ nodes: [OMHNode], pairs: Bool) -> [OMHGraphRow] {
        let layers = Dictionary(grouping: nodes, by: \.layer)
        var result: [OMHGraphRow] = []
        for layer in layers.keys.compactMap({ $0 }).sorted() {
            guard let group = layers[layer] else { continue }
            if pairs && group.count == 2 {
                result.append(OMHGraphRow(nodes: group, parallel: true))
            } else {
                for (index, node) in group.enumerated() {
                    result.append(OMHGraphRow(nodes: [node], parallel: group.count > 1,
                                              showsParallelCaption: group.count > 1 && index == 0))
                }
            }
        }
        for (index, node) in (layers[nil] ?? []).enumerated() {
            result.append(OMHGraphRow(nodes: [node], parallel: false, other: index == 0))
        }
        return result
    }
}

private struct OMHGraph: View {
    let nodes: [OMHNode]
    let labels: [String: String]
    let pairs: Bool
    let select: (String) -> Void

    var body: some View {
        let drawing = OMHGraphRow.rows(nodes, pairs: pairs)
        VStack(spacing: 0) {
            ForEach(drawing.indices, id: \.self) { index in
                let row = drawing[index]
                let prior = index > 0 ? drawing[index - 1] : nil
                let above = prior?.nodes ?? []
                let sameLayer = above.first?.layer == row.nodes.first?.layer
                let previous = sameLayer || row.other ? [] : above.map(\.id)
                let links = omhDrawnDependencies(above: previous, below: row.nodes.map(\.deps))
                let spacing = row.spacing(after: prior, links: links)
                if row.other {
                    OMHHeading(title: String(omh: "Other steps"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, spacing)
                } else if index > 0 {
                    OMHConnections(above: previous, below: links)
                        .frame(height: spacing)
                }
                if row.showsParallelCaption {
                    OMHHeading(title: String(omh: "In parallel"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 10) {
                    ForEach(Array(row.nodes.enumerated()), id: \.element.id) { target, node in
                        Button {
                            select(node.id)
                        } label: {
                            OMHStepRow(node: node, labels: labels, connected: links[target], parallel: row.parallel)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .background(Color(.appCanvas))
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(.appSeparator), lineWidth: 1))
                                .overlay(alignment: .leading) {
                                    let tone = OMHStatus.state(node.state).tone
                                    if tone != .neutral {
                                        tone.color.frame(width: 2).padding(.vertical, 9)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 12)
    }
}

private struct OMHConnections: View {
    let above: [String]
    let below: [[String]]
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        Canvas { context, size in
            func center(_ index: Int, _ count: Int) -> CGFloat {
                guard count == 2 else { return size.width / 2 }
                let left = (index == 0) == (direction == .leftToRight)
                return left ? (size.width - 10) / 4 : (3 * size.width + 10) / 4
            }
            let ink = GraphicsContext.Shading.color(Color(.appTextSecondary))
            for (target, parents) in below.enumerated() {
                let x = center(target, below.count)
                let end = size.height
                for (source, parent) in above.enumerated() where parents.contains(parent) {
                    let start = center(source, above.count)
                    var path = Path()
                    path.move(to: CGPoint(x: start, y: 0))
                    if start != x {
                        let y: CGFloat = below.count == 2 && above.count == 2 ? (target == 0 ? 12.0 : 22.0) : 17.0
                        let corner = CGPoint(x: x, y: y)
                        path.addArc(tangent1End: CGPoint(x: start, y: y), tangent2End: corner, radius: 5)
                        path.addArc(tangent1End: corner, tangent2End: CGPoint(x: x, y: end), radius: 5)
                    }
                    path.addLine(to: CGPoint(x: x, y: end - 5))
                    context.stroke(path, with: ink, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                    var arrow = Path()
                    arrow.move(to: CGPoint(x: x - 4, y: end - 6))
                    arrow.addLine(to: CGPoint(x: x + 4, y: end - 6))
                    arrow.addLine(to: CGPoint(x: x, y: end))
                    arrow.closeSubpath()
                    context.fill(arrow, with: ink)
                }
            }
        }
        .accessibilityHidden(true)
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

    var cardDetails: String {
        let role = roleLabel
        return [role, role == nil ? modelOrCategory : model?.nonEmpty].compactMap { $0 }.joined(separator: " · ")
    }

    func duration(now: TimeInterval = Date().timeIntervalSince1970) -> String? {
        guard let start = attempts.first?.started, let last = attempts.last else { return nil }
        guard last.ended != nil || state == "running" || state == "handed_out" || last.state == "open" else {
            return nil
        }
        let end = last.ended ?? now
        return ChatWorkingElapsedFormatter.durationLabel(seconds: end - start)
    }
}

private struct OMHStepRow: View {
    let node: OMHNode
    let labels: [String: String]

    var connected: [String] = []
    var parallel = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private func after(_ ids: [String]) -> String? {
        let names = ids.map { labels[$0] ?? $0 }.joined(separator: ", ")
        return names.isEmpty ? nil : String(omh: "After \(names)")
    }

    var body: some View {
        let status = OMHStatus.state(node.state)
        let details = node.cardDetails
        let duration = node.duration()
        let handle = node.parked?.handle?.nonEmpty ?? (node.state == "parked" ? node.attempts.last?.parked?.handle?.nonEmpty : nil)
        let pending = ["ready", "waiting", "held", "blocked"].contains(node.state)
        let spoken: [String?] = [parallel ? String(omh: "In parallel") : nil, node.displayLabel, details.nonEmpty?.omhSpokenMetadata,
                                 status.text, duration, handle.map { String(omh: "Waiting for \($0)") }, after(node.deps)]
        VStack(alignment: .leading, spacing: 4) {
            Text(node.displayLabel)
                .font(AppFont.subheadline(weight: .medium))
                .foregroundStyle(pending ? Color(.appTextSecondary) : Color(.appText))
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            if !details.isEmpty { Text.omhUnit(details, separator: typeSize.omhMetaSeparator) }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                OMHMark(status: status, relativeTo: .caption)
                status.word(separator: typeSize.omhMetaSeparator)
                    .appendingMeta(duration, separator: typeSize.omhMetaSeparator).monospacedDigit()
            }
            if let handle { Text(omh: String(omh: "Waiting for \(handle)"), code: handle) }
            if !node.deps.allSatisfy(connected.contains), let dependency = after(node.deps) {
                Text(dependency)
            }
        }
        .font(AppFont.caption())
        .foregroundStyle(.appSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken.compactMap { $0 }.joined(separator: ", "))
    }
}

struct OMHChatRows<Chat: View>: View {
    let run: OMHRun
    @ViewBuilder let chat: () -> Chat

    var body: some View {
        if let instruction = run.resumeInstruction {
            OMHNote(text: instruction)
        }
        chat()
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
            OMHActionLabel(title: title)
        }
        .buttonStyle(.plain)
        .padding(.top, 12)
    }
}
