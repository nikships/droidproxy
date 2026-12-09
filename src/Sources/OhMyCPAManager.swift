import AppKit
import Foundation

/// Installs, runs, updates and removes the optional Oh My CPA console, and
/// signs the browser in when the dashboard opens. See `OhMyCPA` for the pure
/// parts and file layout.
@MainActor
final class OhMyCPAManager: ObservableObject {
    enum InstallStep: Equatable {
        case checking
        case downloading(fraction: Double)
        case verifying
        case restartingBackend
        case starting
    }

    enum Phase: Equatable {
        case notInstalled
        case stopped
        case installing(InstallStep)
        case starting
        case running
        case failed(String)
    }

    @Published private(set) var phase: Phase
    @Published private(set) var installedVersion: String?
    @Published private(set) var latestVersion: String?
    @Published private(set) var droidConnected = false
    @Published private(set) var droidAvailable = false

    let paths: OhMyCPA.Paths
    /// Restarts CLIProxyAPI when its launch key differs from the console's.
    var applyBackendKey: () async -> Bool = { true }
    /// ThinkingProxy's port while it accepts connections, for the sign-in hand-off.
    var proxyPort: () -> UInt16? = { nil }

    private var process: Process?
    private var stopping = false
    private var session: (cookie: HTTPCookie, fetched: Date)?
    private var lastUpdateCheck: Date?
    private var busy = false

    private static let healthTimeout: TimeInterval = 45
    private static let updateCheckInterval: TimeInterval = 6 * 3600

    init(paths: OhMyCPA.Paths = .default) {
        self.paths = paths
        phase = paths.isInstalled ? .stopped : .notInstalled
        installedVersion = paths.installedVersion
        refreshDroidState()
    }

    var isInstalled: Bool { paths.isInstalled }
    var settings: OhMyCPA.Settings? { paths.readEnvironment() }

    var updateAvailable: Bool {
        guard let latestVersion, let installedVersion else { return false }
        return OhMyCPA.isVersion(latestVersion, newerThan: installedVersion)
    }

    var isBusy: Bool {
        switch phase {
        case .installing, .starting: return true
        default: return false
        }
    }

    // MARK: Dashboard

    enum OpenResult: Equatable {
        case signedIn
        /// The browser opened the sign-in page and the key is on the clipboard.
        case keyCopied
        case failed(String)
    }

    /// Starts the console if needed, then opens it in the browser already
    /// signed in.
    @discardableResult
    func openDashboard() async -> OpenResult {
        guard isInstalled else { return .failed("Oh My CPA isn't installed.") }
        guard await start() else {
            if case .failed(let reason) = phase { return .failed(reason) }
            return .failed("Oh My CPA didn't start.")
        }
        guard let settings else { return .failed("Oh My CPA's settings file is missing.") }
        checkForUpdateInBackground()

        if let cookie = await sessionCookie(settings: settings),
           let port = proxyPort(),
           let ticket = OhMyCPAHandoff.shared.issue(
               cookie: OhMyCPAHandoff.setCookieValue(from: cookie),
               location: settings.dashboardURL
           ),
           let url = URL(string: "http://127.0.0.1:\(port)\(OhMyCPAHandoff.path)?ticket=\(ticket)") {
            NSWorkspace.shared.open(url)
            return .signedIn
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(settings.managementKey, forType: .string)
        NSWorkspace.shared.open(settings.dashboardURL)
        return .keyCopied
    }

    func copySignInKey() -> Bool {
        guard let key = settings?.managementKey else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(key, forType: .string)
    }

    private func sessionCookie(settings: OhMyCPA.Settings) async -> HTTPCookie? {
        if let session, let expires = session.cookie.expiresDate,
           expires.timeIntervalSinceNow > 24 * 3600 {
            return session.cookie
        }
        var request = URLRequest(url: settings.loginURL, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["password": settings.managementKey, "remember": true])
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        let urlSession = URLSession(configuration: config)
        defer { urlSession.finishTasksAndInvalidate() }
        do {
            let (_, response) = try await urlSession.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                NSLog("[OhMyCPA] Sign-in returned HTTP %d", (response as? HTTPURLResponse)?.statusCode ?? -1)
                return nil
            }
            let fields = http.allHeaderFields.reduce(into: [String: String]()) { result, pair in
                if let key = pair.key as? String, let value = pair.value as? String { result[key] = value }
            }
            let cookie = HTTPCookie.cookies(withResponseHeaderFields: fields, for: settings.loginURL)
                .first { $0.name == "omc_session" }
            if let cookie { session = (cookie, Date()) }
            return cookie
        } catch {
            NSLog("[OhMyCPA] Sign-in failed: %@", error.localizedDescription)
            return nil
        }
    }

