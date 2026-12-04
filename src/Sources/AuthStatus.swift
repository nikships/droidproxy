import Foundation

enum ServiceType: String, CaseIterable, Codable {
    case claude
    case codex
    case antigravity
    case kimi
    case junie
    case grok
    case copilot
    case meta
    case mistral

    init?(authFileType: String) {
        switch authFileType.lowercased() {
        case "claude":
            self = .claude
        case "codex":
            self = .codex
        case "antigravity", "gemini", "gemini-cli":
            self = .antigravity
        case "kimi":
            self = .kimi
        case "junie":
            self = .junie
        case "grok-cli", "grok":
            self = .grok
        case "copilot", "github-copilot":
            self = .copilot
        case "meta", "muse":
            self = .meta
        case "mistral", "vibe":
            self = .mistral
        default:
            return nil
        }
    }

    var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .kimi: return "Kimi"
        case .junie: return "Junie"
        case .grok: return "Grok"
        case .copilot: return "GitHub Copilot"
        case .meta: return "Meta Muse"
        case .mistral: return "Mistral"
        }
    }
}

/// Represents a single authenticated account
struct AuthAccount: Identifiable, Equatable {
    let id: String  // filename
    let email: String?
    let login: String?  // for Copilot
    let type: ServiceType
    /// When the file's access token stops working. With a refresh token, CLIProxyAPI swaps in a
    /// new one on the account's next request, so this passing is not the account expiring.
    let expired: Date?
    let filePath: URL
    let isDisabled: Bool
    /// Raw `organization_name` from the Claude auth JSON, if present.
    let organizationName: String?
    /// Classified Settings/quota suffix (`Personal Max`, `{org} (Team)`, or raw name).
    let claudeSeatLabel: String?
    /// The file has a refresh token, so an expired access token is renewed on use.
    var canRefresh: Bool = false
    /// When the credential file was last written. A re-login or token renewal rewrites the
    /// file in place under the same id, so this is what tells the new credential from the old.
    var credentialModifiedAt: Date? = nil

    /// The account's part of the usage refresh signature: a rewritten credential counts as a change.
    var usageSignatureID: String {
        guard let credentialModifiedAt else { return id }
        return "\(id)@\(credentialModifiedAt.timeIntervalSinceReferenceDate)"
    }

    var isAccessExpired: Bool {
        guard let expired else { return false }
        return expired < Date()
    }

    /// The account can't be used again until the owner signs in again.
    var isExpired: Bool {
        isAccessExpired && !canRefresh
    }

    var displayName: String {
        let base: String
        if let email, !email.isEmpty {
            base = email
        } else if let login, !login.isEmpty {
            base = login
        } else {
            return id
        }
        if type == .claude, let claudeSeatLabel, !claudeSeatLabel.isEmpty {
            return "\(base) · \(claudeSeatLabel)"
        }
        return base
    }

    static func == (lhs: AuthAccount, rhs: AuthAccount) -> Bool {
        lhs.id == rhs.id
    }
}

/// Tracks all accounts for a service type
struct ServiceAccounts {
    var type: ServiceType
    var accounts: [AuthAccount] = []

    var hasAccounts: Bool { !accounts.isEmpty }
}

class AuthManager: ObservableObject {
    @Published var serviceAccounts: [ServiceType: ServiceAccounts] = AuthManager.emptyAccounts()

    private static let dateFormatters: [ISO8601DateFormatter] = {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return [withFractional, standard]
    }()

    func accounts(for type: ServiceType) -> [AuthAccount] {
        serviceAccounts[type]?.accounts ?? []
    }

    func hasAccounts(for type: ServiceType) -> Bool {
        serviceAccounts[type]?.hasAccounts ?? false
    }

    /// Rescans the auth files. On the main thread the published accounts change
    /// before this returns, so a control API answer built right after a remove
    /// no longer lists the removed account.
    func checkAuthStatus() {
        ClaudeAuthSeatFiles.migrateCanonicalFiles(in: AuthPaths.authDirectory)
        var accounts = scanAccounts()
        let publish = {
            accounts[.meta]?.accounts = MetaMuseCredentialStore.shared.authAccounts
            accounts[.mistral]?.accounts = MistralCredentialStore.shared.authAccounts
            self.serviceAccounts = accounts
        }
        if Thread.isMainThread {
            publish()
        } else {
            DispatchQueue.main.async(execute: publish)
        }
    }

    /// Synchronously reads every account (including Meta) from disk without
    /// touching published state, for callers that have no view model, such as
    /// ThinkingProxy's usage endpoint.
    func loadAccountsSnapshot() -> [ServiceType: [AuthAccount]] {
        var accounts = scanAccounts().mapValues(\.accounts)
        accounts[.meta] = MetaMuseCredentialStore.shared.authAccounts
        accounts[.mistral] = MistralCredentialStore.shared.authAccounts
        return accounts
    }

