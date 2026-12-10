import Foundation
import CryptoKit
import Security

/// Sign in with ChatGPT, open-source token sharing ("route 2"). Pure logic only: URLs, form bodies, callback
/// parsing, token records, ID-token checks. The app does the network and the browser. See docs/SIWC.md.
public enum ChatGPTAuth {
    public static let issuer = "https://auth.openai.com"
    public static let authorizeURL = URL(string: "https://auth.openai.com/api/accounts/authorize")!
    public static let tokenURL = URL(string: "https://auth.openai.com/api/accounts/oauth/token")!
    public static let revokeURL = URL(string: "https://auth.openai.com/api/accounts/oauth/revoke")!
    public static let jwksURL = URL(string: "https://auth.openai.com/.well-known/jwks.json")!
    public static let usageURL = URL(string: "https://chatgpt.com/settings/usage")!
    public static let modelsURL = URL(string: "https://api.openai.com/v1/models")!
    public static let responsesURL = URL(string: "https://api.openai.com/v1/responses")!

    public static let resource = "https://api.openai.com/v1"
    public static let scopes = ["openid", "profile", "email", "offline_access", "resource.invoke", "chatgpt.tokens.use.direct"]
    /// The scope that allows inference on the user's ChatGPT plan.
    public static let planScope = "chatgpt.tokens.use.direct"
    /// First-time registration entry point. Never saved, never used for token calls.
    public static let dynamicClientID = "dynamic_agent_client"
    public static let agentName = "Sift"

    /// The loopback callback. Only the port may change between sign-ins.
    public static let callbackPath = "/auth/callback"
    public static let preferredPort: UInt16 = 1455
    /// The loopback page answers with a 302 to this URL. ASWebAuthenticationSession ends on it. No data in it.
    public static let appScheme = "com.quinton.sift"
    public static let doneURL = "com.quinton.sift://auth-done"

    public static func redirectURI(port: UInt16) -> String { "http://127.0.0.1:\(port)\(callbackPath)" }

    /// A random URL-safe value (state, nonce, PKCE verifier).
    public static func randomToken(bytes: Int = 32) -> String {
        var b = [UInt8](repeating: 0, count: bytes)
        if SecRandomCopyBytes(kSecRandomDefault, bytes, &b) != errSecSuccess {
            var g = SystemRandomNumberGenerator()
            for i in b.indices { b[i] = UInt8.random(in: .min ... .max, using: &g) }
        }
        return base64url(Data(b))
    }

    /// Opaque per-device host id. Made once, then kept.
    public static func newHostID() -> String { "urn:uuid:" + UUID().uuidString.lowercased() }

    public static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func base64urlDecode(_ text: String) -> Data? {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let rem = s.count % 4
        if rem == 1 { return nil }
        if rem > 0 { s += String(repeating: "=", count: 4 - rem) }
        return Data(base64Encoded: s)
    }

    /// Compare two secrets without an early exit.
    public static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in x.indices { diff |= x[i] ^ y[i] }
        return diff == 0
    }
}

// MARK: - PKCE

public struct PKCE: Sendable, Equatable {
    public let verifier: String
    public let challenge: String

    public init(verifier: String) {
        self.verifier = verifier
        self.challenge = PKCE.challenge(for: verifier)
    }

    /// 32 random bytes = a 43-character verifier.
    public static func make() -> PKCE { PKCE(verifier: ChatGPTAuth.randomToken(bytes: 32)) }

    /// S256: base64url(SHA-256(verifier)), no padding.
    public static func challenge(for verifier: String) -> String {
        ChatGPTAuth.base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
    }
}

// MARK: - Form encoding

public enum FormEncoding {
    private static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    public static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    public static func encode(_ pairs: [(String, String)]) -> String {
        pairs.map { encode($0.0) + "=" + encode($0.1) }.joined(separator: "&")
    }

