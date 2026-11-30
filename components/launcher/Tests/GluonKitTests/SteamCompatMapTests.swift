import XCTest
@testable import GluonKit

final class SteamCompatMapTests: XCTestCase {
    var tmp = ""
    override func setUp() { tmp = makeTemp() }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    static let base = """
    "InstallConfigStore"
    {
    \t"Software"
    \t{
    \t\t"Valve"
    \t\t{
    \t\t\t"Steam"
    \t\t\t{
    \t\t\t\t"AutoUpdateWindowStart"\t\t"-1"
    \t\t\t\t"CompatToolMapping"
    \t\t\t\t{
    \t\t\t\t\t"292030"
    \t\t\t\t\t{
    \t\t\t\t\t\t"name"\t\t"gluon"
    \t\t\t\t\t\t"config"\t\t""
    \t\t\t\t\t\t"priority"\t\t"250"
    \t\t\t\t\t}
    \t\t\t\t\t"990080"
    \t\t\t\t\t{
    \t\t\t\t\t\t"name"\t\t"gluon-wine11"
    \t\t\t\t\t\t"config"\t\t""
    \t\t\t\t\t\t"priority"\t\t"250"
    \t\t\t\t\t}
    \t\t\t\t\t"845070"
    \t\t\t\t\t{
    \t\t\t\t\t\t"name"\t\t"proton_9"
    \t\t\t\t\t\t"config"\t\t""
    \t\t\t\t\t\t"priority"\t\t"250"
    \t\t\t\t\t}
    \t\t\t\t}
    \t\t\t\t"Other"\t\t"x"
    \t\t\t}
    \t\t}
    \t}
    }

    """
    static let withZero = base.replacingOccurrences(of: "\t\t\t\t\t\"292030\"", with: "\t\t\t\t\t\"0\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"old\"\n\t\t\t\t\t\t\"config\"\t\t\"\"\n\t\t\t\t\t\t\"priority\"\t\t\"75\"\n\t\t\t\t\t}\n\t\t\t\t\t\"292030\"")
    static let crlf = base.replacingOccurrences(of: "\n", with: "\r\n")
    static let noBlock = "\"InstallConfigStore\"\n{\n}\n"
    static let noTrailingNewline = String(base.dropLast())

    struct Args { var renames: [String: String] = [:]; var setDefault: String? }
    static let argSets: [Args] = [
        Args(renames: ["gluon": "gluon_proton", "gluon-wine11": "gluon_proton_wine11"], setDefault: "gluon_proton"),
        Args(renames: ["gluon": "gluon_proton"], setDefault: nil),
        Args(renames: [:], setDefault: "gluon_proton"),
        Args(renames: ["nomatch": "x"], setDefault: nil),
        Args(renames: [:], setDefault: nil),
    ]

    func testEditNewDefaultBlock() throws {
        let r = try SteamCompatMap.edit(text: Self.base, renames: [:], setDefault: "gluon_proton", config: "c")
        XCTAssertEqual(r.changes, ["app 0: (new) -> gluon_proton priority 75"])
        XCTAssertTrue(r.text.contains("\t\t\t\t\t\"0\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"gluon_proton\"\n\t\t\t\t\t\t\"config\"\t\t\"\"\n\t\t\t\t\t\t\"priority\"\t\t\"75\"\n\t\t\t\t\t}\n"))
    }

    func testRefusesWhileSteamRuns() {
        write(FS.join(tmp, "config.vdf"), Self.base)
        let o = SteamCompatMap.Options(config: FS.join(tmp, "config.vdf"), backupDir: FS.join(tmp, "bak"), setDefault: "x")
        XCTAssertThrowsError(try SteamCompatMap.run(o, steamRunning: true))
        XCTAssertEqual(String(decoding: FS.readBytes(FS.join(tmp, "config.vdf"))!, as: UTF8.self), Self.base)
        XCTAssertFalse(FS.exists(FS.join(tmp, "bak")))
    }

