import SwiftUI

switch LaunchCommand.parse(CommandLine.arguments) {
case .help:
    print(LaunchCommand.usage)
    exit(0)
case .invalid(let message):
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
case .renderIcon(let path):
    MainActor.assumeIsolated { IconWriter.write(to: path) }
case .renderSnapshots(let directory):
    MainActor.assumeIsolated { SnapshotRunner.run(dir: directory) }
case .runApp:
    GluonApp.main()
}
