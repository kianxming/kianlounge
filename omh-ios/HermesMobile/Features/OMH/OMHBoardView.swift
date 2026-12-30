import SwiftUI

struct OMHBoardView: View {
    let server: URL
    let client: HermesOMHClient
    @State private var model: OMHScreenModel<OMHBoard>
    @State private var draftFailed = false
    @State private var selectedRun: OMHRun.ID?
    @Environment(\.displayScale) private var scale

    init(server: URL, client: HermesOMHClient) {
        self.server = server
        self.client = client
        _model = State(initialValue: OMHScreenModel<OMHBoard>(skills: {
            try await HermesSkillsClient(http: client.http, profile: client.profile).skills()
        }) {
            OMHBoard(try await client.runs(limit: 100))
        })
    }

    var body: some View {
        OMHList(model: model) { board in
            if board.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label(String(omh: "No runs yet"), systemImage: "tray")
                        .font(AppFont.headline())
                    if model.canCreateTask {
                        Text(omh: String(omh: "Start a run by sending a task with /dag-ulw in chat."), code: "/dag-ulw")
                            .foregroundStyle(.appSecondary)
                        newTask
                    } else {
                        Text(String(omh: "Runs appear here when you start an OMH task in chat."))
                            .foregroundStyle(.appSecondary)
                    }
                }
                .padding(.vertical, 8)
            } else {
                let attention = board.inProgress.filter { $0.state == "paused" || $0.state == "needs_repair" }
                if let newest = attention.first {
                    Button {
                        selectedRun = newest.id
                    } label: {
                        let warning = OMHStatus(String(omh: "\(attention.count) need attention"), "circle", .waiting)
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            OMHMark(status: warning, run: true, relativeTo: .subheadline)
                            Text(warning.text).font(AppFont.subheadline(weight: .semibold))
                                .appendingMeta(newest.displayTitle)
                                .foregroundStyle(.appPrimary)
                        }
                        .font(AppFont.subheadline().monospacedDigit())
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(Color(.appWarning).opacity(0.12), in: .rect(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
                runs(board.inProgress, title: String(omh: "In progress"))
                runs(board.recent, title: String(omh: "Recent"))
            }
            if board.truncated {
                OMHNote(text: String(omh: "Only the latest runs are shown."))
            }
        }
        .navigationTitle(String(omh: "OMH"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(String(omh: "OMH"))
                    .font(.system(.headline, design: .monospaced, weight: .semibold))
                    .foregroundStyle(.appPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
            if model.canCreateTask, model.content?.isEmpty == false {
                ToolbarItem(placement: .topBarTrailing) {
                    newTask.labelStyle(.iconOnly)
                }
            }
        }
        .navigationDestination(item: $selectedRun) { id in
            OMHRunView(server: server, client: client, id: id)
        }
        .alert(String(omh: "Couldn’t open a new chat."), isPresented: $draftFailed) {
            Button(String(omh: "OK"), role: .cancel) {}
        }
    }

    private var newTask: some View {
        Button {
            do {
                try AppIntentRouter.shared.openNewChat(prefilling: "/dag-ulw ", server: server, profile: client.profile)
            } catch {
                draftFailed = true
            }
        } label: {
            Label(String(omh: "New OMH task"), systemImage: "plus")
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
        }
    }

    @ViewBuilder private func runs(_ runs: [OMHRun], title: String) -> some View {
        if !runs.isEmpty {
            Section {
                ForEach(runs) { run in
                    Button {
                        selectedRun = run.id
                    } label: {
                        OMHRunSummary(run: run)
                            .overlay(alignment: .bottom) {
                                if run.id != runs.last?.id {
                                    Color(.appSeparator).frame(height: 1 / scale)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text(title)
                    .font(AppFont.sectionCaption)
                    .tracking(0.7)
                    .lineLimit(nil)
                    .foregroundStyle(.appSecondary)
                    .textCase(nil)
                    .padding(.top, 12)
            }
        }
    }
}

struct OMHList<Content: OMHRefreshContent, Rows: View>: View {
    let model: OMHScreenModel<Content>
    var plan: OMHPlan? = nil
    @ViewBuilder let rows: (Content) -> Rows
    @Environment(\.scenePhase) private var scenePhase
    @State private var owner = UUID()

    var body: some View {
        AppList(rows: .plain) {
            Group {
                if let plan { OMHPlanSection(plan: plan) }
                if let content = model.content {
                    if model.issue == .failed {
                        OMHNote(text: String(omh: "Couldn’t refresh. Showing the last update."))
                    }
                    rows(content)
                } else if let issue = model.issue {
                    VStack(alignment: .leading, spacing: 12) {
                        switch issue {
                        case .notInstalled:
                            Label(String(omh: "OMH isn’t installed or enabled"), systemImage: "puzzlepiece.extension")
                            Text(omh: String(omh: "Run omh setup on your computer."), code: "omh setup")
                        case .tooOld:
                            Label(String(omh: "OMH needs an update"), systemImage: "arrow.down.circle")
                            Text(omh: String(omh: "Run omh update on your computer."), code: "omh update")
                        case .disappeared:
                            Label(String(omh: "This run is no longer available."), systemImage: "tray")
                        case .failed:
                            Label(String(omh: "Couldn’t load OMH."), systemImage: "exclamationmark.triangle")
                        }
                        if issue != .disappeared {
                            Button {
                                Task { await model.refresh() }
                            } label: {
                                Label(String(omh: "Retry"), systemImage: "arrow.clockwise")
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 8)
                } else {
                    ProgressView(String(omh: "Loading…"))
                        .frame(maxWidth: .infinity)
                        .padding()
                }
            }
            .listSectionSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        }
        .listStyle(.plain)
        .listSectionSpacing(24)
        .lineLimit(nil)
        .environment(\.defaultMinListRowHeight, 0)
        .foregroundStyle(.appPrimary)
        .refreshable { await model.refresh() }
        .onAppear { model.appear(owner, active: scenePhase == .active) }
        .onChange(of: scenePhase) { _, phase in model.setActive(phase == .active, for: owner) }
        .onDisappear { model.disappear(owner) }
    }
}

struct OMHNote: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "info.circle")
            .font(AppFont.footnote())
            .foregroundStyle(.appSecondary)
    }
}
