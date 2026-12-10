import Foundation
import Observation
import SiftCore

/// Sign in with ChatGPT (OpenAI route 2, open-source token sharing). One active ChatGPT account at a time.
/// Keychain items (this device only): the token set, the saved account registrations (issued client id, subject,
/// email, retained ID token) and this device's host id. Tokens are never logged and never put in URLs.
/// See docs/SIWC.md.
@Observable @MainActor
final class ChatGPTAccount {
    static let shared = ChatGPTAccount()

    enum Status: Equatable {
        /// Not signed in.
        case none
        /// Signed in with ChatGPT plan use on.
        case signedIn
        /// Signed in, but the user did not allow plan use.
        case planOff
        /// ChatGPT ended the session (refresh failed). Summaries stop until the user signs in again or signs out.
        case expired
    }

    /// One ChatGPT account this device signed in to. Kept after sign-out (OpenAI: reuse the issued client id).
    struct Registration: Codable, Equatable {
        var subject: String
        /// Nil after ChatGPT rejected the client (invalid_client): the next sign-in registers again.
        var clientID: String?
        var email: String
        /// The last validated ID token, for id_token_hint. Cleared on sign-out.
        var idToken: String?
    }

    struct Saved: Codable, Equatable {
        /// Most recent first.
        var registrations: [Registration] = []
        /// Subject of the signed-in or expired account.
        var active: String?
        var expired = false
    }

    private enum Item {
        static let credentials = "chatgpt-credentials"
        static let saved = "chatgpt-accounts"
        static let hostID = "chatgpt-host-id"
        static let modelCache = "chatgptModelCache"
    }

    private(set) var credentials: ChatGPTCredentials?
    private(set) var saved = Saved()
    /// Sign-in or sign-out in progress.
    private(set) var working = false
    /// One short line for Settings after a failed sign-in or an unconfirmed sign-out.
    var notice: String?
    /// The account's model catalog (visibility "list", server order). Cached for offline launches.
    private(set) var models: [ModelCatalog.Entry] = []

    private let fake: Bool
    @ObservationIgnored private var refreshTask: Task<ChatGPTCredentials, Error>?
    @ObservationIgnored private var jwks: [JWKS.Key] = []
    @ObservationIgnored private var server: LoopbackServer?
    @ObservationIgnored private var web: WebAuth?

    private init() {
        #if DEBUG
        if let email = LaunchArgs.current.chatGPTEmail {
            // Screenshot state only: in memory, no Keychain, no network.
            fake = true
            credentials = ChatGPTCredentials(
                clientID: "oaiapp_debug", hostID: "urn:uuid:debug", subject: "debug", email: email, idToken: "",
                accessToken: "", refreshToken: "", expiresAt: .distantFuture, scopes: ChatGPTAuth.scopes.sorted(),
                savedAt: Date(), earliestRefreshAt: nil)
            saved = Saved(registrations: [Registration(subject: "debug", clientID: "oaiapp_debug", email: email)],
                          active: "debug")
            models = [.init(slug: "gpt-6.2-sol", name: "GPT-6.2 Sol"), .init(slug: "gpt-6.1-terra", name: "GPT-6.1 Terra"),
                      .init(slug: "gpt-6-luna", name: "GPT-6 Luna"), .init(slug: "gpt-6.2-astra", name: "GPT-6.2 Astra")]
            return
        }
        #endif
        fake = false
        credentials = Keychain.readJSON(ChatGPTCredentials.self, Item.credentials)
        saved = Keychain.readJSON(Saved.self, Item.saved) ?? Saved()
        if let c = credentials, saved.active != c.subject {
            saved.active = c.subject
            saved.expired = false
        }
        models = Self.cachedModels(for: saved.active)
    }

    // MARK: - State

    var status: Status {
        if let c = credentials { return c.planEnabled ? .signedIn : .planOff }
        if saved.expired, saved.active != nil { return .expired }
        return .none
    }

    var email: String? {
        let e = credentials?.email ?? activeRegistration?.email
        return (e ?? "").isEmpty ? nil : e
    }

    var activeRegistration: Registration? {
        guard let s = saved.active else { return nil }
        return saved.registrations.first { $0.subject == s }
    }

