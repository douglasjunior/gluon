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

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

/// The value of `--name VALUE` or `--name=VALUE` when `arg` is that option, else nil.
func value(of name: String, in arg: String, rest: inout [String]) -> String? {
    if arg == name {
        guard !rest.isEmpty else { fail("steam-compat-map: error: argument \(name): expected one argument", code: 2) }
        return rest.removeFirst()
    }
    if arg.hasPrefix(name + "=") { return String(arg.dropFirst(name.count + 1)) }
    return nil
}

func parseOptions(_ arguments: [String]) -> SteamCompatMap.Options {
    let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
    var options = SteamCompatMap.Options(config: home + "/Library/Application Support/Steam/config/config.vdf",
                                         backupDir: home + "/Library/Application Support/gluon/backups")
    var rest = arguments
    while !rest.isEmpty {
        let arg = rest.removeFirst()
        if arg == "-h" || arg == "--help" {
            print(usage, terminator: "")
            exit(0)
        } else if let v = value(of: "--config", in: arg, rest: &rest) {
            options.config = v
        } else if let v = value(of: "--backup-dir", in: arg, rest: &rest) {
            options.backupDir = v
        } else if let v = value(of: "--set-default", in: arg, rest: &rest) {
            options.setDefault = v
        } else if let v = value(of: "--rename", in: arg, rest: &rest) {
            guard let equals = v.firstIndex(of: "=") else {
                fail("steam-compat-map: bad --rename \(v) (expected OLD=NEW)")
            }
            options.renames[String(v[..<equals])] = String(v[v.index(after: equals)...])
        } else {
            fail("steam-compat-map: error: unrecognized arguments: \(arg)", code: 2)
        }
    }
    return options
}

let options = parseOptions(Array(CommandLine.arguments.dropFirst()))
do {
    let result = try SteamCompatMap.run(options, steamRunning: SteamCompatMap.steamIsRunning())
    if result.changes.isEmpty {
        print("steam-compat-map: nothing to change")
        exit(0)
    }
    print("steam-compat-map: backup \(result.backup!)")
    for change in result.changes { print("  " + change) }
} catch let failure as SteamCompatMap.Failure {
    fail(failure.message)
} catch {
    fail("steam-compat-map: \(error)")
}
