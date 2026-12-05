import Foundation
import XCTest
@testable import GluonKit

func makeTemp() -> String {
    let p = NSTemporaryDirectory() + "gluonkit-\(UUID().uuidString)"
    try! FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true)
    return FS.realpath(p)
}

func write(_ path: String, _ text: String = "", mtime: Date? = nil) {
    try! FileManager.default.createDirectory(atPath: FS.dirname(path), withIntermediateDirectories: true)
    try! text.write(toFile: path, atomically: false, encoding: .utf8)
    if let m = mtime { try! FileManager.default.setAttributes([.modificationDate: m], ofItemAtPath: path) }
}
func mkdir(_ path: String) { try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
func link(_ target: String, _ path: String) {
    mkdir(FS.dirname(path))
    try! FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
}

/// A context rooted in `tmp` with a GPTK folder, so D3DMetal is available unless a test removes it.
func makeContext(_ tmp: String, _ env: [String: String] = [:], variant: String = "cx") -> Context {
    let root = FS.join(tmp, "rt")
    mkdir(FS.join(root, "lib", "gptk", "wine"))
    return Context(root: root, env: env.merging(["HOME": FS.join(tmp, "home")]) { a, _ in a },
                   variant: variant, login: "tester")
}

/// Deterministic listing of a tree: relative path, kind, link target or content. Backup timestamps are normalised.
func snapshot(_ root: String) -> [String] {
    var out: [String] = []
    func walk(_ dir: String) {
        for name in (try! FS.listdir(dir)).sorted() {
            let p = FS.join(dir, name)
            let rel = FS.relpath(p, start: root)
            if FS.isLink(p) { out.append("l \(rel) -> \(FS.readlink(p)!)") }
            else if FS.isDir(p) { out.append("d \(rel)"); walk(p) }
            else { out.append("f \(rel) = \(String(decoding: FS.readBytes(p) ?? [], as: UTF8.self))") }
        }
    }
    walk(root)
    let re = try! NSRegularExpression(pattern: "\\d{8}-\\d{6}")
    return out.map { re.stringByReplacingMatches(in: $0, range: NSRange($0.startIndex..., in: $0), withTemplate: "STAMP") }
}
