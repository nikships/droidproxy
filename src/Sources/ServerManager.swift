import Foundation
import Combine
import AppKit

private struct RingBuffer<Element> {
    private var storage: [Element?]
    private var head = 0
    private var tail = 0
    private(set) var count = 0
    
    init(capacity: Int) {
        let safeCapacity = max(1, capacity)
        storage = Array(repeating: nil, count: safeCapacity)
    }
    
    mutating func append(_ element: Element) {
        let capacity = storage.count
        storage[tail] = element
        
        if count == capacity {
            head = (head + 1) % capacity
        } else {
            count += 1
        }
        
        tail = (tail + 1) % capacity
    }
    
    func elements() -> [Element] {
        let capacity = storage.count
        guard count > 0 else { return [] }
        
        var result: [Element] = []
        result.reserveCapacity(count)
        
        for index in 0..<count {
            let storageIndex = (head + index) % capacity
            if let value = storage[storageIndex] {
                result.append(value)
            }
        }
        
        return result
    }
}

class ServerManager: ObservableObject {
    private var process: Process?
    private var mistralAccountsObserver: AnyCancellable?
    @Published private(set) var isRunning = false
    private(set) var port = 8317
    /// The `MANAGEMENT_PASSWORD` the running backend was launched with (the
    /// Oh My CPA console's key), so installing the console can tell whether a
    /// restart is needed.
    private var launchedManagementKey: String?

    /// Provider enabled states - when disabled, models are excluded via oauth-excluded-models
    @Published var enabledProviders: [String: Bool] = [:] {
        didSet {
            UserDefaults.standard.set(enabledProviders, forKey: "enabledProviders")
        }
    }

    private var logBuffer: RingBuffer<String>
    private let maxLogLines = 1000
    private let processQueue = DispatchQueue(label: "io.automaze.droidproxy.server-process", qos: .userInitiated)
    /// Serializes merged-config regeneration. `start()`, the Mistral account
    /// observers (main queue) and the failover/provider toggles all call
    /// `getConfigPath()` from different queues; without one queue the last write
    /// can be an older snapshot (e.g. one that still lists a removed account).
    private let configQueue = DispatchQueue(label: "io.automaze.droidproxy.config-write")
    
    private enum Timing {
        static let readinessCheckDelay: TimeInterval = 1.0
        static let gracefulTerminationTimeout: TimeInterval = 2.0
        static let terminationPollInterval: TimeInterval = 0.05
    }
    
    var onLogUpdate: (([String]) -> Void)?

    /// OAuth provider keys used in config.yaml oauth-excluded-models
    static let oauthProviderKeys: [ServiceType: String] = [
        .claude: "claude",
        .codex: "codex",
        .antigravity: "antigravity",
        .grok: "grok"
    ]

    init() {
        logBuffer = RingBuffer(capacity: maxLogLines)
        if let saved = UserDefaults.standard.dictionary(forKey: "enabledProviders") as? [String: Bool] {
            enabledProviders = saved
        }
        mistralAccountsObserver = NotificationCenter.default.publisher(for: .mistralAccountsChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                _ = self?.getConfigPath()
            }
    }

    /// Substitutions applied to the bundled `config.yaml` when "Sequential
    /// account failover" is enabled. Each pair is (bundled OFF value, ON value).
    ///
    /// Together these switch the backend from "spread requests evenly and never
    /// park anything" to "burn one account at a time, then park it once its
    /// quota is gone":
    ///
    /// - `fill-first` consumes one account fully before moving to the next,
    ///   keeping the remaining accounts untouched as reserve capacity.
    /// - `disable-cooling: false` lets a quota-exhausted account be parked and
    ///   skipped. Without it, fill-first would re-probe the depleted account
    ///   sitting at the front of the queue on every single request.
    /// - `transient-error-cooldown-seconds: -1` keeps issue #57 fixed: transient
    ///   5xx failures still never park an auth, so the pool cannot black out.
    /// - `max-retry-interval: 30` waits briefly for the soonest account to
    ///   recover instead of failing a request while everything is cooling down.
    ///
    /// The `off` strings must match `Resources/config.yaml` exactly.
    static let accountFailoverOverrides: [(off: String, on: String)] = [
        ("max-retry-interval: 0", "max-retry-interval: 30"),
        ("disable-cooling: true", "disable-cooling: false"),
        ("transient-error-cooldown-seconds: 0", "transient-error-cooldown-seconds: -1"),
        ("  strategy: \"round-robin\"", "  strategy: \"fill-first\"")
    ]

