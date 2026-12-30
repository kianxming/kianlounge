import SwiftUI

extension EnvironmentValues {
    @Entry var omhDidLayout: (@MainActor (OMHLayoutObserver.Element) -> Void)?
}

struct OMHLayoutObserver: ViewModifier {
    enum Element: Hashable {
        case summary, step, newTask, notInstalled, strip
    }

    let element: Element
    @Environment(\.omhDidLayout) private var didLayout

    func body(content: Content) -> some View {
        if let didLayout {
            content.onGeometryChange(for: Bool.self) { proxy in
                proxy.size.width > 0 && proxy.size.height > 0
            } action: { laidOut in
                if laidOut { didLayout(element) }
            }
        } else {
            content
        }
    }
}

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
        OMHList(model: model, profile: client.profile, sectionSpacing: 6) { board in
            if board.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label(String(omh: "No runs yet"), systemImage: "tray")
                        .font(AppFont.headline())
                    if model.canCreateTask {
                        Text(omh: String(omh: "Start a run by sending a task with /dag-ulw in chat."), code: "/dag-ulw")
                            .foregroundStyle(.appSecondary)
                        Button(action: newTask) {
                            OMHActionLabel(title: String(omh: "New OMH task"), systemImage: "plus")
                                .modifier(OMHLayoutObserver(element: .newTask))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text(String(omh: "Runs appear here when you start an OMH task in chat."))
                            .foregroundStyle(.appSecondary)
                    }
                }
                .padding(.vertical, 8)
            } else {
                runs(board.attention, title: String(omh: "Needs attention"))
                runs(board.running, title: String(omh: "In progress"))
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
                    Button(action: newTask) {
                        Label(String(omh: "New OMH task"), systemImage: "plus")
                            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                            .modifier(OMHLayoutObserver(element: .newTask))
                    }
                    .labelStyle(.iconOnly)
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

    private func newTask() {
        do {
            try AppIntentRouter.shared.openNewChat(prefilling: OMHFollowUp.newTask, server: server, profile: client.profile, origin: .omh)
        } catch {
            draftFailed = true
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

func omhInstallCommand(profile: String) -> String {
    guard !profile.isEmpty, profile != "default" else { return "omh setup" }
    let quoted = profile.replacingOccurrences(of: "'", with: "'\\''")
    return "omh apply --profile '\(quoted)'"
}

struct OMHList<Content: OMHRefreshContent, Rows: View>: View {
    let model: OMHScreenModel<Content>
    let profile: String
    var plan: OMHPlan? = nil
    var sectionSpacing: CGFloat = 24
    @ViewBuilder let rows: (Content) -> Rows
    @Environment(\.scenePhase) private var scenePhase
    @State private var owner = UUID()

    var body: some View {
        AppList(rows: .plain) {
            Group {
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
                                .font(AppFont.headline())
                                .modifier(OMHLayoutObserver(element: .notInstalled))
                            instructions(omhInstallCommand(profile: profile))
                        case .tooOld:
                            Label(String(omh: "OMH needs an update"), systemImage: "arrow.down.circle")
                                .font(AppFont.headline())
                            instructions("omh update")
                        case .disappeared:
                            Label(String(omh: "This run is no longer available."), systemImage: "tray")
                        case .failed:
                            Label(String(omh: "Couldn’t load OMH."), systemImage: "exclamationmark.triangle")
                        }
                        if issue != .disappeared {
                            Button {
                                Task { await model.refresh() }
                            } label: {
                                OMHActionLabel(title: String(omh: "Retry"), systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 8)
                } else {
                    ProgressView(String(omh: "Loading…"))
                        .frame(maxWidth: .infinity)
                        .padding()
                }
                if let plan { OMHPlanSection(plan: plan) }
            }
            .listSectionSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        }
        .listStyle(.plain)
        .listSectionSpacing(sectionSpacing)
        .lineLimit(nil)
        .environment(\.defaultMinListRowHeight, 0)
        .foregroundStyle(.appPrimary)
        .refreshable { await model.refresh() }
        .onAppear { model.appear(owner, active: scenePhase == .active) }
        .onChange(of: scenePhase) { _, phase in model.setActive(phase == .active, for: owner) }
        .onDisappear { model.disappear(owner) }
    }

    @ViewBuilder private func instructions(_ command: String) -> some View {
        Text(String(omh: "Run this command in your computer’s terminal."))
            .foregroundStyle(.appSecondary)
        Text(command)
            .font(AppFont.body().monospaced())
            .textSelection(.enabled)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color(.appInlineCode), in: .rect(cornerRadius: 4))
    }
}

struct OMHNote: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "info.circle")
                .fixedSize()
                .accessibilityHidden(true)
            Text(text)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(AppFont.footnote())
        .foregroundStyle(.appSecondary)
        .padding(.top, 4)
    }
}
