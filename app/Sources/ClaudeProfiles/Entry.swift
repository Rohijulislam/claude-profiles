import Foundation

/// One binary, two faces: a known subcommand runs the CLI and exits before any
/// window exists; anything else starts the app.
@main
enum Entry {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if let first = args.first, CLI.commands.contains(first) {
            exit(CLI.run(args))
        }
        ClaudeProfilesApp.main()
    }
}
