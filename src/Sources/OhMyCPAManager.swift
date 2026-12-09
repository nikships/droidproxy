import AppKit
import Foundation

/// Installs, runs, updates and removes the optional dashboard engine, and manages
/// its server-side session. See `OhMyCPA` for the pure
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

    enum ReleaseAction: Equatable {
        case install
        case update(String)

        var updateVersion: String? {
            if case .update(let version) = self { return version }
            return nil
        }
    }

    struct ReleaseProgress: Equatable {
        let action: ReleaseAction
        let step: InstallStep
    }

    struct ReleaseFailure: Equatable {
        let action: ReleaseAction
        let reason: String
    }

    enum Phase: Equatable {
        case notInstalled
        case stopped
        case starting
        case running
        case failed(String)
    }

    @Published private(set) var phase: Phase
    @Published private(set) var installedVersion: String?
    @Published private(set) var latestVersion: String?
    @Published private(set) var releaseProgress: ReleaseProgress?
    @Published private(set) var releaseFailure: ReleaseFailure?
    @Published private var removing = false
    @Published private(set) var openingError: String?

    let paths: OhMyCPA.Paths
    /// Restarts CLIProxyAPI when its launch key differs from the console's.
    var applyBackendKey: () async -> Bool = { true }
    var backendRunning: () -> Bool = { true }
    var installationChanged: () -> Void = {}
    var proxyPort: () -> UInt16? = { nil }

    private var process: Process?
    private var startTask: Task<Bool, Never>?
    private var session: (grant: APISession, expires: Date)?
    private var login: (id: UUID, task: Task<(APISession, Date)?, Never>)?
    private var runningSettings: OhMyCPA.Settings?
    private var ready = false
    private var lastUpdateCheck: Date?
    private let latestReleaseURL: URL

    private static let healthTimeout: TimeInterval = 45
    private static let updateCheckInterval: TimeInterval = 6 * 3600

    init(paths: OhMyCPA.Paths = .default, latestReleaseURL: URL = OhMyCPA.latestReleaseAPI) {
        self.paths = paths
        self.latestReleaseURL = latestReleaseURL
        phase = paths.isInstalled ? .stopped : .notInstalled
        installedVersion = paths.installedVersion
    }

    var isInstalled: Bool { paths.isInstalled }
    var isRunning: Bool { ready && process?.isRunning == true }

    var updateAvailable: Bool {
        guard let latestVersion, let installedVersion else { return false }
        return OhMyCPA.isVersion(latestVersion, newerThan: installedVersion)
    }

    var isBusy: Bool {
        releaseProgress != nil || removing || phase == .starting
    }

    /// Live connection to the CPA backend, separate from the engine's HTTP liveness.
    func recordingStatus() async -> Bool? {
        guard isRunning, let process, let settings = runningSettings else { return nil }
        let health = await Self.health(settings.healthURL)
        guard self.process === process, isRunning else { return nil }
        return health?.cpaConnected
    }

    // MARK: Dashboard

    var dashboardURL: URL? {
        proxyPort().flatMap { URL(string: "http://127.0.0.1:\($0)\(DashboardAPI.prefix)/") }
    }

    @discardableResult
    func openDashboard() async -> Bool {
        openingError = nil
        guard await start() else { return false }
        checkForUpdateInBackground()
        guard let dashboardURL else {
            openingError = "Start the DroidProxy server to open the dashboard."
            return false
        }
        guard NSWorkspace.shared.open(dashboardURL) else {
            openingError = "Couldn't open the dashboard in your default browser."
            return false
        }
        return true
    }

    struct APISession: Equatable {
        let port: Int
        let cookie: String
    }

    func apiSession(rejected: APISession? = nil) async -> APISession? {
        guard isRunning, let settings = runningSettings else { return nil }
        if let session, session.expires > Date(), session.grant != rejected { return session.grant }
        session = nil
        let active: (id: UUID, task: Task<(APISession, Date)?, Never>)
        if let login {
            active = login
        } else {
            active = (UUID(), Task { await Self.signIn(settings) })
            login = active
        }
        let result = await active.task.value
        guard isRunning, runningSettings == settings else { return nil }
        if login?.id == active.id {
            login = nil
            if let (grant, expires) = result { session = (grant, expires) }
        }
        return session?.grant
    }

    private static func signIn(_ settings: OhMyCPA.Settings) async -> (APISession, Date)? {
        var request = URLRequest(url: settings.loginURL, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = ControlAPI.encode(["password": settings.managementKey, "remember": true])
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        let client = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        do {
            let (_, response) = try await client.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                NSLog("[OhMyCPA] Sign-in returned HTTP %d", (response as? HTTPURLResponse)?.statusCode ?? -1)
                return nil
            }
            let fields = http.allHeaderFields.reduce(into: [String: String]()) { result, pair in
                if let key = pair.key as? String, let value = pair.value as? String { result[key] = value }
            }
            guard let cookie = HTTPCookie.cookies(withResponseHeaderFields: fields, for: settings.loginURL)
                .first(where: { $0.name == "omc_session" && DashboardAPI.validCookie($0.value) }) else { return nil }
            return (APISession(port: settings.port, cookie: cookie.value),
                    cookie.expiresDate ?? Date().addingTimeInterval(300))
        } catch {
            NSLog("[OhMyCPA] Sign-in failed: %@", error.localizedDescription)
            return nil
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    // MARK: Install and update

    /// Downloads and verifies the latest release, writes the settings on first
    /// install (an update keeps both keys and the data), points CLIProxyAPI at
    /// the console's key, and starts it.
    func install(_ requestedAction: ReleaseAction = .install) async -> Bool {
        guard !isBusy else { return false }
        releaseFailure = nil
        guard backendRunning() else {
            releaseFailure = ReleaseFailure(action: requestedAction, reason: "Start the DroidProxy server first.")
            return false
        }
        var action = requestedAction
        releaseProgress = ReleaseProgress(action: action, step: .checking)
        defer { releaseProgress = nil }
        do {
            let release = try await fetchLatestRelease()
            latestVersion = release.version
            lastUpdateCheck = Date()
            if case .update = action {
                action = .update(release.version)
                if let installedVersion, !OhMyCPA.isVersion(release.version, newerThan: installedVersion) {
                    return await ensureStarted()
                }
            }

            releaseProgress = ReleaseProgress(action: action, step: .downloading(fraction: 0))
            let workDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("droidproxy-omc-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: workDir) }

            let archive = try await OhMyCPADownloader.download(release.assetURL, to: workDir.appendingPathComponent(release.assetName)) { [weak self, action] fraction in
                Task { @MainActor in
                    guard let self, case .downloading? = self.releaseProgress?.step else { return }
                    self.releaseProgress = ReleaseProgress(action: action, step: .downloading(fraction: fraction))
                }
            }

            releaseProgress = ReleaseProgress(action: action, step: .verifying)
            let (sumsData, sumsResponse) = try await URLSession.shared.data(for: Self.githubRequest(release.checksumsURL))
            guard (sumsResponse as? HTTPURLResponse)?.statusCode == 200 else {
                throw InstallError("Couldn't download the release's checksums.txt.")
            }
            let extracted = try await Task.detached(priority: .userInitiated) {
                guard let expected = OhMyCPA.checksum(for: release.assetName, in: String(decoding: sumsData, as: UTF8.self)) else {
                    throw InstallError("The release's checksums.txt has no entry for \(release.assetName).")
                }
                let actual = try OhMyCPA.sha256Hex(of: archive)
                guard actual == expected, release.digest == nil || release.digest == actual else {
                    throw InstallError("The download doesn't match its published SHA-256. Nothing was installed.")
                }
                return try Self.extractBinary(archive: archive, into: workDir)
            }.value

            let wasInstalled = isInstalled
            try placeFiles(binary: extracted, version: release.version)
            stopNow()
            installedVersion = release.version
            installationChanged()

            if !wasInstalled { releaseProgress = ReleaseProgress(action: action, step: .restartingBackend) }
            if !(await applyBackendKey()) {
                throw InstallError("DroidProxy's backend didn't restart. Start the server, then open Oh My CPA again.")
            }

            releaseProgress = ReleaseProgress(action: action, step: .starting)
            guard await ensureStarted() else {
                if case .failed(let reason) = phase { throw InstallError(reason) }
                throw InstallError("Oh My CPA did not start.")
            }
            return true
        } catch {
            NSLog("[OhMyCPA] Install failed: %@", error.localizedDescription)
            releaseFailure = ReleaseFailure(action: action, reason: error.localizedDescription)
            if !isInstalled { installedVersion = nil }
            return false
        }
    }

    private func placeFiles(binary: URL, version: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: paths.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: paths.root.path)
        try fm.createDirectory(at: paths.data, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        if fm.fileExists(atPath: paths.env.path) {
            guard paths.readEnvironment() != nil else {
                throw InstallError("Oh My CPA's .env is unreadable or missing required values. It was left unchanged.")
            }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.env.path)
        } else {
            guard let master = OhMyCPA.randomHex(), let management = OhMyCPA.randomHex() else {
                throw InstallError("Couldn't generate Oh My CPA's local keys.")
            }
            guard let port = OhMyCPA.firstFreePort() else {
                throw InstallError("No free local port between 8320 and 8339 for Oh My CPA.")
            }
            try writeEnv(OhMyCPA.renderEnv(.init(port: port, masterKey: master, managementKey: management)))
        }

        let staged = paths.root.appendingPathComponent(".oh-my-cpa-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: staged) }
        try fm.copyItem(at: binary, to: staged)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: staged.path)
        removexattr(staged.path, "com.apple.quarantine", 0)
        guard rename(staged.path, paths.binary.path) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        try version.write(to: paths.version, atomically: true, encoding: .utf8)
    }

    private func writeEnv(_ text: String) throws {
        try text.write(to: paths.env, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.env.path)
    }

    private nonisolated static func extractBinary(archive: URL, into directory: URL) throws -> URL {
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
        let values = try? binary.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard tar.terminationStatus == 0, values?.isRegularFile == true, values?.isSymbolicLink != true,
              FileManager.default.isExecutableFile(atPath: binary.path) else {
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
        var request = Self.githubRequest(latestReleaseURL)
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
        guard isInstalled else { return }
        if let lastUpdateCheck, Date().timeIntervalSince(lastUpdateCheck) < Self.updateCheckInterval { return }
        lastUpdateCheck = Date()
        Task {
            if let release = try? await fetchLatestRelease() { latestVersion = release.version }
        }
    }

    // MARK: Process

    func startIfInstalled() {
        guard isInstalled, process == nil, !isBusy, backendRunning() else { return }
        checkForUpdateInBackground()
        Task { _ = await start() }
    }

    /// Starts the console (or confirms it is up) and waits until it answers
    /// its health check.
    func start() async -> Bool {
        if isRunning { return true }
        guard releaseProgress == nil, !removing else { return false }
        return await ensureStarted()
    }

    private func ensureStarted() async -> Bool {
        guard isInstalled else { phase = .notInstalled; return false }
        guard backendRunning() else {
            phase = .failed("Start the DroidProxy server to open the dashboard.")
            return false
        }
        if isRunning { return true }
        if let startTask { return await startTask.value }
        guard var settings = paths.readEnvironment() else {
            phase = .failed("Oh My CPA's settings file (~/.droidproxy/oh-my-cpa/.env) is unreadable.")
            return false
        }
        if process?.isRunning != true {
            Self.killOrphans(of: paths.binary.path)
            guard let port = OhMyCPA.firstFreePort(preferring: settings.port) else {
                phase = .failed("Every port from 8320 to 8339 is taken, so Oh My CPA can't start.")
                return false
            }
            if port != settings.port {
                NSLog("[OhMyCPA] Port %d is taken; moving to %d", settings.port, port)
                settings.port = port
                do {
                    let existing = try String(contentsOf: paths.env, encoding: .utf8)
                    try writeEnv(OhMyCPA.setListenPort(port, in: existing))
                } catch {
                    phase = .failed("Couldn't update Oh My CPA's port: \(error.localizedDescription)")
                    return false
                }
            }
            phase = .starting
            do {
                try launch(settings)
            } catch {
                phase = .failed("Oh My CPA didn't launch: \(error.localizedDescription)")
                return false
            }
        }
        guard let process else { return false }
        let task = Task { await waitForHealth(process: process, settings: settings) }
        startTask = task
        let ready = await task.value
        if self.process === process { startTask = nil }
        return ready
    }

    private func waitForHealth(process: Process, settings: OhMyCPA.Settings) async -> Bool {
        let deadline = Date().addingTimeInterval(Self.healthTimeout)
        while !Task.isCancelled, self.process === process, Date() < deadline {
            guard process.isRunning else {
                if case .failed = phase { return false }
                phase = .failed(exitReason())
                return false
            }
            if let health = await Self.health(settings.healthURL), health.status == "ok" || health.status == "degraded" {
                guard self.process === process, process.isRunning, !Task.isCancelled else { return false }
                ready = true
                phase = .running
                if let version = health.version.map(OhMyCPA.normalizedVersion), version != installedVersion {
                    installedVersion = version
                }
                return true
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        guard self.process === process, !Task.isCancelled else { return false }
        stopNow()
        phase = .failed("Oh My CPA didn't answer within \(Int(Self.healthTimeout)) seconds. Its log is ~/.droidproxy/oh-my-cpa/oh-my-cpa.log.")
        return false
    }

    private func launch(_ settings: OhMyCPA.Settings) throws {
        guard FileManager.default.createFile(atPath: paths.log.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw InstallError("Couldn't create Oh My CPA's log.")
        }
        let log = try FileHandle(forWritingTo: paths.log)
        let proc = Process()
        proc.executableURL = paths.binary
        proc.currentDirectoryURL = paths.root
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("OMCPA_") && $0.key != "TZ" }
        environment["OMCPA_ENV_FILE"] = paths.env.path
        environment["OMCPA_LISTEN_ADDR"] = "127.0.0.1:\(settings.port)"
        proc.environment = environment
        proc.standardOutput = log
        proc.standardError = log
        proc.terminationHandler = { [weak self] finished in
            try? log.close()
            let status = finished.terminationStatus
            Task { @MainActor in
                guard let self, self.process === finished else { return }
                self.process = nil
                self.clearSession()
                self.startTask?.cancel()
                self.startTask = nil
                NSLog("[OhMyCPA] Exited with status %d", status)
                self.phase = .failed(self.exitReason())
            }
        }
        try proc.run()
        process = proc
        runningSettings = settings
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
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(OhMyCPA.Health.self, from: data)
    }

    /// Stops the console and waits for it (SQLite closes cleanly on SIGTERM).
    func stopNow() {
        startTask?.cancel()
        startTask = nil
        clearSession()
        defer {
            self.process = nil
            phase = isInstalled ? .stopped : .notInstalled
        }
        guard let process, process.isRunning else { self.process = nil; return }
        process.terminate()
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline { usleep(50_000) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
    }

    private func clearSession() {
        ready = false
        login?.task.cancel()
        login = nil
        session = nil
        runningSettings = nil
    }

    func restart() async {
        guard !isBusy else { return }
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
        guard !isBusy else { return }
        removing = true
        defer { removing = false }
        releaseFailure = nil
        openingError = nil
        stopNow()
        Self.killOrphans(of: paths.binary.path)
        do {
            try FileManager.default.removeItem(at: paths.root)
        } catch {
            phase = .failed("Couldn't remove Oh My CPA: \(error.localizedDescription)")
            installationChanged()
            return
        }
        installedVersion = nil
        latestVersion = nil
        lastUpdateCheck = nil
        installationChanged()
        guard await applyBackendKey() else {
            phase = .failed("Oh My CPA was removed, but DroidProxy's backend didn't restart.")
            return
        }
        phase = .notInstalled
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
