import SwiftUI

extension OMHPlan {
    var displayStatus: OMHStatus {
        if status == "stale" { return OMHStatus(String(omh: "Out of date"), "clock", .waiting) }
        if deferredReason != nil { return OMHStatus(String(omh: "Deferred"), "pause.circle", .waiting) }
        if planStage == "awaiting_acceptance" {
            return OMHStatus(String(omh: "Waiting for approval"), "hand.raised.fill", .waiting)
        }
        if !hasOpenWork { return OMHStatus(String(omh: "Done"), "checkmark.circle.fill", .done) }
        return .state("open")
    }

    var progressText: String {
        let total = counts?.total ?? items.count
        let progress = String(omh: "\(worked.formatted()) of \(total.formatted()) complete")
        guard skipped > 0 else { return progress }
        return progress + " · " + String(omh: "\(skipped.formatted()) skipped")
    }
}

struct OMHChatSummary {
    let title: String
    let progress: String?
    let status: OMHStatus
    let attention: OMHStatus?
    let note: String?

    init(run: OMHRun) {
        note = nil
        title = run.displayTitle
        progress = run.counts?.progressText
        status = run.status
        if run.needsAttention {
            attention = run.status
        } else {
            attention = run.needsChatAttention ? .state("failed") : nil
        }
    }

    init(plan: OMHPlan) {
        title = plan.title?.nonEmpty ?? String(omh: "Plan")
        progress = plan.progressText
        status = plan.displayStatus
        note = plan.deferredReason
        attention = nil
    }

    var spoken: String {
        let warning = attention?.text == status.text ? nil : attention?.text
        return [title, progress?.omhSpokenMetadata, status.text.omhSpokenMetadata, warning, note].compactMap { $0 }.joined(separator: ", ")
    }
}

struct OMHChatStrip: View {
    let summary: OMHChatSummary
    let show: () -> Void
    @ScaledMetric(relativeTo: .caption) private var chevronSize: CGFloat = 12
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isOMHTheme) private var isOMH

    var body: some View {
        Group {
            if isOMH {
                strip
                    .background(Color(.appSurface), in: .rect(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color(.appSeparator), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
            } else {
                strip.chatTimelineAccessorySurface(fallbackMaterial: .regularMaterial, cornerRadius: 16)
            }
        }
        .frame(maxWidth: 560)
    }

    private var strip: some View {
        Button(action: show) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 8))
            let metadataLayout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 6))
            VStack(alignment: .leading, spacing: 4) {
                layout {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        OMHMark(status: summary.status, run: true, relativeTo: .subheadline)
                        Text(summary.title)
                            .foregroundStyle(.appPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(AppFont.subheadline(weight: .medium))
                    metadataLayout {
                        if summary.attention == nil {
                            summary.status.word(separator: typeSize.omhMetaSeparator)
                                .layoutPriority(1)
                        }
                        if let progress = summary.progress {
                            Text.omhUnit(progress, separator: typeSize.omhMetaSeparator)
                                .foregroundStyle(.appSecondary)
                        }
                        if let attention = summary.attention {
                            attention.word(separator: typeSize.omhMetaSeparator)
                                .layoutPriority(1)
                        }
                    }
                    .font(AppFont.caption().monospacedDigit())
                    .layoutPriority(1)
                }
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                if let note = summary.note {
                    Text(note)
                        .foregroundStyle(.appSecondary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }
            }
            .font(AppFont.caption())
            .padding(.trailing, chevronSize + 8)
            .overlay(alignment: .trailing) {
                Image(systemName: "chevron.right")
                    .font(.system(size: chevronSize))
                    .foregroundStyle(.appSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(summary.spoken)
        .buttonStyle(.plain)
    }
}

struct OMHChatPresentation: Identifiable {
    let id = UUID()
    let runs: [OMHRun]
}

struct OMHChatModifier: ViewModifier {
    struct Input: Equatable {
        let link: HermesSessionDestination?
        let turnID: String?
        let foreground: Bool
    }

    let watcher: OMHChatWatcher
    let input: Input
    let prepare: ((String) -> Void)?
    @Binding var presentation: OMHChatPresentation?
    @State private var visible = false
    @State private var pendingURL: URL?

    func body(content: Content) -> some View {
        content
            .onAppear {
                visible = true
                update()
            }
            .onChange(of: input) { old, new in
                guard visible else { return }
                if old.link == new.link, let link = new.link, let client = watcher.client, !client.http.isRetired {
                    watcher.update(client: client, session: link.key, turnID: new.turnID, foreground: new.foreground)
                } else {
                    update()
                }
            }
            .onDisappear {
                visible = false
                presentation = nil
                watcher.leave()
            }
            .sheet(item: $presentation, onDismiss: openPendingChat) { selection in
                if let client = watcher.client, let link = input.link, watcher.session == link.key {
                    OMHChatSheet(server: link.server, client: client, session: link.key,
                                 runs: selection.runs, plan: watcher.plan(for: selection), prepare: prepareDraft,
                                 onFinished: { watcher.finishedRun($0, in: selection) }) { url in
                        pendingURL = url
                        presentation = nil
                    }
                }
            }
            .onChange(of: watcher.plan == nil) {
                if watcher.plan == nil && presentation?.runs.isEmpty == true { presentation = nil }
            }
    }

    private var prepareDraft: ((String) -> Void)? {
        guard let prepare else { return nil }
        return { text in
            prepare(text)
            presentation = nil
        }
    }

    private func openPendingChat() {
        watcher.dismissSheet()
        guard let url = pendingURL else { return }
        pendingURL = nil
        AppIntentRouter.shared.requestDeepLink(url)
    }

    private func update() {
        guard let link = input.link, let profile = link.profile,
              let saved = try? BotConnectionStore().load(server: link.server) else {
            presentation = nil
            watcher.leave()
            return
        }
        let http = HermesConnections.shared.connection(for: saved, server: link.server)
        if watcher.session != link.key || watcher.client?.profile != profile || watcher.client?.http !== http {
            presentation = nil
        }
        watcher.update(client: HermesOMHClient(http: http, profile: profile), session: link.key,
                       turnID: input.turnID, foreground: input.foreground)
    }
}
