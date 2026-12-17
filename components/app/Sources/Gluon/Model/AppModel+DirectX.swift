import Foundation
import GluonCore

extension AppModel {
    func importGptk(_ url: URL) {
        gptkImport.busy = true
        gptkImport.error = nil
        Task {
            do {
                try await GptkImporter(paths: paths).importDMG(url, onLine: logSink())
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
        goToNextSetupStep(after: .directx)
    }
}
