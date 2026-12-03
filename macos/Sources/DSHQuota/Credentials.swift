import Foundation
import SQLite3

struct Credential {
    let value: String
    let label: String
}

/// Credential resolution order, mirroring the DSH plugin:
///   1. key typed into this app (stored 0600 in Application Support)
///   2. DSH credential store (~/.dsh/.credentials.yaml, `refs:` block)
///   3. environment variables
///   4. the login the user's own CLI already stores on this Mac
actor CredentialStore {
    private var kimiCache: (access: String, refresh: String, used: String, expires: Date)?

    private static let kimiOAuthClientID = "17e5f671-d194-4dfb-9706-5516cb48c098"
    private static let kimiOAuthTokenURL = URL(string: "https://auth.kimi.com/api/oauth/token")!
    private static let kimiFiles = [
        "~/.kimi-code/credentials/kimi-code.json",
        "~/.kimi/credentials/kimi-code.json",
    ]
    private static let openCodeAuthFile = "~/.local/share/opencode/auth.json"

    func credential(for id: AccountID, config: AppConfig) async -> Credential? {
        let local = config.key(for: id)
        if !local.isEmpty { return Credential(value: local, label: "本机设置") }
        if let c = Self.desktopCredential(refs: id.credentialRefs) { return c }
        if let c = Self.environmentCredential(refs: id.credentialRefs) { return c }
        switch id {
        case .kimiCoding: return await kimiCliCredential()
        case .opencode, .opencodeGo: return Self.openCodeCliCredential(id)
        case .cursor: return Self.cursorCliCredential()
        case .deepseek: return nil
        }
    }

    func organization(config: AppConfig) -> String? {
        let typed = config.org.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        if let c = Self.desktopCredential(refs: ["OPENCODE_ORG_ID", "OPENCODE_ORG"]) { return c.value }
        return Self.environmentCredential(refs: ["OPENCODE_ORG_ID", "OPENCODE_ORG"])?.value
    }

    // MARK: - DSH credential store

    private static func desktopCredential(refs: [String]) -> Credential? {
        guard let refsMap = readDSHRefs() else { return nil }
        for ref in refs {
            guard let value = refsMap[ref], !value.isEmpty else { continue }
            return Credential(value: value, label: "DSH 凭据 \(ref)")
        }
        return nil
    }

    /// Minimal reader for the `refs:` block of ~/.dsh/.credentials.yaml.
    private static func readDSHRefs() -> [String: String]? {
        let path = ("~/.dsh/.credentials.yaml" as NSString).expandingTildeInPath
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        var result: [String: String] = [:]
        var insideRefs = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let raw = String(line)
            if raw.hasPrefix("refs:") { insideRefs = true; continue }
            if insideRefs {
                if !raw.isEmpty && !raw.hasPrefix(" ") && !raw.hasPrefix("\t") {
                    insideRefs = false
                    continue
                }
                let trimmed = raw.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), let colon = trimmed.firstIndex(of: ":") else {
                    continue
                }
                let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
                var value = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                if value.count >= 2, (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
                    value = String(value.dropFirst().dropLast())
                }
                if !key.isEmpty && !value.isEmpty { result[key] = value }
            }
        }
        return result.isEmpty ? nil : result
    }

    // MARK: - environment

    private static func environmentCredential(refs: [String]) -> Credential? {
        for ref in refs {
            if let value = ProcessInfo.processInfo.environment[ref], !value.isEmpty {
                return Credential(value: value, label: "环境变量 \(ref)")
            }
        }
        return nil
    }

    // MARK: - OpenCode CLI

    private static func openCodeCliCredential(_ id: AccountID) -> Credential? {
        let path = Self.expand(Self.openCodeAuthFile)
        guard let data = FileManager.default.contents(atPath: path),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        let entry = root[id.rawValue] as? [String: Any]
        if let key = entry?["key"] as? String, !key.isEmpty {
            return Credential(value: key, label: "OpenCode CLI 登录")
        }
        if let access = entry?["access"] as? String, !access.isEmpty {
            return Credential(value: access, label: "OpenCode CLI 登录")
        }
        return nil
    }

    // MARK: - Cursor (editor login stored in its own SQLite state)

    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// Reads one key from Cursor's VS Code key-value store. Read-only, so a
    /// running editor is not disturbed (the store is in WAL mode).
    private static func readStateValue(path: String, key: String) -> String? {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let handle else {
            return nil
        }
        defer { sqlite3_close(handle) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "select value from ItemTable where key = ? limit 1", -1, &statement, nil) == SQLITE_OK,
              let statement
        else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_text(statement, 1, key, -1, sqliteTransient) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW,
              let text = sqlite3_column_text(statement, 0)
        else { return nil }
        var value = String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
        if value.count >= 2, value.hasPrefix("\"") && value.hasSuffix("\"") {
            value = String(value.dropFirst().dropLast())
        }
        return value.isEmpty ? nil : value
    }

    /// Cursor 3.27+ stores an encrypted blob (`cursor-safe-storage:v1:…`) in
    /// state.vscdb, but its CLI keeps a usable JWT in the login keychain.
    private static func cursorCliCredential() -> Credential? {
        let path = expand("~/Library/Application Support/Cursor/User/globalStorage/state.vscdb")
        if let token = readStateValue(path: path, key: "cursorAuth/accessToken"), token.hasPrefix("eyJ") {
            return Credential(value: token, label: "Cursor 本地登录")
        }
        if let token = cursorKeychainToken() {
            return Credential(value: token, label: "Cursor 钥匙串登录")
        }
        return nil
    }

    /// `security find-generic-password -s cursor-access-token -w`, bounded so a
    /// keychain prompt can never block a refresh for long.
    private static func cursorKeychainToken() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", "cursor-access-token", "-w"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            if process.isRunning { process.terminate() }
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let token = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return token.hasPrefix("eyJ") ? token : nil
    }

    // MARK: - Kimi Code CLI (OAuth, refreshed on demand)

    private static func expand(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }

    private static func freshestKimiFile() -> String? {
        var best: (path: String, mtime: Date)?
        for relative in kimiFiles {
            let path = expand(relative)
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                  let mtime = attributes[.modificationDate] as? Date
            else { continue }
            if best == nil || mtime > best!.mtime { best = (path, mtime) }
        }
        return best?.path
    }

    private func kimiCliCredential() async -> Credential? {
        guard let file = Self.freshestKimiFile(),
              let data = FileManager.default.contents(atPath: file),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = object["access_token"] as? String, !access.isEmpty
        else { return nil }

        let expires = JSON.number(object["expires_at"]) ?? 0
        let now = Date().timeIntervalSince1970
        if expires - 60 > now {
            return Credential(value: access, label: "Kimi CLI 登录")
        }
        guard let refresh = object["refresh_token"] as? String, !refresh.isEmpty else { return nil }
        guard let token = await refreshKimiToken(refresh: refresh) else { return nil }
        Self.persistKimiToken(file: file, usedRefresh: refresh, token: token)
        return Credential(value: token.access, label: "Kimi CLI 登录")
    }

    private struct KimiToken {
        let access: String
        let refresh: String
        let expiresAt: Date
    }

    private func refreshKimiToken(refresh: String) async -> KimiToken? {
        if let cached = kimiCache, cached.used == refresh, cached.expires > Date().addingTimeInterval(60) {
            return KimiToken(access: cached.access, refresh: cached.refresh, expiresAt: cached.expires)
        }
        var request = URLRequest(url: Self.kimiOAuthTokenURL, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refresh),
            URLQueryItem(name: "client_id", value: Self.kimiOAuthClientID),
        ]
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)
        guard let (data, response) = try? await Providers.session.data(for: request),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) == true,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = object["access_token"] as? String, !access.isEmpty
        else { return nil }

        let expiresIn = JSON.number(object["expires_in"]) ?? 900
        let nextRefresh = (object["refresh_token"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? refresh
        let token = KimiToken(access: access, refresh: nextRefresh, expiresAt: Date().addingTimeInterval(expiresIn))
        kimiCache = (access: token.access, refresh: token.refresh, used: refresh, expires: token.expiresAt)
        return token
    }

    /// Write the refreshed token back while the file still holds the refresh token
    /// this request started from, so a concurrent CLI refresh is never clobbered.
    private static func persistKimiToken(file: String, usedRefresh: String, token: KimiToken) {
        guard FileManager.default.isWritableFile(atPath: file),
              let data = FileManager.default.contents(atPath: file),
              var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (object["refresh_token"] as? String) == usedRefresh
        else { return }
        object["access_token"] = token.access
        object["refresh_token"] = token.refresh
        object["expires_at"] = token.expiresAt.timeIntervalSince1970
        object["expires_in"] = max(1, Int(token.expiresAt.timeIntervalSinceNow))
        guard let encoded = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return
        }
        do {
            try encoded.write(to: URL(fileURLWithPath: file), options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
        } catch {
            // The CLI refreshes on its own next run; nothing else to do here.
        }
    }
}