    /// The account "Continue with ChatGPT" signs back in to after a sign-out.
    var lastRegistration: Registration? { saved.registrations.first { $0.clientID != nil } }

    /// The model for ChatGPT summaries: the saved choice if listed, else the everyday default.
    var summaryModel: String {
        ModelCatalog.pick(saved: AISettings.chatGPTModel, entries: models) ?? ModelCatalog.preferred[0]
    }

    // MARK: - Sign in

    enum SignInError: Error {
        case cancelled, denied, failed, network, unavailable, otherAccount, notSaved

        var message: String? {
            switch self {
            case .cancelled: return nil
            case .denied: return "ChatGPT access was not allowed"
            case .failed: return "Sign-in failed. Try again."
            case .network: return "No connection"
            case .unavailable: return "ChatGPT is not available. Try again later."
            case .otherAccount: return "A different ChatGPT account was used"
            case .notSaved: return "Could not save the sign-in"
            }
        }
    }

    /// `registration` nil = a new registration (client_id=dynamic_agent_client). `consent` asks for plan use again.
    func signIn(to registration: Registration? = nil, consent: Bool = false) async {
        guard !working, !fake else { return }
        working = true
        notice = nil
        defer {
            working = false
            server?.stop()
            server = nil
            web?.cancel()
            web = nil
        }
        do {
            try await runSignIn(registration, consent: consent)
        } catch let e as SignInError {
            notice = e.message
        } catch {
            notice = SignInError.failed.message
        }
    }

    /// Foreground again: if iOS closed the listener socket during sign-in, listen again; refresh a stale token.
    func appBecameActive() {
        server?.rebindIfNeeded()
        Task { await refreshIfDue() }
    }

    private func runSignIn(_ reg: Registration?, consent: Bool) async throws {
        let host = hostID()
        let clientID = reg?.clientID
        let state = ChatGPTAuth.randomToken()
        let nonce = ChatGPTAuth.randomToken()
        let pkce = PKCE.make()
        let attempt = SignInAttempt(state: state)
        let server = LoopbackServer(handler: { attempt.handle($0) }, onFailure: { attempt.resolve(.failed) })
        self.server = server

        let port: UInt16
        do { port = try await server.start() } catch { throw SignInError.failed }
        let redirect = ChatGPTAuth.redirectURI(port: port)
        let request = AuthorizeRequest(
            clientID: clientID, hostID: host, redirectURI: redirect, state: state, nonce: nonce,
            codeChallenge: pkce.challenge,
            idTokenHint: clientID == nil ? nil : reg?.idToken,
            loginHint: clientID == nil ? nil : reg.flatMap { $0.email.isEmpty ? nil : $0.email },
            forceConsent: consent)
        var url = request.url()
        #if DEBUG
        if LaunchArgs.current.authLoopback, let u = URL(string: "http://127.0.0.1:\(port)/debug/start") { url = u }
        #endif

        let web = WebAuth()
        self.web = web
        guard web.start(url: url, onEnd: { attempt.browserClosed() }) else { throw SignInError.failed }
        let outcome = await attempt.wait(timeout: 600)
        web.cancel()
        server.stop()

        let query: String
        switch outcome {
        case .callback(let q): query = q
        case .cancelled: throw SignInError.cancelled
        case .failed, .timedOut: throw SignInError.failed
        }
        switch ChatGPTAuth.parseCallback(query: query, expectedState: state, pendingClientID: clientID) {
        case .denied:
            throw SignInError.denied
        case .failed:
            throw SignInError.failed
        case .code(let code, let issued, let scope):
            #if DEBUG
            if LaunchArgs.current.authLoopback { notice = "Loopback OK"; return }
            #endif
            try await finishSignIn(code: code, clientID: issued, scope: scope, verifier: pkce.verifier,
                                   redirect: redirect, nonce: nonce, host: host,
                                   expectedSubject: clientID == nil ? nil : reg?.subject)
        }
    }