    /// Applies the sequential-account-failover overrides to raw config YAML.
    /// Pure string transformation, kept out of `getConfigPath()` so it can be
    /// unit tested without an app bundle.
    static func applyAccountFailoverOverrides(to config: String, enabled: Bool) -> String {
        guard enabled else { return config }
        var updated = config
        for rule in accountFailoverOverrides {
            guard updated.range(of: rule.off) != nil else {
                NSLog("[ServerManager] Warning: failover anchor '%@' missing from bundled config; override not applied", rule.off)
                continue
            }
            updated = updated.replacingOccurrences(of: rule.off, with: rule.on)
        }
        return updated
    }

    /// Check if a provider is enabled (defaults to true if not set)
    func isProviderEnabled(_ serviceType: ServiceType) -> Bool {
        enabledProviders[serviceType.rawValue] ?? true
    }

    /// Regenerate config after the failover setting changes. CLIProxyAPI hot
    /// reloads routing strategy, cooldown scheduling and retry settings, so no
    /// server restart is required.
    func setSequentialAccountFailover(_ enabled: Bool) {
        addLog(enabled
            ? "✓ Sequential account failover enabled (fill-first, quota cooldowns on)"
            : "⚠️ Sequential account failover disabled (round-robin, cooldowns off)")
        _ = getConfigPath()
        addLog("Config updated (hot reload)")
    }

    /// Set provider enabled state and regenerate config (hot reload - no restart needed)
    func setProviderEnabled(_ serviceType: ServiceType, enabled: Bool) {
        enabledProviders[serviceType.rawValue] = enabled
        addLog(enabled ? "✓ Enabled provider: \(serviceType.displayName)" : "⚠️ Disabled provider: \(serviceType.displayName)")

        // Regenerate config - CLIProxyAPI hot reloads config.yaml automatically
        _ = getConfigPath()
        addLog("Config updated (hot reload)")
    }
    
    deinit {
        // Ensure cleanup on deallocation
        stop()
        killOrphanedProcesses()
    }
    
    func start(completion: @escaping (Bool) -> Void) {
        guard !isRunning else {
            completion(true)
            return
        }

        // Run startup off the main thread: the orphan cleanup below shells out to
        // pgrep/pkill (and may Thread.sleep when it finds a stale backend), which
        // would otherwise block the UI during launch. All @Published mutations and
        // the completion handler are hopped back to main.
        processQueue.async { [weak self] in
            guard let self = self else { return }

            let finish: (Bool) -> Void = { success in
                DispatchQueue.main.async { completion(success) }
            }

            // Clean up any orphaned processes from previous crashes
            self.killOrphanedProcesses()

            guard let bundledPath = self.bundledBinaryPath() else {
                self.addLog("❌ Error: cli-proxy-api binary not found in app bundle")
                finish(false)
                return
            }

            // Use config path (merged with user settings and provider exclusions)
            let configPath = self.getConfigPath()
            guard !configPath.isEmpty, FileManager.default.fileExists(atPath: configPath) else {
                self.addLog("❌ Error: config.yaml not found")
                finish(false)
                return
            }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: bundledPath)
            proc.arguments = ["-config", configPath]
            // Enables CLIProxyAPI's management routes and panel, including remote
            // management if the backend is bound off-loopback. This doesn't
            // change the user's config secret.
            var environment = ProcessInfo.processInfo.environment
            let managementKey = OhMyCPA.managementKey()
            environment["MANAGEMENT_PASSWORD"] = managementKey
            proc.environment = environment
            self.launchedManagementKey = managementKey

            let outputPipe = Pipe()
            let errorPipe = Pipe()
            proc.standardOutput = outputPipe
            proc.standardError = errorPipe

            outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                guard let output = String(data: handle.availableData, encoding: .utf8), !output.isEmpty else { return }
                self?.addLog(output)
            }

            errorPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                guard let output = String(data: handle.availableData, encoding: .utf8), !output.isEmpty else { return }
                self?.addLog("⚠️ \(output)")
            }

            proc.terminationHandler = { [weak self] process in
                // Clear pipe handlers to prevent retain cycles on the file handles.
                outputPipe.fileHandleForReading.readabilityHandler = nil
                errorPipe.fileHandleForReading.readabilityHandler = nil

                DispatchQueue.main.async {
                    self?.isRunning = false
                    self?.addLog("Server stopped with code: \(process.terminationStatus)")
                    NotificationCenter.default.post(name: .serverStatusChanged, object: nil)
                }
            }

            self.process = proc

            do {
                try proc.run()
                DispatchQueue.main.async { self.isRunning = true }
                self.addLog("✓ Server started on port \(self.port)")

                // Give the backend a moment to actually bind before reporting success.
                DispatchQueue.main.asyncAfter(deadline: .now() + Timing.readinessCheckDelay) { [weak self] in
                    guard let self = self else { return }
                    if let running = self.process, running.isRunning {
                        NotificationCenter.default.post(name: .serverStatusChanged, object: nil)
                        completion(true)
                    } else {
                        self.addLog("⚠️ Server exited before becoming ready")
                        completion(false)
                    }
                }
            } catch {
                self.addLog("❌ Failed to start server: \(error.localizedDescription)")
                finish(false)
            }
        }
    }
    
    /// Restarts a running backend whose launch key differs from the Oh My CPA
    /// console's current key. A stopped backend picks the key up when it starts.
    func applyManagementKey(completion: @escaping (Bool) -> Void) {
        let wanted = OhMyCPA.managementKey()
        guard isRunning, wanted != launchedManagementKey else {
            completion(true)
            return
        }
        addLog("Restarting the backend to apply the Oh My CPA management key change")
        stop { [weak self] in
            guard let self else { return completion(false) }
            self.start(completion: completion)
        }
    }

    func stop(completion: (() -> Void)? = nil) {
        guard let process = process else {
            DispatchQueue.main.async {
                self.isRunning = false
                NotificationCenter.default.post(name: .serverStatusChanged, object: nil)
                completion?()
            }
            return
        }
        
        let pid = process.processIdentifier
        addLog("Stopping server (PID: \(pid))...")
        processQueue.async { [weak self] in
            guard let self = self else { return }
            
            // First try graceful termination (SIGTERM)
            process.terminate()
            
            // Wait up to configured interval for graceful termination
            let deadline = Date().addingTimeInterval(Timing.gracefulTerminationTimeout)
            while process.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: Timing.terminationPollInterval)
            }
            
            // If still running, force kill (SIGKILL)
            if process.isRunning {
                self.addLog("⚠️ Server didn't stop gracefully, force killing...")
                kill(pid, SIGKILL)
            }
            
            process.waitUntilExit()
            
            DispatchQueue.main.async {
                self.process = nil
                self.isRunning = false
                self.addLog("✓ Server stopped")
                NotificationCenter.default.post(name: .serverStatusChanged, object: nil)
                completion?()
            }
        }
    }
    
    /// Starts a browser login. `completion` reports whether the browser step
    /// started (about a second in); `onExit` gets the exit status once the
    /// login process ends, which is when the sign-in really finished or failed.
    /// Returns the process so a caller can cancel it.
    @discardableResult
    func runAuthCommand(
        _ command: AuthCommand,
        onExit: ((Int32) -> Void)? = nil,
        completion: @escaping (Bool, String) -> Void
    ) -> Process? {
        guard let bundledPath = bundledBinaryPath(),
              let resourcePath = Bundle.main.resourcePath else {
            completion(false, "cli-proxy-api binary not found in app bundle")
            return nil
        }

        // Auth flow uses the bundled (unmerged) config; user-specific overrides
        // aren't needed for OAuth login itself.
        let configPath = (resourcePath as NSString).appendingPathComponent("config.yaml")

        let authProcess = Process()
        authProcess.executableURL = URL(fileURLWithPath: bundledPath)
        authProcess.arguments = ["--config", configPath, command.loginFlag]
        authProcess.environment = ProcessInfo.processInfo.environment

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        let inputPipe = Pipe()
        authProcess.standardOutput = outputPipe
        authProcess.standardError = errorPipe
        authProcess.standardInput = inputPipe

        // For Codex login, avoid blocking on the manual callback prompt after ~15s.
        if case .codexLogin = command {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 12.0) {
                guard authProcess.isRunning, let data = "\n".data(using: .utf8) else { return }
                try? inputPipe.fileHandleForWriting.write(contentsOf: data)
                NSLog("[Auth] Sent newline to keep Codex login waiting for callback")
            }
        }

        let browserOpenedMessage = "A browser window opened for authentication.\n\nComplete the login in your browser. DroidProxy will detect when you are authenticated."

        do {
            NSLog("[Auth] Starting process: %@ with args: %@", bundledPath, authProcess.arguments?.joined(separator: " ") ?? "none")
            try authProcess.run()
            addLog("Authentication process started (PID: \(authProcess.processIdentifier)) - browser should open shortly")
            NSLog("[Auth] Process started with PID: %d", authProcess.processIdentifier)

            // Notify watchers when auth completes successfully so the UI can pick
            // up the freshly written credential file.
            authProcess.terminationHandler = { process in
                NSLog("[Auth] Process terminated with exit code: %d", process.terminationStatus)
                onExit?(process.terminationStatus)
                guard process.terminationStatus == 0 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    DispatchQueue.global(qos: .userInitiated).async {
                        ClaudeAuthSeatFiles.migrateCanonicalFiles(in: AuthPaths.authDirectory)
                        DispatchQueue.main.async {
                            NotificationCenter.default.post(name: .authDirectoryChanged, object: nil)
                        }
                    }
                }
            }

            // Wait briefly to check if process crashes immediately
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 1.0) {
                if authProcess.isRunning {
                    NSLog("[Auth] Process running after wait, returning success")
                    completion(true, browserOpenedMessage)
                    return
                }

                // Process died quickly - check stdout/stderr for clues.
                let output = String(data: outputPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let error = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

                NSLog("[Auth] Process died quickly - output: %@", output.isEmpty ? "(empty)" : String(output.prefix(200)))

                if output.contains("Opening browser") || output.contains("Attempting to open URL") {
                    // Browser opened but process finished — treat as success.
                    NSLog("[Auth] Browser opened, process completed")
                    completion(true, browserOpenedMessage)
                } else {
                    NSLog("[Auth] Process failed")
                    let message: String
                    if !error.isEmpty {
                        message = error
                    } else if !output.isEmpty {
                        message = output
                    } else {
                        message = "Authentication process failed unexpectedly"
                    }
                    completion(false, message)
                }
            }
            return authProcess
        } catch {
            NSLog("[Auth] Failed to start: %@", error.localizedDescription)
            completion(false, "Failed to start auth process: \(error.localizedDescription)")
            return nil
        }
    }

    /// Resolves the path to the bundled `cli-proxy-api` binary, returning
    /// `nil` if the resource directory or binary is missing.
    private func bundledBinaryPath() -> String? {
        guard let resourcePath = Bundle.main.resourcePath else { return nil }
        let path = (resourcePath as NSString).appendingPathComponent("cli-proxy-api")
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }
    
    private func addLog(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            
            let timestamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
            let logLine = "[\(timestamp)] \(message)"
            
            self.logBuffer.append(logLine)
            self.onLogUpdate?(self.logBuffer.elements())
        }
    }
    
    /// Returns the config path to use, merging bundled config with user settings and provider exclusions.
    /// User settings (allow-remote, secret-key) are stored in UserDefaults so they persist across app updates.
    func getConfigPath() -> String {
        configQueue.sync { buildMergedConfigPath() }
    }

    private func buildMergedConfigPath() -> String {
        guard let resourcePath = Bundle.main.resourcePath else {
            return ""
        }

        let bundledConfigPath = (resourcePath as NSString).appendingPathComponent("config.yaml")
        let authDir = AuthPaths.authDirectory

        guard var configContent = try? String(contentsOfFile: bundledConfigPath, encoding: .utf8) else {
            return bundledConfigPath
        }

        // Inject user-persisted remote-management settings from UserDefaults
        let allowRemote = AppPreferences.allowRemote
        let secretKey = AppPreferences.secretKey
        let bindAddress = AppPreferences.bindAddress

        // bindAddress is user-controlled (already validated/sanitized in
        // AppPreferences). Replace only the first `host:` anchor rather than
        // every occurrence, and warn if the expected anchor is missing so
        // silent config drift is visible in the logs.
        if let hostRange = configContent.range(of: "host: 127.0.0.1") {
            configContent.replaceSubrange(hostRange, with: "host: \(bindAddress)")
        } else {
            NSLog("[ServerManager] Warning: 'host: 127.0.0.1' anchor not found in bundled config; bind address not applied")
        }
        configContent = configContent.replacingOccurrences(
            of: "  allow-remote: false",
            with: "  allow-remote: \(allowRemote)"
        )
        configContent = configContent.replacingOccurrences(
            of: "  secret-key: \"\"  # Leave empty to disable management API",
            with: "  secret-key: \"\(secretKey)\""
        )

        // Inject verbose-logging preference (controls both debug verbosity and file logging)
        let verboseLogging = AppPreferences.verboseLogging
        configContent = configContent.replacingOccurrences(
            of: "debug: false",
            with: "debug: \(verboseLogging)"
        )
        configContent = configContent.replacingOccurrences(
            of: "logging-to-file: false",
            with: "logging-to-file: \(verboseLogging)"
        )

        // Switch routing/cooldown behavior when sequential account failover is on.
        configContent = Self.applyAccountFailoverOverrides(
            to: configContent,
            enabled: AppPreferences.sequentialAccountFailover
        )

        // Append to the bundled exclusion map, which already excludes retired providers.
        let disabledProviders = Self.oauthProviderKeys
            .filter { !isProviderEnabled($0.key) }
            .map { $0.value }
            .sorted()
        for provider in disabledProviders {
            configContent += "  \(provider):\n    - \"*\"\n"
        }

        // One shared `openai-compatibility:` block: the backend rejects a repeated key.
        // One Mistral snapshot feeds both blocks below, so the routing entry and
        // the reasoning_content filter can never disagree if the accounts change
        // while the config is being built.
        let mistralAccounts = MistralCredentialStore.shared.accounts
        let mistralEnabled = isProviderEnabled(.mistral)
        configContent += OpenAICompatibilityConfig.render([
            MistralCredentialStore.compatibilityEntry(accounts: mistralAccounts, enabled: mistralEnabled)
        ].compactMap { $0 })

        // The only writer of the top-level `payload:` key; see `payloadFilterConfig`.
        configContent += MistralCredentialStore.payloadFilterConfig(
            accounts: mistralAccounts,
            enabled: mistralEnabled
        )

        let mergedConfigPath = authDir.appendingPathComponent("merged-config.yaml")

        do {
            // The merged config carries Mistral keys, so the auth
            // directory must be owner-only before the write lands in it: the
            // 0o600 chmod below runs after the file exists, which would
            // otherwise leave it briefly readable under a permissive umask.
            try FileManager.default.createDirectory(at: authDir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: authDir.path)
            try configContent.write(to: mergedConfigPath, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: mergedConfigPath.path)
            return mergedConfigPath.path
        } catch {
            NSLog("[ServerManager] Failed to write merged config: %@", error.localizedDescription)
            return bundledConfigPath
        }
    }
    
    func getLogs() -> [String] {
        return logBuffer.elements()
    }
    
    /// Exact process names to sweep for orphans. `cli-proxy-api` is the current
    /// bundled backend; `cli-proxy-api-plus` is the legacy name, swept once so an
    /// orphan left over from a pre-migration build can't keep holding port 8318.
    private static let orphanProcessNames = ["cli-proxy-api", "cli-proxy-api-plus"]

    /// Kill any orphaned backend processes that might be running.
    private func killOrphanedProcesses() {
        for name in Self.orphanProcessNames {
            killOrphanedProcesses(named: name)
        }
    }

    private func killOrphanedProcesses(named processName: String) {
        // Match the exact process name (not -f against the full command line):
        // the backend's config path is `~/.cli-proxy-api/merged-config.yaml`, so a
        // `-f cli-proxy-api` pattern would also match unrelated processes that merely
        // reference that directory (e.g. `tail -f ~/.cli-proxy-api/logs/...`).
        let checkTask = Process()
        checkTask.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        checkTask.arguments = ["-x", processName]
        
        let outputPipe = Pipe()
        checkTask.standardOutput = outputPipe
        checkTask.standardError = Pipe() // Suppress errors
        
        do {
            try checkTask.run()
            checkTask.waitUntilExit()
            
            // If pgrep found processes (exit code 0), kill them
            if checkTask.terminationStatus == 0 {
                let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: data, encoding: .utf8) ?? ""
                let pids = output.components(separatedBy: .newlines).filter { !$0.isEmpty }
                
                if !pids.isEmpty {
                    addLog("⚠️ Found orphaned server process(es) [\(processName)]: \(pids.joined(separator: ", "))")
                    
                    // Now kill them
                    let killTask = Process()
                    killTask.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
                    killTask.arguments = ["-9", "-x", processName]
                    
                    try killTask.run()
                    killTask.waitUntilExit()
                    
                    // Wait a moment for cleanup
                    Thread.sleep(forTimeInterval: 0.5)
                    addLog("✓ Cleaned up orphaned processes")
                }
            }
            // Exit code 1 means no processes found - this is fine, no need to log
        } catch {
            // Silently fail - this is not critical
        }
    }
}

enum AuthCommand: Equatable {
    case claudeLogin
    case codexLogin
    case antigravityLogin

    /// CLI flag passed to `cli-proxy-api` for this login flow.
    var loginFlag: String {
        switch self {
        case .claudeLogin: return "-claude-login"
        case .codexLogin: return "-codex-login"
        case .antigravityLogin: return "-antigravity-login"
        }
    }
}