    /// Query or form string to a dictionary. "+" is a space. The first value of a repeated key wins.
    public static func decode(_ query: String) -> [String: String] {
        var out: [String: String] = [:]
        for part in query.split(separator: "&", omittingEmptySubsequences: true) {
            let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            func clean(_ s: Substring) -> String {
                String(s).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(s)
            }
            let key = clean(kv[0])
            guard !key.isEmpty, out[key] == nil else { continue }
            out[key] = kv.count > 1 ? clean(kv[1]) : ""
        }
        return out
    }
}

// MARK: - Authorize

public struct AuthorizeRequest: Sendable, Equatable {
    /// The issued client id of a saved registration. nil = first registration (dynamic_agent_client).
    public var clientID: String?
    public var hostID: String
    public var redirectURI: String
    public var state: String
    public var nonce: String
    public var codeChallenge: String
    /// Reauthorization only.
    public var idTokenHint: String?
    public var loginHint: String?
    /// Ask for consent again (turn ChatGPT plan use back on).
    public var forceConsent: Bool

    public init(clientID: String?, hostID: String, redirectURI: String, state: String, nonce: String,
                codeChallenge: String, idTokenHint: String? = nil, loginHint: String? = nil, forceConsent: Bool = false) {
        self.clientID = clientID; self.hostID = hostID; self.redirectURI = redirectURI; self.state = state
        self.nonce = nonce; self.codeChallenge = codeChallenge; self.idTokenHint = idTokenHint
        self.loginHint = loginHint; self.forceConsent = forceConsent
    }

    public var parameters: [(String, String)] {
        var p: [(String, String)] = []
        if let clientID, !clientID.isEmpty, clientID != ChatGPTAuth.dynamicClientID {
            p.append(("client_id", clientID))
        } else {
            p.append(("client_id", ChatGPTAuth.dynamicClientID))
            p.append(("agent_name_hint", ChatGPTAuth.agentName))
        }
        p.append(("ext_agent_host_id", hostID))
        if isReauth {
            if let idTokenHint, !idTokenHint.isEmpty { p.append(("id_token_hint", idTokenHint)) }
            if let loginHint, !loginHint.isEmpty { p.append(("login_hint", loginHint)) }
        }
        p.append(("response_type", "code"))
        p.append(("redirect_uri", redirectURI))
        p.append(("scope", ChatGPTAuth.scopes.joined(separator: " ")))
        p.append(("resource", ChatGPTAuth.resource))
        p.append(("state", state))
        p.append(("nonce", nonce))
        p.append(("code_challenge_method", "S256"))
        p.append(("code_challenge", codeChallenge))
        if forceConsent { p.append(("prompt", "consent")) }
        return p
    }

    public var isReauth: Bool {
        guard let clientID else { return false }
        return !clientID.isEmpty && clientID != ChatGPTAuth.dynamicClientID
    }

    /// Never log this URL: it can hold the ID token hint.
    public func url() -> URL {
        URL(string: ChatGPTAuth.authorizeURL.absoluteString + "?" + FormEncoding.encode(parameters))!
    }
}

// MARK: - Callback

public enum CallbackOutcome: Equatable, Sendable {
    /// clientID is the issued id to use for the code exchange.
    case code(String, clientID: String, scope: String?)
    case denied
    /// Short reason for tests. Not shown to the user.
    case failed(String)
}

extension ChatGPTAuth {
    /// The loopback callback query. State first, then the OAuth error, then the code and client id rules.
    public static func parseCallback(query: String, expectedState: String, pendingClientID: String?) -> CallbackOutcome {
        let q = FormEncoding.decode(query)
        guard let state = q["state"], !expectedState.isEmpty, constantTimeEqual(state, expectedState) else {
            return .failed("state")
        }
        if let error = q["error"] { return error == "access_denied" ? .denied : .failed(error) }
        guard let code = q["code"], !code.isEmpty else { return .failed("code") }
        let returned = q["client_id"].flatMap { $0.isEmpty ? nil : $0 }
        if let pending = pendingClientID, !pending.isEmpty, pending != dynamicClientID {
            // Reauthorization: the callback may omit client_id; a different one is rejected.
            if let returned, returned != pending { return .failed("client_id") }
            return .code(code, clientID: pending, scope: q["scope"])
        }
        guard let returned, returned != dynamicClientID else { return .failed("client_id") }
        return .code(code, clientID: returned, scope: q["scope"])
    }

