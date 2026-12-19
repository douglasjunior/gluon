import SwiftUI
import UniformTypeIdentifiers
import GluonCore

struct DirectXView: View {
    @EnvironmentObject var model: AppModel
    @State private var targeted = false

    var body: some View {
        ScreenScaffold(spacing: 16) {
            ScreenTitle(
                title: "Add DirectX 12 support",
                subtitle: """
                Many recent games use DirectX 12. Gluon runs them with Apple's free Game Porting Toolkit. \
                Gluon can't include it, but getting it takes a few minutes.
                """
            )
            if let note = model.directXVariant.directXNote { Banner(text: "\(note)") }
            HStack(alignment: .top, spacing: 16) {
                downloadCard
                importCard
            }.fixedSize(horizontal: false, vertical: true)
        } footer: {
            Footer {
                Button("Do this later") { model.presented = .postpone }.buttonStyle(TextAction())
            } trailing: {
                HStack {
                    Button("Back") { model.goToPreviousSetupStep(before: .directx) }
                        .buttonStyle(OutlineButton()).keyboardShortcut(.cancelAction)
                    Button("Continue") { model.goToNextSetupStep(after: .directx) }.buttonStyle(FilledButton())
                        .disabled(!model.gptkImported).keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    // MARK: Step 1: download

    private var downloadCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                numbered(1, "Download it from Apple")
                VStack(alignment: .leading, spacing: 4) {
                    Text("1. Sign in with your Apple ID (the same one you use on this Mac)")
                    Text("2. Download Game Porting Toolkit (a .dmg file)")
                    Text("3. Come back here.")
                }.font(.system(size: 13)).foregroundColor(Theme.text2)
                Button { NSWorkspace.shared.open(GptkImporter.applePage) } label: {
                    Label("Open Apple's download page", systemImage: "safari")
                }.buttonStyle(FilledButton())
                DetailsBox(open: $model.showDirectXDetails) {
                    Text("""
                    The toolkit is Apple's translation layer for DirectX 12. \
                    It stays on this Mac only and is never uploaded.
                    """)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Step 2: add it to Gluon

    private var importCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                numbered(2, "Add it to Gluon")
                if model.gptkImported && model.gptkImport.error == nil { ready } else { dropZone }
                if !model.gptkImported, !model.gptkImport.busy, let found = model.gptkImport.found {
                    foundInDownloads(found)
                }
                if let error = model.gptkImport.error {
                    Label { Text(verbatim: error) } icon: { Image(systemName: "xmark.octagon.fill") }
                        .font(.system(size: 12)).foregroundColor(Theme.danger)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func foundInDownloads(_ file: URL) -> some View {
        HStack {
            Text(verbatim: L("Found %@ in Downloads.", file.lastPathComponent))
                .font(.system(size: 11)).foregroundColor(Theme.text2)
                .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Add it") { model.importGptk(file) }.buttonStyle(FilledButton(height: 24))
        }
    }

    private func numbered(_ number: Int, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            Text("\(number)").font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                .frame(width: 22, height: 22).background(Circle().fill(Theme.blue))
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text1)
        }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                StatusIcon(kind: .ok)
                VStack(alignment: .leading) {
                    Text("DirectX 12 ready").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text1)
                    Text(verbatim: model.gptkImport.source.map { L("Game Porting Toolkit added. Source: %@.", $0) }
                        ?? L("Game Porting Toolkit added."))
                        .font(.system(size: 12)).foregroundColor(Theme.text2)
                }
            }
            Button("Replace") { model.gptkImported = false }.buttonStyle(TextAction())
        }
    }

    private var dropZone: some View {
        VStack(spacing: 8) {
            if model.gptkImport.busy {
                ProgressView().controlSize(.small)
                Text("Adding the toolkit…").font(.system(size: 13)).foregroundColor(Theme.text2)
            } else {
                Image(systemName: "arrow.down.doc").font(.system(size: 20)).foregroundColor(Theme.text2)
                Text("Drop the .dmg file here, or click to choose it.").font(.system(size: 13))
                    .foregroundColor(Theme.text2).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 100)
        .background(RoundedRectangle(cornerRadius: 10).fill(targeted ? Theme.bgRaised : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(targeted ? Theme.blue : Theme.borderSubtle, style: StrokeStyle(lineWidth: 2, dash: [6, 4])))
        .contentShape(Rectangle())
        .onTapGesture { choose() }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            providers.first?.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    DispatchQueue.main.async { model.importGptk(url) }
                }
            }
            return true
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Drop zone for the Game Porting Toolkit disk image. Press Choose to pick one."))
        .accessibilityAddTraits(.isButton)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.diskImage]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { model.importGptk(url) }
    }
}
