import SwiftUI

/// Visible keyboard focus ring shared by the custom button styles.
struct FocusRing: ViewModifier {
    var radius: CGFloat
    @Environment(\.isFocused) private var focused

    func body(content: Content) -> some View {
        content.overlay(
            RoundedRectangle(cornerRadius: radius + 3)
                .stroke(T.focus, lineWidth: 2)
                .padding(-3)
                .opacity(focused ? 1 : 0))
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
            .frame(width: 32, height: 32)
            .background(Circle().fill(configuration.isPressed ? T.bgRaised : T.bgSurface))
            .modifier(FocusRing(radius: 16))
    }
}