    private func finishSignIn(code: String, clientID: String, scope: String?, verifier: String, redirect: String,
                              nonce: String, host: String, expectedSubject: String?) async throws {
        let body = ChatGPTAuth.codeExchangeBody(clientID: clientID, code: code, verifier: verifier, redirectURI: redirect)
        let data: Data, status: Int
        do { (data, status) = try await postForm(ChatGPTAuth.tokenURL, body) } catch { throw Self.signInNetwork(error) }
        guard (200..<300).contains(status) else {
            let e = OAuthError.from(status: status, body: data)
            if e.isInvalidClient { forgetClient(clientID) }
            throw status >= 500 ? SignInError.unavailable : SignInError.failed
        }
        guard let tokens = try? TokenResponse.parse(data), let idToken = tokens.idToken else { throw SignInError.failed }

        let claims: IDTokenClaims
        do {
            claims = try await verifiedClaims(idToken, clientID: clientID, nonce: nonce, subject: expectedSubject)
        } catch IDTokenError.subject {
            throw SignInError.otherAccount
        } catch let e as URLError {
            throw Self.signInNetwork(e)
        } catch {
            throw SignInError.failed
        }

        let creds: ChatGPTCredentials
        do {
            creds = try ChatGPTCredentials.make(from: tokens, claims: claims, clientID: clientID, hostID: host,
                                                callbackScope: scope, now: Date())
        } catch {
            throw SignInError.failed
        }
        // Save first, then use.
        guard fake || Keychain.writeJSON(creds, Item.credentials) else { throw SignInError.notSaved }
        var s = saved
        let accountChanged = s.active != claims.sub
        s.registrations.removeAll { $0.subject == claims.sub }
        s.registrations.insert(Registration(subject: claims.sub, clientID: clientID, email: creds.email, idToken: idToken),
                               at: 0)
        s.registrations = Array(s.registrations.prefix(5))
        s.active = claims.sub
        s.expired = false
        store(s)
        credentials = creds
        if accountChanged { models = Self.cachedModels(for: claims.sub) }
        Task { await loadModels() }
    }

    // MARK: - Tokens

    /// A usable access token. `replacing`: the token that just got a 401. Refresh only if it is still current
    /// (another request may have refreshed already).
    func accessToken(replacing failing: String? = nil) async throws -> String {
        guard let c = credentials else { throw ChatGPTFailure.signedOut }
        guard c.planEnabled else { throw ChatGPTFailure.planOff }
        if let failing {
            if failing != c.accessToken { return c.accessToken }
        } else if !c.needsRefresh(now: Date()) {
            return c.accessToken
        }
        return try await refreshed().accessToken
    }

    /// A second 401 with a fresh token: ChatGPT no longer accepts this session.
    func tokenRejected(_ token: String) {
        guard credentials?.accessToken == token else { return }
        markExpired()
    }

    /// On launch and foreground: keeps the 30-day refresh chain alive.
    func refreshIfDue() async {
        guard !fake, let c = credentials, c.refreshDue(now: Date()) else { return }
        _ = try? await refreshed()
    }

    /// One refresh at a time: the refresh token rotates.
    private func refreshed() async throws -> ChatGPTCredentials {
        if let t = refreshTask { return try await t.value }
        let t = Task { @MainActor in try await self.performRefresh() }
        refreshTask = t
        defer { if refreshTask == t { refreshTask = nil } }
        return try await t.value
    }

    private func performRefresh() async throws -> ChatGPTCredentials {
        guard let c = credentials else { throw ChatGPTFailure.signedOut }
        let data: Data, status: Int
        do {
            (data, status) = try await postForm(ChatGPTAuth.tokenURL,
                                                ChatGPTAuth.refreshBody(clientID: c.clientID, refreshToken: c.refreshToken))
        } catch {
            throw Self.failure(error)
        }
        guard credentials?.refreshToken == c.refreshToken else { throw ChatGPTFailure.signedOut }
        if (500...599).contains(status) { throw ChatGPTFailure.unavailable }
        guard (200..<300).contains(status) else {
            let e = OAuthError.from(status: status, body: data)
            if e.isTerminalRefresh || e.isInvalidClient || status == 401 {
                if e.isInvalidClient { forgetClient(c.clientID) }
                markExpired()
                throw ChatGPTFailure.signedOut
            }
            throw ChatGPTFailure.failed(nil)
        }
        guard var tokens = try? TokenResponse.parse(data) else { throw ChatGPTFailure.failed(nil) }

        var claims: IDTokenClaims?
        if let id = tokens.idToken {
            do {
                claims = try await verifiedClaims(id, clientID: c.clientID, nonce: nil, subject: c.subject)
            } catch is URLError {
                // Keys not reachable: keep the new tokens (the old refresh token is gone), keep the old ID token.
                tokens.idToken = nil
            } catch {
                // Wrong account or a bad signature: fail closed.
                markExpired()
                throw ChatGPTFailure.signedOut
            }
        }
        let new = c.updated(with: tokens, claims: claims, now: Date())
        if !fake { Keychain.writeJSON(new, Item.credentials) }
        credentials = new
        if let id = tokens.idToken, let i = saved.registrations.firstIndex(where: { $0.subject == c.subject }) {
            var s = saved
            s.registrations[i].idToken = id
            s.registrations[i].email = new.email
            store(s)
        }
        return new
    }

