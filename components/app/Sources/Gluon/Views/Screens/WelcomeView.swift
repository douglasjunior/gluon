import SwiftUI

struct WelcomeView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            AppIconView().frame(width: 96, height: 96)
            Text("Play your Windows games on your Mac").font(.system(size: 32, weight: .bold))
                .foregroundColor(Theme.text1)
                .multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            Text("Steam games run through Gluon. Setup takes a couple of minutes.")
                .font(.system(size: 14)).foregroundColor(Theme.text2).multilineTextAlignment(.center)
            Button { model.go(.variant) } label: { Label("Set up", systemImage: "arrow.down.circle") }
                .buttonStyle(FilledButton(height: 44)).keyboardShortcut(.defaultAction).padding(.top, 10)
            VStack(spacing: 4) {
                Text("Needs Steam, an internet connection and a few GB of free space")
                Text("Nothing changes in Steam until you choose.")
            }.font(.system(size: 11)).foregroundColor(Theme.text3).padding(.top, 8)
            Spacer()
        }.padding(.horizontal, 60)
    }
}