    func testBackupIsMadeFirstAndOnlyChangedLinesDiffer() throws {
        let cfg = FS.join(tmp, "config.vdf")
        write(cfg, Self.base)
        let r = try SteamCompatMap.run(.init(config: cfg, backupDir: FS.join(tmp, "bak"), renames: ["gluon": "g2"]), steamRunning: false, stamp: "S")
        XCTAssertEqual(r.changes, ["app 292030: gluon -> g2"])
        XCTAssertEqual(String(decoding: FS.readBytes(r.backup!)!, as: UTF8.self), Self.base)
        let a = Self.base.components(separatedBy: "\n"), b = String(decoding: FS.readBytes(cfg)!, as: UTF8.self).components(separatedBy: "\n")
        XCTAssertEqual(a.count, b.count)
        XCTAssertEqual(zip(a, b).filter { $0 != $1 }.count, 1)
    }

    func testNothingToChangeDoesNotTouchAnything() throws {
        let cfg = FS.join(tmp, "config.vdf")
        write(cfg, Self.base)
        let r = try SteamCompatMap.run(.init(config: cfg, backupDir: FS.join(tmp, "bak")), steamRunning: false)
        XCTAssertTrue(r.changes.isEmpty)
        XCTAssertFalse(FS.exists(FS.join(tmp, "bak")))
    }

    /// Byte-for-byte parity with scripts/steam-compat-map.py (run with a fake pgrep so a running Steam cannot interfere).
    func testMatchesPythonByteForByte() throws {
        guard let py = which("python3") else { throw XCTSkip("python3 not available") }
        let script = FS.join(repoRoot, "scripts", "steam-compat-map.py")
        try XCTSkipUnless(FS.isFile(script), "steam-compat-map.py not found")
        let bin = FS.join(tmp, "fakebin")
        write(FS.join(bin, "pgrep"), "#!/bin/sh\nexit 1\n")
        _ = Darwin.chmod(FS.join(bin, "pgrep"), 0o755)
        let inputs = [("base", Self.base), ("withZero", Self.withZero), ("crlf", Self.crlf), ("noTrailingNewline", Self.noTrailingNewline)]
        for (name, text) in inputs {
            for (i, a) in Self.argSets.enumerated() {
                let sw = FS.join(tmp, "\(name)-\(i)-sw.vdf"), pyf = FS.join(tmp, "\(name)-\(i)-py.vdf")
                write(sw, text); write(pyf, text)
                var args = ["-I", "-B", script, "--config", pyf, "--backup-dir", FS.join(tmp, "bak-py-\(name)-\(i)")]
                for (k, v) in a.renames.sorted(by: { $0.key < $1.key }) { args += ["--rename", "\(k)=\(v)"] }
                if let d = a.setDefault { args += ["--set-default", d] }
                let (rc, out, err) = runProcess(py, args, env: ["PATH": bin + ":/usr/bin"])
                XCTAssertEqual(rc, 0, err)
                let r = try SteamCompatMap.run(.init(config: sw, backupDir: FS.join(tmp, "bak-sw-\(name)-\(i)"), renames: a.renames, setDefault: a.setDefault), steamRunning: false)
                XCTAssertEqual(FS.readBytes(sw), FS.readBytes(pyf), "\(name) args \(i)")
                if r.changes.isEmpty { XCTAssertTrue(out.contains("nothing to change")) }
                else {
                    let lines = out.components(separatedBy: "\n").filter { $0.hasPrefix("  ") }.map { String($0.dropFirst(2)) }
                    XCTAssertEqual(lines, r.changes, "\(name) args \(i)")
                    // the backup is the unmodified original in both
                    XCTAssertEqual(FS.readBytes(r.backup!), Array(text.utf8))
                }
            }
        }
        // no CompatToolMapping block: both fail and leave the file alone
        write(FS.join(tmp, "nb.vdf"), Self.noBlock)
        XCTAssertThrowsError(try SteamCompatMap.run(.init(config: FS.join(tmp, "nb.vdf"), backupDir: FS.join(tmp, "bak-nb"), setDefault: "x"), steamRunning: false))
    }
}
