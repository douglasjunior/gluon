import Foundation
import XCTest
@testable import GluonKit

/// The macOS every test runs on unless it names another: new enough for every variant, so no test depends on the Mac
/// that runs it.
let testMacOS = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)

/// An `Ops` with a fixed macOS; the tests never read the host's.
func testOps(dryRun: Bool = false, macOS: OperatingSystemVersion = testMacOS, stderr: @escaping (String) -> Void,
             log: FileHandle? = nil,
             runner: @escaping Ops.CommandRunner = { Spawn.run($0, env: $1, quiet: $2) }) -> Ops {
    Ops(dryRun: dryRun, macOS: macOS, stderr: stderr, log: log, runner: runner)
}

func makeTemp() -> String {
    let p = NSTemporaryDirectory() + "gluonkit-\(UUID().uuidString)"
    try! FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true)
    return FileSystem.realpath(p)
}

func write(_ path: String, _ text: String = "", mtime: Date? = nil) {
    try! FileManager.default.createDirectory(atPath: FileSystem.dirname(path), withIntermediateDirectories: true)
    try! text.write(toFile: path, atomically: false, encoding: .utf8)
    if let m = mtime { try! FileManager.default.setAttributes([.modificationDate: m], ofItemAtPath: path) }
}
func mkdir(_ path: String) { try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
func link(_ target: String, _ path: String) {
    mkdir(FileSystem.dirname(path))
    try! FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
}

/// A context rooted in `tmp` with a GPTK folder, so D3DMetal is available unless a test removes it. The variant is
/// given as GLUON_VARIANT would give it.
func makeContext(_ tmp: String, _ env: [String: String] = [:], variant: WineVariant = .cx) -> Context {
    let root = FileSystem.join(tmp, "rt")
    let gptk = FileSystem.join(tmp, "gptk")
    mkdir(FileSystem.join(gptk, "wine"))
    return Context(root: root,
                   env: env.merging(["HOME": FileSystem.join(tmp, "home"), EnvKey.gptkDir: gptk]) { a, _ in a },
                   variant: variant, variantSource: .variable, login: "tester")
}

/// Deterministic listing of a tree: relative path, kind, link target or content. Backup timestamps are normalised.
func snapshot(_ root: String) -> [String] {
    var out: [String] = []
    func walk(_ dir: String) {
        for name in (try! FileSystem.directoryEntries(dir)).sorted() {
            let p = FileSystem.join(dir, name)
            let rel = FileSystem.relativePath(p, from: root)
            if FileSystem.isLink(p) { out.append("l \(rel) -> \(FileSystem.readlink(p)!)") }
            else if FileSystem.isDir(p) { out.append("d \(rel)"); walk(p) }
            else { out.append("f \(rel) = \(String(decoding: FileSystem.readBytes(p) ?? [], as: UTF8.self))") }
        }
    }
    walk(root)
    let re = try! NSRegularExpression(pattern: "\\d{8}-\\d{6}")
    return out.map { re.stringByReplacingMatches(in: $0, range: NSRange($0.startIndex..., in: $0), withTemplate: "STAMP") }
}
