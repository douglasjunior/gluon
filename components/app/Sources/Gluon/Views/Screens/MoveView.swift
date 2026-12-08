import SwiftUI

/// Shown instead of the wizard while the app runs from the disk image.
struct MoveView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            AppIconView().frame(width: 96, height: 96)
            Text("Move Gluon to Applications").font(.system(size: 28, weight: .bold)).foregroundColor(Theme.text1)
            Text("""
            Gluon is running from the downloaded disk image. Move it to your Applications folder first, \
            so it keeps working after you close the disk image.
            """)
                .font(.system(size: 14)).foregroundColor(Theme.text2).multilineTextAlignment(.center)
            Button { model.moveToApplications() } label: {
                Label("Move to Applications", systemImage: "folder.badge.plus")
            }.buttonStyle(FilledButton(height: 44)).keyboardShortcut(.defaultAction)
            if model.moveFailed {
                Text("""
                Gluon could not move itself. Drag the Gluon icon into your Applications folder, \
                then open it from there.
                """)
                    .font(.system(size: 12)).foregroundColor(Theme.danger).multilineTextAlignment(.center)
            }
            Spacer()
        }.padding(.horizontal, 80)
    }
}