    public static func codeExchangeBody(clientID: String, code: String, verifier: String, redirectURI: String) -> Data {
        Data(FormEncoding.encode([
            ("grant_type", "authorization_code"),
            ("client_id", clientID),
            ("code", code),
            ("code_verifier", verifier),
            ("redirect_uri", redirectURI),
            ("resource", resource),
        ]).utf8)
    }

    /// No scope: the grant stays as it is.
    public static func refreshBody(clientID: String, refreshToken: String) -> Data {
        Data(FormEncoding.encode([
            ("grant_type", "refresh_token"),
            ("client_id", clientID),
            ("refresh_token", refreshToken),
            ("resource", resource),
        ]).utf8)
    }

    public static func revokeBody(clientID: String, refreshToken: String) -> Data {
        Data(FormEncoding.encode([
            ("token", refreshToken),
            ("token_type_hint", "refresh_token"),
            ("client_id", clientID),
        ]).utf8)
    }

    /// Refresh errors that mean the refresh token is dead: drop the tokens and sign in again.
    public static func isTerminalRefreshError(_ code: String) -> Bool {
        ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
         "refresh_token_invalidated", "refresh_token_reused"].contains(code)
    }
}

// MARK: - Token response

public struct TokenResponse: Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String?
    public var idToken: String?
    public var tokenType: String?
    public var expiresIn: TimeInterval
    public var scope: String?
    public var earliestRefreshAt: Date?

    public init(accessToken: String, refreshToken: String?, idToken: String?, tokenType: String? = "Bearer",
                expiresIn: TimeInterval, scope: String?, earliestRefreshAt: Date? = nil) {
        self.accessToken = accessToken; self.refreshToken = refreshToken; self.idToken = idToken
        self.tokenType = tokenType; self.expiresIn = expiresIn; self.scope = scope; self.earliestRefreshAt = earliestRefreshAt
    }

    public enum ParseError: Error, Equatable { case badJSON, noAccessToken }

    public static func parse(_ data: Data) throws -> TokenResponse {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw ParseError.badJSON }
        guard let access = obj["access_token"] as? String, !access.isEmpty else { throw ParseError.noAccessToken }
        func str(_ k: String) -> String? { (obj[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        let expires = number(obj["expires_in"]) ?? 3600
        return TokenResponse(accessToken: access, refreshToken: str("refresh_token"), idToken: str("id_token"),
                             tokenType: str("token_type"), expiresIn: expires, scope: str("scope"),
                             earliestRefreshAt: date(obj["earliest_refresh_at"]))
    }

    static func number(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    /// Unix seconds (or ms), or an ISO 8601 string.
    static func date(_ v: Any?) -> Date? {
        if let s = v as? String {
            if let n = Double(s) { return date(n) }
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = f.date(from: s) { return d }
            f.formatOptions = [.withInternetDateTime]
            return f.date(from: s)
        }
        guard let n = number(v), n > 0 else { return nil }
        return Date(timeIntervalSince1970: n > 1e12 ? n / 1000 : n)
    }
}

/// The OAuth error code from a token or revoke endpoint body ({"error": "invalid_grant"} or {"error": {"code": ...}}).
public struct OAuthError: Error, Equatable, Sendable {
    public var status: Int
    public var code: String

    public init(status: Int, code: String) { self.status = status; self.code = code }

    public static func from(status: Int, body: Data) -> OAuthError {
        let obj = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        if let code = obj?["error"] as? String, !code.isEmpty { return OAuthError(status: status, code: code) }
        if let err = obj?["error"] as? [String: Any], let code = (err["code"] as? String) ?? (err["type"] as? String), !code.isEmpty {
            return OAuthError(status: status, code: code)
        }
        return OAuthError(status: status, code: "http_\(status)")
    }

    public var isTerminalRefresh: Bool { ChatGPTAuth.isTerminalRefreshError(code) }
    public var isInvalidClient: Bool { code == "invalid_client" }
}

// MARK: - Credentials

/// One ChatGPT sign-in on this device. Kept in the Keychain as JSON. Never logged.
public struct ChatGPTCredentials: Codable, Equatable, Sendable {
    public var clientID: String
    public var hostID: String
    public var subject: String
    public var email: String
    public var idToken: String
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date
    public var scopes: [String]
    public var savedAt: Date
    public var earliestRefreshAt: Date?

    public init(clientID: String, hostID: String, subject: String, email: String, idToken: String, accessToken: String,
                refreshToken: String, expiresAt: Date, scopes: [String], savedAt: Date, earliestRefreshAt: Date? = nil) {
        self.clientID = clientID; self.hostID = hostID; self.subject = subject; self.email = email; self.idToken = idToken
        self.accessToken = accessToken; self.refreshToken = refreshToken; self.expiresAt = expiresAt; self.scopes = scopes
        self.savedAt = savedAt; self.earliestRefreshAt = earliestRefreshAt
    }

    public enum MakeError: Error, Equatable { case noRefreshToken, noIDToken }

    /// After a code exchange. Scopes come from the token response, else from the callback.
    public static func make(from t: TokenResponse, claims: IDTokenClaims, clientID: String, hostID: String,
                            callbackScope: String?, now: Date) throws -> ChatGPTCredentials {
        guard let refresh = t.refreshToken else { throw MakeError.noRefreshToken }
        guard let id = t.idToken else { throw MakeError.noIDToken }
        return ChatGPTCredentials(
            clientID: clientID, hostID: hostID, subject: claims.sub, email: claims.email ?? "",
            idToken: id, accessToken: t.accessToken, refreshToken: refresh,
            expiresAt: now.addingTimeInterval(t.expiresIn), scopes: scopeList(t.scope ?? callbackScope),
            savedAt: now, earliestRefreshAt: t.earliestRefreshAt)
    }

    /// After a refresh. Access token, expiry, scopes and the rotated refresh token change together.
    public func updated(with t: TokenResponse, claims: IDTokenClaims?, now: Date) -> ChatGPTCredentials {
        var c = self
        c.accessToken = t.accessToken
        if let r = t.refreshToken { c.refreshToken = r }
        c.expiresAt = now.addingTimeInterval(t.expiresIn)
        if let s = t.scope { c.scopes = Self.scopeList(s) }
        if let id = t.idToken { c.idToken = id }
        if let e = claims?.email, !e.isEmpty { c.email = e }
        c.savedAt = now
        c.earliestRefreshAt = t.earliestRefreshAt
        return c
    }

    public static func scopeList(_ s: String?) -> [String] {
        (s ?? "").split(whereSeparator: { $0 == " " || $0 == "+" }).map(String.init).sorted()
    }

    public var planEnabled: Bool { scopes.contains(ChatGPTAuth.planScope) }

    /// Refresh before use when the access token ends within `margin`.
    public func needsRefresh(now: Date, margin: TimeInterval = 300) -> Bool {
        now >= expiresAt.addingTimeInterval(-margin)
    }

    /// Background refresh on launch: only when due and not before earliest_refresh_at (unless already expired).
    public func refreshDue(now: Date, margin: TimeInterval = 300) -> Bool {
        guard needsRefresh(now: now, margin: margin) else { return false }
        if now >= expiresAt { return true }
        if let e = earliestRefreshAt, now < e { return false }
        return true
    }
}

// MARK: - ID token

public struct IDTokenClaims: Equatable, Sendable {
    public var iss: String
    public var aud: [String]
    public var sub: String
    public var email: String?
    public var nonce: String?
    public var exp: Date
    public var iat: Date?

    public init(iss: String, aud: [String], sub: String, email: String?, nonce: String?, exp: Date, iat: Date? = nil) {
        self.iss = iss; self.aud = aud; self.sub = sub; self.email = email; self.nonce = nonce; self.exp = exp; self.iat = iat
    }
}

public enum IDTokenError: Error, Equatable, Sendable {
    case malformed, algorithm, issuer, audience, expired, nonce, subject, signature, unknownKey
}

public struct JWT: Sendable {
    public let alg: String
    public let kid: String?
    public let claims: IDTokenClaims
    public let signingInput: Data
    public let signature: Data

    public static func decode(_ token: String) throws -> JWT {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let hData = ChatGPTAuth.base64urlDecode(String(parts[0])),
              let pData = ChatGPTAuth.base64urlDecode(String(parts[1])),
              let sig = ChatGPTAuth.base64urlDecode(String(parts[2])),
              let header = (try? JSONSerialization.jsonObject(with: hData)) as? [String: Any],
              let p = (try? JSONSerialization.jsonObject(with: pData)) as? [String: Any] else {
            throw IDTokenError.malformed
        }
        guard let iss = p["iss"] as? String, let sub = p["sub"] as? String, !sub.isEmpty,
              let expN = TokenResponse.number(p["exp"]) else { throw IDTokenError.malformed }
        var aud: [String] = []
        if let a = p["aud"] as? String { aud = [a] } else if let a = p["aud"] as? [Any] { aud = a.compactMap { $0 as? String } }
        let claims = IDTokenClaims(
            iss: iss, aud: aud, sub: sub, email: p["email"] as? String, nonce: p["nonce"] as? String,
            exp: Date(timeIntervalSince1970: expN),
            iat: TokenResponse.number(p["iat"]).map { Date(timeIntervalSince1970: $0) })
        return JWT(alg: (header["alg"] as? String) ?? "", kid: header["kid"] as? String, claims: claims,
                   signingInput: Data("\(parts[0]).\(parts[1])".utf8), signature: sig)
    }
}

extension ChatGPTAuth {
    /// Issuer, audience, expiry (60 s skew), nonce (nil = skip, for refresh), and the expected subject if known.
    public static func validate(_ c: IDTokenClaims, clientID: String, nonce: String?, subject: String? = nil,
                                now: Date, skew: TimeInterval = 60) throws {
        guard c.iss == issuer else { throw IDTokenError.issuer }
        guard c.aud.contains(clientID) else { throw IDTokenError.audience }
        guard now < c.exp.addingTimeInterval(skew) else { throw IDTokenError.expired }
        if let nonce { guard let n = c.nonce, constantTimeEqual(n, nonce) else { throw IDTokenError.nonce } }
        if let subject, !subject.isEmpty { guard c.sub == subject else { throw IDTokenError.subject } }
    }
}

// MARK: - JWKS (RS256)

public enum JWKS {
    public struct Key: Sendable, Equatable {
        public let kid: String
        public let n: Data
        public let e: Data
        public init(kid: String, n: Data, e: Data) { self.kid = kid; self.n = n; self.e = e }
    }

    /// RSA signing keys from a JWKS document.
    public static func parse(_ data: Data) -> [Key] {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let keys = obj["keys"] as? [[String: Any]] else { return [] }
        return keys.compactMap { k in
            guard (k["kty"] as? String) == "RSA", let kid = k["kid"] as? String,
                  let n = (k["n"] as? String).flatMap(ChatGPTAuth.base64urlDecode),
                  let e = (k["e"] as? String).flatMap(ChatGPTAuth.base64urlDecode),
                  !n.isEmpty, !e.isEmpty else { return nil }
            if let use = k["use"] as? String, use != "sig" { return nil }
            return Key(kid: kid, n: n, e: e)
        }
    }

    /// PKCS#1 RSAPublicKey: SEQUENCE { INTEGER n, INTEGER e }.
    public static func rsaPublicKeyDER(n: Data, e: Data) -> Data {
        let body = derInteger(n) + derInteger(e)
        return Data([0x30]) + derLength(body.count) + body
    }

    static func derInteger(_ raw: Data) -> Data {
        var bytes = Array(raw.drop(while: { $0 == 0 }))
        if bytes.isEmpty { bytes = [0] }
        if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
        return Data([0x02]) + derLength(bytes.count) + Data(bytes)
    }

    static func derLength(_ n: Int) -> Data {
        if n < 0x80 { return Data([UInt8(n)]) }
        var v = n
        var out: [UInt8] = []
        while v > 0 { out.insert(UInt8(v & 0xff), at: 0); v >>= 8 }
        return Data([0x80 | UInt8(out.count)] + out)
    }

    public static func secKey(_ key: Key) throws -> SecKey {
        let modulusBits = key.n.drop(while: { $0 == 0 }).count * 8
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: modulusBits,
        ]
        var error: Unmanaged<CFError>?
        guard let k = SecKeyCreateWithData(rsaPublicKeyDER(n: key.n, e: key.e) as CFData, attrs as CFDictionary, &error) else {
            throw IDTokenError.signature
        }
        return k
    }

    /// RS256 only; the kid must be in the set. Throws .unknownKey so the caller can refetch the JWKS once.
    public static func verify(_ jwt: JWT, keys: [Key]) throws {
        guard jwt.alg == "RS256" else { throw IDTokenError.algorithm }
        guard let kid = jwt.kid, !kid.isEmpty else { throw IDTokenError.malformed }
        guard let key = keys.first(where: { $0.kid == kid }) else { throw IDTokenError.unknownKey }
        let sec = try secKey(key)
        var error: Unmanaged<CFError>?
        guard SecKeyVerifySignature(sec, .rsaSignatureMessagePKCS1v15SHA256, jwt.signingInput as CFData,
                                    jwt.signature as CFData, &error) else {
            throw IDTokenError.signature
        }
    }
}

// MARK: - Loopback HTTP

/// The tiny HTTP side of the loopback listener: parse one request line, write one response.
public enum LoopbackHTTP {
    public struct Request: Equatable, Sendable {
        public var method: String
        public var path: String
        public var query: String
    }

    public enum Parse: Equatable, Sendable {
        case incomplete
        case invalid
        case request(Request)
    }

    public static let maxRequestBytes = 8192

    /// Needs only the request line ("GET /auth/callback?code=..&state=.. HTTP/1.1\r\n").
    public static func parse(_ data: Data) -> Parse {
        guard let end = data.firstRange(of: Data("\r\n".utf8)) else {
            return data.count > maxRequestBytes ? .invalid : .incomplete
        }
        guard let line = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return .invalid }
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 3, parts[2].hasPrefix("HTTP/1."), parts[1].hasPrefix("/") else { return .invalid }
        let target = String(parts[1])
        let path: String, query: String
        if let q = target.firstIndex(of: "?") {
            path = String(target[..<q]); query = String(target[target.index(after: q)...])
        } else {
            path = target; query = ""
        }
        return .request(Request(method: String(parts[0]), path: path, query: query))
    }

    public static func redirect(to location: String) -> Data {
        Data(("HTTP/1.1 302 Found\r\nLocation: \(location)\r\nContent-Length: 0\r\nCache-Control: no-store\r\n" +
              "Referrer-Policy: no-referrer\r\nConnection: close\r\n\r\n").utf8)
    }

    public static func notFound() -> Data {
        Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
    }
}
