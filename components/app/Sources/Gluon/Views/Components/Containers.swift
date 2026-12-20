import SwiftUI
import GluonCore

/// A setup screen: its content scrolls when it is taller than the window (details opened, a longer language, a larger
/// text size), and its footer stays at the bottom, always reachable. When `reveal` becomes the `id` of a view in the
/// content (the log that "Show details" opens), the content scrolls to it, so what the user asked for is on screen.
struct ScreenScaffold<Content: View, FooterContent: View>: View {
    var spacing: CGFloat = 16
    var reveal: String?
    @ViewBuilder var content: Content
    @ViewBuilder var footer: FooterContent

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    // The inner padding keeps the focus rings and borders at the edges from being clipped; the
                    // outer one gives it back, so the content lines up with the footer.
                    VStack(alignment: .leading, spacing: spacing) { content }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(2)
                }
                .scrollBounceBehavior(.basedOnSize)
                .padding(-2)
                .onChange(of: reveal) { _, target in
                    guard let target else { return }
                    withAnimation { proxy.scrollTo(target, anchor: .bottom) }
                }
            }
            footer.padding(.top, spacing)
        }
    }
}

struct Footer<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack { leading; Spacer(); trailing }.padding(.bottom, 24)
    }
}

/// Dimmed modal container used for dialogs and sheets. A dialog keeps its own height while it fits the window and
/// scrolls inside it when it does not.
struct Modal<Content: View>: View {
    var width: CGFloat = 520
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            ViewThatFits(in: .vertical) {
                padded
                ScrollView(.vertical) { padded }.scrollBounceBehavior(.basedOnSize)
            }
            .frame(width: width)
            .background(RoundedRectangle(cornerRadius: 14).fill(Theme.bgSurface))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.borderSubtle))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .padding(.vertical, 24)
        }
    }

    private var padded: some View { content.padding(24) }
}

struct Banner: View {
    private let text: Text
    private let lines: [Text]
    private let icon: String

    init(text: LocalizedStringKey, lines: [LocalizedStringKey] = [], icon: String = "info.circle.fill") {
        self.text = Text(text)
        self.lines = lines.map { Text($0) }
        self.icon = icon
    }

    /// Text that is already localized, shown as it is.
    init(verbatim text: String, icon: String = "info.circle.fill") {
        self.text = Text(verbatim: text)
        self.lines = []
        self.icon = icon
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundColor(Theme.blue)
            VStack(alignment: .leading, spacing: 4) {
                text.foregroundColor(Theme.text1)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in line.foregroundColor(Theme.text1) }
            }.font(.system(size: 13))
            Spacer()
        }
        .padding(14).background(RoundedRectangle(cornerRadius: 10).fill(Theme.blue.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.blue.opacity(0.45)))
    }
}

/// "Details" disclosure that keeps technical wording out of the primary text.
struct DetailsBox<Content: View>: View {
    @Binding var open: Bool
    @ViewBuilder var content: Content

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            content.font(.system(size: 12)).foregroundColor(Theme.text2)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
        } label: {
            Text("Details").font(.system(size: 12)).foregroundColor(Theme.text2)
        }
    }
}

/// Scrolling monospaced log shown under "Show details".
struct LogView: View {
    /// The `id` a `ScreenScaffold` reveals when the log opens.
    static let id = "log"

    var text: String

    var body: some View {
        ScrollView {
            Text(verbatim: text.isEmpty ? " " : text).font(.system(size: 11, design: .monospaced))
                .foregroundColor(Theme.text2)
                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(10)
        }
        .frame(height: 90).background(RoundedRectangle(cornerRadius: 8).fill(Theme.bgSurface)).id(Self.id)
    }
}

/// One segment per step. The running step pulses (its length is unknown); nothing pretends to know the time left.
struct SegmentBar: View {
    var total: Int
    var done: Int
    var running: Bool
    var failed = false
    var animate: Bool
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(total, 1), id: \.self) { index in
                RoundedRectangle(cornerRadius: 3)
                    .fill(color(forSegment: index))
                    .frame(height: 10)
            }
        }
        .onAppear {
            if animate { withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true } }
        }
        .accessibilityElement().accessibilityLabel(Text("Progress"))
        .accessibilityValue(Text(verbatim: L("Step %lld of %lld", min(done + 1, max(total, 1)), max(total, 1))))
    }

    private func color(forSegment index: Int) -> Color {
        if index < done { return Theme.blue }
        if index == done && failed { return Theme.danger }
        if index == done && running { return Theme.blue.opacity(pulse ? 0.9 : 0.35) }
        return Theme.bgRaised
    }
}

/// A yes/no dialog. The confirm button is the default action unless `destructive`, which makes it red and not default.
struct ConfirmDialog: View {
    var title: LocalizedStringKey
    var message: LocalizedStringKey
    var confirm: LocalizedStringKey
    var cancel: LocalizedStringKey = "Cancel"
    var destructive = false
    var onConfirm: () -> Void
    var onCancel: () -> Void

    var body: some View {
        Modal(width: 460) {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.system(size: 18, weight: .bold)).foregroundColor(Theme.text1)
                Text(message).font(.system(size: 13)).foregroundColor(Theme.text2)
                HStack {
                    Spacer()
                    Button(cancel, action: onCancel).buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    if destructive {
                        Button(confirm, action: onConfirm).buttonStyle(FilledButton(color: Theme.danger))
                    } else {
                        Button(confirm, action: onConfirm).buttonStyle(FilledButton())
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
    }
}