    // MARK: Install and update

    /// Downloads and verifies the latest release, writes the settings on first
    /// install (an update keeps both keys and the data), points CLIProxyAPI at
    /// the console's key, and starts it.
    func install(connectDroid: Bool) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        let wasRunning = process?.isRunning == true
        do {
            phase = .installing(.checking)
            let release = try await fetchLatestRelease()
            latestVersion = release.version

            phase = .installing(.downloading(fraction: 0))
            let workDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("droidproxy-omc-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: workDir) }

            let archive = try await OhMyCPADownloader.download(release.assetURL, to: workDir.appendingPathComponent(release.assetName)) { [weak self] fraction in
                Task { @MainActor in
                    guard let self, case .installing(.downloading) = self.phase else { return }
                    self.phase = .installing(.downloading(fraction: fraction))
                }
            }

            phase = .installing(.verifying)
            let (sumsData, _) = try await URLSession.shared.data(for: Self.githubRequest(release.checksumsURL))
            guard let expected = OhMyCPA.checksum(for: release.assetName, in: String(decoding: sumsData, as: UTF8.self)) else {
                throw InstallError("The release's checksums.txt has no entry for \(release.assetName).")
            }
            let actual = try OhMyCPA.sha256Hex(of: archive)
            guard actual == expected, release.digest == nil || release.digest == actual else {
                throw InstallError("The download doesn't match its published SHA-256. Nothing was installed.")
            }
            let extracted = try Self.extractBinary(archive: archive, into: workDir)

            if wasRunning { stopNow() }
            try placeFiles(binary: extracted, version: release.version)
            installedVersion = release.version

            phase = .installing(.restartingBackend)
            if !(await applyBackendKey()) {
                throw InstallError("DroidProxy's backend didn't restart. Start the server, then open Oh My CPA again.")
            }

            phase = .installing(.starting)
            guard await start() else { return false }
            if connectDroid, droidAvailable { _ = await self.connectDroid() }
            return true
        } catch {
            NSLog("[OhMyCPA] Install failed: %@", error.localizedDescription)
            phase = .failed((error as? InstallError)?.message ?? error.localizedDescription)
            if !isInstalled { installedVersion = nil }
            return false
        }
    }

    private func placeFiles(binary: URL, version: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: paths.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: paths.root.path)
        try fm.createDirectory(at: paths.data, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        if fm.fileExists(atPath: paths.binary.path) { try fm.removeItem(at: paths.binary) }
        try fm.moveItem(at: binary, to: paths.binary)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: paths.binary.path)
        removexattr(paths.binary.path, "com.apple.quarantine", 0)

