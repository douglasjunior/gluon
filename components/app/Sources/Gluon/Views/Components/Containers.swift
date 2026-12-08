import SwiftUI
import GluonCore

struct Footer<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack { leading; Spacer(); trailing }.padding(.bottom, 24)
    }
}

/// Dimmed modal container used for dialogs and sheets.
struct Modal<Content: View>: View {
    var width: CGFloat = 520
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            content.padding(24).frame(width: width)
                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.bgSurface))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.borderSubtle))
        }
    }
}

struct Banner: View {
    var text: LocalizedStringKey
    var lines: [LocalizedStringKey] = []
    var icon = "info.circle.fill"

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundColor(Theme.blue)
            VStack(alignment: .leading, spacing: 4) {
                Text(text).foregroundColor(Theme.text1)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in Text(line).foregroundColor(Theme.text1) }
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
    var text: String

    var body: some View {
        ScrollView {
            Text(verbatim: text.isEmpty ? " " : text).font(.system(size: 11, design: .monospaced))
                .foregroundColor(Theme.text2)
                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(10)
        }
        .frame(height: 90).background(RoundedRectangle(cornerRadius: 8).fill(Theme.bgSurface))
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
