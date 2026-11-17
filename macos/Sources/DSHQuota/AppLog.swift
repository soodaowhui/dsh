import Foundation

/// Tiny append-only launch log next to config.json. The app runs as a menu-bar
/// agent without a console, so this is the only way to see what it did.
enum AppLog {
    static var url: URL {
        ConfigFile.url.deletingLastPathComponent().appendingPathComponent("last-launch.log")
    }

    static func write(_ message: String) {
        let line = "\(Date().formatted(.iso8601)) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        NSLog("DSHQuota: %@", message)
    }
}
