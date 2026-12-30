import SwiftUI

struct SettingsAboutPage: View {
    let server: ServerAccount?

    @State private var isShowingSupportDetails = false
    @State private var diagnostics = DiagnosticsModel()

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? String(localized: "Unknown")
    }

    private var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? String(localized: "Unknown")
    }

    var body: some View {
        let report = SupportReport(server: server)
        AppList {
            Section {
                Text(String(omh: "OMH is an unofficial fork of Hermex by Uzair Ansar under the MIT licence. It is not made by the oh-my-hermes project."))
                LabeledContent(String(localized: "Version"), value: Self.appVersion)
                LabeledContent(String(localized: "Build"), value: appBuild)
            }
            .id(SettingsTarget.version)

            Section {
                Button {
                    isShowingSupportDetails = true
                } label: {
                    SettingsLabel(title: String(localized: "Copy Support Details"), systemImage: "doc.on.doc")
                }
                .foregroundStyle(.appPrimary)
                NavigationLink {
                    SettingsDiagnosticsPage(model: diagnostics)
                } label: {
                    LabeledContent {
                        if let count = diagnostics.entries?.count, count > 0 {
                            Text(count, format: .number)
                        }
                    } label: {
                        SettingsLabel(title: String(localized: "Diagnostics"), systemImage: "stethoscope")
                    }
                }
            } header: {
                Text("Troubleshooting")
            }
            .id(SettingsTarget.diagnostics)

            Section {
                NavigationLink {
                    SettingsAcknowledgementsPage()
                } label: {
                    SettingsLabel(title: String(localized: "Acknowledgements"), systemImage: "doc.text")
                }
            }
            .id(SettingsTarget.acknowledgements)
        }
        .settingsPage(String(localized: "About OMH"))
        .task { await diagnostics.observe() }
        .sheet(isPresented: $isShowingSupportDetails) {
            SupportDetailsSheet(text: report.text)
        }
    }
}

private struct SupportDetailsSheet: View {
    let text: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CopyableReportText(text: text, note: "Read this before you share it. It has no server address, name or credentials.")
                .navigationTitle(String(localized: "Support Details"))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "Done")) { dismiss() }
                    }
                }
        }
    }
}

extension View {
    func troubleshootingFailureAlert(_ failure: Binding<NewChatWithContentError?>) -> some View {
        alert(String(localized: "Troubleshooting Can’t Open"), isPresented: Binding(isPresenting: failure)) {
            Button(String(localized: "OK"), role: .cancel) {}
        } message: {
            if failure.wrappedValue == .tooManyWaiting {
                Text("10 texts are already waiting to open. Open or discard them in Sessions, then try again.")
            } else {
                Text("OMH couldn’t save the text. Try again.")
            }
        }
    }
}

#if DEBUG
struct SettingsDeveloperPage: View {
    @AppStorage(HermexPushUpdateOffers.debugForcesCardKey) private var forcesPluginUpdateCard = false

    var body: some View {
        AppList {
            Section {
                Toggle(isOn: $forcesPluginUpdateCard) {
                    Text(verbatim: "Force plugin update card")
                }

                NavigationLink {
                    ThemeGalleryView()
                } label: {
                    SettingsLabel(title: "Theme Gallery", systemImage: "paintpalette")
                }
            }
        }
        .settingsPage("Developer")
    }
}
#endif
