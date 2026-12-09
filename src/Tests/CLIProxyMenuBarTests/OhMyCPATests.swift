import Foundation
import XCTest
@testable import CLIProxyMenuBar

final class OhMyCPATests: XCTestCase {
    func testFreshEnvironmentPinsEngineAndBackendToLoopback() {
        let settings = OhMyCPA.Settings(port: 8320, masterKey: "master", managementKey: "management")
        let env = OhMyCPA.parseEnv(OhMyCPA.renderEnv(settings, timeZone: "UTC"))
        XCTAssertEqual(OhMyCPA.Settings(env: env), settings)
        XCTAssertEqual(env["OMCPA_LISTEN_ADDR"], "127.0.0.1:8320")
        XCTAssertEqual(env["OMCPA_CPA_BASE_URL"], "http://127.0.0.1:8318")
        XCTAssertEqual(env["OMCPA_UPDATER_ENABLED"], "false")
        XCTAssertEqual(env["OMCPA_DATA_DIR"], "./data")
    }

    func testEnvUsesUpstreamsFirstDefinitionAndQuotingRules() {
        let env = OhMyCPA.parseEnv("""
            # comment
            export OMCPA_MASTER_KEY='original#value' # keep this
            OMCPA_MASTER_KEY=ignored
            OMCPA_CPA_MANAGEMENT_KEY = management # comment
            OMCPA_LISTEN_ADDR="127.0.0.1:8323"
            """)
        XCTAssertEqual(OhMyCPA.Settings(env: env), .init(port: 8323, masterKey: "original#value", managementKey: "management"))
        XCTAssertNil(OhMyCPA.Settings(env: ["OMCPA_MASTER_KEY": "original"]))
    }

    func testEnvRenderNeverReplacesMasterKeyAndPortMigrationOnlyChangesListenLine() {
        let existing = "export OMCPA_MASTER_KEY='original#key' # comment\r\n" +
            "# user settings\r\nOTHER=custom\r\n\r\nexport OMCPA_LISTEN_ADDR=127.0.0.1:8320\r\n"
        let updated = OhMyCPA.setListenPort(8322, in: existing)
        XCTAssertEqual(updated, existing.replacingOccurrences(of: "export OMCPA_LISTEN_ADDR=127.0.0.1:8320",
                                                              with: "OMCPA_LISTEN_ADDR=127.0.0.1:8322"))
        let rendered = OhMyCPA.renderEnv(.init(port: 8321, masterKey: "do-not-rotate", managementKey: "new"),
                                         timeZone: "UTC", existing: existing)
        XCTAssertTrue(rendered.contains("export OMCPA_MASTER_KEY='original#key' # comment\r\n# user settings\r\nOTHER=custom"))
        XCTAssertEqual(OhMyCPA.parseEnv(rendered)["OMCPA_MASTER_KEY"], "original#key")
        XCTAssertEqual(OhMyCPA.parseEnv(rendered)["OMCPA_CPA_MANAGEMENT_KEY"], "new")
    }

    func testChecksumLooksUpExactAssetAndValidatesHex() {
        let asset = "oh-my-cpa_0.4.25_darwin_arm64.tar.gz"
        let valid = String(repeating: "A1", count: 32)
        let bad = String(repeating: "z", count: 64)
        let checksums = "\(valid)  \(asset).bak\n\(bad)  \(asset)\n\(valid)\t*\(asset)\r\n"
        XCTAssertEqual(OhMyCPA.checksum(for: asset, in: checksums), valid.lowercased())
        XCTAssertNil(OhMyCPA.checksum(for: "missing", in: checksums))
    }

