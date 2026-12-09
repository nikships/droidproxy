import Foundation
import XCTest
@testable import CLIProxyMenuBar

final class DashboardAPITests: XCTestCase {
    private let prefix = DashboardAPI.prefix

    func testDashboardRoutesAndPreservesAPIQueryBytes() {
        XCTAssertEqual(DashboardAPI.route(method: "GET", target: prefix), .redirect)
        XCTAssertEqual(DashboardAPI.route(method: "GET", target: prefix + "/"), .file(["index.html"]))
        XCTAssertEqual(DashboardAPI.route(method: "GET", target: prefix + "/fonts/type.woff2?v=2"), .file(["fonts", "type.woff2"]))
        XCTAssertEqual(DashboardAPI.route(method: "GET", target: prefix + "/context.json"), .context)
        XCTAssertEqual(DashboardAPI.route(method: "GET", target: prefix + "/console"), .console)
        XCTAssertEqual(DashboardAPI.route(method: "POST", target: prefix + "/console"), .error(405))
        XCTAssertEqual(DashboardAPI.route(method: "PATCH", target: prefix + "/api/v1/usage/x?x=a%2Bb&x=a+b&flag"),
                       .api("/api/v1/usage/x?x=a%2Bb&x=a+b&flag"))
        XCTAssertFalse(DashboardAPI.recognizes(Data("GET \(prefix)-other/ HTTP/1.1\r\n".utf8)))
    }

    func testRejectsUnsafePathComponentsAndSymlinksOutsideBundleResources() throws {
        for suffix in ["/../x", "/%2E%2E/x", "/a/%2f", "/a/%5C", "/%252e%252e/x", "/api/../x",
                       "/a//b", "/a%00b", "/a#b", "/bad%escape"] {
            XCTAssertEqual(DashboardAPI.route(method: "GET", target: prefix + suffix), .error(400), suffix)
        }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dashboard = temp.appendingPathComponent("dashboard")
        let outside = temp.appendingPathComponent("outside")
        defer { try? FileManager.default.removeItem(at: temp) }
        try FileManager.default.createDirectory(at: dashboard, withIntermediateDirectories: true)
        try Data().write(to: outside)
        try Data().write(to: dashboard.appendingPathComponent("index.html"))
        try FileManager.default.createSymbolicLink(at: dashboard.appendingPathComponent("link"), withDestinationURL: outside)
        XCTAssertNil(DashboardAPI.fileURL(root: dashboard, segments: ["link"]))
        XCTAssertEqual(DashboardAPI.fileURL(root: dashboard, segments: ["index.html"])?.lastPathComponent, "index.html")
        XCTAssertEqual(DashboardAPI.contentType(URL(fileURLWithPath: "type.woff2")), "font/woff2")
    }

    func testRejectsRequestsOutsideDashboardOrigin() throws {
        func request(_ headers: String) throws -> DashboardAPI.Request {
            try XCTUnwrap(DashboardAPI.parse(Data("GET \(prefix)/api/healthz HTTP/1.1\r\n\(headers)\r\n".utf8)))
        }
        let local = "Host: 127.0.0.1:8317\r\n"
        let browser = try request(local + "Sec-Fetch-Site: same-origin\r\nOrigin: http://127.0.0.1:8317\r\n")
        XCTAssertTrue(DashboardAPI.permits(browser, loopback: true, port: 8317))
        XCTAssertFalse(DashboardAPI.permits(browser, loopback: false, port: 8317))
        for headers in [local + "Sec-Fetch-Site: same-site\r\n", local + "Origin: http://127.0.0.1:8320\r\n",
                        local + "Referer: https://example.org/\r\n", "Host: example.org:8317\r\n"] {
            XCTAssertFalse(DashboardAPI.permits(try request(headers), loopback: true, port: 8317))
        }
    }

    private func permitsNavigation(_ suffix: String, _ headers: [String], method: String = "GET",
                                   host: String = "127.0.0.1:8317", loopback: Bool = true) throws -> Bool {
        let lines = ["\(method) \(prefix)\(suffix) HTTP/1.1", "Host: \(host)"] + headers + ["", ""]
        let request = try XCTUnwrap(DashboardAPI.parse(Data(lines.joined(separator: "\r\n").utf8)))
        return DashboardAPI.permits(request, loopback: loopback, port: 8317)
    }

