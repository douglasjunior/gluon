import SwiftUI

/// Discreet author credit with a link that invites people to star the project on GitHub.
struct CreditFooter: View {
    @State private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            Text("Made by Douglas Nassif Roma Junior")
            Text(verbatim: "·")
            Button { NSWorkspace.shared.open(AppLinks.repository) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "star").font(.system(size: 10))
                    Text("Star Gluon on GitHub").underline(hover)
                }.foregroundColor(hover ? Theme.text1 : Theme.text2)
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help(Text(verbatim: AppLinks.repository.absoluteString))
            .accessibilityHint(Text(verbatim: AppLinks.repository.absoluteString))
        }
        .font(.system(size: 11)).foregroundColor(Theme.text3)
        .frame(maxWidth: .infinity).padding(.bottom, 12).padding(.top, 2)
    }
}

/// Small text link that opens a URL in the browser; brightens and underlines on hover (same style as the credit
/// footer).
struct LinkText: View {
    let url: URL
    var icon: String?
    let title: LocalizedStringKey?
    var verbatim: String?
    @State private var hover = false

    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon).font(.system(size: 10)) }
                if let verbatim {
                    Text(verbatim: verbatim).underline(hover)
                } else if let title {
                    Text(title).underline(hover)
                }
            }.foregroundColor(hover ? Theme.text1 : Theme.text2)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(Text(verbatim: url.absoluteString))
        .accessibilityHint(Text(verbatim: url.absoluteString))
    }
}
