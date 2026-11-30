import AppKit

if CommandLine.argc > 0, GhosttyCLIEntry.isGhosttyCLIInvocation(argv0: CommandLine.arguments[0]) {
    GhosttyCLIEntry.runAndExit(argc: CommandLine.argc, argv: CommandLine.unsafeArgv)
}

ignoreSIGPIPE()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