    private func markExpired() {
        if !fake { Keychain.delete(Item.credentials) }
        var s = saved
        if s.active == nil { s.active = credentials?.subject }
        s.expired = true
        store(s)
        credentials = nil
    }

    /// ChatGPT no longer knows this client id: the next sign-in for the account registers again.
    private func forgetClient(_ clientID: String) {
        var s = saved
        for i in s.registrations.indices where s.registrations[i].clientID == clientID {
            s.registrations[i].clientID = nil
            s.registrations[i].idToken = nil
        }
        store(s)
    }

    // MARK: - Sign out

    /// Revoke the refresh token, then clear the tokens (even if the revoke fails). Keeps the registration and host id.
    func signOut() async {
        guard !working else { return }
        working = true
        notice = nil
        defer { working = false }
        if let t = refreshTask { _ = try? await t.value }
        var confirmed = true
        if let c = credentials, !fake { confirmed = await revoke(c) }
        if !fake { Keychain.delete(Item.credentials) }
        var s = saved
        if let active = s.active, let i = s.registrations.firstIndex(where: { $0.subject == active }) {
            s.registrations[i].idToken = nil
        }
        s.active = nil
        s.expired = false
        store(s)
        credentials = nil
        models = []
        UserDefaults.standard.removeObject(forKey: Item.modelCache)
        if !confirmed { notice = "ChatGPT did not confirm the sign-out. Disconnect Sift in ChatGPT settings." }
    }

    private func revoke(_ c: ChatGPTCredentials) async -> Bool {
        let body = ChatGPTAuth.revokeBody(clientID: c.clientID, refreshToken: c.refreshToken)
        for delay in [0.0, 1.0, 3.0] {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard let (_, status) = try? await postForm(ChatGPTAuth.revokeURL, body) else { continue }
            if (200..<300).contains(status) { return true }
            if status < 500 { return false }
        }
        return false
    }

    // MARK: - Models

    func loadModels() async {
        guard !fake, credentials?.planEnabled == true, let subject = credentials?.subject else { return }
        guard let token = try? await accessToken() else { return }
        var request = URLRequest(url: ChatGPTAuth.modelsURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await ChatGPTNet.session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return }
        let list = ModelCatalog.parse(data)
        guard !list.isEmpty, credentials?.subject == subject else { return }
        models = list
        if let data = try? JSONEncoder().encode(ModelCache(subject: subject, entries: list)) {
            UserDefaults.standard.set(data, forKey: Item.modelCache)
        }
    }

    private struct ModelCache: Codable {
        var subject: String
        var entries: [ModelCatalog.Entry]
    }

    private static func cachedModels(for subject: String?) -> [ModelCatalog.Entry] {
        guard let subject, let data = UserDefaults.standard.data(forKey: Item.modelCache),
              let cache = try? JSONDecoder().decode(ModelCache.self, from: data), cache.subject == subject else { return [] }
        return cache.entries
    }

    // MARK: - ID token

