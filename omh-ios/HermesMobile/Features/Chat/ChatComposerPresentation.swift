import SwiftUI

enum ChatComposerMetrics {
    static let cardCornerRadius: CGFloat = 26
    static let actionSize: CGFloat = 44
    static let pillInset: CGFloat = 5
    static let panelMaximumHeight: CGFloat = 280
}

extension View {
    func composerPanelHeight(_ height: CGFloat) -> some View {
        modifier(ComposerPanelHeight(contentHeight: height))
    }
}

extension EnvironmentValues {
    @Entry var showsComposerShortcutSearch = false
}

private struct ComposerPanelHeight: ViewModifier {
    @Environment(\.showsComposerShortcutSearch) private var browsing
    @Environment(\.composerViewportIsShort) private var viewportIsShort
    let contentHeight: CGFloat

    func body(content: Content) -> some View {
        let compactLimit: CGFloat = browsing ? 240 : 144
        let limit = viewportIsShort ? compactLimit : ChatComposerMetrics.panelMaximumHeight
        content.frame(minHeight: 0, maxHeight: min(limit, contentHeight))
    }
}

struct ComposerSuggestionSurface: ViewModifier {
    @Environment(\.showsComposerShortcutSearch) private var browsing

    func body(content: Content) -> some View {
        if browsing {
            content
        } else {
            content.modifier(ChatComposerSurfaceStyle(isExpanded: true))
        }
    }
}

struct ChatComposerSurfaceStyle: ViewModifier {
    @Environment(\.isOMHTheme) private var isOMH
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let isExpanded: Bool
    var fillsViewport = false

    private var shape: RoundedRectangle {
        RoundedRectangle(
            cornerRadius: isOMH ? 14 : isExpanded ? ChatComposerMetrics.cardCornerRadius
                : (ChatComposerMetrics.actionSize + ChatComposerMetrics.pillInset * 2) / 2,
            style: .continuous
        )
    }

    func body(content: Content) -> some View {
        content
            .background {
                if isOMH {
                    shape.fill(Color(.appCanvas))
                } else {
                    shape.fill(Color(.appCanvas).opacity(reduceTransparency || fillsViewport ? 1 : 0.80))
                        .adaptiveGlass(fallbackMaterial: .regularMaterial, in: shape)
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    isOMH ? (contrast == .increased ? Color(.appTextSecondary) : Color(.appSeparatorStrong))
                        : Color(.appSeparator).opacity(contrast == .increased ? 1 : 0.52),
                    lineWidth: contrast == .increased ? 1.5 : (isOMH ? 1 : 0.6)
                )
                    .allowsHitTesting(false)
            }
            .shadow(color: isOMH ? .clear : .black.opacity(colorScheme == .dark ? 0.22 : 0.09), radius: isOMH ? 0 : 10, y: 4)
    }
}

struct ComposerStartMark: View {
    static func path(height: CGFloat) -> some Shape {
        Mark(height: height)
    }

    private struct Mark: Shape {
        let height: CGFloat

