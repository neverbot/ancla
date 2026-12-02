import AnclaCLI
import Foundation

// A closed pipe reports a write error instead of ending the process.
signal(SIGPIPE, SIG_IGN)
exit(CLI.run(Array(CommandLine.arguments.dropFirst())))
