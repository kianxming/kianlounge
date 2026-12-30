import SwiftUI

struct OMHChatActions {
    let session: String
    let prepare: ((String) -> Void)?
    let openChat: (URL) -> Void
}

struct OMHChatSheet: View {
    let server: URL
    let client: HermesOMHClient
    let session: String
    let runs: [OMHRun]
    let plan: OMHPlan?
    let prepare: ((String) -> Void)?
    let onFinished: (OMHRun.ID) -> Void
    let openChat: (URL) -> Void

    @State private var selected: OMHRun.ID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    if runs.count > 1, let current = runs.selectedRun(selected) {
                        ToolbarItem(placement: .topBarLeading) {
                            let title = runs.pickerTitle(for: current)
                            Menu {
                                Picker(String(omh: "Run"), selection: Binding(
                                    get: { current.id }, set: { selected = $0 }
                                )) {
                                    ForEach(runs) { run in
                                        let row = runs.pickerTitle(for: run)
                                        Text(row.text).accessibilityLabel(Text(row.spoken)).tag(run.id)
                                    }
                                }
                                .pickerStyle(.inline)
                            } label: {
                                OMHRunPickerLabel(title: title.text)
                            }
                            .menuIndicator(.hidden)
                            .accessibilityLabel(Text(String(omh: "Run")))
                            .accessibilityValue(Text(title.spoken))
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(omh: "Done")) { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder private var content: some View {
        if let run = runs.selectedRun(selected) {
            let chat = OMHChatActions(session: session, prepare: prepare, openChat: openChat)
            OMHRunView(server: server, client: client, id: run.id, plan: plan, chat: chat,
                       onFinished: { onFinished(run.id) })
                .id(run.id)
        } else if let plan {
            AppList(rows: .plain) {
                OMHPlanSection(plan: plan)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    .listSectionSeparator(.hidden)
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
            .navigationTitle(String(omh: "Plan"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct OMHRunPickerLabel: View {
    let title: String

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .font(AppFont.subheadline(weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            Image(systemName: "chevron.down")
                .font(AppFont.fixed(size: 11, weight: .medium))
                .foregroundStyle(.appSecondary)
                .fixedSize()
                .accessibilityHidden(true)
        }
        .frame(minWidth: 44, maxWidth: 150, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

extension Array where Element == OMHRun {
    func pickerTitle(for run: OMHRun) -> (text: String, spoken: String) {
        let title = run.displayTitle
        let duplicate = title != run.run && contains { $0.id != run.id && $0.displayTitle == title }
        let text = duplicate ? "\(title) · \(run.run)" : title
        return (text, text.omhSpokenMetadata)
    }

    func selectedRun(_ id: OMHRun.ID?) -> OMHRun? {
        first { $0.id == id } ?? first
    }
}

struct OMHPlanSection: View {
    let plan: OMHPlan

    var body: some View {
        Section {
            if let title = plan.title?.nonEmpty {
                Text(title)
                    .font(AppFont.subheadline(weight: .semibold))
                    .foregroundStyle(.appPrimary)
                    .padding(.bottom, 8)
            }
            OMHCheckRow(status: plan.displayStatus, text: plan.progressText, note: plan.deferredReason, isMetadata: true)
                .padding(.bottom, 4)
            if plan.shortened { OMHNote(text: String(omh: "Only part of the plan is shown.")) }
            ForEach(Array(plan.items.enumerated()), id: \.offset) { index, item in
                VStack(alignment: .leading, spacing: 6) {
                    if let phase = item.phase?.nonEmpty, index == 0 || phase != plan.items[index - 1].phase {
                        Text(phase)
                            .font(AppFont.caption(weight: .semibold))
                            .foregroundStyle(.appSecondary)
                            .accessibilityAddTraits(.isHeader)
                    }
                    OMHCheckRow(status: item.displayStatus, text: item.text, note: item.blockedReason)
                }
                .padding(.vertical, 4)
            }
        } header: {
            OMHHeading(title: String(omh: "Plan"))
        }
    }
}

extension OMHPlan.Item {
    var displayStatus: OMHStatus {
        if isSkipped { return OMHStatus(String(omh: "Skipped"), "minus.circle") }
        return switch state {
        case "pending": OMHStatus(String(omh: "Pending"), "circle")
        case "active": .state("open")
        case "done": OMHStatus(String(omh: "Done"), "checkmark.circle.fill", .done)
        default: .state(state)
        }
    }
}

struct OMHFollowUpButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: action) {
                OMHActionLabel(title: title)
            }
            .buttonStyle(.plain)
            Text(String(omh: "This only fills the message box."))
                .font(AppFont.footnote())
                .foregroundStyle(.appSecondary)
        }
        .padding(.top, 12)
    }
}
