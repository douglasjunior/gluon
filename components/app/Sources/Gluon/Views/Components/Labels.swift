import SwiftUI

struct Badge: View {
    var label: Text
    var icon: String?
    var color: Color = Theme.bgRaised

    init(text: LocalizedStringKey, icon: String? = nil, color: Color = Theme.bgRaised) {
        self.init(label: Text(text), icon: icon, color: color)
    }

    /// For text already localized with `L()`.
    init(verbatim: String, icon: String? = nil, color: Color = Theme.bgRaised) {
        self.init(label: Text(verbatim: verbatim), icon: icon, color: color)
    }

    private init(label: Text, icon: String?, color: Color) {
        self.label = label
        self.icon = icon
        self.color = color
    }

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon) }
            label
        }
        .font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.text1)
        .padding(.vertical, 2).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 6).fill(color))
    }
}

struct SectionLabel: View {
    var text: LocalizedStringKey

    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).tracking(0.8).textCase(.uppercase)
            .foregroundColor(Theme.text2)
    }
}

struct ScreenTitle: View {
    var title: LocalizedStringKey
    var subtitle: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 26, weight: .bold)).foregroundColor(Theme.text1)
                .accessibilityAddTraits(.isHeader)
            if let subtitle { Text(subtitle).font(.system(size: 13)).foregroundColor(Theme.text2) }
        }
    }
}

/// A warning line: triangle icon plus text, in the warning colour.
struct WarningLabel: View {
    var text: Text
    var body: some View {
        Label { text } icon: { Image(systemName: "exclamationmark.triangle.fill") }
            .font(.system(size: 12)).foregroundColor(Theme.warn)
    }
}