    func testAllowsTopLevelEntryNavigationFromAnotherOrigin() throws {
        XCTAssertTrue(try permitsNavigation("/", ["Sec-Fetch-Site: cross-site", "Sec-Fetch-Mode: navigate",
                                                  "Sec-Fetch-User: ?1", "Sec-Fetch-Dest: document"]))
        for suffix in ["", "/", "/index.html"] {
            for (site, referer) in [("cross-site", "https://example.org/"), ("same-site", "http://127.0.0.1:8320/")] {
                let headers = ["Sec-Fetch-Mode: navigate", "Sec-Fetch-Dest: document", "Sec-Fetch-User: ?1",
                               "Sec-Fetch-Site: \(site)", "Referer: \(referer)"]
                XCTAssertTrue(try permitsNavigation(suffix, headers), "\(site) \(prefix)\(suffix)")
            }
        }
        XCTAssertTrue(try permitsNavigation("/", ["Referer: https://example.org/"], host: "localhost:8317"))
    }

    func testEntryExceptionPreservesLoopbackHostOriginAndNavigationChecks() throws {
        let navigation = ["Sec-Fetch-Mode: navigate", "Sec-Fetch-Dest: document", "Sec-Fetch-Site: cross-site"]
        XCTAssertFalse(try permitsNavigation("/", navigation, loopback: false))
        XCTAssertFalse(try permitsNavigation("/", navigation, host: "example.org:8317"))
        XCTAssertFalse(try permitsNavigation("/", navigation + ["Origin: https://example.org"]))
        XCTAssertFalse(try permitsNavigation("/", navigation, method: "POST"))
        for metadata in [["Sec-Fetch-Mode: cors", "Sec-Fetch-Dest: empty"],
                         ["Sec-Fetch-Mode: no-cors", "Sec-Fetch-Dest: empty"],
                         ["Sec-Fetch-Mode: navigate", "Sec-Fetch-Dest: iframe"],
                         ["Sec-Fetch-Mode: navigate"],
                         ["Sec-Fetch-Dest: iframe"]] {
            XCTAssertFalse(try permitsNavigation("/", metadata + ["Sec-Fetch-Site: cross-site"]), "\(metadata)")
        }
        XCTAssertFalse(try permitsNavigation("/", ["Sec-Fetch-Mode: cors", "Referer: https://example.org/"]))
    }

    func testForeignNavigationAndFetchRemainBlockedOutsideEntryRoutes() throws {
        for suffix in ["/context.json", "/console", "/api/healthz", "/app.js"] {
            for metadata in [["Sec-Fetch-Mode: navigate", "Sec-Fetch-Dest: document"],
                             ["Sec-Fetch-Mode: cors", "Sec-Fetch-Dest: empty"]] {
                XCTAssertFalse(try permitsNavigation(suffix, metadata + ["Sec-Fetch-Site: cross-site"]),
                               "\(prefix)\(suffix) \(metadata)")
            }
            XCTAssertFalse(try permitsNavigation(suffix, ["Referer: https://example.org/"]))
        }
    }

    func testProxyRequestKeepsBinaryBodyAndUsesOnlyServerCredentials() throws {
        var raw = Data("""
            PUT \(prefix)/api/example?x=%2B HTTP/1.1\r
            Host: 127.0.0.1:8317\r
            Accept: text/event-stream\r
            Content-Type: application/octet-stream\r
            Content-Length: 2\r
            Cookie: omc_session=client\r
            Authorization: Bearer client\r
            Connection: keep-alive, x-hop\r
            X-Hop: client\r
            \r\n
            """.utf8)
        raw.append(contentsOf: [0xff, 0x00])
        let request = try XCTUnwrap(DashboardAPI.parse(raw))
        let upstream = request.upstreamRequest(path: "/api/example?x=%2B", port: 8320, cookie: "server")
        let separator = try XCTUnwrap(upstream.range(of: DashboardAPI.headerEnd))
        let headers = String(decoding: upstream[..<separator.lowerBound], as: UTF8.self)
        XCTAssertTrue(headers.hasPrefix("PUT /api/example?x=%2B HTTP/1.1\r\nHost: 127.0.0.1:8320\r\n"))
        XCTAssertTrue(headers.contains("Cookie: omc_session=server\r\n"))
        XCTAssertTrue(headers.contains("accept: text/event-stream\r\n"))
        XCTAssertFalse(headers.contains("client"))
        XCTAssertEqual(upstream.suffix(2), Data([0xff, 0x00]))
        let bad = "PUT \(prefix)/api/foo HTTP/1.1\r\nHost: 127.0.0.1:8317\r\nContent-Length: 2\r\n\r\nx"
        XCTAssertNil(DashboardAPI.parse(Data(bad.utf8)))
    }

