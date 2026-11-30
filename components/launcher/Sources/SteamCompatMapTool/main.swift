import Foundation
import GluonKit

// steam-compat-map [--config FILE] [--backup-dir DIR] [--rename OLD=NEW]... [--set-default ID]
let usage = """
usage: steam-compat-map [-h] [--config CONFIG] [--backup-dir BACKUP_DIR] [--rename OLD=NEW] [--set-default ID]

Offline edit of the "CompatToolMapping" block in Steam's config.vdf (Steam must NOT be running).
  --rename OLD=NEW   every mapping whose tool name is exactly OLD gets name NEW (everything else is untouched)
  --set-default ID   sets the global Steam Play mapping (app "0", priority 75) to ID
The file is backed up first and only the touched lines change; the rest stays byte-identical.

"""
func fail(_ m: String, code: Int32 = 1) -> Never { FileHandle.standardError.write(Data((m + "\n").utf8)); exit(code) }

let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
var opts = SteamCompatMap.Options(config: home + "/Library/Application Support/Steam/config/config.vdf",
                                  backupDir: home + "/Library/Application Support/gluon/backups")
var argv = Array(CommandLine.arguments.dropFirst())
func value(_ name: String, _ arg: String, _ rest: inout [String]) -> String? {
    if arg == name { guard !rest.isEmpty else { fail("steam-compat-map: error: argument \(name): expected one argument", code: 2) }; return rest.removeFirst() }
    if arg.hasPrefix(name + "=") { return String(arg.dropFirst(name.count + 1)) }
    return nil
}
while !argv.isEmpty {
    let a = argv.removeFirst()
    if a == "-h" || a == "--help" { print(usage, terminator: ""); exit(0) }
    else if let v = value("--config", a, &argv) { opts.config = v }
    else if let v = value("--backup-dir", a, &argv) { opts.backupDir = v }
    else if let v = value("--set-default", a, &argv) { opts.setDefault = v }
    else if let v = value("--rename", a, &argv) {
        guard let eq = v.firstIndex(of: "=") else { fail("steam-compat-map: bad --rename \(v) (expected OLD=NEW)") }
        opts.renames[String(v[..<eq])] = String(v[v.index(after: eq)...])
    } else { fail("steam-compat-map: error: unrecognized arguments: \(a)", code: 2) }
}
do {
    let r = try SteamCompatMap.run(opts, steamRunning: SteamCompatMap.steamIsRunning())
    if r.changes.isEmpty { print("steam-compat-map: nothing to change"); exit(0) }
    print("steam-compat-map: backup \(r.backup!)")
    for c in r.changes { print("  " + c) }
} catch let f as SteamCompatMap.Failure { fail(f.message) }
catch { fail("steam-compat-map: \(error)") }
