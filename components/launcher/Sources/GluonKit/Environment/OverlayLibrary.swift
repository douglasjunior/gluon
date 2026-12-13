/// The file names of Gluon's overlay libraries in the runtime's lib directory.
enum OverlayLibrary {
    /// Applies Valve's overlay on Metal 3 and Metal 4 (`components/overlay-shim`).
    static let shim = "libgluon_overlay_shim.dylib"
    /// Makes Valve's overlay cheap on OpenGL games (`components/overlay-glfix`).
    static let glFix = "libgluon_overlay_glfix.dylib"
    /// Loads the others into the game's process (`components/overlay-loader`).
    static let loader = "libgluon_overlay_loader.dylib"
}
