import CryptoKit
import Darwin
import Foundation

/// Oh My CPA (github.com/WizisCool/oh-my-cpa): the optional data engine for
/// DroidProxy's usage dashboard. DroidProxy downloads its native
/// darwin/arm64 release into `~/.droidproxy/oh-my-cpa/` on request and runs it
/// as a child process bound to loopback. Everything here is pure or file-level
/// so it can be tested without the app.
enum OhMyCPA {
    static let repository = "WizisCool/oh-my-cpa"
    static let releasesURL = URL(string: "https://github.com/\(repository)/releases")!
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    /// The console talks to CLIProxyAPI directly, not through ThinkingProxy.
    static let backendURL = "http://127.0.0.1:8318"
    static let preferredPorts = Array(8320...8339)

    // MARK: Files

    static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".droidproxy", isDirectory: true)
            .appendingPathComponent("oh-my-cpa", isDirectory: true)
    }

    struct Paths: Equatable {
        let root: URL
        var binary: URL { root.appendingPathComponent("oh-my-cpa") }
        var env: URL { root.appendingPathComponent(".env") }
        var version: URL { root.appendingPathComponent("VERSION") }
        var log: URL { root.appendingPathComponent("oh-my-cpa.log") }
        var data: URL { root.appendingPathComponent("data", isDirectory: true) }

        static let `default` = Paths(root: OhMyCPA.defaultRoot)

        var isInstalled: Bool {
            FileManager.default.isExecutableFile(atPath: binary.path) && FileManager.default.fileExists(atPath: env.path)
        }

        var installedVersion: String? {
            (try? String(contentsOf: version, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nilIfEmpty
        }

        func readEnvironment() -> Settings? {
            guard let text = try? String(contentsOf: env, encoding: .utf8) else { return nil }
            return Settings(env: OhMyCPA.parseEnv(text))
        }
    }

    /// The key CLIProxyAPI must accept for the console, or nil when the console
    /// isn't installed. Read by `ServerManager` when it launches the backend.
    static func managementKey(paths: Paths = .default) -> String? {
        guard paths.isInstalled else { return nil }
        return paths.readEnvironment()?.managementKey
    }

    // MARK: Settings (.env)

    /// The values DroidProxy owns in the console's `.env`. Unknown lines a user
    /// added by hand are preserved when the file is rewritten.
    struct Settings: Equatable {
        var port: Int
        var masterKey: String
        var managementKey: String

        init(port: Int, masterKey: String, managementKey: String) {
            self.port = port
            self.masterKey = masterKey
            self.managementKey = managementKey
        }

        init?(env: [String: String]) {
            guard let master = env["OMCPA_MASTER_KEY"]?.nilIfEmpty,
                  let management = env["OMCPA_CPA_MANAGEMENT_KEY"]?.nilIfEmpty,
                  let listen = env["OMCPA_LISTEN_ADDR"],
                  let port = OhMyCPA.port(fromListenAddress: listen) else { return nil }
            self.init(port: port, masterKey: master, managementKey: management)
        }

        var healthURL: URL { URL(string: "http://127.0.0.1:\(port)/api/healthz")! }
        var loginURL: URL { URL(string: "http://127.0.0.1:\(port)/api/auth/login")! }
    }

    static func port(fromListenAddress address: String) -> Int? {
        guard let colon = address.lastIndex(of: ":") else { return nil }
        guard let port = Int(address[address.index(after: colon)...]), (1...65535).contains(port) else { return nil }
        return port
    }

    static func parseEnv(_ text: String) -> [String: String] {
        var values: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            guard let (key, rest) = envLine(raw), values[key] == nil else { continue }
            if let quote = rest.first, quote == "\"" || quote == "'" {
                guard let end = rest.dropFirst().firstIndex(of: quote) else { continue }
                values[key] = String(rest[rest.index(after: rest.startIndex)..<end])
            } else {
                values[key] = rest.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces)
            }
        }
        return values
    }

    private static func envLine(_ raw: Substring) -> (String, String)? {
        var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("export ") { line.removeFirst("export ".count) }
        guard !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else { return nil }
        let key = line[..<equals].trimmingCharacters(in: .whitespaces)
        return (key, line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces))
    }

    static func setListenPort(_ port: Int, in existing: String) -> String {
        updatingEnv(existing, keys: [("OMCPA_LISTEN_ADDR", "127.0.0.1:\(port)")])
    }

    /// Renders the `.env`. When `existing` is given, DroidProxy's keys are
    /// updated in place and every other line is kept.
    static func renderEnv(_ settings: Settings, timeZone: String = TimeZone.current.identifier, existing: String? = nil) -> String {
        let owned: [(String, String)] = [
            ("OMCPA_LISTEN_ADDR", "127.0.0.1:\(settings.port)"),
            ("OMCPA_BASE_PATH", "/"),
            ("OMCPA_DATA_DIR", "./data"),
            ("OMCPA_MASTER_KEY", settings.masterKey),
            ("OMCPA_CPA_BASE_URL", backendURL),
            ("OMCPA_CPA_MANAGEMENT_KEY", settings.managementKey),
            // The updater is a Docker sidecar; DroidProxy installs updates itself.
            ("OMCPA_UPDATER_ENABLED", "false"),
            ("OMCPA_USAGE_INGEST_MODE", "auto"),
            ("TZ", timeZone),
        ]
        guard let existing else {
            var lines = [
                "# Written by DroidProxy. Keep OMCPA_MASTER_KEY: it encrypts the data directory.",
            ]
            lines += owned.map { "\($0.0)=\($0.1)" }
            return lines.joined(separator: "\n") + "\n"
        }
        return updatingEnv(existing, keys: owned)
    }

    private static func updatingEnv(_ existing: String, keys: [(String, String)]) -> String {
        let owned = Dictionary(uniqueKeysWithValues: keys)
        var seen = Set<String>()
        var lines = existing.components(separatedBy: "\n").map { raw in
            guard let (key, _) = envLine(raw[...]), let value = owned[key], seen.insert(key).inserted,
                  key != "OMCPA_MASTER_KEY" else { return raw }
            return "\(key)=\(value)" + (raw.hasSuffix("\r") ? "\r" : "")
        }
        let missing = keys.filter { !seen.contains($0.0) }.map { "\($0.0)=\($0.1)" }
        if !missing.isEmpty {
            if lines.last == "" { lines.removeLast() }
            lines += missing + [""]
        }
        return lines.joined(separator: "\n")
    }

    static func randomHex(byteCount: Int = 32) -> String? {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        guard SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes) == errSecSuccess else { return nil }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Releases

    struct Release: Equatable {
        let version: String
        let assetName: String
        let assetURL: URL
        let assetSize: Int64
        let checksumsURL: URL
        /// GitHub's own `sha256:` digest for the asset, when the API reports one.
        let digest: String?
    }

    static func assetName(forVersion version: String) -> String {
        "oh-my-cpa_\(normalizedVersion(version))_darwin_arm64.tar.gz"
    }

    static func normalizedVersion(_ version: String) -> String {
        version.hasPrefix("v") ? String(version.dropFirst()) : version
    }

    static func parseRelease(_ data: Data) -> Release? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String, versionParts(tag) != nil,
              let assets = json["assets"] as? [[String: Any]] else { return nil }
        let wanted = assetName(forVersion: tag)
        func asset(_ name: String) -> [String: Any]? { assets.first { $0["name"] as? String == name } }
        guard let archive = asset(wanted),
              let archiveURL = releaseAssetURL(archive, name: wanted, tag: tag),
              let sums = asset("checksums.txt"),
              let sumsURL = releaseAssetURL(sums, name: "checksums.txt", tag: tag) else { return nil }
        let digest = (archive["digest"] as? String).flatMap { value -> String? in
            guard value.hasPrefix("sha256:") else { return nil }
            let hex = value.dropFirst("sha256:".count)
            return isSHA256(hex) ? hex.lowercased() : nil
        }
        return Release(
            version: normalizedVersion(tag),
            assetName: wanted,
            assetURL: archiveURL,
            assetSize: (archive["size"] as? NSNumber)?.int64Value ?? 0,
            checksumsURL: sumsURL,
            digest: digest
        )
    }

    private static func releaseAssetURL(_ asset: [String: Any], name: String, tag: String) -> URL? {
        let expected = "https://github.com/\(repository)/releases/download/\(tag)/\(name)"
        guard asset["browser_download_url"] as? String == expected else { return nil }
        return URL(string: expected)
    }

    private static func isSHA256(_ value: Substring) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }
    }

    /// The SHA-256 that `checksums.txt` lists for exactly `asset`.
    static func checksum(for asset: String, in checksums: String) -> String? {
        for line in checksums.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count == 2 else { continue }
            let name = fields[1].hasPrefix("*") ? fields[1].dropFirst() : fields[1]
            if name == asset, isSHA256(fields[0]) { return fields[0].lowercased() }
        }
        return nil
    }

    static func sha256Hex(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Numeric dotted comparison; a missing component counts as 0.
    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        guard let a = versionParts(candidate) else { return false }
        let b = versionParts(current) ?? []
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func versionParts(_ value: String) -> [Int]? {
        let parts = normalizedVersion(value).split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part -> Int? in
            guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(part)
        }
        return parts.count == numbers.count ? numbers : nil
    }

    // MARK: Health

    struct Health: Decodable, Equatable {
        let status: String
        let version: String?
        let cpaConnected: Bool?

        enum CodingKeys: String, CodingKey {
            case status, version
            case cpaConnected = "cpa_connected"
        }
    }

    // MARK: Ports

    /// Whether nothing is listening on `127.0.0.1:port` right now.
    static func isPortFree(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    static func firstFreePort(preferring current: Int? = nil, isFree: (Int) -> Bool = isPortFree) -> Int? {
        if let current, preferredPorts.contains(current), isFree(current) { return current }
        return preferredPorts.first(where: isFree)
    }

    // MARK: Logs

    /// The most useful line to show when the console exits: the last JSON
    /// log record at ERROR level (its `error` or `msg`), else the last line.
    static func failureReason(fromLog log: String) -> String? {
        let lines = log.split(whereSeparator: \.isNewline).map(String.init)
        for line in lines.reversed() {
            guard let data = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (json["level"] as? String)?.uppercased() == "ERROR" else { continue }
            let message = json["msg"] as? String
            let error = json["error"] as? String
            if let reason = [message, error].compactMap({ $0?.nilIfEmpty }).joined(separator: ": ").nilIfEmpty {
                return reason
            }
        }
        return lines.last?.trimmingCharacters(in: .whitespaces).nilIfEmpty
    }

}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
