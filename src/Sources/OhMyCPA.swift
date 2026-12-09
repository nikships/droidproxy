import CryptoKit
import Darwin
import Foundation

/// Oh My CPA (github.com/WizisCool/oh-my-cpa): an optional third-party web
/// console for the bundled CLIProxyAPI. DroidProxy downloads its native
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
    static let droidServerName = "oh-my-cpa"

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

        var dashboardURL: URL { URL(string: "http://127.0.0.1:\(port)/")! }
        var healthURL: URL { URL(string: "http://127.0.0.1:\(port)/api/healthz")! }
        var loginURL: URL { URL(string: "http://127.0.0.1:\(port)/api/auth/login")! }
        var mcpURL: String { "http://127.0.0.1:\(port)/api/mcp" }
    }

    static func port(fromListenAddress address: String) -> Int? {
        guard let colon = address.lastIndex(of: ":") else { return nil }
        guard let port = Int(address[address.index(after: colon)...]), (1...65535).contains(port) else { return nil }
        return port
    }

    static func parseEnv(_ text: String) -> [String: String] {
        var values: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, first == value.last, first == "\"" || first == "'" {
                value = String(value.dropFirst().dropLast())
            }
            values[key] = value
        }
        return values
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
        var remaining = Dictionary(uniqueKeysWithValues: owned)
        var lines: [String] = []
        for raw in existing.components(separatedBy: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if !trimmed.hasPrefix("#"), let equals = trimmed.firstIndex(of: "=") {
                let key = trimmed[..<equals].trimmingCharacters(in: .whitespaces)
                // The master key is never replaced once data exists.
                if key == "OMCPA_MASTER_KEY" { remaining[key] = nil; lines.append(raw); continue }
                if let value = remaining.removeValue(forKey: key) {
                    lines.append("\(key)=\(value)")
                    continue
                }
            }
            lines.append(raw)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        for (key, value) in owned where remaining[key] != nil {
            lines.append("\(key)=\(value)")
        }
        return lines.joined(separator: "\n") + "\n"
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
              let tag = json["tag_name"] as? String,
              let assets = json["assets"] as? [[String: Any]] else { return nil }
        let wanted = assetName(forVersion: tag)
        func asset(_ name: String) -> [String: Any]? { assets.first { $0["name"] as? String == name } }
        guard let archive = asset(wanted),
              let archiveURL = (archive["browser_download_url"] as? String).flatMap(URL.init(string:)),
              let sums = asset("checksums.txt"),
              let sumsURL = (sums["browser_download_url"] as? String).flatMap(URL.init(string:)) else { return nil }
        let digest = (archive["digest"] as? String).flatMap { value -> String? in
            value.hasPrefix("sha256:") ? String(value.dropFirst("sha256:".count)).lowercased() : nil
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

    /// The SHA-256 that `checksums.txt` lists for exactly `asset`.
    static func checksum(for asset: String, in checksums: String) -> String? {
        for line in checksums.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count == 2 else { continue }
            let name = fields[1].hasPrefix("*") ? fields[1].dropFirst() : fields[1]
            if name == asset, fields[0].count == 64 { return fields[0].lowercased() }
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
        func parts(_ value: String) -> [Int] {
            normalizedVersion(value).split(separator: "-").first.map { $0.split(separator: ".").map { Int($0) ?? 0 } } ?? []
        }
        let a = parts(candidate), b = parts(current)
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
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
        if let current, isFree(current) { return current }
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
            return [message, error].compactMap { $0 }.joined(separator: ": ").nilIfEmpty
        }
        return lines.last?.trimmingCharacters(in: .whitespaces).nilIfEmpty
    }

    // MARK: Droid MCP

    /// Droid keeps user MCP servers in `~/.factory/mcp.json`
    /// (docs.factory.com/harness/mcp.md, "Configuration file").
    static var droidMCPConfig: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".factory", isDirectory: true)
            .appendingPathComponent("mcp.json")
    }

    /// The URL Droid has registered for the console's MCP server, if any.
    static func droidMCPURL(configData: Data?) -> String? {
        guard let configData,
              let json = try? JSONSerialization.jsonObject(with: configData) as? [String: Any],
              let servers = json["mcpServers"] as? [String: Any],
              let server = servers[droidServerName] as? [String: Any] else { return nil }
        return server["url"] as? String
    }

    static func droidAddArguments(settings: Settings) -> [String] {
        [
            "mcp", "add", droidServerName, settings.mcpURL,
            "--type", "http",
            "--header", "Authorization: Bearer \(settings.managementKey)",
            "--no-oauth",
        ]
    }

    static func droidExecutable(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        let candidates = [
            home.appendingPathComponent(".local/bin/droid").path,
            "/opt/homebrew/bin/droid",
            "/usr/local/bin/droid",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map(URL.init(fileURLWithPath:))
    }
}

