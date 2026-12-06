import SwiftUI

/// Hidden debug helper: `--icon <png>` renders the app icon at 1024 px.
enum IconWriter {
    private static let side: CGFloat = 1024

    @MainActor static func write(to path: String) {
        let renderer = ImageRenderer(content: AppIconView(padded: true).frame(width: side, height: side))
        renderer.scale = 1
        if let image = renderer.nsImage, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }
}
