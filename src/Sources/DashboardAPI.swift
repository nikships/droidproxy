import Foundation

/// Parsing and response construction for the local usage dashboard.
enum DashboardAPI {
    static let prefix = "/droidproxy/dashboard"
    static let consolePath = prefix + "/console"
    static let headerEnd = Data([13, 10, 13, 10])
    static let maxHeaders = 64 * 1024

    enum Route: Equatable {
        case redirect
        case file([String])
        case context
        case console
        case api(String)
        case error(Int)
    }

    struct Request {
        let method: String
        let target: String
        let headers: [String: String]
        let body: Data

        func upstreamRequest(path: String, port: Int, cookie: String) -> Data {
            let connectionFields = (headers["connection"] ?? "").lowercased().split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let excluded: Set<String> = [
                "host", "cookie", "authorization", "connection", "content-length", "transfer-encoding",
                "proxy-authorization", "proxy-connection", "expect", "keep-alive", "te", "trailer",
                "upgrade", "origin", "referer", "forwarded", "x-real-ip"
            ]
            var head = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n" +
                "Cookie: omc_session=\(cookie)\r\nConnection: close\r\n"
            for (key, value) in headers where !excluded.contains(key) && !connectionFields.contains(key)
                && !key.hasPrefix("x-forwarded-") {
                head += "\(key): \(value)\r\n"
            }
            if !body.isEmpty || headers["content-length"] != nil {
                head += "Content-Length: \(body.count)\r\n"
            }
            var wire = Data((head + "\r\n").utf8)
            wire.append(body)
            return wire
        }
    }

    static func recognizes(_ data: Data) -> Bool {
        let head = data.prefix(maxHeaders)
        guard let end = head.range(of: Data([13, 10])),
              let line = String(data: head[..<end.lowerBound], encoding: .utf8) else { return false }
        let fields = line.split(separator: " ")
        guard fields.count >= 2 else { return false }
        let path = fields[1].prefix { $0 != "?" }
        return path == prefix || path.hasPrefix(prefix + "/")
    }

    static func parse(_ data: Data) -> Request? {
        guard let end = data.range(of: headerEnd), end.upperBound <= maxHeaders,
              let head = String(data: data[..<end.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard first.count == 3, isToken(first[0]), !first[1].isEmpty,
              first[2] == "HTTP/1.1" || first[2] == "HTTP/1.0" else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), isToken(line[..<colon]) else { return nil }
            let key = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !value.utf8.contains(where: { ($0 < 32 && $0 != 9) || $0 == 127 }) else { return nil }
            if let prior = headers[key] {
                guard !["host", "content-length", "origin", "referer", "sec-fetch-site"].contains(key) else { return nil }
                headers[key] = prior + ", " + value
            } else {
                headers[key] = value
            }
        }
        // ThinkingProxy reads one Content-Length-framed request per connection.
        guard headers["transfer-encoding"] == nil, headers["upgrade"] == nil else { return nil }
        let bodyCount = data.endIndex - end.upperBound
        if let length = headers["content-length"] {
            guard !length.isEmpty, length.utf8.allSatisfy({ (48...57).contains($0) }),
                  Int(length) == bodyCount else { return nil }
        } else if bodyCount != 0 {
            return nil
        }
        return Request(method: String(first[0]), target: String(first[1]), headers: headers,
                       body: Data(data[end.upperBound...]))
    }

