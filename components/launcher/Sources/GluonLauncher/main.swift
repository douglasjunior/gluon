import Foundation
import GluonKit

let env = ProcessInfo.processInfo.environment
exit(Launcher.main(argv: CommandLine.arguments, env: env, ops: Ops(dryRun: env.isOn(EnvKey.dryRun))))
