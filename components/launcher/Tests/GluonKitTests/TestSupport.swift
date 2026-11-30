import Foundation
import XCTest
@testable import GluonKit

let repoRoot: String = {
    // .../components/launcher/Tests/GluonKitTests/TestSupport.swift -> repo root
    var u = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { u.deleteLastPathComponent() }
    return u.path
}()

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

func which(_ tool: String) -> String? {
    for d in ["/usr/bin", "/opt/homebrew/bin", "/usr/local/bin"] where FileManager.default.isExecutableFile(atPath: d + "/" + tool) { return d + "/" + tool }
    return nil
}

func runProcess(_ exe: String, _ args: [String], env: [String: String]? = nil) -> (Int32, String, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    if let e = env { p.environment = e }
    let o = Pipe(), e = Pipe()
    p.standardOutput = o; p.standardError = e
    try! p.run()
    let od = o.fileHandleForReading.readDataToEndOfFile(), ed = e.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: od, as: UTF8.self), String(decoding: ed, as: UTF8.self))
}
