import SwiftUI

struct SessionListCardSlot: View {
    let hasSharedImport: Bool
    let pluginUpdateServer: URL
    let openNotifications: () -> Void
    #if DEBUG
    @AppStorage(HermexPushUpdateOffers.debugForcesCardKey) private var forcesPluginUpdateCard = false
    #endif

    private var pluginOffer: HermexPushUpdateOffer? {
        #if DEBUG
        if forcesPluginUpdateCard { return HermexPushUpdateOffers.debugOffer }
        #endif
        return HermexPushUpdateOffers.shared.cardOffer(for: pluginUpdateServer)
    }

    var body: some View {
        if !hasSharedImport, let pluginOffer {
            HermexPushUpdateCard(offer: pluginOffer, open: openNotifications) {
                HermexPushUpdateOffers.shared.dismiss(pluginOffer, for: pluginUpdateServer)
            }
            .padding(.horizontal, 16)
            .sessionsScreenListRow()
        }
    }
}

struct HermexPushUpdateCard: View {
    let offer: HermexPushUpdateOffer
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        SessionListCardShell(title: title, message: message, dismiss: dismiss) {
            SessionListCardAnswerButton(title: offer.kind == .restart ? "Open Notifications" : "Update plugin…",
                                        action: open)
                .accessibilityHint("Opens Notifications settings.")
        }
    }

    private var title: LocalizedStringKey {
        offer.kind == .restart ? "Restart Hermes to finish" : "Plugin update available"
    }

    private var message: Text? {
        let minimum = HermexPushPlugin.minimumVersion.description
        switch offer.kind {
        case .required(let loaded?):
            return Text("Your Hermes host has hermex-push \(loaded.description) loaded. This version of OMH needs \(minimum) or newer.")
        case .required(nil):
            return Text("Your Hermes host has an older hermex-push. This version of OMH needs \(minimum) or newer.")
        case .newer(let loaded):
            return Text("A newer hermex-push is available. Your Hermes host runs \(loaded.description).")
        case .restart:
            return nil
        }
    }
}

private extension Color {
    static let sessionListCardYellow = Color(red: 1, green: 224 / 255, blue: 0)
}

private struct SessionListCardAnswerButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(AppFont.subheadline(weight: .semibold))
                .foregroundStyle(Color.black)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.sessionListCardYellow, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct SessionListCardShell<Actions: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isAppThemed) private var isThemed
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var greetingPhase = SessionListCardGreeting.Phase.neutral
    @State private var isVisible = false

    let title: LocalizedStringKey
    let message: Text?
    let dismiss: () -> Void
    let actions: Actions

    init(title: LocalizedStringKey, message: Text?,
         dismiss: @escaping () -> Void,
         @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.message = message
        self.dismiss = dismiss
        self.actions = actions()
    }

    private var canAnimate: Bool {
        isVisible && scenePhase == .active && !reduceMotion
    }

    private var faceSize: CGFloat { dynamicTypeSize.isAccessibilitySize ? 36 : 44 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                face(canAnimate ? greetingPhase : .neutral)
                heading
                closeButton
            }
            if let message {
                message
                    .font(AppFont.subheadline())
                    .foregroundStyle(.appSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actions
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isThemed ? Color(.appSurface) : colorScheme == .dark ? Color(white: 0.14) : .white,
                    in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(.primary.opacity(0.1), lineWidth: 1)
        }
        .padding(.vertical, 12)
        .onAppear {
            isVisible = true
        }
        .onDisappear { isVisible = false }
        .task(id: canAnimate) {
            guard isVisible, scenePhase == .active else { return }
            await SessionListCardGreeting.shared.play(reduceMotion: reduceMotion) { greetingPhase = $0 }
        }
    }

    private var heading: some View {
        Text(title)
            .font(AppFont.headline())
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func face(_ phase: SessionListCardGreeting.Phase) -> some View {
        let expression: String
        switch phase {
        case .curious: expression = "curious"
        case .happy: expression = "happy"
        default: expression = "neutral"
        }
        let pose: BotFacePose
        switch phase {
        case .blink: pose = .blink
        case .hop: pose = BotFacePose(lift: 0.14, scaleX: 0.96, scaleY: 1.04)
        case .glanceDown: pose = BotFacePose(gazeY: 0.09)
        default: pose = .rest
        }
        let appearance = BotProfileAppearance(
            look: ["shape": .string("circle"), "color": .string("#ffe000"),
                   "expression": .string(expression)],
            fallbackTitle: "OMH"
        )
        return BotAvatarMarkView(name: "OMH", appearance: appearance,
                                 size: faceSize,
                                 pose: pose)
            .animation(canAnimate ? .easeInOut(duration: 0.18) : nil, value: phase)
            .accessibilityHidden(true)
    }

    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.appSecondary)
                .frame(width: 28, height: 28)
                .background(.fill.tertiary, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, -8)
        .accessibilityLabel("Not Now")
    }
}
