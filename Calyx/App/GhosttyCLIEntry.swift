import Foundation

enum GhosttyCLIEntry {
    static let invocationName = "ghostty"
    static let noActionExitCode: Int32 = 64
    static let initFailureExitCode: Int32 = 1

    static func isGhosttyCLIInvocation(argv0: String) -> Bool {
        argv0.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) == invocationName
    }

    static func runAndExit(
        argc: Int32,
        argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>
    ) -> Never {
        guard GhosttyFFI.initializeForCLI(argc: argc, argv: argv) else {
            writeToStandardError("ghostty: failed to initialize the libghostty bundled in Calyx.\n")
            exit(initFailureExitCode)
        }
        GhosttyFFI.runCLIActionIfPresent()
        writeToStandardError(
            """
            usage: ghostty +<action> [options]
            This is not the Ghostty app. It is the libghostty bundled in Calyx, \
            and it only runs libghostty's `+` actions (for example `ghostty +version`).

            """
        )
        exit(noActionExitCode)
    }

    private static func writeToStandardError(_ message: String) {
        FileHandle.standardError.write(Data(message.utf8))
    }
}
