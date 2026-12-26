import Foundation
import Auth

/// Sign-in against the same Supabase project as taoslite.com.
/// Email code (OTP), existing TAOS accounts only. The SDK keeps the session in the
/// Keychain (KeychainLocalStorage) and refreshes the access token itself.
@MainActor
final class AuthManager: ObservableObject {
    enum State: Equatable { case loading, signedOut, signedIn(email: String) }

    @Published private(set) var state: State = .loading

    let client: AuthClient

    init() {
        client = Self.makeClient(autoRefresh: true)
        Task { await listen() }
    }

    /// On iPhone the session lives in the App Group's Keychain, so the keyboard can send
    /// dictations itself. Both read it fresh each time and renew it through the same SDK.
    nonisolated static func makeClient(autoRefresh: Bool) -> AuthClient {
        AuthClient(configuration: .init(
            url: TaosConfig.supabaseURL.appendingPathComponent("auth/v1"),
            headers: ["apikey": TaosConfig.supabaseKey],
            localStorage: storage(),
            autoRefreshToken: autoRefresh,
            emitLocalSessionAsInitialSession: true
        ))
    }

    nonisolated private static func storage() -> any AuthLocalStorage {
        #if os(iOS)
        // Its own service name: without one, a lookup in the old place would also find this.
        let shared = KeychainLocalStorage(service: "taos.auth", accessGroup: TaosConfig.appGroup)
        #if !KEYBOARD_EXTENSION
        // Move a sign-in from before the keyboard could record, so nobody is signed out.
        let old = KeychainLocalStorage()
        let key = "supabase.auth.token"
        if let session = try? old.retrieve(key: key) {
            if (try? shared.retrieve(key: key)) == nil {
                guard (try? shared.store(key: key, value: session)) != nil,
                      (try? shared.retrieve(key: key)) == session else { return old }
            }
            try? old.remove(key: key)
        }
        #endif
        return shared
        #else
        #if DEBUG
        // A test copy of the setup must not reach for the real app's sign-in.
        if ProcessInfo.processInfo.arguments.contains("-setupPreview") { return KeychainLocalStorage(service: "taos.setup.preview") }
        #endif
        return KeychainLocalStorage()
        #endif
    }

    private func listen() async {
        // The stored session is emitted first, even if its access token has expired;
        // the SDK refreshes it, and a refresh that fails emits a signed-out event.
        for await (_, session) in client.authStateChanges {
            if let session {
                state = .signedIn(email: session.user.email ?? "")
            } else {
                state = .signedOut
            }
        }
    }

    /// Sends the code. A new email gets a new account (Tom, 2026-12-11: open to everyone,
    /// with a free daily allowance on the server).
    func sendCode(to email: String) async throws {
        try await client.signInWithOTP(email: email, shouldCreateUser: true)
    }

    func verify(email: String, code: String) async throws {
        _ = try await client.verifyOTP(email: email, token: code, type: .email)
    }

    /// App Review's demo account. Apple's reviewer can't read a code sent to our
    /// inbox, so this one address signs in with a password (kept in App Store
    /// Connect's review notes and Ada's Keychain, never in the repo). Everyone
    /// else signs in with an emailed code.
    static let reviewEmail = "appreview@taoslite.com"

    func signInForReview(password: String) async throws {
        _ = try await client.signIn(email: Self.reviewEmail, password: password)
    }

    func signOut() async {
        try? await client.signOut(scope: .local)
        #if os(iOS)
        PendingDictation.clear()
        #endif
        state = .signedOut
    }

    /// Called when the server still says 401 after a refresh.
    func sessionRejected() {
        Task { await signOut() }
    }

    var tokenProvider: TokenProvider { SupabaseTokens(client: client) }
}

/// Hands the API client a valid access token. `session` refreshes an expired one;
/// after a 401 we force a refresh, as the contract asks.
struct SupabaseTokens: TokenProvider {
    let client: AuthClient

    func accessToken(forceRefresh: Bool) async throws -> String {
        do {
            if forceRefresh { return try await client.refreshSession().accessToken }
            return try await client.session.accessToken
        } catch AuthError.refreshDiscarded {
            // The app or the keyboard renewed it first; use theirs.
            return try await client.session.accessToken
        } catch is URLError {
            throw DictateError.network(L("error.network"))
        }
    }
}
