import Foundation
import GluonCore

extension AppModel {
    /// Shown when the app bundle has no runtime to operate on.
    static var missingRuntimeMessage: String {
        L("Gluon's own files are missing. Download Gluon again and replace this copy.")
    }

    func importGptk(_ url: URL) {
        guard let runtime else {
            gptkImport.error = Self.missingRuntimeMessage
            return
        }
        gptkImport.busy = true
        gptkImport.error = nil
        Task {
            do {
                try await GptkImporter(runtime: runtime, paths: paths).importDMG(url, onLine: logSink())
                gptkImported = true
                gptkImport.source = url.lastPathComponent
                state.gptkPostponed = false
                saveState()
            } catch GptkError.notDiskImage {
                gptkImport.error = L(
                    "That file is not the Game Porting Toolkit. Download it again from Apple's page, then drop it here."
                )
            } catch GptkError.notSignedByApple(let name) {
                add("GPTK: \(name) is not signed by Apple")
                gptkImport.error = L(
                    "That file does not contain Apple's original toolkit, so Gluon did not import it. "
                        + "Download it again from Apple's page."
                )
            } catch {
                add("\(error)")
                gptkImport.error = L("Gluon could not open that file. Download it again from Apple and try once more.")
            }
            gptkImport.busy = false
        }
    }

    func postponeGptk() {
        state.gptkPostponed = true
        saveState()
        presented = nil
        go(.connect)
    }
}
