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
    let run: OMHRun?
    let plan: OMHPlan?
    let prepare: ((String) -> Void)?
    let openChat: (URL) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(omh: "Done")) { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder private var content: some View {
        if let run {
            let chat = OMHChatActions(session: session, prepare: prepare, openChat: openChat)
            OMHRunView(server: server, client: client, id: run.id, plan: plan, chat: chat)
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
            ForEach(Array(plan.items.enumerated()), id: \.offset) { index, item in
                VStack(alignment: .leading, spacing: 6) {
                    if let phase = item.phase?.nonEmpty, index == 0 || phase != plan.items[index - 1].phase {
                        Text(phase)
                            .font(AppFont.caption(weight: .semibold))
                            .foregroundStyle(.appSecondary)
                            .accessibilityAddTraits(.isHeader)
                    }
                    OMHCheckRow(status: status(item.state), text: item.text, note: item.blockedReason)
                }
                .padding(.vertical, 4)
            }
        } header: {
            OMHHeading(title: String(omh: "Plan"))
        }
    }

    private func status(_ state: String) -> OMHStatus {
        switch state {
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
    }
}
