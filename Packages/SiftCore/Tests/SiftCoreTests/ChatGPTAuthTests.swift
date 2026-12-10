import XCTest
@testable import SiftCore

/// Sign in with ChatGPT: PKCE, base64url, authorize URL, callback, form bodies, token records, loopback HTTP.
/// Every token and email here is fake.
final class ChatGPTAuthTests: XCTestCase {
    let redirect = ChatGPTAuth.redirectURI(port: ChatGPTAuth.preferredPort)
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: 1. PKCE

    func testPKCERFC7636Vector() {
        let v = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        XCTAssertEqual(PKCE.challenge(for: v), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let p = PKCE(verifier: v)
        XCTAssertEqual(p.verifier, v)
        XCTAssertEqual(p.challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testPKCEMake() {
        let urlSafe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        let a = PKCE.make(), b = PKCE.make()
        for p in [a, b] {
            XCTAssertEqual(p.verifier.count, 43)
            XCTAssertTrue(p.verifier.unicodeScalars.allSatisfy { urlSafe.contains($0) }, p.verifier)
            XCTAssertEqual(p.challenge.count, 43)
            XCTAssertTrue(p.challenge.unicodeScalars.allSatisfy { urlSafe.contains($0) }, p.challenge)
            XCTAssertEqual(p.challenge, PKCE.challenge(for: p.verifier))
        }
        XCTAssertNotEqual(a.verifier, b.verifier)
        XCTAssertNotEqual(a.challenge, b.challenge)
        XCTAssertEqual(ChatGPTAuth.randomToken(bytes: 16).count, 22)
        XCTAssertNotEqual(ChatGPTAuth.randomToken(), ChatGPTAuth.randomToken())
    }

    // MARK: 2. base64url, host id, constant-time compare

    func testBase64urlKnownValuesAndPadding() {
        XCTAssertEqual(ChatGPTAuth.base64url(Data()), "")
        XCTAssertEqual(ChatGPTAuth.base64url(Data("f".utf8)), "Zg")
        XCTAssertEqual(ChatGPTAuth.base64url(Data("fo".utf8)), "Zm8")
        XCTAssertEqual(ChatGPTAuth.base64url(Data("foo".utf8)), "Zm9v")
        XCTAssertEqual(ChatGPTAuth.base64url(Data([0xfb, 0xff])), "-_8")
        XCTAssertEqual(ChatGPTAuth.base64urlDecode("-_8"), Data([0xfb, 0xff]))
        XCTAssertEqual(ChatGPTAuth.base64urlDecode("Zg"), Data("f".utf8))
        XCTAssertEqual(ChatGPTAuth.base64urlDecode("Zm8"), Data("fo".utf8))
        XCTAssertEqual(ChatGPTAuth.base64urlDecode("Zg=="), Data("f".utf8))
        XCTAssertEqual(ChatGPTAuth.base64urlDecode(""), Data())
        XCTAssertNil(ChatGPTAuth.base64urlDecode("Z"))       // 1 char mod 4 is never valid
        XCTAssertNil(ChatGPTAuth.base64urlDecode("Zm9vY"))
        XCTAssertNil(ChatGPTAuth.base64urlDecode("!!!!"))
    }

    func testBase64urlRoundTripAllLengths() {
        for len in 0...40 {
            let d = Data((0..<len).map { UInt8(($0 * 37 + 250) & 0xff) })
            let s = ChatGPTAuth.base64url(d)
            XCTAssertFalse(s.contains("="), s)
            XCTAssertFalse(s.contains("+"), s)
            XCTAssertFalse(s.contains("/"), s)
            XCTAssertEqual(ChatGPTAuth.base64urlDecode(s), d, "len \(len)")
        }
    }

    func testNewHostID() {
        let a = ChatGPTAuth.newHostID(), b = ChatGPTAuth.newHostID()
        XCTAssertTrue(a.hasPrefix("urn:uuid:"))
        let rest = String(a.dropFirst("urn:uuid:".count))
        XCTAssertEqual(rest.count, 36)
        XCTAssertEqual(rest, rest.lowercased())
        XCTAssertNotNil(UUID(uuidString: rest))
        XCTAssertNotEqual(a, b)
    }

    func testConstantTimeEqual() {
        XCTAssertTrue(ChatGPTAuth.constantTimeEqual("abc", "abc"))
        XCTAssertTrue(ChatGPTAuth.constantTimeEqual("", ""))
        XCTAssertTrue(ChatGPTAuth.constantTimeEqual("état", "état"))
        XCTAssertFalse(ChatGPTAuth.constantTimeEqual("abc", "abd"))
        XCTAssertFalse(ChatGPTAuth.constantTimeEqual("abc", "ab"))
        XCTAssertFalse(ChatGPTAuth.constantTimeEqual("", "a"))
        XCTAssertFalse(ChatGPTAuth.constantTimeEqual("Abc", "abc"))
    }

    // MARK: 3. Authorize URL

    func request(clientID: String?, forceConsent: Bool = false) -> AuthorizeRequest {
        AuthorizeRequest(clientID: clientID, hostID: "urn:uuid:00000000-0000-4000-8000-000000000001",
                         redirectURI: redirect, state: "state-fake-1", nonce: "nonce-fake-1",
                         codeChallenge: "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM",
                         idTokenHint: "fake.id.hint", loginHint: "user@example.com", forceConsent: forceConsent)
    }

    func items(_ url: URL) -> [URLQueryItem] {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    }

    func values(_ url: URL, _ name: String) -> [String] {
        items(url).filter { $0.name == name }.compactMap(\.value)
    }

    func assertCommon(_ url: URL, file: StaticString = #filePath, line: UInt = #line) {
        let c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        XCTAssertEqual(c.scheme, "https", file: file, line: line)
        XCTAssertEqual(c.host, "auth.openai.com", file: file, line: line)
        XCTAssertEqual(c.path, "/api/accounts/authorize", file: file, line: line)
        let s = url.absoluteString
        XCTAssertFalse(s.contains(" "), file: file, line: line)
        XCTAssertFalse(s.contains("+"), file: file, line: line)
        XCTAssertTrue(s.contains("scope=openid%20profile%20email%20offline_access%20resource.invoke%20chatgpt.tokens.use.direct&"),
                      s, file: file, line: line)
        XCTAssertTrue(s.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A1455%2Fauth%2Fcallback&"), s, file: file, line: line)
        XCTAssertTrue(s.contains("resource=https%3A%2F%2Fapi.openai.com%2Fv1&"), s, file: file, line: line)
        XCTAssertEqual(values(url, "scope"), ["openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"],
                       file: file, line: line)
        XCTAssertEqual(values(url, "redirect_uri"), ["http://127.0.0.1:1455/auth/callback"], file: file, line: line)
        XCTAssertEqual(values(url, "resource"), ["https://api.openai.com/v1"], file: file, line: line)
        XCTAssertEqual(values(url, "response_type"), ["code"], file: file, line: line)
        XCTAssertEqual(values(url, "state"), ["state-fake-1"], file: file, line: line)
        XCTAssertEqual(values(url, "nonce"), ["nonce-fake-1"], file: file, line: line)
        XCTAssertEqual(values(url, "code_challenge_method"), ["S256"], file: file, line: line)
        XCTAssertEqual(values(url, "code_challenge"), ["E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"], file: file, line: line)
        XCTAssertEqual(values(url, "ext_agent_host_id"), ["urn:uuid:00000000-0000-4000-8000-000000000001"], file: file, line: line)
        XCTAssertEqual(values(url, "client_id").count, 1, file: file, line: line)
    }

    func testAuthorizeFirstRegistration() {
        let r = request(clientID: nil)
        XCTAssertFalse(r.isReauth)
        let url = r.url()
        assertCommon(url)
        XCTAssertEqual(values(url, "client_id"), ["dynamic_agent_client"])
        XCTAssertEqual(values(url, "agent_name_hint"), ["Sift"])
        XCTAssertTrue(values(url, "id_token_hint").isEmpty)
        XCTAssertTrue(values(url, "login_hint").isEmpty)
        XCTAssertTrue(values(url, "prompt").isEmpty)
        // An empty or dynamic client id is also a first registration.
        for id in ["", "dynamic_agent_client"] {
            let u = request(clientID: id).url()
            XCTAssertEqual(values(u, "client_id"), ["dynamic_agent_client"])
            XCTAssertEqual(values(u, "agent_name_hint"), ["Sift"])
            XCTAssertTrue(values(u, "id_token_hint").isEmpty)
        }
    }

    func testAuthorizeReauth() {
        let r = request(clientID: "oaiapp_x")
        XCTAssertTrue(r.isReauth)
        let url = r.url()
        assertCommon(url)
        XCTAssertEqual(values(url, "client_id"), ["oaiapp_x"])
        XCTAssertTrue(values(url, "agent_name_hint").isEmpty)
        XCTAssertEqual(values(url, "id_token_hint"), ["fake.id.hint"])
        XCTAssertEqual(values(url, "login_hint"), ["user@example.com"])
        XCTAssertTrue(url.absoluteString.contains("login_hint=user%40example.com"))
        XCTAssertTrue(values(url, "prompt").isEmpty)
    }

    func testAuthorizeForceConsent() {
        XCTAssertEqual(values(request(clientID: "oaiapp_x", forceConsent: true).url(), "prompt"), ["consent"])
        XCTAssertEqual(values(request(clientID: nil, forceConsent: true).url(), "prompt"), ["consent"])
    }

    func testAuthorizeEncodesOddValues() {
        var r = request(clientID: nil)
        r.state = "a+b/c=d&e f"
        let url = r.url()
        XCTAssertTrue(url.absoluteString.contains("state=a%2Bb%2Fc%3Dd%26e%20f&"), url.absoluteString)
        XCTAssertEqual(values(url, "state"), ["a+b/c=d&e f"])
        XCTAssertEqual(FormEncoding.decode(url.query ?? "")["state"], "a+b/c=d&e f")
    }

    // MARK: 4. Callback

    func testCallbackNewRegistrationSuccess() {
        let q = "code=fake-code-1&state=s1&client_id=oaiapp_new&scope=openid+profile+chatgpt.tokens.use.direct"
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: q, expectedState: "s1", pendingClientID: nil),
                       .code("fake-code-1", clientID: "oaiapp_new", scope: "openid profile chatgpt.tokens.use.direct"))
        let q2 = "code=fake-code-1&state=s1&client_id=oaiapp_new&scope=openid%20email"
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: q2, expectedState: "s1", pendingClientID: "dynamic_agent_client"),
                       .code("fake-code-1", clientID: "oaiapp_new", scope: "openid email"))
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "code=c&state=s1&client_id=oaiapp_new", expectedState: "s1", pendingClientID: ""),
                       .code("c", clientID: "oaiapp_new", scope: nil))
    }

    func testCallbackState() {
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "code=c&state=bad&client_id=oaiapp_new", expectedState: "s1", pendingClientID: nil),
                       .failed("state"))
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "code=c&client_id=oaiapp_new", expectedState: "s1", pendingClientID: nil),
                       .failed("state"))
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "code=c&state=&client_id=oaiapp_new", expectedState: "", pendingClientID: nil),
                       .failed("state"))
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "", expectedState: "s1", pendingClientID: nil), .failed("state"))
    }

    func testCallbackErrors() {
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "error=access_denied&state=s1", expectedState: "s1", pendingClientID: nil),
                       .denied)
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "error=access_denied&state=bad", expectedState: "s1", pendingClientID: nil),
                       .failed("state"))
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "error=access_denied", expectedState: "s1", pendingClientID: "oaiapp_x"),
                       .failed("state"))
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "error=server_error&state=s1&code=c", expectedState: "s1", pendingClientID: nil),
                       .failed("server_error"))
    }

    func testCallbackClientIDRules() {
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "code=c&state=s1", expectedState: "s1", pendingClientID: nil),
                       .failed("client_id"))
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "code=c&state=s1&client_id=", expectedState: "s1", pendingClientID: nil),
                       .failed("client_id"))
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "code=c&state=s1&client_id=dynamic_agent_client", expectedState: "s1",
                                                 pendingClientID: nil), .failed("client_id"))
        // Reauth: client_id may be omitted; the same one is fine; a different one fails.
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "code=c&state=s1&scope=openid", expectedState: "s1", pendingClientID: "oaiapp_x"),
                       .code("c", clientID: "oaiapp_x", scope: "openid"))
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "code=c&state=s1&client_id=oaiapp_x", expectedState: "s1", pendingClientID: "oaiapp_x"),
                       .code("c", clientID: "oaiapp_x", scope: nil))
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "code=c&state=s1&client_id=oaiapp_other", expectedState: "s1",
                                                 pendingClientID: "oaiapp_x"), .failed("client_id"))
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "code=c&state=s1&client_id=dynamic_agent_client", expectedState: "s1",
                                                 pendingClientID: "oaiapp_x"), .failed("client_id"))
    }

    func testCallbackMissingCode() {
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "state=s1&client_id=oaiapp_new", expectedState: "s1", pendingClientID: nil),
                       .failed("code"))
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "code=&state=s1&client_id=oaiapp_new", expectedState: "s1", pendingClientID: nil),
                       .failed("code"))
        XCTAssertEqual(ChatGPTAuth.parseCallback(query: "state=s1", expectedState: "s1", pendingClientID: "oaiapp_x"), .failed("code"))
    }

    func testFormDecode() {
        let d = FormEncoding.decode("a=1&a=2&b=x+y&c=%2B%26&d&=skip&&e=")
        XCTAssertEqual(d, ["a": "1", "b": "x y", "c": "+&", "d": "", "e": ""])
    }

    // MARK: 5. Form bodies

    func form(_ d: Data) -> [String: String] { FormEncoding.decode(String(data: d, encoding: .utf8)!) }

    let odd = "a+b/c=d&e f"

    func testCodeExchangeBody() {
        let d = ChatGPTAuth.codeExchangeBody(clientID: "oaiapp_x", code: "code " + odd, verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk",
                                             redirectURI: redirect)
        let s = String(data: d, encoding: .utf8)!
        XCTAssertFalse(s.contains(" "))
        XCTAssertFalse(s.contains("+"))
        XCTAssertEqual(form(d), [
            "grant_type": "authorization_code",
            "client_id": "oaiapp_x",
            "code": "code " + odd,
            "code_verifier": "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk",
            "redirect_uri": "http://127.0.0.1:1455/auth/callback",
            "resource": "https://api.openai.com/v1",
        ])
    }

    func testRefreshBody() {
        let d = ChatGPTAuth.refreshBody(clientID: "oaiapp_x" + odd, refreshToken: "fake-refresh/" + odd)
        let f = form(d)
        XCTAssertEqual(f, [
            "grant_type": "refresh_token",
            "client_id": "oaiapp_x" + odd,
            "refresh_token": "fake-refresh/" + odd,
            "resource": "https://api.openai.com/v1",
        ])
        XCTAssertNil(f["scope"])
        XCTAssertFalse(String(data: d, encoding: .utf8)!.contains("scope"))
    }

    func testRevokeBody() {
        XCTAssertEqual(form(ChatGPTAuth.revokeBody(clientID: "oaiapp_x", refreshToken: "fake-refresh " + odd)), [
            "token": "fake-refresh " + odd,
            "token_type_hint": "refresh_token",
            "client_id": "oaiapp_x",
        ])
    }

    // MARK: 6. Token response and OAuth errors

    func parse(_ json: String) throws -> TokenResponse { try TokenResponse.parse(Data(json.utf8)) }

    func testTokenResponseFull() throws {
        let t = try parse(#"""
        {"access_token":"fake-access","refresh_token":"fake-refresh","id_token":"fake.id.token","token_type":"Bearer",
         "expires_in":7200,"scope":"openid chatgpt.tokens.use.direct","earliest_refresh_at":1800000000}
        """#)
        XCTAssertEqual(t, TokenResponse(accessToken: "fake-access", refreshToken: "fake-refresh", idToken: "fake.id.token",
                                        tokenType: "Bearer", expiresIn: 7200, scope: "openid chatgpt.tokens.use.direct",
                                        earliestRefreshAt: Date(timeIntervalSince1970: 1_800_000_000)))
    }

    func testTokenResponseEarliestRefreshForms() throws {
        let ms = try parse(#"{"access_token":"a","earliest_refresh_at":1800000000500}"#)
        XCTAssertEqual(ms.earliestRefreshAt!.timeIntervalSince1970, 1_800_000_000.5, accuracy: 0.001)
        let str = try parse(#"{"access_token":"a","earliest_refresh_at":"1800000000"}"#)
        XCTAssertEqual(str.earliestRefreshAt, Date(timeIntervalSince1970: 1_800_000_000))
        let iso = try parse(#"{"access_token":"a","earliest_refresh_at":"2027-01-15T12:00:00Z"}"#)
        XCTAssertEqual(iso.earliestRefreshAt, Date(timeIntervalSince1970: 1_800_014_400))
        let isoFrac = try parse(#"{"access_token":"a","earliest_refresh_at":"2027-01-15T12:00:00.250Z"}"#)
        XCTAssertEqual(isoFrac.earliestRefreshAt!.timeIntervalSince1970, 1_800_014_400.25, accuracy: 0.001)
        XCTAssertNil(try parse(#"{"access_token":"a","earliest_refresh_at":"soon"}"#).earliestRefreshAt)
        XCTAssertNil(try parse(#"{"access_token":"a","earliest_refresh_at":0}"#).earliestRefreshAt)
        XCTAssertNil(try parse(#"{"access_token":"a"}"#).earliestRefreshAt)
    }

    func testTokenResponseDefaultsAndErrors() throws {
        let t = try parse(#"{"access_token":"a","refresh_token":"","id_token":""}"#)
        XCTAssertEqual(t.expiresIn, 3600)
        XCTAssertNil(t.refreshToken)
        XCTAssertNil(t.idToken)
        XCTAssertNil(t.scope)
        XCTAssertNil(t.tokenType)
        XCTAssertEqual(try parse(#"{"access_token":"a","expires_in":"120"}"#).expiresIn, 120)
        XCTAssertThrowsError(try parse(#"{"refresh_token":"r"}"#)) { XCTAssertEqual($0 as? TokenResponse.ParseError, .noAccessToken) }
        XCTAssertThrowsError(try parse(#"{"access_token":""}"#)) { XCTAssertEqual($0 as? TokenResponse.ParseError, .noAccessToken) }
        XCTAssertThrowsError(try parse("<html>")) { XCTAssertEqual($0 as? TokenResponse.ParseError, .badJSON) }
        XCTAssertThrowsError(try parse("[]")) { XCTAssertEqual($0 as? TokenResponse.ParseError, .badJSON) }
    }

    func testOAuthErrorFrom() {
        XCTAssertEqual(OAuthError.from(status: 400, body: Data(#"{"error":"invalid_grant","error_description":"x"}"#.utf8)),
                       OAuthError(status: 400, code: "invalid_grant"))
        XCTAssertEqual(OAuthError.from(status: 400, body: Data(#"{"error":{"code":"x","message":"m"}}"#.utf8)).code, "x")
        XCTAssertEqual(OAuthError.from(status: 400, body: Data(#"{"error":{"type":"y"}}"#.utf8)).code, "y")
        XCTAssertEqual(OAuthError.from(status: 502, body: Data("<html>bad gateway</html>".utf8)), OAuthError(status: 502, code: "http_502"))
        XCTAssertEqual(OAuthError.from(status: 500, body: Data()).code, "http_500")
        XCTAssertEqual(OAuthError.from(status: 400, body: Data(#"{"error":""}"#.utf8)).code, "http_400")
    }

    func testTerminalRefresh() {
        for code in ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
                     "refresh_token_invalidated", "refresh_token_reused"] {
            XCTAssertTrue(OAuthError(status: 400, code: code).isTerminalRefresh, code)
            XCTAssertTrue(ChatGPTAuth.isTerminalRefreshError(code), code)
        }
        let ic = OAuthError(status: 401, code: "invalid_client")
        XCTAssertFalse(ic.isTerminalRefresh)
        XCTAssertTrue(ic.isInvalidClient)
        XCTAssertFalse(OAuthError(status: 500, code: "http_500").isTerminalRefresh)
        XCTAssertFalse(OAuthError(status: 400, code: "invalid_grant").isInvalidClient)
    }

    // MARK: 7. Credentials

    let claims = IDTokenClaims(iss: ChatGPTAuth.issuer, aud: ["oaiapp_x"], sub: "user-fake-123", email: "user@example.com",
                               nonce: "nonce-fake-1", exp: Date(timeIntervalSince1970: 1_800_003_600))

    func token(refresh: String? = "fake-refresh-1", id: String? = "fake.id.token", scope: String? = nil,
               expiresIn: TimeInterval = 3600, earliest: Date? = nil, access: String = "fake-access-1") -> TokenResponse {
        TokenResponse(accessToken: access, refreshToken: refresh, idToken: id, expiresIn: expiresIn, scope: scope,
                      earliestRefreshAt: earliest)
    }

    func creds() throws -> ChatGPTCredentials {
        try ChatGPTCredentials.make(from: token(scope: "openid offline_access chatgpt.tokens.use.direct"), claims: claims,
                                    clientID: "oaiapp_x", hostID: "urn:uuid:host", callbackScope: nil, now: now)
    }

    func testCredentialsMake() throws {
        let c = try creds()
        XCTAssertEqual(c.clientID, "oaiapp_x")
        XCTAssertEqual(c.hostID, "urn:uuid:host")
        XCTAssertEqual(c.subject, "user-fake-123")
        XCTAssertEqual(c.email, "user@example.com")
        XCTAssertEqual(c.idToken, "fake.id.token")
        XCTAssertEqual(c.accessToken, "fake-access-1")
        XCTAssertEqual(c.refreshToken, "fake-refresh-1")
        XCTAssertEqual(c.expiresAt, now.addingTimeInterval(3600))
        XCTAssertEqual(c.savedAt, now)
        XCTAssertEqual(c.scopes, ["chatgpt.tokens.use.direct", "offline_access", "openid"])
        XCTAssertNil(c.earliestRefreshAt)
        XCTAssertTrue(c.planEnabled)

        // The token response scope wins over the callback scope.
        let both = try ChatGPTCredentials.make(from: token(scope: "openid"), claims: claims, clientID: "c", hostID: "h",
                                               callbackScope: "openid profile", now: now)
        XCTAssertEqual(both.scopes, ["openid"])
        // No token scope: the callback scope is used ('+' or space separated).
        let cb = try ChatGPTCredentials.make(from: token(earliest: now.addingTimeInterval(60)), claims: claims, clientID: "c",
                                             hostID: "h", callbackScope: "openid+profile chatgpt.tokens.use.direct", now: now)
        XCTAssertEqual(cb.scopes, ["chatgpt.tokens.use.direct", "openid", "profile"])
        XCTAssertEqual(cb.earliestRefreshAt, now.addingTimeInterval(60))
        let none = try ChatGPTCredentials.make(from: token(), claims: claims, clientID: "c", hostID: "h", callbackScope: nil, now: now)
        XCTAssertEqual(none.scopes, [])
        XCTAssertFalse(none.planEnabled)

        var noEmail = claims
        noEmail.email = nil
        XCTAssertEqual(try ChatGPTCredentials.make(from: token(), claims: noEmail, clientID: "c", hostID: "h", callbackScope: nil,
                                                   now: now).email, "")

        XCTAssertThrowsError(try ChatGPTCredentials.make(from: token(refresh: nil), claims: claims, clientID: "c", hostID: "h",
                                                         callbackScope: nil, now: now)) {
            XCTAssertEqual($0 as? ChatGPTCredentials.MakeError, .noRefreshToken)
        }
        XCTAssertThrowsError(try ChatGPTCredentials.make(from: token(id: nil), claims: claims, clientID: "c", hostID: "h",
                                                         callbackScope: nil, now: now)) {
            XCTAssertEqual($0 as? ChatGPTCredentials.MakeError, .noIDToken)
        }
    }

    func testCredentialsUpdated() throws {
        let c = try creds()
        let later = now.addingTimeInterval(3000)
        // Rotation: new refresh token, new scopes, new id token and email.
        var newClaims = claims
        newClaims.email = "other@example.com"
        let r = c.updated(with: token(refresh: "fake-refresh-2", id: "fake.id.token2", scope: "openid", expiresIn: 1800,
                                      earliest: later.addingTimeInterval(600), access: "fake-access-2"),
                          claims: newClaims, now: later)
        XCTAssertEqual(r.accessToken, "fake-access-2")
        XCTAssertEqual(r.refreshToken, "fake-refresh-2")
        XCTAssertEqual(r.idToken, "fake.id.token2")
        XCTAssertEqual(r.email, "other@example.com")
        XCTAssertEqual(r.scopes, ["openid"])
        XCTAssertFalse(r.planEnabled)
        XCTAssertEqual(r.expiresAt, later.addingTimeInterval(1800))
        XCTAssertEqual(r.savedAt, later)
        XCTAssertEqual(r.earliestRefreshAt, later.addingTimeInterval(600))
        XCTAssertEqual(r.clientID, c.clientID)
        XCTAssertEqual(r.hostID, c.hostID)
        XCTAssertEqual(r.subject, c.subject)

        // The response omits refresh token, id token and scope: keep the old ones.
        let k = c.updated(with: token(refresh: nil, id: nil, scope: nil, access: "fake-access-3"), claims: nil, now: later)
        XCTAssertEqual(k.accessToken, "fake-access-3")
        XCTAssertEqual(k.refreshToken, "fake-refresh-1")
        XCTAssertEqual(k.idToken, "fake.id.token")
        XCTAssertEqual(k.scopes, c.scopes)
        XCTAssertEqual(k.email, "user@example.com")
        XCTAssertTrue(k.planEnabled)
        XCTAssertNil(k.earliestRefreshAt)

        // Claims with an empty email keep the old email.
        var empty = claims
        empty.email = ""
        XCTAssertEqual(c.updated(with: token(), claims: empty, now: later).email, "user@example.com")
    }

    func testNeedsRefreshBoundaries() throws {
        let c = try creds()   // expiresAt = now + 3600
        let exp = c.expiresAt
        XCTAssertFalse(c.needsRefresh(now: now))
        XCTAssertFalse(c.needsRefresh(now: exp.addingTimeInterval(-301)))
        XCTAssertTrue(c.needsRefresh(now: exp.addingTimeInterval(-300)))
        XCTAssertTrue(c.needsRefresh(now: exp))
        XCTAssertTrue(c.needsRefresh(now: exp.addingTimeInterval(10)))
        XCTAssertFalse(c.needsRefresh(now: exp.addingTimeInterval(-1), margin: 0))
        XCTAssertTrue(c.needsRefresh(now: exp, margin: 0))
    }

    func testRefreshDueHonorsEarliestRefreshAt() throws {
        var c = try creds()
        let exp = c.expiresAt
        // No earliest: due exactly when needsRefresh says so.
        XCTAssertFalse(c.refreshDue(now: exp.addingTimeInterval(-301)))
        XCTAssertTrue(c.refreshDue(now: exp.addingTimeInterval(-300)))
        // Earliest inside the refresh window: wait for it.
        c.earliestRefreshAt = exp.addingTimeInterval(-100)
        XCTAssertFalse(c.refreshDue(now: exp.addingTimeInterval(-200)))
        XCTAssertFalse(c.refreshDue(now: exp.addingTimeInterval(-100.5)))
        XCTAssertTrue(c.refreshDue(now: exp.addingTimeInterval(-100)))
        // Earliest in the past: due.
        c.earliestRefreshAt = now
        XCTAssertTrue(c.refreshDue(now: exp.addingTimeInterval(-200)))
        // Not needed yet: never due, whatever earliest says.
        XCTAssertFalse(c.refreshDue(now: now.addingTimeInterval(10)))
        // Expired: due even when earliest is still in the future.
        c.earliestRefreshAt = exp.addingTimeInterval(1000)
        XCTAssertFalse(c.refreshDue(now: exp.addingTimeInterval(-1)))
        XCTAssertTrue(c.refreshDue(now: exp))
        XCTAssertTrue(c.refreshDue(now: exp.addingTimeInterval(10)))
    }

    func testCredentialsCodableRoundTrip() throws {
        var c = try creds()
        for earliest in [nil, now.addingTimeInterval(120.25)] as [Date?] {
            c.earliestRefreshAt = earliest
            let d = try JSONEncoder().encode(c)
            XCTAssertEqual(try JSONDecoder().decode(ChatGPTCredentials.self, from: d), c)
        }
    }

    // MARK: 10. Loopback HTTP

    func testLoopbackParseFullRequest() {
        let raw = "GET /auth/callback?code=fake-code&state=s1&scope=openid+email HTTP/1.1\r\nHost: 127.0.0.1:1455\r\n\r\n"
        XCTAssertEqual(LoopbackHTTP.parse(Data(raw.utf8)),
                       .request(.init(method: "GET", path: "/auth/callback", query: "code=fake-code&state=s1&scope=openid+email")))
        // Only the request line is needed.
        XCTAssertEqual(LoopbackHTTP.parse(Data("GET /auth/callback?x=1 HTTP/1.0\r\n".utf8)),
                       .request(.init(method: "GET", path: "/auth/callback", query: "x=1")))
        // A slice whose startIndex is not 0.
        let full = Data(("JUNK" + raw).utf8)
        XCTAssertEqual(LoopbackHTTP.parse(full[full.startIndex + 4 ..< full.endIndex]),
                       .request(.init(method: "GET", path: "/auth/callback", query: "code=fake-code&state=s1&scope=openid+email")))
    }

    func testLoopbackParsePathWithoutQuery() {
        XCTAssertEqual(LoopbackHTTP.parse(Data("GET /favicon.ico HTTP/1.1\r\n\r\n".utf8)),
                       .request(.init(method: "GET", path: "/favicon.ico", query: "")))
        XCTAssertEqual(LoopbackHTTP.parse(Data("GET /auth/callback? HTTP/1.1\r\n".utf8)),
                       .request(.init(method: "GET", path: "/auth/callback", query: "")))
    }

    func testLoopbackParseIncompleteAndInvalid() {
        XCTAssertEqual(LoopbackHTTP.parse(Data()), .incomplete)
        XCTAssertEqual(LoopbackHTTP.parse(Data("GET /auth/callback?code=abc".utf8)), .incomplete)
        XCTAssertEqual(LoopbackHTTP.parse(Data("GET /auth/callback?code=abc HTTP/1.1\r".utf8)), .incomplete)
        XCTAssertEqual(LoopbackHTTP.parse(Data(repeating: 0x41, count: 8192)), .incomplete)
        XCTAssertEqual(LoopbackHTTP.parse(Data(repeating: 0x41, count: 8193)), .invalid)
        XCTAssertEqual(LoopbackHTTP.parse(Data("garbage\r\n".utf8)), .invalid)
        XCTAssertEqual(LoopbackHTTP.parse(Data("\r\n".utf8)), .invalid)
        XCTAssertEqual(LoopbackHTTP.parse(Data("GET noslash HTTP/1.1\r\n".utf8)), .invalid)
        XCTAssertEqual(LoopbackHTTP.parse(Data("GET / FTP/1.0\r\n".utf8)), .invalid)
        XCTAssertEqual(LoopbackHTTP.parse(Data("GET / HTTP/1.1 extra\r\n".utf8)), .invalid)
        XCTAssertEqual(LoopbackHTTP.parse(Data([0x47, 0x45, 0x54, 0x20, 0xff, 0xfe, 0x0d, 0x0a])), .invalid)
    }

    func testLoopbackResponses() {
        let r = String(data: LoopbackHTTP.redirect(to: ChatGPTAuth.doneURL), encoding: .utf8)!
        XCTAssertTrue(r.hasPrefix("HTTP/1.1 302 "))
        XCTAssertTrue(r.contains("\r\nLocation: com.quinton.sift://auth-done\r\n"))
        XCTAssertTrue(r.contains("Content-Length: 0\r\n"))
        XCTAssertTrue(r.hasSuffix("\r\n\r\n"))
        let nf = String(data: LoopbackHTTP.notFound(), encoding: .utf8)!
        XCTAssertTrue(nf.hasPrefix("HTTP/1.1 404 "))
        XCTAssertTrue(nf.hasSuffix("\r\n\r\n"))
    }

    func testRedirectURIAndConstants() {
        XCTAssertEqual(ChatGPTAuth.redirectURI(port: 1455), "http://127.0.0.1:1455/auth/callback")
        XCTAssertEqual(ChatGPTAuth.redirectURI(port: 50123), "http://127.0.0.1:50123/auth/callback")
        XCTAssertEqual(ChatGPTAuth.scopes.joined(separator: " "),
                       "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct")
        XCTAssertTrue(ChatGPTAuth.scopes.contains(ChatGPTAuth.planScope))
        XCTAssertTrue(ChatGPTAuth.doneURL.hasPrefix(ChatGPTAuth.appScheme + "://"))
    }
}