    func testReleaseChoosesOnlyDarwinArm64AndMatchingChecksumAsset() throws {
        let root = "https://github.com/WizisCool/oh-my-cpa/releases/download/v0.4.25/"
        let arm = "oh-my-cpa_0.4.25_darwin_arm64.tar.gz"
        let digest = String(repeating: "ab", count: 32)
        let archive: [String: Any] = ["name": arm, "browser_download_url": root + arm,
                                      "digest": "sha256:" + digest, "size": 23_000_000]
        let checksum = ["name": "checksums.txt", "browser_download_url": root + "checksums.txt"]
        let intel = ["name": "oh-my-cpa_0.4.25_darwin_amd64.tar.gz"]
        func parse(_ assets: [[String: Any]]) throws -> OhMyCPA.Release? {
            OhMyCPA.parseRelease(try JSONSerialization.data(withJSONObject: ["tag_name": "v0.4.25", "assets": assets]))
        }
        let release = try XCTUnwrap(parse([intel, archive, checksum]))
        XCTAssertEqual(release.version, "0.4.25")
        XCTAssertEqual(release.assetName, arm)
        XCTAssertEqual(release.assetSize, 23_000_000)
        XCTAssertEqual(release.digest, digest)
        XCTAssertNil(try parse([intel, checksum]))
        XCTAssertNil(try parse([archive]))
        XCTAssertNil(try parse([archive, ["name": "checksums.txt", "browser_download_url": "https://example.org/checksums.txt"]]))
    }

    func testVersionComparisonAndPortPreference() {
        XCTAssertTrue(OhMyCPA.isVersion("v0.4.25", newerThan: "0.4.9"))
        XCTAssertFalse(OhMyCPA.isVersion("0.4.9", newerThan: "v0.4.25"))
        XCTAssertFalse(OhMyCPA.isVersion("v1.2.0", newerThan: "1.2"))
        XCTAssertFalse(OhMyCPA.isVersion("1.3.invalid", newerThan: "1.2.0"))
        XCTAssertEqual(OhMyCPA.firstFreePort(preferring: 8331) { $0 == 8331 || $0 == 8320 }, 8331)
        XCTAssertEqual(OhMyCPA.firstFreePort(preferring: 8331) { $0 == 8339 }, 8339)
        XCTAssertEqual(OhMyCPA.firstFreePort(preferring: 8318) { _ in true }, 8320)
        XCTAssertNil(OhMyCPA.firstFreePort { _ in false })
    }

    func testFailureReasonPrefersMostRecentUsefulErrorOverShutdownNoise() {
        XCTAssertEqual(OhMyCPA.failureReason(fromLog: """
            {"level":"ERROR","msg":"old error"}
            {"level":"error","msg":"cannot start","error":"bind failed"}
            {"level":"ERROR"}
            {"level":"INFO","msg":"shutting down"}
            """), "cannot start: bind failed")
        XCTAssertEqual(OhMyCPA.failureReason(fromLog: "line 1\nlast line\n"), "last line")
        XCTAssertNil(OhMyCPA.failureReason(fromLog: " \n"))
    }

    @MainActor
    func testFailedReleaseFetchRemembersUpdateActionWithoutChangingEngineState() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let paths = OhMyCPA.Paths(root: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: paths.binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: paths.binary.path)
        try Data().write(to: paths.env)
        try "0.4.25".write(to: paths.version, atomically: true, encoding: .utf8)

        let manager = OhMyCPAManager(paths: paths, latestReleaseURL: root.appendingPathComponent("invalid-release.json"))
        let succeeded = await manager.install(.update("0.4.26"))
        XCTAssertFalse(succeeded)
        XCTAssertEqual(manager.phase, .stopped)
        XCTAssertEqual(manager.installedVersion, "0.4.25")
        let failure = try XCTUnwrap(manager.releaseFailure)
        XCTAssertEqual(failure.action, .update("0.4.26"))
        XCTAssertNil(manager.releaseProgress)
        let retried = await manager.install(failure.action)
        XCTAssertFalse(retried)
        XCTAssertEqual(manager.releaseFailure?.action, .update("0.4.26"))
        XCTAssertEqual(manager.phase, .stopped)
    }
}