    private static func isToken(_ value: Substring) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) ||
                "!#$%&'*+-.^_`|~".utf8.contains($0)
        }
    }

    /// Checking the peer alone isn't enough for an API that adds credentials.
    /// Only the static entry shell can be opened from another origin.
    static func permits(_ request: Request, loopback: Bool, port: UInt16) -> Bool {
        guard loopback, let host = request.headers["host"]?.lowercased(),
              ["127.0.0.1:\(port)", "localhost:\(port)"].contains(host) else { return false }
        let origin = "http://\(host)"
        if let supplied = request.headers["origin"], supplied != origin { return false }
        let localSite = request.headers["sec-fetch-site"].map { $0 == "same-origin" || $0 == "none" } ?? true
        let localReferer = request.headers["referer"].map { $0 == origin || $0.hasPrefix(origin + "/") } ?? true
        if localSite && localReferer { return true }

        let mode = request.headers["sec-fetch-mode"]
        let destination = request.headers["sec-fetch-dest"]
        let documentNavigation = mode == "navigate" && destination == "document"
        let legacyNavigation = mode == nil && (destination == nil || destination == "document")
        guard request.method == "GET", documentNavigation || legacyNavigation else { return false }
        let entry = route(method: request.method, target: request.target)
        return entry == .redirect || entry == .file(["index.html"])
    }

    static func route(method: String, target: String) -> Route {
        guard target.utf8.allSatisfy({ (33...126).contains($0) }), !target.contains("#") else { return .error(400) }
        let path = target.prefix { $0 != "?" }
        guard path == prefix || path.hasPrefix(prefix + "/") else { return .error(404) }
        if path == prefix { return method == "GET" ? .redirect : .error(405) }
        let remainder = path.dropFirst(prefix.count + 1)
        if remainder.isEmpty { return method == "GET" ? .file(["index.html"]) : .error(405) }
        let rawSegments = remainder.split(separator: "/", omittingEmptySubsequences: false)
        var segments: [String] = []
        for (index, segment) in rawSegments.enumerated() {
            // Preserve an API's trailing slash, but never normalize empty, dot or escaped separators.
            if segment.isEmpty, index == rawSegments.count - 1, rawSegments.first == "api" { continue }
            guard !segment.isEmpty, let decoded = segment.removingPercentEncoding,
                  decoded != ".", decoded != "..",
                  !decoded.contains(where: { "/\\%".contains($0) }),
                  decoded.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
                return .error(400)
            }
            segments.append(decoded)
        }
        if segments.first == "api" {
            guard rawSegments.first == "api", rawSegments.count > 1 else { return .error(404) }
            return .api(String(target.dropFirst(prefix.count)))
        }
        guard method == "GET" else { return .error(405) }
        switch segments {
        case ["context.json"]: return .context
        case ["console"]: return .console
        default: return .file(segments)
        }
    }

    static func fileURL(root: URL, segments: [String]) -> URL? {
        let root = root.resolvingSymlinksInPath()
        let file = segments.reduce(root) { $0.appendingPathComponent($1) }.resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path + "/"),
              (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
        return file
    }

    static func contentType(_ file: URL) -> String {
        switch file.pathExtension.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "json", "map": return "application/json"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "woff2": return "font/woff2"
        default: return "application/octet-stream"
        }
    }

    static func context(version: String, installed: Bool, running: Bool, engineVersion: String?, recording: Bool?,
                        models: [DroidProxyModelDefinition], accounts: [AuthAccount], usage: Data) -> Data {
        ControlAPI.encode([
            "version": version,
            "omc": ["installed": installed, "running": running, "version": engineVersion as Any? ?? NSNull(),
                    "recording": recording as Any? ?? NSNull(),
                    "consoleURL": consolePath],
            "models": models.map { ["id": $0.baseModel, "name": $0.displayName, "provider": $0.providerKey] },
            "accounts": accounts.map {
                ["provider": $0.type.rawValue, "id": $0.id, "label": $0.displayName,
                 "email": $0.email as Any? ?? NSNull(), "disabled": $0.isDisabled, "expired": $0.isExpired] as [String: Any]
            },
            "usage": (try? JSONSerialization.jsonObject(with: usage)) ?? NSNull()
        ])
    }

    static func validCookie(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy {
            $0 == 0x21 || (0x23...0x2B).contains($0) || (0x2D...0x3A).contains($0) ||
                (0x3C...0x5B).contains($0) || (0x5D...0x7E).contains($0)
        }
    }

    static func consoleResponse(port: Int, cookie: String, localhost: Bool = false) -> Data? {
        guard OhMyCPA.preferredPorts.contains(port), validCookie(cookie) else { return nil }
        return response(302, headers: [
            "Location": "http://\(localhost ? "localhost" : "127.0.0.1"):\(port)/",
            "Set-Cookie": "omc_session=\(cookie); Path=/; HttpOnly; SameSite=Lax"
        ])
    }

    static func error(_ status: Int, _ message: String) -> Data {
        response(status, headers: ["Content-Type": "application/json"], body: ControlAPI.encode(["error": message]))
    }

    enum UnavailableReason: String {
        case notInstalled = "not_installed"
        case starting
        case failed

        var message: String {
            switch self {
            case .notInstalled: return "Install the usage dashboard in DroidProxy Settings."
            case .starting: return "Oh My CPA is starting. Try again shortly."
            case .failed: return "Oh My CPA is unavailable. Check the usage dashboard button in DroidProxy Settings."
            }
        }
    }

    static func unavailable(_ reason: UnavailableReason, message: String? = nil) -> Data {
        response(503, headers: ["Content-Type": "application/json"],
                 body: ControlAPI.encode(["error": message ?? reason.message, "reason": reason.rawValue]))
    }

    static func response(_ status: Int, headers: [String: String] = [:], body: Data = Data()) -> Data {
        let phrase = status == 302 ? "Found" : (status == 502 ? "Bad Gateway" : ThinkingProxy.reasonPhrase(for: status))
        var head = "HTTP/1.1 \(status) \(phrase)\r\nCache-Control: no-store\r\n" +
            "X-Content-Type-Options: nosniff\r\nCross-Origin-Resource-Policy: same-origin\r\nReferrer-Policy: same-origin\r\n" +
            "Content-Length: \(body.count)\r\nConnection: close\r\n"
        for (key, value) in headers.sorted(by: { $0.key < $1.key }) { head += "\(key): \(value)\r\n" }
        var wire = Data((head + "\r\n").utf8)
        wire.append(body)
        return wire
    }
}
