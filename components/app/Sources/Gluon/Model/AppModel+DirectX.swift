import Foundation
import GluonCore

extension AppModel {
    /// Shown when the app bundle has no runtime to operate on.
    static var missingRuntimeMessage: String {
        L("Gluon's own files are missing. Download Gluon again and replace this copy.")
    }

    func importGptk(_ url: URL) {
        guard let runtime else {
            gptkError = Self.missingRuntimeMessage
            return
        }
        gptkBusy = true
        gptkError = nil
        Task {
            do {
                try await GptkImporter(runtime: runtime, paths: paths).importDMG(url, onLine: logSink())
                gptkImported = true
                gptkSource = url.lastPathComponent
                state.gptkPostponed = false
                try? state.save(paths)
            } catch GptkError.notDiskImage {
                gptkError = L(
                    "That file is not the Game Porting Toolkit. Download it again from Apple's page, then drop it here."
                )
            } catch GptkError.notSignedByApple(let name) {
                add("GPTK: \(name) is not signed by Apple")
                gptkError = L(
                    "That file does not contain Apple's original toolkit, so Gluon did not import it. "
                        + "Download it again from Apple's page."
                )
            } catch {
                add("\(error)")
                gptkError = L("Gluon could not open that file. Download it again from Apple and try once more.")
            }
            gptkBusy = false
        }
    }

    func postponeGptk() {
        state.gptkPostponed = true
        try? state.save(paths)
        showPostpone = false
        go(.connect)
    }
}