        let existing = try? String(contentsOf: paths.env, encoding: .utf8)
        let settings: OhMyCPA.Settings
        if let existing, let current = OhMyCPA.Settings(env: OhMyCPA.parseEnv(existing)) {
            settings = current
        } else {
            guard let master = OhMyCPA.randomHex(), let management = OhMyCPA.randomHex(),
                  let port = OhMyCPA.firstFreePort() else {
                throw InstallError("No free local port between 8320 and 8339 for Oh My CPA.")
            }
            settings = OhMyCPA.Settings(port: port, masterKey: master, managementKey: management)
        }
        try writeEnv(OhMyCPA.renderEnv(settings, existing: existing))
        try version.write(to: paths.version, atomically: true, encoding: .utf8)
    }

    private func writeEnv(_ text: String) throws {
        try text.write(to: paths.env, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.env.path)
    }

    private static func extractBinary(archive: URL, into directory: URL) throws -> URL {
        let output = directory.appendingPathComponent("extract", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", archive.path, "-C", output.path, "oh-my-cpa"]
        tar.standardOutput = FileHandle.nullDevice
        tar.standardError = FileHandle.nullDevice
        try tar.run()
        tar.waitUntilExit()
        let binary = output.appendingPathComponent("oh-my-cpa")
        guard tar.terminationStatus == 0, FileManager.default.isExecutableFile(atPath: binary.path) else {
            throw InstallError("The release archive didn't contain the oh-my-cpa program.")
        }
        return binary
    }

    private static func githubRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("DroidProxy", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func fetchLatestRelease() async throws -> OhMyCPA.Release {
        var request = Self.githubRequest(OhMyCPA.latestReleaseAPI)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw InstallError("GitHub answered HTTP \(http.statusCode) for the latest Oh My CPA release. Try again in a minute.")
        }
        guard let release = OhMyCPA.parseRelease(data) else {
            throw InstallError("The latest Oh My CPA release has no macOS (Apple silicon) build.")
        }
        return release
    }

    func checkForUpdateInBackground() {
        if let lastUpdateCheck, Date().timeIntervalSince(lastUpdateCheck) < Self.updateCheckInterval { return }
        lastUpdateCheck = Date()
        Task {
            if let release = try? await fetchLatestRelease() { latestVersion = release.version }
        }
    }

    // MARK: Process

    func startIfInstalled() {
        guard isInstalled, process == nil, !busy else { return }
        Task { _ = await start() }
    }

    /// Starts the console (or confirms it is up) and waits until it answers
    /// its health check.
    func start() async -> Bool {
        guard isInstalled else { phase = .notInstalled; return false }
        if let process, process.isRunning, phase == .running { return true }
        guard var settings else {
            phase = .failed("Oh My CPA's settings file (~/.droidproxy/oh-my-cpa/.env) is unreadable. Reinstall to recreate it.")
            return false
        }
        if process?.isRunning != true {
            Self.killOrphans(of: paths.binary.path)
            if !OhMyCPA.isPortFree(settings.port) {
                guard let port = OhMyCPA.firstFreePort() else {
                    phase = .failed("Every port from 8320 to 8339 is taken, so Oh My CPA can't start.")
                    return false
                }
                NSLog("[OhMyCPA] Port %d is taken; moving to %d", settings.port, port)
                settings.port = port
                do {
                    try writeEnv(OhMyCPA.renderEnv(settings, existing: try? String(contentsOf: paths.env, encoding: .utf8)))
                } catch {
                    phase = .failed("Couldn't update Oh My CPA's port: \(error.localizedDescription)")
                    return false
                }
                if droidConnected { _ = await connectDroid() }
            }
            phase = .starting
            do {
                try launch()
            } catch {
                phase = .failed("Oh My CPA didn't launch: \(error.localizedDescription)")
                return false
            }
        } else {
            phase = .starting
        }

        let deadline = Date().addingTimeInterval(Self.healthTimeout)
        while Date() < deadline {
            guard process?.isRunning == true else {
                if case .failed = phase { return false }
                phase = .failed(exitReason())
                return false
            }
            if let health = await Self.health(settings.healthURL), health.status == "ok" || health.status == "degraded" {
                phase = .running
                if let version = health.version.map(OhMyCPA.normalizedVersion), version != installedVersion {
                    installedVersion = version
                }
                return true
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        phase = .failed("Oh My CPA didn't answer within \(Int(Self.healthTimeout)) seconds. Its log is ~/.droidproxy/oh-my-cpa/oh-my-cpa.log.")
        stopNow()
        return false
    }

    private func launch() throws {
        FileManager.default.createFile(atPath: paths.log.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let log = try FileHandle(forWritingTo: paths.log)
        let proc = Process()
        proc.executableURL = paths.binary
        proc.currentDirectoryURL = paths.root
        var environment = ProcessInfo.processInfo.environment
        environment["OMCPA_ENV_FILE"] = paths.env.path
        proc.environment = environment
        proc.standardOutput = log
        proc.standardError = log
        proc.terminationHandler = { [weak self] finished in
            try? log.close()
            let status = finished.terminationStatus
            Task { @MainActor in
                guard let self, self.process === finished else { return }
                self.process = nil
                if self.stopping {
                    self.stopping = false
                    if self.isInstalled, case .running = self.phase { self.phase = .stopped }
                    return
                }
                NSLog("[OhMyCPA] Exited with status %d", status)
                self.phase = .failed(self.exitReason())
            }
        }
        stopping = false
        try proc.run()
        process = proc
        NSLog("[OhMyCPA] Started (PID %d)", proc.processIdentifier)
    }

    private func exitReason() -> String {
        let log = (try? String(contentsOf: paths.log, encoding: .utf8)) ?? ""
        if let reason = OhMyCPA.failureReason(fromLog: log) { return "Oh My CPA stopped: \(reason)" }
        return "Oh My CPA stopped unexpectedly."
    }

    private static func health(_ url: URL) async -> OhMyCPA.Health? {
        var request = URLRequest(url: url, timeoutInterval: 2)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
        return try? JSONDecoder().decode(OhMyCPA.Health.self, from: data)
    }

    /// Stops the console and waits for it (SQLite closes cleanly on SIGTERM).
    func stopNow() {
        guard let process, process.isRunning else { self.process = nil; return }
        stopping = true
        process.terminate()
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline { usleep(50_000) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
        self.process = nil
        if isInstalled { phase = .stopped }
    }

    func restart() async {
        stopNow()
        _ = await start()
    }

    /// A console left behind by a crash keeps the port. Only processes running
    /// DroidProxy's own copy are killed, never another install.
    nonisolated static func killOrphans(of binaryPath: String) {
        let pgrep = Process()
        pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        pgrep.arguments = ["-x", "oh-my-cpa"]
        let pipe = Pipe()
        pgrep.standardOutput = pipe
        pgrep.standardError = FileHandle.nullDevice
        guard (try? pgrep.run()) != nil else { return }
        pgrep.waitUntilExit()
        let pids = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .split(whereSeparator: \.isNewline).compactMap { pid_t($0) }
        for pid in pids where pid != getpid() {
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
            let path = String(cString: buffer)
            guard URL(fileURLWithPath: path).resolvingSymlinksInPath().path ==
                    URL(fileURLWithPath: binaryPath).resolvingSymlinksInPath().path else { continue }
            NSLog("[OhMyCPA] Stopping a leftover console (PID %d)", pid)
            kill(pid, SIGTERM)
            for _ in 0..<40 where kill(pid, 0) == 0 { usleep(50_000) }
            if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
        }
    }

    // MARK: Uninstall

    func uninstall() async {
        stopNow()
        if droidConnected { _ = await disconnectDroid() }
        do {
            try FileManager.default.removeItem(at: paths.root)
        } catch {
            NSLog("[OhMyCPA] Uninstall couldn't remove %@: %@", paths.root.path, error.localizedDescription)
        }
        session = nil
        installedVersion = nil
        phase = .notInstalled
        // CLIProxyAPI keeps the old key until its next start; nothing else knows it.
    }

    // MARK: Droid MCP

    func refreshDroidState() {
        droidAvailable = OhMyCPA.droidExecutable() != nil
        let registered = OhMyCPA.droidMCPURL(configData: try? Data(contentsOf: OhMyCPA.droidMCPConfig))
        droidConnected = registered != nil && registered == settings?.mcpURL
    }

    /// Registers the console's MCP endpoint with Droid (`droid mcp add`), so
    /// any Droid session can ask about requests, spend and quota.
    func connectDroid() async -> Bool {
        guard let droid = OhMyCPA.droidExecutable(), let settings else { return false }
        _ = await Self.run(droid, ["mcp", "remove", OhMyCPA.droidServerName])
        let ok = await Self.run(droid, OhMyCPA.droidAddArguments(settings: settings))
        refreshDroidState()
        return ok && droidConnected
    }

    func disconnectDroid() async -> Bool {
        guard let droid = OhMyCPA.droidExecutable() else { return false }
        let ok = await Self.run(droid, ["mcp", "remove", OhMyCPA.droidServerName])
        refreshDroidState()
        return ok
    }

    private nonisolated static func run(_ executable: URL, _ arguments: [String]) async -> Bool {
        await withCheckedContinuation { continuation in
            let proc = Process()
            proc.executableURL = executable
            proc.arguments = arguments
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            proc.terminationHandler = { continuation.resume(returning: $0.terminationStatus == 0) }
            do { try proc.run() } catch { continuation.resume(returning: false) }
        }
    }
}

private struct InstallError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// A download with progress, written straight to `destination`.
private final class OhMyCPADownloader: NSObject, URLSessionDownloadDelegate {
    private let destination: URL
    private let progress: (Double) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var lastReported = -1.0

    private init(destination: URL, progress: @escaping (Double) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    static func download(_ url: URL, to destination: URL, progress: @escaping (Double) -> Void) async throws -> URL {
        let delegate = OhMyCPADownloader(destination: destination, progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { continuation in
            delegate.continuation = continuation
            var request = URLRequest(url: url, timeoutInterval: 60)
            request.setValue("DroidProxy", forHTTPHeaderField: "User-Agent")
            session.downloadTask(with: request).resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        if fraction - lastReported >= 0.01 || fraction >= 1 {
            lastReported = fraction
            progress(fraction)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            continuation?.resume(throwing: InstallError("The download failed with HTTP \(http.statusCode)."))
            continuation = nil
            return
        }
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            continuation?.resume(returning: destination)
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        continuation?.resume(throwing: InstallError("The download failed: \(error.localizedDescription)"))
        continuation = nil
    }
}