    func testContextMatchesContractIncludingUnchangedUsageObjectAndNulls() throws {
        let usage = Data(#"{"accounts":[{"provider":"codex","windows":[{"remaining_percent":34.5}]}]}"#.utf8)
        let model = try XCTUnwrap(DroidProxyModelCatalog.definitions.first)
        let account = AuthAccount(id: "seat.json", email: nil, login: nil, type: .codex, expired: nil,
                                  filePath: URL(fileURLWithPath: "/private/credentials.json"), isDisabled: true,
                                  organizationName: nil, claudeSeatLabel: nil)
        let data = DashboardAPI.context(version: "1.2.3", installed: false, running: false, engineVersion: nil, recording: nil,
                                        models: [model], accounts: [account], usage: usage)
        let context = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(context.keys), ["version", "omc", "models", "accounts", "usage"])
        XCTAssertEqual(context["version"] as? String, "1.2.3")
        XCTAssertEqual(context["omc"] as? NSDictionary, ["installed": false, "running": false, "version": NSNull(),
                                                        "recording": NSNull(), "consoleURL": prefix + "/console"])
        XCTAssertEqual(context["models"] as? [[String: String]], [["id": model.baseModel, "name": model.displayName,
                                                                  "provider": model.providerKey]])
        XCTAssertEqual(context["accounts"] as? [NSDictionary], [["provider": "codex", "id": "seat.json", "label": "seat.json",
                                                                  "email": NSNull(), "disabled": true, "expired": false]])
        XCTAssertEqual(context["usage"] as? NSDictionary, try JSONSerialization.jsonObject(with: usage) as? NSDictionary)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("credentials.json"))
    }

    func testContextSeparatesRecordingFromEngineLiveness() throws {
        for recording in [true, false] {
            let data = DashboardAPI.context(version: "1", installed: true, running: true, engineVersion: "0.4.25",
                                            recording: recording, models: [], accounts: [], usage: Data("{}".utf8))
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let omc = try XCTUnwrap(root["omc"] as? [String: Any])
            XCTAssertEqual(omc["running"] as? Bool, true)
            XCTAssertEqual(omc["recording"] as? Bool, recording)
        }
    }

    func testUnavailableReasonsAreMachineReadable() throws {
        let cases: [(DashboardAPI.UnavailableReason, String)] = [
            (.notInstalled, "not_installed"), (.starting, "starting"), (.failed, "failed")
        ]
        for (state, reason) in cases {
            let wire = DashboardAPI.unavailable(state)
            XCTAssertTrue(String(decoding: wire, as: UTF8.self).hasPrefix("HTTP/1.1 503 Service Unavailable\r\n"))
            let separator = try XCTUnwrap(wire.range(of: DashboardAPI.headerEnd))
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(wire[separator.upperBound...])) as? [String: String])
            XCTAssertEqual(body["reason"], reason)
            XCTAssertFalse(try XCTUnwrap(body["error"]).isEmpty)
        }
    }

    func testConsoleRedirectSetsOnlyHostScopedSessionCookie() throws {
        let wire = String(decoding: try XCTUnwrap(DashboardAPI.consoleResponse(port: 8330, cookie: "signed.value")), as: UTF8.self)
        XCTAssertTrue(wire.hasPrefix("HTTP/1.1 302 Found\r\n"))
        XCTAssertTrue(wire.contains("Location: http://127.0.0.1:8330/\r\n"))
        XCTAssertTrue(wire.contains("Set-Cookie: omc_session=signed.value; Path=/; HttpOnly; SameSite=Lax\r\n"))
        XCTAssertTrue(wire.contains("Cache-Control: no-store\r\n"))
        XCTAssertTrue(wire.hasSuffix("\r\n\r\n"))
        XCTAssertNil(DashboardAPI.consoleResponse(port: 8318, cookie: "signed"))
        XCTAssertNil(DashboardAPI.consoleResponse(port: 8330, cookie: "bad\r\nvalue"))
    }
}