    /// Signature (JWKS, RS256; one refetch for an unknown key), then issuer, audience, expiry, nonce and subject.
    /// Throws IDTokenError, or URLError when the keys cannot be fetched.
    private func verifiedClaims(_ token: String, clientID: String, nonce: String?, subject: String?) async throws -> IDTokenClaims {
        let jwt = try JWT.decode(token)
        do {
            try JWKS.verify(jwt, keys: try await keys(refetch: false))
        } catch IDTokenError.unknownKey {
            try JWKS.verify(jwt, keys: try await keys(refetch: true))
        }
        try ChatGPTAuth.validate(jwt.claims, clientID: clientID, nonce: nonce, subject: subject, now: Date())
        return jwt.claims
    }

    private func keys(refetch: Bool) async throws -> [JWKS.Key] {
        if !refetch, !jwks.isEmpty { return jwks }
        let request = URLRequest(url: ChatGPTAuth.jwksURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        let (data, response) = try await ChatGPTNet.session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let keys = JWKS.parse(data)
        guard !keys.isEmpty else { throw IDTokenError.unknownKey }
        jwks = keys
        return keys
    }

    // MARK: - Storage and network

    private func hostID() -> String {
        if let h = Keychain.read(Item.hostID), !h.isEmpty { return h }
        let h = ChatGPTAuth.newHostID()
        Keychain.write(h, Item.hostID)
        return h
    }

    private func store(_ s: Saved) {
        saved = s
        if !fake { Keychain.writeJSON(s, Item.saved) }
    }

    private func postForm(_ url: URL, _ body: Data) async throws -> (Data, Int) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = body
        let (data, response) = try await ChatGPTNet.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http.statusCode)
    }

    private static func signInNetwork(_ error: Error) -> SignInError {
        failure(error) == .noConnection ? .network : .unavailable
    }

    /// Network errors: no connection, else ChatGPT not available. Tokens stay.
    nonisolated static func failure(_ error: Error) -> ChatGPTFailure {
        if let f = error as? ChatGPTFailure { return f }
        guard let e = error as? URLError else { return .unavailable }
        switch e.code {
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
            return .noConnection
        default:
            return .unavailable
        }
    }
}

/// Ephemeral session for ChatGPT auth and inference: no cookies, no cache.
enum ChatGPTNet {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 120
        c.timeoutIntervalForResource = 600
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()
}

/// One sign-in attempt: the first callback with the right state wins, once. Thread-safe (the listener calls in
/// from its own queue).
final class SignInAttempt: @unchecked Sendable {
    enum Outcome: Equatable { case callback(String), cancelled, failed, timedOut }

    private let lock = NSLock()
    private let state: String
    private var outcome: Outcome?
    private var continuation: CheckedContinuation<Outcome, Never>?

    init(state: String) { self.state = state }

    func handle(_ r: LoopbackHTTP.Request) -> Data {
        guard r.method == "GET" else { return LoopbackHTTP.notFound() }
        #if DEBUG
        if r.path == "/debug/start", LaunchArgs.current.authLoopback {
            let q = FormEncoding.encode([("code", "test"), ("state", state),
                                         ("scope", ChatGPTAuth.scopes.joined(separator: " ")),
                                         ("client_id", "oaiapp_test")])
            return LoopbackHTTP.redirect(to: ChatGPTAuth.callbackPath + "?" + q)
        }
        #endif
        guard r.path == ChatGPTAuth.callbackPath else { return LoopbackHTTP.notFound() }
        guard let s = FormEncoding.decode(r.query)["state"], ChatGPTAuth.constantTimeEqual(s, state) else {
            return LoopbackHTTP.notFound()
        }
        resolve(.callback(r.query))
        return LoopbackHTTP.redirect(to: ChatGPTAuth.doneURL)
    }

    /// The sheet closed. A callback that already came in wins.
    func browserClosed() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { [self] in resolve(.cancelled) }
    }

    func wait(timeout: TimeInterval) async -> Outcome {
        await withCheckedContinuation { (c: CheckedContinuation<Outcome, Never>) in
            lock.lock()
            if let o = outcome {
                lock.unlock()
                c.resume(returning: o)
                return
            }
            continuation = c
            lock.unlock()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [self] in resolve(.timedOut) }
        }
    }

    func resolve(_ o: Outcome) {
        lock.lock()
        guard outcome == nil else { lock.unlock(); return }
        outcome = o
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: o)
    }
}
