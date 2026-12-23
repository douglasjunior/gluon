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

    func testUnsetDefaultRemovesOnlyTheMatchingGlobalEntry() throws {
        let own = Self.withZero.replacingOccurrences(of: "\"old\"", with: "\"gluon_proton\"")
        let r = try SteamCompatMap.edit(text: own, renames: [:], setDefault: nil, unsetDefault: "gluon_proton", config: "c")
        XCTAssertEqual(r.changes, ["app 0: gluon_proton -> (removed)"])
        XCTAssertEqual(r.text, Self.base, "only the \"0\" block disappears; per-game entries stay")
        // a different global tool is left alone
        let other = try SteamCompatMap.edit(text: Self.withZero, renames: [:], setDefault: nil, unsetDefault: "gluon_proton", config: "c")
        XCTAssertTrue(other.changes.isEmpty)
        XCTAssertEqual(other.text, Self.withZero)
        // no global entry: nothing to do; idempotent after removal
        XCTAssertTrue(try SteamCompatMap.edit(text: Self.base, renames: [:], setDefault: nil, unsetDefault: "gluon_proton", config: "c").changes.isEmpty)
        XCTAssertTrue(try SteamCompatMap.edit(text: r.text, renames: [:], setDefault: nil, unsetDefault: "gluon_proton", config: "c").changes.isEmpty)
        // CRLF files keep their line endings
        let crlf = own.replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertEqual(try SteamCompatMap.edit(text: crlf, renames: [:], setDefault: nil, unsetDefault: "gluon_proton", config: "c").text, Self.crlf)
    }

    func testUnsetDefaultThroughRunBacksUpFirst() throws {
        let cfg = FileSystem.join(tmp, "config.vdf")
        let own = Self.withZero.replacingOccurrences(of: "\"old\"", with: "\"gluon_proton\"")
        write(cfg, own)
        let r = try SteamCompatMap.run(.init(config: cfg, backupDir: FileSystem.join(tmp, "bak"), unsetDefault: "gluon_proton"), stamp: "S")
        XCTAssertEqual(FileSystem.readBytes(r.backup!), Array(own.utf8))
        XCTAssertEqual(String(decoding: FileSystem.readBytes(cfg)!, as: UTF8.self), Self.base)
    }

    func testBackupIsMadeFirstAndOnlyChangedLinesDiffer() throws {
        let cfg = FileSystem.join(tmp, "config.vdf")
        write(cfg, Self.base)
        let r = try SteamCompatMap.run(.init(config: cfg, backupDir: FileSystem.join(tmp, "bak"), renames: ["gluon": "g2"]), stamp: "S")
        XCTAssertEqual(r.changes, ["app 292030: gluon -> g2"])
        XCTAssertEqual(String(decoding: FileSystem.readBytes(r.backup!)!, as: UTF8.self), Self.base)
        let a = Self.base.components(separatedBy: "\n"), b = String(decoding: FileSystem.readBytes(cfg)!, as: UTF8.self).components(separatedBy: "\n")
        XCTAssertEqual(a.count, b.count)
        XCTAssertEqual(zip(a, b).filter { $0 != $1 }.count, 1)
    }

    func testNothingToChangeDoesNotTouchAnything() throws {
        let cfg = FileSystem.join(tmp, "config.vdf")
        write(cfg, Self.base)
        let r = try SteamCompatMap.run(.init(config: cfg, backupDir: FileSystem.join(tmp, "bak")))
        XCTAssertTrue(r.changes.isEmpty)
        XCTAssertFalse(FileSystem.exists(FileSystem.join(tmp, "bak")))
    }

    /// Every argument set over every input shape (LF, CRLF, no trailing newline, extra "0" block): the edit is reported
    /// in `changes`, is idempotent, keeps the line endings and the backup is the untouched original.
    func testAllInputShapesAreEditedIdempotentlyAndKeepLineEndings() throws {
        let inputs = [("base", Self.base), ("withZero", Self.withZero), ("crlf", Self.crlf), ("noTrailingNewline", Self.noTrailingNewline)]
        for (name, text) in inputs {
            for (i, a) in Self.argSets.enumerated() {
                let cfg = FileSystem.join(tmp, "\(name)-\(i).vdf")
                write(cfg, text)
                let o = SteamCompatMap.Options(config: cfg, backupDir: FileSystem.join(tmp, "bak-\(name)-\(i)"), renames: a.renames, setDefault: a.setDefault)
                let r = try SteamCompatMap.run(o)
                let out = String(decoding: FileSystem.readBytes(cfg)!, as: UTF8.self)
                if r.changes.isEmpty {
                    XCTAssertEqual(out, text, "\(name) args \(i)")
                } else {
                    XCTAssertEqual(FileSystem.readBytes(r.backup!), Array(text.utf8), "\(name) args \(i)")
                    XCTAssertEqual(text.contains("\r\n"), out.contains("\r\n"), "\(name) args \(i) line endings")
                    if !text.contains("\r\n") { XCTAssertFalse(out.contains("\r"), "\(name) args \(i)") }
                    XCTAssertEqual(text.hasSuffix("\n"), out.hasSuffix("\n"), "\(name) args \(i) trailing newline")
                    let again = try SteamCompatMap.run(o)
                    XCTAssertTrue(again.changes.isEmpty, "\(name) args \(i) not idempotent: \(again.changes)")
                    XCTAssertEqual(String(decoding: FileSystem.readBytes(cfg)!, as: UTF8.self), out)
                }
            }
        }
        // renames both ids and sets the default in one edit
        let r = try SteamCompatMap.edit(text: Self.base, renames: Self.argSets[0].renames, setDefault: "gluon_proton", config: "c")
        XCTAssertTrue(r.changes.contains("app 292030: gluon -> gluon_proton"))
        XCTAssertTrue(r.changes.contains("app 990080: gluon-wine11 -> gluon_proton_wine11"))
        XCTAssertTrue(r.text.contains("\"proton_9\""), "unrelated tools are untouched")
    }

    /// A Steam on which no compatibility tool was ever chosen has no mapping block.
    static let neverMapped = """
    "InstallConfigStore"
    {
    \t"Software"
    \t{
    \t\t"Valve"
    \t\t{
    \t\t\t"Steam"
    \t\t\t{
    \t\t\t\t"AutoUpdateWindowStart"\t\t"-1"
    \t\t\t}
    \t\t}
    \t}
    }

    """

    func testTheDefaultIsSetOnASteamThatNeverMappedATool() throws {
        let mapping = """
        \t\t\t\t"CompatToolMapping"
        \t\t\t\t{
        \t\t\t\t\t"0"
        \t\t\t\t\t{
        \t\t\t\t\t\t"name"\t\t"gluon_proton"
        \t\t\t\t\t\t"config"\t\t""
        \t\t\t\t\t\t"priority"\t\t"75"
        \t\t\t\t\t}
        \t\t\t\t}

        """
        let r = try SteamCompatMap.edit(text: Self.neverMapped, renames: [:], setDefault: "gluon_proton", config: "c")
        XCTAssertEqual(r.text, Self.neverMapped.replacingOccurrences(of: "\t\t\t{\n\t\t\t\t\"Auto",
                                                                      with: "\t\t\t{\n\(mapping)\t\t\t\t\"Auto"))
        XCTAssertEqual(r.changes, ["app 0: (new) -> gluon_proton priority 75"])
        let again = try SteamCompatMap.edit(text: r.text, renames: [:], setDefault: "gluon_proton", config: "c")
        XCTAssertTrue(again.changes.isEmpty)
    }

    func testClearingAToolFromASteamThatNeverMappedOneChangesNothing() throws {
        for (renames, unset) in [(["gluon_proton": ""], nil), ([:], "gluon_proton")] as [([String: String], String?)] {
            let r = try SteamCompatMap.edit(text: Self.neverMapped, renames: renames, setDefault: nil,
                                            unsetDefault: unset, config: "c")
            XCTAssertEqual(r.text, Self.neverMapped)
            XCTAssertTrue(r.changes.isEmpty)
        }
    }

    func testAConfigWithoutSteamsSectionFailsAndIsLeftAlone() throws {
        let cfg = FileSystem.join(tmp, "config.vdf")
        write(cfg, Self.noBlock)
        XCTAssertThrowsError(try SteamCompatMap.run(.init(config: cfg, backupDir: FileSystem.join(tmp, "bak"),
                                                          setDefault: "gluon_proton")))
        XCTAssertEqual(String(decoding: FileSystem.readBytes(cfg)!, as: UTF8.self), Self.noBlock)
    }
}
