import SwiftUI
import UserNotifications

struct NotificationCapabilities {
    let push: Bool
    let liveActivities: Bool

    static func showsLocalAlerts(servers: [ServerAccount], enabled: Bool) -> Bool {
        enabled || servers.contains { $0.kind == .webui }
    }

    @MainActor static var current: Self {
        installed(hasRegistrar: PushRegistrar.shared != nil, identity: PushBuildIdentity())
    }

    static func installed(hasRegistrar: Bool, identity: PushBuildIdentity?) -> Self {
        Self(push: hasRegistrar && identity != nil,
             liveActivities: Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool == true)
    }
}

@MainActor struct SettingsNotificationsPage: View {
    let server: URL
    var offersPluginUpdate = false
    var capabilities = NotificationCapabilities.current

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ResponseCompletionNotifications.isEnabledKey) private var isResponseCompletionNotificationsEnabled = false
    @State private var notificationPermissionStatus: UNAuthorizationStatus?

    var body: some View {
        Group {
            if capabilities.push {
                HermexPushSettingsPage(server: server, offersPluginUpdate: offersPluginUpdate) { localSettings }
            } else {
                AppList {
                    Text("This installation can’t receive alerts when the app is closed.")
                    localSettings
                }
                .settingsPage(String(localized: "Notifications"))
            }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await refreshNotificationPermissionStatus() }
        }
    }

    private var localSettings: some View {
        let showsAlerts = NotificationCapabilities.showsLocalAlerts(
            servers: ServerRegistry.shared.servers, enabled: isResponseCompletionNotificationsEnabled)
        return Section {
            if showsAlerts {
                Toggle(isOn: responseCompletionNotificationBinding) {
                    SettingsLabel(title: String(localized: "Response Complete Alerts"), systemImage: "bell")
                }
            }
            if capabilities.liveActivities {
                SettingsToggle(AgentRunLiveActivityPrivacy.showsResponseExcerptsKey, default: false, "Live Activity Excerpts", systemImage: "lock")
            }
        } header: {
            if showsAlerts || capabilities.liveActivities { Text("On this iPhone · All servers") }
        } appFooter: {
            if showsAlerts, notificationPermissionStatus == .denied {
                VStack(alignment: .leading, spacing: 4) {
                    Text("iOS notifications disabled.")
                    if let settingsURL = URL(string: UIApplication.openNotificationSettingsURLString) {
                        Link("Open Settings", destination: settingsURL)
                    }
                }
            }
        }
        .id(SettingsTarget.alerts)
    }

    private var responseCompletionNotificationBinding: Binding<Bool> {
        Binding(
            get: { isResponseCompletionNotificationsEnabled },
            set: { isEnabled in
                if isEnabled {
                    Task {
                        await enableResponseCompletionNotifications()
                    }
                } else {
                    isResponseCompletionNotificationsEnabled = false
                    Task {
                        await refreshNotificationPermissionStatus()
                    }
                }
            }
        )
    }

    private func refreshNotificationPermissionStatus() async {
        let status = await UserNotificationResponseCompletionScheduler().authorizationStatus()
        notificationPermissionStatus = status

        if !status.allowsResponseCompletionNotifications {
            isResponseCompletionNotificationsEnabled = false
        }
    }

    private func enableResponseCompletionNotifications() async {
        notificationPermissionStatus = await ResponseCompletionNotificationService.enable()
    }
}
