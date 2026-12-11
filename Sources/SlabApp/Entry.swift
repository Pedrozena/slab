import AppKit

/// Starts the command line interface when the first argument is a command, the app otherwise.
@main
enum Entry {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if let command = arguments.first, CLI.commands.contains(command) {
            exit(CLI.run(arguments))
        }
        SlabMacApp.main()
    }
}
