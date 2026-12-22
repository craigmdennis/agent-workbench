import Foundation
import Testing

@testable import Workbench

/// The GitHub account's storage and device flow, with a Keychain service and a
/// `UserDefaults` suite made for each test.
struct GitHubAccountTests {
    private let keychain = GitHubAccount.Keychain(service: "com.workbench.tests.\(UUID())")
    private let suite = "com.workbench.tests.\(UUID())"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    @Test func tokenRoundTrips() throws {
        defer { keychain.deleteToken() }
        #expect(try keychain.token() == nil)
        #expect(keychain.save(token: "gho_one"))
        #expect(try keychain.token() == "gho_one")
        #expect(keychain.save(token: "gho_two"), "a second save replaces the first")
        #expect(try keychain.token() == "gho_two")
        keychain.deleteToken()
        #expect(try keychain.token() == nil)
    }

    @Test func deleteTokenOnlyWhenItIsTheOneUsed() throws {
        defer { keychain.deleteToken() }
        _ = keychain.save(token: "gho_new")
        keychain.deleteToken(ifEqualTo: "gho_old")
        #expect(try keychain.token() == "gho_new")
        keychain.deleteToken(ifEqualTo: "gho_new")
        #expect(try keychain.token() == nil)
    }

    @Test func userRoundTripsAndNamesItself() throws {
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let json = #"{"login":"octo","name":"","avatar_url":"https://avatars.githubusercontent.com/u/1"}"#
        let user = try JSONDecoder().decode(GitHubUser.self, from: Data(json.utf8))
        #expect(user.displayName == "octo")
        #expect(user.avatarURL == URL(string: "https://avatars.githubusercontent.com/u/1"))
        #expect(GitHubUser(login: "octo", name: "Mona", avatarURL: nil).displayName == "Mona")
        GitHubAccount.store(user, in: defaults)
        #expect(GitHubAccount.storedUser(in: defaults) == user)
        GitHubAccount.store(nil, in: defaults)
        #expect(GitHubAccount.storedUser(in: defaults) == nil)
    }

    @Test func parsesEveryPollAnswer() {
        func poll(_ json: String) -> DevicePoll { DevicePoll.parse(Data(json.utf8)) }
        #expect(poll(#"{"error":"authorization_pending"}"#) == .pending)
        #expect(poll(#"{"error":"slow_down","interval":10}"#) == .slowDown(interval: 10))
        #expect(poll(#"{"error":"expired_token"}"#) == .expired)
        #expect(poll(#"{"error":"access_denied"}"#) == .denied)
        #expect(poll(#"{"access_token":"gho_x","token_type":"bearer","scope":"repo"}"#) == .token("gho_x"))
        #expect(poll(#"{"error":"device_flow_disabled"}"#) == .failed)
        #expect(poll("not json") == .failed)
    }

    /// What a fake device flow was asked, in order.
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var _sleeps: [Int] = []
        private var _answers: [DevicePoll]
        private(set) var polls = 0
        init(_ answers: [DevicePoll]) { _answers = answers }
        var sleeps: [Int] { lock.withLock { _sleeps } }
        func sleep(_ seconds: Int) { lock.withLock { _sleeps.append(seconds) } }
        func next() -> DevicePoll {
            lock.withLock {
                polls += 1
                return _answers.isEmpty ? .pending : _answers.removeFirst()
            }
        }
    }

    @Test func waitFollowsSlowDown() async {
        let recorder = Recorder([.pending, .slowDown(interval: 10), .token("t")])
        let result = await GitHubAccount.waitForToken(
            interval: 5,
            poll: { recorder.next() },
            sleep: { recorder.sleep($0) }
        )
        #expect(result == .token("t"))
        #expect(recorder.sleeps == [5, 5, 10])
    }

    @Test func waitStopsWhenCancelled() async {
        let recorder = Recorder([.pending, .pending])
        let result = await GitHubAccount.waitForToken(
            interval: 5,
            poll: { recorder.next() },
            sleep: { _ in throw CancellationError() }
        )
        #expect(result == .failed)
        #expect(recorder.polls == 0)
    }

    @Test func decodesDeviceCode() throws {
        let json = #"""
            {"device_code":"3584d83530557fdd1f46af8289938c8ef79f9dc5","user_code":"WDJB-MJHT",
             "verification_uri":"https://github.com/login/device","expires_in":900,"interval":5}
            """#
        let code = try JSONDecoder().decode(DeviceCode.self, from: Data(json.utf8))
        #expect(code.userCode == "WDJB-MJHT")
        #expect(code.deviceCode == "3584d83530557fdd1f46af8289938c8ef79f9dc5")
        #expect(code.interval == 5)
        #expect(code.expiresIn == 900)
        #expect(code.verificationURI == URL(string: "https://github.com/login/device"))
    }

    @Test func requestsKeepNothingOnDisk() {
        // `GET /user` answers `Cache-Control: private, max-age=60`; a disk cache would keep the token's request.
        #expect(GitHubAccount.session.configuration.urlCache == nil)
        #expect(GitHubAccount.session.configuration.httpCookieStorage == nil)
    }
}