/// One-shot browser sign-in: the console's session cookie is host-scoped
/// (`omc_session`, `Path=/`), and cookies ignore ports, so a redirect served by
/// ThinkingProxy on `127.0.0.1:8317` can set it for the console on
/// `127.0.0.1:<port>`. Tickets live two minutes and survive a repeat (a
/// browser prefetch must not burn the real click).
final class OhMyCPAHandoff {
    static let shared = OhMyCPAHandoff()
    static let path = "/droidproxy/oh-my-cpa/open"
    static let lifetime: TimeInterval = 120

    struct Grant: Equatable {
        let cookie: String
        let location: URL
        let expires: Date
    }

    private let lock = NSLock()
    private var grants: [String: Grant] = [:]
    private var location: URL?

    /// Where an expired or unknown ticket is sent instead: the console's
    /// own sign-in page.
    var lastLocation: URL? {
        lock.lock(); defer { lock.unlock() }
        return location
    }

    func issue(cookie: String, location: URL, now: Date = Date()) -> String? {
        guard let ticket = OhMyCPA.randomHex(byteCount: 16) else { return nil }
        lock.lock(); defer { lock.unlock() }
        grants = grants.filter { $0.value.expires > now }
        grants[ticket] = Grant(cookie: cookie, location: location, expires: now.addingTimeInterval(Self.lifetime))
        self.location = location
        return ticket
    }

    func redeem(_ ticket: String, now: Date = Date()) -> Grant? {
        lock.lock(); defer { lock.unlock() }
        guard let grant = grants[ticket], grant.expires > now else { return nil }
        return grant
    }

    static func ticket(forRequestPath requestPath: String) -> String? {
        guard let components = URLComponents(string: requestPath), components.path == path else { return nil }
        return components.queryItems?.first { $0.name == "ticket" }?.value ?? ""
    }

    /// The raw HTTP response for a hand-off request: a 302 that sets the
    /// cookie, or (for an unknown/expired ticket) a page that sends the browser
    /// on to `fallback` so it can sign in by hand.
    static func response(for grant: Grant?, fallback: URL?) -> Data {
        if let grant {
            let head = "HTTP/1.1 302 Found\r\n" +
                "Location: \(grant.location.absoluteString)\r\n" +
                "Set-Cookie: \(grant.cookie)\r\n" +
                "Cache-Control: no-store\r\n" +
                "Content-Length: 0\r\n" +
                "Connection: close\r\n\r\n"
            return Data(head.utf8)
        }
        let target = fallback?.absoluteString ?? "about:blank"
        let body = "<!doctype html><meta http-equiv=\"refresh\" content=\"0;url=\(target)\"><title>Oh My CPA</title>"
        let head = "HTTP/1.1 200 OK\r\n" +
            "Content-Type: text/html; charset=utf-8\r\n" +
            "Cache-Control: no-store\r\n" +
            "Content-Length: \(body.utf8.count)\r\n" +
            "Connection: close\r\n\r\n"
        return Data((head + body).utf8)
    }

    /// Rebuilds the `Set-Cookie` value DroidProxy forwards. `SameSite=Lax`
    /// instead of the console's `Strict` so the cookie survives the redirect
    /// chain that started outside the browser; the console only checks the
    /// signed value.
    static func setCookieValue(from cookie: HTTPCookie) -> String {
        var parts = ["\(cookie.name)=\(cookie.value)", "Path=\(cookie.path.isEmpty ? "/" : cookie.path)", "HttpOnly", "SameSite=Lax"]
        if let expires = cookie.expiresDate {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "GMT")
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
            parts.append("Expires=\(formatter.string(from: expires))")
        }
        return parts.joined(separator: "; ")
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
