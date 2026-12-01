import Foundation
import GluonCore

exit(await SetupCLI().run(Array(CommandLine.arguments.dropFirst())))