        func path(in rect: CGRect) -> Path {
            let scale = min(height / 624, rect.height / 624, rect.width / 832)
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: rect.midX + (x - 512) * scale, y: rect.midY + (y - 504) * scale)
            }
            var path = Path()
            path.move(to: point(96, 192))
            path.addCurve(to: point(416, 264), control1: point(188, 238), control2: point(339, 194))
            path.addLine(to: point(416, 440))
            path.addLine(to: point(608, 440))
            path.addLine(to: point(608, 264))
            path.addCurve(to: point(928, 192), control1: point(685, 194), control2: point(836, 238))
            path.addQuadCurve(to: point(736, 308), control: point(905, 291))
            path.addLine(to: point(736, 340))
            path.addQuadCurve(to: point(873, 305), control: point(818, 328))
            path.addQuadCurve(to: point(736, 410), control: point(850, 393))
            path.addLine(to: point(736, 442))
            path.addQuadCurve(to: point(816, 418), control: point(786, 434))
            path.addQuadCurve(to: point(736, 505), control: point(796, 488))
            path.addLine(to: point(736, 816))
            path.addLine(to: point(608, 816))
            path.addLine(to: point(608, 560))
            path.addLine(to: point(416, 560))
            path.addLine(to: point(416, 752))
            path.addLine(to: point(288, 752))
            path.addLine(to: point(288, 505))
            path.addQuadCurve(to: point(208, 418), control: point(228, 488))
            path.addQuadCurve(to: point(288, 442), control: point(238, 434))
            path.addLine(to: point(288, 410))
            path.addQuadCurve(to: point(151, 305), control: point(174, 393))
            path.addQuadCurve(to: point(288, 340), control: point(206, 328))
            path.addLine(to: point(288, 308))
            path.addQuadCurve(to: point(96, 192), control: point(119, 291))
            path.closeSubpath()
            return path
        }
    }

    struct Artwork: View {
        @Environment(\.isOMHTheme) private var isOMH
        let height: CGFloat
        let tint: Color
        let lineJoin: CGLineJoin

        var body: some View {
            let mark = ComposerStartMark.path(height: height)
            ZStack {
                if isOMH {
                    mark.fill(Color(.appAccent))
                } else {
                    let shadow = tint.mix(with: .black, by: 0.48)
                    mark.fill(shadow).offset(y: height / 16)
                    mark.fill(.linearGradient(
                        colors: [tint.mix(with: .white, by: 0.24), tint, tint.mix(with: .orange, by: 0.55)],
                        startPoint: .top, endPoint: .bottom
                    ))
                    mark.stroke(shadow.opacity(0.8), style: StrokeStyle(lineWidth: 1, lineJoin: lineJoin))
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: height * 4 / 3, height: height)
        }
    }

    @Environment(\.composerViewportHeight) private var viewportHeight
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            let space = viewportHeight - proxy.size.height
            if space.isFinite && space > 58 {
                let height = min(64, space * 0.42)
                Artwork(height: height, tint: tint, lineJoin: .miter)
                    .position(x: proxy.size.width / 2, y: -space / 2)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension ComposerTool {
    var label: LocalizedStringKey {
        switch self {
        case .commands: "Commands"
        case .skills: "Skills"
        case .files: "Files"
        }
    }

    var prompt: LocalizedStringKey {
        switch self {
        case .commands: "Search commands"
        case .skills: "Search skills"
        case .files: "Search files"
        }
    }

    @ViewBuilder var icon: some View {
        switch self {
        case .commands: Text(verbatim: "/").fontWeight(.bold)
        case .skills: Image(systemName: "hammer")
        case .files: Image(systemName: "at")
        }
    }
}

struct ComposerToolButtons: View {
    let tools: [ComposerTool]
    var inMenu = false
    let onSelect: (ComposerTool) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if inMenu {
            let list = dynamicTypeSize.isAccessibilitySize
            let stack = list ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            stack {
                ForEach(tools, id: \.self) { tool in
                    let label: LocalizedStringKey = tool == .files ? "Workspace" : tool.label
                    Button {
                        onSelect(tool)
                    } label: {
                        let layout = list ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 3))
                        layout {
                            tool.icon
                                .font(AppFont.body(weight: .semibold))
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            Text(label).font(AppFont.footnote(weight: .medium))
                        }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 58)
                        .background(Color(.appText).opacity(0.065), in: .rect(cornerRadius: 15))
                    }
                    .accessibilityLabel(Text(label))
                }
            }
            .buttonStyle(.chatTactile(.compactControl))
            .foregroundStyle(.appPrimary)
        } else {
            ViewThatFits(in: .horizontal) {
                shortcuts(icons: true, titles: true)
                shortcuts(icons: false, titles: true)
                shortcuts(icons: true, titles: false)
            }
            .buttonStyle(.chatTactile(.compactControl))
            .foregroundStyle(.appPrimary)
        }
    }

    private func shortcuts(icons: Bool, titles: Bool) -> some View {
        HStack(spacing: 8) {
            ForEach(tools, id: \.self) { tool in
                Button {
                    onSelect(tool)
                } label: {
                    HStack(spacing: 6) {
                        if icons {
                            tool.icon
                                .font(AppFont.callout(weight: .semibold))
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        }
                        if titles { Text(tool.label).font(AppFont.subheadline(weight: .medium)) }
                    }
                    .lineLimit(1)
                    .padding(.horizontal, titles ? 13 : 0)
                    .padding(.vertical, 9)
                    .frame(width: titles ? nil : 72)
                    .background(Color(.appText).opacity(0.07), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(tool.prompt))
                .accessibilityShowsLargeContentViewer { Text(tool.label) }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct ComposerToolField: View {
    let search: ComposerToolSearch
    @Binding var text: String
    let onClose: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 2) {
            if let parent = search.parentFolder {
                Button {
                    text = parent
                    focused = true
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Parent folder")
            } else {
                search.tool.icon
                    .font(AppFont.title3(weight: .semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(Color(.appAccent))
                    .frame(width: 44)
                    .accessibilityHidden(true)
            }

            TextField(search.tool.prompt, text: $text)
                .font(AppFont.body())
                .foregroundStyle(.appPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($focused)
                .accessibilityLabel(Text(search.tool.prompt))
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.appPrimary)
                    .frame(width: 33, height: 33)
                    .background(Color(.appFillTertiary), in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .accessibilityLabel("Close")
            .keyboardShortcut(.cancelAction)
        }
        .buttonStyle(.chatTactile(.compactControl))
        .padding(5)
        .onAppear { focused = true }
        .accessibilityAction(.escape, onClose)
    }
}

struct ChatComposerActionAppearance {
    let isStop: Bool
    let isDisabled: Bool
    let colorScheme: ColorScheme
    let tintsPrimaryActions: Bool
    let tint: (fill: Color, label: Color)

    private var usesTheme: Bool {
        tintsPrimaryActions && !isDisabled
    }

    var background: Color {
        if isStop { return Color.red.opacity(colorScheme == .dark ? 0.22 : 0.14) }
        if usesTheme { return tint.fill }
        if isDisabled { return colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12) }
        return colorScheme == .dark ? .white : .black
    }

    var foreground: Color {
        if isStop { return .red }
        if usesTheme { return tint.label }
        if isDisabled { return Color(.appTextSecondary) }
        return colorScheme == .dark ? .black : .white
    }
}

protocol SendChoice: Hashable {
    var title: String { get }
    var systemImage: String { get }
}

struct SendChoiceCard<Choice: SendChoice>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isVisible = false
    @State private var isDismissing = false
    @State private var transitionTask: Task<Void, Never>?

    let choices: [Choice]
    let onPick: (Choice) -> Void
    let onDismiss: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let width = HermexAttachmentPickerLayoutMetrics.menuWidth(containerWidth: proxy.size.width)
            ZStack(alignment: .bottomTrailing) {
                Button(action: dismiss) {
                    Color.black.opacity(isVisible ? 0.08 : 0)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isDismissing)
                .accessibilityLabel("Close send choices")

                VStack(spacing: 0) {
                    ForEach(choices, id: \.self) { choice in
                        HermexAttachmentMenuRow(title: Text(choice.title), systemImage: choice.systemImage) {
                            finish { onPick(choice) }
                        }
                    }
                }
                .padding(.vertical, 12)
                .frame(width: width)
                .modifier(HermexAttachmentPanelSurface(reduceTransparency: reduceTransparency))
                .compositingGroup()
                .clipShape(.rect(cornerRadius: 46, style: .continuous))
                .padding(.trailing, HermexAttachmentPickerLayoutMetrics.menuLeadingPadding)
                .padding(.bottom, 74)
                .opacity(isVisible ? 1 : 0)
                .scaleEffect(isVisible ? 1 : 0.96, anchor: .bottomTrailing)
                .offset(y: isVisible ? 0 : 8)
                .allowsHitTesting(!isDismissing)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Send choices")
            }
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, dismiss)
        .onAppear(perform: present)
        .onDisappear { transitionTask?.cancel(); transitionTask = nil }
    }

    private func present() {
        guard !isVisible else { return }
        guard !reduceMotion else { isVisible = true; return }
        transitionTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }
            withAnimation(.snappy(duration: 0.2)) { isVisible = true }
            transitionTask = nil
        }
    }

    private func dismiss() { finish(onDismiss) }

    private func finish(_ completion: @escaping () -> Void) {
        guard !isDismissing else { return }
        isDismissing = true
        transitionTask?.cancel()
        guard !reduceMotion else { completion(); return }
        withAnimation(.easeInOut(duration: 0.16)) { isVisible = false }
        transitionTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            guard !Task.isCancelled else { return }
            completion()
        }
    }
}
