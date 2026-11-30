import Foundation
import GluonKit

let env = ProcessInfo.processInfo.environment
// The path the executable was started with (Steam starts "<tool dir>/gluon", possibly through the tool symlink);
// the runtime root is the real directory that contains it.
let exe = Bundle.main.executablePath ?? CommandLine.arguments[0]
let ctx = Context(root: Launcher.runtimeRoot(executable: exe), env: env)
exit(Launcher.main(argv: CommandLine.arguments, ctx: ctx, ops: Ops(dryRun: env["GLUON_DRY_RUN"] == "1")))
