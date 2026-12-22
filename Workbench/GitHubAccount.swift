import Foundation
import Security

/// The signed-in GitHub user, as `GET /user` returns it.
struct GitHubUser: Codable, Equatable, Sendable {
    let login: String
    let name: String?
    let avatarURL: URL?

    enum CodingKeys: String, CodingKey {
        case login, name
        case avatarURL = "avatar_url"
    }

    /// The profile name, or the login when the profile has no name.
    var displayName: String {
        guard let name, !name.isEmpty else { return login }
        return name
    }
}

/// Workbench's own GitHub sign-in: an OAuth app with the device flow, a token in
/// the Keychain, and the user's profile in `UserDefaults`. No client secret: the
/// device flow needs only the client ID.
enum GitHubAccount {
    /// The OAuth app registered under the Tungsten-Design organization.
    static let clientID = "Ov23linCzgTvW4B1NCV1"
    static let scope = "repo"

    private static let userKey = "gitHubUser"

    /// Every GitHub request: no disk cache and no cookies, so neither a token
    /// nor an answer to a token's request is written to a file.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    /// A Keychain read that failed for a reason other than a missing token, such
    /// as a refused access prompt or a locked keychain.
    struct KeychainError: Error {
        let status: OSStatus
    }

    /// The token, as a generic password in the login keychain. Workbench Beta is
    /// ad-hoc signed and cannot use the data protection keychain; its signature
    /// changes on every build, so macOS can ask for Keychain access after a rebuild.
    struct Keychain: Sendable {
        let service: String

        static let standard = Keychain(service: Bundle.main.bundleIdentifier ?? "com.workbench.Workbench")

        private var query: [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: "github.com",
            ]
        }

        /// The token, or nil when there is none. Throws when the Keychain does
        /// not answer, which says nothing about the sign-in.
        func token() throws -> String? {
            var query = query
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: AnyObject?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
            return String(data: data, encoding: .utf8)
        }

        /// Whether the Keychain answered that it holds no token.
        var hasNoToken: Bool {
            do { return try token() == nil } catch { return false }
        }

        @discardableResult
        func save(token: String) -> Bool {
            deleteToken()
            var item = query
            item[kSecValueData as String] = Data(token.utf8)
            return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        }

        func deleteToken() {
            SecItemDelete(query as CFDictionary)
        }

        /// Deletes the token only when it is still the one a request used, so a
        /// request that started before a new sign-in cannot remove the new token.
        func deleteToken(ifEqualTo used: String) {
            if (try? token()) == used { deleteToken() }
        }
    }

    static func storedUser(in defaults: UserDefaults = .standard) -> GitHubUser? {
        defaults.data(forKey: userKey).flatMap { try? JSONDecoder().decode(GitHubUser.self, from: $0) }
    }

    static func store(_ user: GitHubUser?, in defaults: UserDefaults = .standard) {
        guard let user, let data = try? JSONEncoder().encode(user) else {
            defaults.removeObject(forKey: userKey)
            return
        }
        defaults.set(data, forKey: userKey)
    }
}

/// GitHub's answer to a device code request.
struct DeviceCode: Decodable, Equatable, Sendable {
    let deviceCode: String
    let userCode: String
    let verificationURI: URL
    let expiresIn: Int
    let interval: Int

    enum CodingKeys: String, CodingKey {
        case deviceCode = "device_code"
        case userCode = "user_code"
        case verificationURI = "verification_uri"
        case expiresIn = "expires_in"
        case interval
    }
}

/// One answer from polling for the device flow's token.
enum DevicePoll: Equatable, Sendable {
    case pending
    case slowDown(interval: Int)
    case expired
    case denied
    case token(String)
    /// Any other error, an answer that is not JSON, or no network.
    case failed

    static func parse(_ data: Data) -> DevicePoll {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .failed }
        if let token = object["access_token"] as? String { return .token(token) }
        switch object["error"] as? String {
        case "authorization_pending": return .pending
        case "slow_down": return .slowDown(interval: object["interval"] as? Int ?? 10)
        case "expired_token": return .expired
        case "access_denied": return .denied
        default: return .failed
        }
    }
}

extension GitHubAccount {
    /// Thrown when GitHub refuses the token.
    struct Unauthorized: Error {}

    private static func request(_ url: String, form: [String: String]? = nil, token: String? = nil) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Workbench", forHTTPHeaderField: "User-Agent")
        if let token { request.setValue("bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let form {
            var body = URLComponents()
            body.queryItems = form.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data((body.percentEncodedQuery ?? "").utf8)
        }
        return request
    }

    static func requestCode() async throws -> DeviceCode {
        let (data, _) = try await session.data(
            for: request("https://github.com/login/device/code", form: ["client_id": clientID, "scope": scope])
        )
        return try JSONDecoder().decode(DeviceCode.self, from: data)
    }

    static func poll(_ code: DeviceCode) async -> DevicePoll {
        let form = [
            "client_id": clientID,
            "device_code": code.deviceCode,
            "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
        ]
        guard
            let (data, _) = try? await session.data(
                for: request("https://github.com/login/oauth/access_token", form: form)
            )
        else { return .failed }
        return DevicePoll.parse(data)
    }

    static func fetchUser(token: String) async throws -> GitHubUser {
        let (data, response) = try await session.data(
            for: request("https://api.github.com/user", token: token)
        )
        if (response as? HTTPURLResponse)?.statusCode == 401 { throw Unauthorized() }
        return try JSONDecoder().decode(GitHubUser.self, from: data)
    }

    /// Polls every `interval` seconds, waiting before each poll, until GitHub
    /// answers with something other than pending. `failed` when `sleep` throws,
    /// which it does when the sign-in is cancelled.
    static func waitForToken(
        interval: Int,
        poll: @Sendable () async -> DevicePoll,
        sleep: @Sendable (Int) async throws -> Void
    ) async -> DevicePoll {
        var interval = interval
        while true {
            do { try await sleep(interval) } catch { return .failed }
            switch await poll() {
            case .pending: continue
            case .slowDown(let next): interval = next
            case let answer: return answer
            }
        }
    }
}

/// The sign-in sheet's state.
struct SignInState: Identifiable, Equatable {
    let id = UUID()
    var code: DeviceCode?
    var phase: Phase

    enum Phase: Equatable {
        case requesting, waiting, expired, denied, unreachable
    }
}