    private func scanAccounts() -> [ServiceType: ServiceAccounts] {
        let authDir = AuthPaths.authDirectory
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: authDir, includingPropertiesForKeys: nil)
        } catch {
            NSLog("[AuthStatus] Error checking auth status: %@", error.localizedDescription)
            files = []
        }

        NSLog("[AuthStatus] Scanning %d files in auth directory", files.count)
        var newAccounts = Self.emptyAccounts()
        for file in files where file.pathExtension == "json" {
            NSLog("[AuthStatus] Checking file: %@", file.lastPathComponent)
            guard let account = parseAccount(from: file) else { continue }
            if account.type == .meta || account.type == .mistral { continue }
            newAccounts[account.type]?.accounts.append(account)
            NSLog("[AuthStatus] Found %@ auth: %@", account.type.displayName, account.displayName)
        }

        return newAccounts
    }

    /// Toggle the disabled state of a specific account's auth file
    func toggleAccountDisabled(_ account: AuthAccount) -> Bool {
        if account.type == .meta {
            let updated = MetaMuseCredentialStore.shared.toggleDisabled(id: account.id)
            if updated { checkAuthStatus() }
            return updated
        }
        if account.type == .mistral {
            let updated = MistralCredentialStore.shared.toggleDisabled(id: account.id)
            if updated { checkAuthStatus() }
            return updated
        }
        do {
            let data = try Data(contentsOf: account.filePath)
            guard var json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                NSLog("[AuthStatus] Failed to parse auth file as JSON: %@", account.filePath.path)
                return false
            }
            let currentlyDisabled = json["disabled"] as? Bool ?? false
            if !currentlyDisabled {
                let enabledCount = serviceAccounts[account.type]?.accounts.filter { !$0.isDisabled }.count ?? 0
                guard enabledCount > 1 else {
                    NSLog("[AuthStatus] Refusing to disable last enabled account for %@", account.type.rawValue)
                    return false
                }
            }
            json["disabled"] = !currentlyDisabled
            let updatedData = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
            try updatedData.write(to: account.filePath, options: .atomic)
            NSLog("[AuthStatus] Toggled disabled=%d for: %@", !currentlyDisabled, account.filePath.path)
            checkAuthStatus()
            return true
        } catch {
            NSLog("[AuthStatus] Failed to toggle disabled state: %@", error.localizedDescription)
            return false
        }
    }

    /// Delete a specific account's auth file
    func deleteAccount(_ account: AuthAccount) -> Bool {
        if account.type == .meta {
            let removed = MetaMuseCredentialStore.shared.remove(id: account.id)
            if removed { checkAuthStatus() }
            return removed
        }
        if account.type == .mistral {
            let removed = MistralCredentialStore.shared.remove(id: account.id)
            if removed { checkAuthStatus() }
            return removed
        }
        do {
            try FileManager.default.removeItem(at: account.filePath)
            NSLog("[AuthStatus] Deleted auth file: %@", account.filePath.path)
            checkAuthStatus()
            return true
        } catch {
            NSLog("[AuthStatus] Failed to delete auth file: %@", error.localizedDescription)
            return false
        }
    }

    private static func emptyAccounts() -> [ServiceType: ServiceAccounts] {
        Dictionary(uniqueKeysWithValues: ServiceType.allCases.map { ($0, ServiceAccounts(type: $0)) })
    }

    private func parseAccount(from file: URL) -> AuthAccount? {
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return Self.parseAccount(json: json, file: file)
    }

    static func parseAccount(json: [String: Any], file: URL) -> AuthAccount? {
        guard let typeString = json["type"] as? String,
              let serviceType = ServiceType(authFileType: typeString) else {
            return nil
        }

        NSLog("[AuthStatus] Found type '%@' in %@", typeString, file.lastPathComponent)

        let organizationName: String?
        let claudeSeatLabel: String?
        if serviceType == .claude {
            let fields = ClaudeAuthSeatFiles.organizationFields(from: json)
            organizationName = fields.name
            claudeSeatLabel = ClaudeAuthSeatFiles.seatDisplayLabel(
                email: json["email"] as? String,
                json: json
            )
        } else {
            organizationName = nil
            claudeSeatLabel = nil
        }

        return AuthAccount(
            id: file.lastPathComponent,
            email: json["email"] as? String,
            login: json["login"] as? String,
            type: serviceType,
            expired: parseExpiry(json["expired"] as? String),
            filePath: file,
            isDisabled: json["disabled"] as? Bool ?? false,
            organizationName: organizationName,
            claudeSeatLabel: claudeSeatLabel,
            canRefresh: !((json["refresh_token"] as? String) ?? "").isEmpty,
            credentialModifiedAt: try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        )
    }

    private static func parseExpiry(_ value: String?) -> Date? {
        guard let value else { return nil }
        for formatter in Self.dateFormatters {
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }
}
