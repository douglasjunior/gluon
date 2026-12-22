import Foundation
import XCTest
@testable import GluonKit

/// The macOS every test runs on unless it names another: new enough for every variant, so no test depends on the Mac
/// that runs it.
let testMacOS = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)

/// The commands `testOps` was asked to run, in order. Shared by every test that does not pass its own runner.
final class CommandRecorder {
    private(set) var commands: [[String]] = []
    func record(_ cmd: [String]) { commands.append(cmd) }
}

/// An `Ops` with a fixed macOS; the tests never read the host's. Commands go to `recorder` and report success instead
/// of running, so no test starts Wine or opens Gluon.app; a test that needs another answer passes its own runner.
func testOps(dryRun: Bool = false, macOS: OperatingSystemVersion = testMacOS, stderr: @escaping (String) -> Void,
             log: FileHandle? = nil, recorder: CommandRecorder = CommandRecorder(),
             runner: Ops.CommandRunner? = nil) -> Ops {
    Ops(dryRun: dryRun, macOS: macOS, stderr: stderr, log: log, runner: runner ?? { cmd, _, _ in
        recorder.record(cmd)
        return 0
    })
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
/// What `body` writes to the process's standard output, where the launcher prints its dry run.
func capturingStdout(_ body: () -> Void) -> String {
    let file = NSTemporaryDirectory() + "gluonkit-stdout-\(UUID().uuidString)"
    FileManager.default.createFile(atPath: file, contents: nil)
    defer { try? FileManager.default.removeItem(atPath: file) }
    let handle = FileHandle(forWritingAtPath: file)!
    fflush(stdout)
    let saved = dup(STDOUT_FILENO)
    dup2(handle.fileDescriptor, STDOUT_FILENO)
    body()
    fflush(stdout)
    dup2(saved, STDOUT_FILENO)
    close(saved)
    return String(decoding: FileSystem.readBytes(file) ?? [], as: UTF8.self)
}

/// A shell line that writes to `result` whether `runtime` can be locked for an update: 0 when nothing holds it, 75
/// (`lockf`'s "temporary failure") while a run does. `lockf` takes the same flock(2) lock as `RuntimeLock`.
func probeRuntimeLock(_ runtime: String, into result: String) -> String {
    let lock = FileSystem.join(runtime, RuntimeLock.fileName)
    return "/usr/bin/lockf -s -t 0 -k \"\(lock)\" /usr/bin/true; echo $? > \"\(result)\"\n"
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
