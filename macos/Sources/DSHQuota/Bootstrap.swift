import AppKit

@main
struct DSHQuotaMain {
    @MainActor
    static func main() async {
        let arguments = CommandLine.arguments

        // Developer modes never touch the menu bar, so the app can be verified
        // from a terminal.
        if arguments.contains("--hover-test") {
            _ = NSApplication.shared
            print(SelfTest.hoverTest())
            exit(0)
        }
        if arguments.contains("--credentials") {
            _ = NSApplication.shared
            print(await SelfTest.credentialReport())
            exit(0)
        }
        if arguments.contains("--selftest") {
            _ = NSApplication.shared
            print(await SelfTest.dump())
            exit(0)
        }
        if let index = arguments.firstIndex(of: "--probe"), index + 1 < arguments.count {
            _ = NSApplication.shared
            print(await SelfTest.probe(to: arguments[index + 1]))
            exit(0)
        }
        if let index = arguments.firstIndex(of: "--render"), index + 1 < arguments.count {
            _ = NSApplication.shared
            print(await SelfTest.render(to: arguments[index + 1]))
            exit(0)
        }

        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
    }
}
