import Foundation

/// Tiny append-only launch log next to config.json. The app runs as a menu-bar
/// agent without a console, so this is the only way to see what it did.
enum AppLog {
    static var url: URL {
        ConfigFile.url.deletingLastPathComponent().appendingPathComponent("last-launch.log")
    }

    /// Keep the log tiny: it is a diagnostic breadcrumb, not an audit trail.
    private static let maxBytes = 256 * 1024

    /// Called once at launch: drop an oversized log left by an older build.
    static func prepare() {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int,
              size > maxBytes
        else { return }
        try? FileManager.default.removeItem(at: url)
        if FileManager.default.fileExists(atPath: url.path) {
            try? Data().write(to: url, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    static func write(_ message: String) {
        if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attributes[.size] as? Int, size > maxBytes {
            try? Data().write(to: url, options: [.atomic])
        }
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
