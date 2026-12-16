import AppKit

/// Otto is a menu bar app: it starts without a Dock icon or a window, and shows
/// both only while its main window is open.
@main
enum SweepMain {
    @MainActor private static var delegate: (any NSApplicationDelegate)?

    @MainActor
    static func main() {
        let application = NSApplication.shared
        let options = LaunchOptions(arguments: CommandLine.arguments)
        // `--demo` is decided here, before anything of the real app exists: the
        // demo's delegate builds no tool, reads no setting and starts no schedule.
        let delegate: any NSApplicationDelegate = options.isDemo
            ? DemoAppDelegate(options: options)
            : AppDelegate(options: options)
        Self.delegate = delegate            // the application only holds its delegate weakly
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
    }
}
