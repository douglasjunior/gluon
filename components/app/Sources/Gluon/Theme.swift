import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// Colour tokens from docs/design/app-ui.md §1.2.
enum T {
    static let bgWindow = Color(hex: 0x16181D)
    static let bgSurface = Color(hex: 0x1F2128)
    static let bgRaised = Color(hex: 0x272A33)
    static let borderSubtle = Color(hex: 0x2C2F38)
    static let blue = Color(hex: 0x4169E1)
    static let green = Color(hex: 0x5BB98C)
    static let warn = Color(hex: 0xE0A526)
    static let danger = Color(hex: 0xE5484D)
    static let text1 = Color(hex: 0xF2F3F5)
    static let text2 = Color(hex: 0x9AA0AE)
    static let text3 = Color(hex: 0x8A90A0)
    static let focus = Color(hex: 0x7C9BFF)
}

struct Card<Content: View>: View {
    var selected = false
    var fill: Color = T.bgSurface
    @ViewBuilder var content: Content
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        content
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? T.bgRaised : fill))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(selected ? T.blue : (contrast == .increased ? T.text2 : T.borderSubtle), lineWidth: selected || contrast == .increased ? 2 : 1))
    }
}

/// Visible keyboard focus ring shared by the custom button styles.
struct FocusRing: ViewModifier {
    var radius: CGFloat
    @Environment(\.isFocused) private var focused
    func body(content: Content) -> some View {
        content.overlay(RoundedRectangle(cornerRadius: radius + 3).stroke(T.focus, lineWidth: 2).padding(-3).opacity(focused ? 1 : 0))
    }
}

struct FilledButton: ButtonStyle {
    var color: Color = T.blue
    var label: Color = .white
    var height: CGFloat = 36
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(label)
            .padding(.horizontal, 18).frame(height: height)
            .background(RoundedRectangle(cornerRadius: 9).fill(color.opacity(configuration.isPressed ? 0.8 : 1)))
            .modifier(FocusRing(radius: 9))
            .opacity(enabled ? 1 : 0.4)
    }
}
struct OutlineButton: ButtonStyle {
    var tint: Color = T.text1
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold)).foregroundColor(tint)
            .padding(.horizontal, 16).frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 9).fill(configuration.isPressed ? T.bgRaised : T.bgSurface))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(T.borderSubtle, lineWidth: 1))
            .modifier(FocusRing(radius: 9))
            .opacity(enabled ? 1 : 0.4)
    }
}
struct TextAction: ButtonStyle {
    var size: CGFloat = 13
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: size)).foregroundColor(T.text2)
            .underline(hover).onHover { hover = $0 }
            .modifier(FocusRing(radius: 4)).opacity(enabled ? 1 : 0.4)
    }
}
struct RoundIcon: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold)).foregroundColor(T.text1)
            .frame(width: 32, height: 32).background(Circle().fill(configuration.isPressed ? T.bgRaised : T.bgSurface))
            .modifier(FocusRing(radius: 16))
    }
}

struct Badge: View {
    var text: LocalizedStringKey
    var icon: String?
    var color: Color = T.bgRaised
    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon) }
            Text(text)
        }
        .font(.system(size: 11, weight: .semibold)).foregroundColor(T.text1)
        .padding(.vertical, 2).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 6).fill(color))
    }
}

struct SectionLabel: View {
    var text: LocalizedStringKey
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).tracking(0.8).textCase(.uppercase).foregroundColor(T.text2)
    }
}

struct ScreenTitle: View {
    var title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 26, weight: .bold)).foregroundColor(T.text1).accessibilityAddTraits(.isHeader)
            if let subtitle { Text(subtitle).font(.system(size: 13)).foregroundColor(T.text2) }
        }
    }
}

enum StatusKind { case ok, wait, running, warn, error }
struct StatusIcon: View {
    var kind: StatusKind
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        Group {
            switch kind {
            case .ok: Image(systemName: "checkmark.circle.fill").foregroundColor(T.green)
            case .wait: Image(systemName: "circle").foregroundColor(T.text3)
            case .warn: Image(systemName: "exclamationmark.triangle.fill").foregroundColor(T.warn)
            case .error: Image(systemName: "xmark.octagon.fill").foregroundColor(T.danger)
            case .running:
                if reduce { Image(systemName: "ellipsis.circle").foregroundColor(T.text2) }
                else { ProgressView().controlSize(.small).scaleEffect(0.8) }
            }
        }
        .font(.system(size: 18)).frame(width: 22, height: 22)
    }
}

struct TaskRowView: View {
    var kind: StatusKind
    var title: String
    var detail: String
    var trailing: String?
    var action: (() -> Void)?
    var actionTitle: LocalizedStringKey?
    var busy = false
    var body: some View {
        HStack(spacing: 12) {
            StatusIcon(kind: kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(T.text1)
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 13)).foregroundColor(kind == .error ? T.danger : T.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let action, let actionTitle {
                if busy { ProgressView().controlSize(.small) }
                Button(actionTitle, action: action).buttonStyle(FilledButton(height: 28)).disabled(busy)
            }
            if let trailing { Text(trailing).font(.system(size: 13).monospacedDigit()).foregroundColor(T.text2) }
        }
        .padding(.vertical, 10).padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }
}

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
                .background(RoundedRectangle(cornerRadius: 14).fill(T.bgSurface))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(T.borderSubtle))
        }
    }
}

struct Banner: View {
    var text: LocalizedStringKey
    var lines: [LocalizedStringKey] = []
    var icon = "info.circle.fill"
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundColor(T.blue)
            VStack(alignment: .leading, spacing: 4) {
                Text(text).foregroundColor(T.text1)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in Text(l).foregroundColor(T.text1) }
            }.font(.system(size: 13))
            Spacer()
        }
        .padding(14).background(RoundedRectangle(cornerRadius: 10).fill(T.blue.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(T.blue.opacity(0.45)))
    }
}

/// "Details" disclosure that keeps technical wording out of the primary text.
struct DetailsBox<Content: View>: View {
    @Binding var open: Bool
    @ViewBuilder var content: Content
    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            content.font(.system(size: 12)).foregroundColor(T.text2).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
        } label: { Text("Details").font(.system(size: 12)).foregroundColor(T.text2) }
    }
}
