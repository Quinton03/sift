import XCTest
import Security
@testable import SiftCore

/// ID token checks, JWKS (RS256), ChatGPT failure mapping, model catalog, and the ChatGPT summary body and stream.
/// Every token and email here is fake. The one JWKS fixture is a public key.
final class ChatGPTTokenAndAPITests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func b64(_ obj: [String: Any]) -> String {
        ChatGPTAuth.base64url(try! JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]))
    }

    func payload(aud: Any = "oaiapp_x", iss: String = ChatGPTAuth.issuer, nonce: String? = "nonce-fake-1",
                 exp: Double = 1_800_003_600) -> [String: Any] {
        var p: [String: Any] = ["iss": iss, "aud": aud, "sub": "user-fake-123", "email": "user@example.com",
                                "exp": exp, "iat": 1_800_000_000]
        if let nonce { p["nonce"] = nonce }
        return p
    }

    func unsigned(header: [String: Any] = ["alg": "RS256", "kid": "k1"], _ p: [String: Any]) -> String {
        b64(header) + "." + b64(p) + "." + ChatGPTAuth.base64url(Data("fake-signature".utf8))
    }

    func claims(_ p: [String: Any]) throws -> IDTokenClaims { try JWT.decode(unsigned(p)).claims }

    // MARK: 8. JWT.decode + validate

    func testJWTDecode() throws {
        let t = unsigned(payload())
        let j = try JWT.decode(t)
        XCTAssertEqual(j.alg, "RS256")
        XCTAssertEqual(j.kid, "k1")
        XCTAssertEqual(j.claims, IDTokenClaims(iss: "https://auth.openai.com", aud: ["oaiapp_x"], sub: "user-fake-123",
                                               email: "user@example.com", nonce: "nonce-fake-1",
                                               exp: Date(timeIntervalSince1970: 1_800_003_600), iat: now))
        let parts = t.split(separator: ".")
        XCTAssertEqual(j.signingInput, Data("\(parts[0]).\(parts[1])".utf8))
        XCTAssertEqual(j.signature, Data("fake-signature".utf8))
        XCTAssertEqual(try claims(payload(aud: ["a", "oaiapp_x", 7] as [Any])).aud, ["a", "oaiapp_x"])
        XCTAssertNil(try JWT.decode(unsigned(header: ["alg": "RS256"], payload())).kid)
    }

    func testJWTDecodeMalformed() {
        let good = unsigned(payload())
        let parts = good.split(separator: ".").map(String.init)
        var noSub = payload(); noSub["sub"] = ""
        var noExp = payload(); noExp["exp"] = nil
        var noIss = payload(); noIss["iss"] = nil
        let bad = [
            "", "abc", "a.b", parts.joined(separator: ".") + ".x",
            "Z." + parts[1] + "." + parts[2],                          // header not base64url
            ChatGPTAuth.base64url(Data("not json".utf8)) + "." + parts[1] + "." + parts[2],
            parts[0] + "." + ChatGPTAuth.base64url(Data("[1]".utf8)) + "." + parts[2],
            parts[0] + "." + parts[1] + ".Z",                           // signature not base64url
            unsigned(noSub), unsigned(noExp), unsigned(noIss),
        ]
        for t in bad {
            XCTAssertThrowsError(try JWT.decode(t), t) { XCTAssertEqual($0 as? IDTokenError, .malformed, t) }
        }
    }

    func testValidatePassesAndAudForms() throws {
        XCTAssertNoThrow(try ChatGPTAuth.validate(claims(payload()), clientID: "oaiapp_x", nonce: "nonce-fake-1",
                                                  subject: "user-fake-123", now: now))
        XCTAssertNoThrow(try ChatGPTAuth.validate(claims(payload(aud: ["other", "oaiapp_x"])), clientID: "oaiapp_x",
                                                  nonce: "nonce-fake-1", now: now))
        // nil nonce skips the nonce check (refresh), even when the token has none or another one.
        XCTAssertNoThrow(try ChatGPTAuth.validate(claims(payload(nonce: nil)), clientID: "oaiapp_x", nonce: nil, now: now))
        XCTAssertNoThrow(try ChatGPTAuth.validate(claims(payload(nonce: "other")), clientID: "oaiapp_x", nonce: nil, now: now))
        // nil or empty subject skips the subject check.
        XCTAssertNoThrow(try ChatGPTAuth.validate(claims(payload()), clientID: "oaiapp_x", nonce: nil, subject: "", now: now))
    }

    func assertInvalid(_ c: IDTokenClaims, _ expected: IDTokenError, clientID: String = "oaiapp_x", nonce: String? = "nonce-fake-1",
                       subject: String? = nil, now: Date? = nil, line: UInt = #line) {
        XCTAssertThrowsError(try ChatGPTAuth.validate(c, clientID: clientID, nonce: nonce, subject: subject, now: now ?? self.now),
                             line: line) {
            XCTAssertEqual($0 as? IDTokenError, expected, line: line)
        }
    }

    func testValidateFailures() throws {
        assertInvalid(try claims(payload(iss: "https://auth.example.com")), .issuer)
        assertInvalid(try claims(payload(iss: "https://auth.openai.com/")), .issuer)
        assertInvalid(try claims(payload()), .audience, clientID: "oaiapp_other")
        assertInvalid(try claims(payload(aud: ["a", "b"])), .audience)
        assertInvalid(try claims(payload(aud: [String]())), .audience)
        assertInvalid(try claims(payload()), .nonce, nonce: "nonce-other")
        assertInvalid(try claims(payload(nonce: nil)), .nonce)
        assertInvalid(try claims(payload()), .subject, subject: "user-other")
    }

    func testValidateExpirySkew() throws {
        let exp = 1_800_000_000.0
        let c = try claims(payload(exp: exp))
        XCTAssertNoThrow(try ChatGPTAuth.validate(c, clientID: "oaiapp_x", nonce: nil, now: Date(timeIntervalSince1970: exp + 59)))
        assertInvalid(c, .expired, nonce: nil, now: Date(timeIntervalSince1970: exp + 60))
        assertInvalid(c, .expired, nonce: nil, now: Date(timeIntervalSince1970: exp + 61))
        XCTAssertNoThrow(try ChatGPTAuth.validate(c, clientID: "oaiapp_x", nonce: nil, now: Date(timeIntervalSince1970: exp + 5),
                                                  skew: 10))
        assertInvalid(try claims(payload(exp: 1_700_000_000)), .expired)
    }

    // MARK: 9. JWKS

    /// Reads one DER TLV at i. Short and long length forms.
    func derRead(_ b: [UInt8], _ i: inout Int) -> (tag: UInt8, body: [UInt8]) {
        let tag = b[i]; i += 1
        var len = Int(b[i]); i += 1
        if len & 0x80 != 0 {
            let n = len & 0x7f
            len = 0
            for _ in 0..<n { len = (len << 8) | Int(b[i]); i += 1 }
        }
        let body = Array(b[i..<(i + len)]); i += len
        return (tag, body)
    }

    struct TestKey {
        let priv: SecKey
        let der: Data
        let n: Data
        let e: Data
    }

    func makeKey() throws -> TestKey {
        let attrs: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits as String: 2048]
        var err: Unmanaged<CFError>?
        guard let priv = SecKeyCreateRandomKey(attrs as CFDictionary, &err) else {
            throw err!.takeRetainedValue() as Error
        }
        let pub = try XCTUnwrap(SecKeyCopyPublicKey(priv))
        guard let der = SecKeyCopyExternalRepresentation(pub, &err) as Data? else { throw err!.takeRetainedValue() as Error }
        let bytes = [UInt8](der)
        var i = 0
        let seq = derRead(bytes, &i)
        XCTAssertEqual(seq.tag, 0x30)
        XCTAssertEqual(i, bytes.count)
        var j = 0
        let n = derRead(seq.body, &j)
        let e = derRead(seq.body, &j)
        XCTAssertEqual(n.tag, 0x02)
        XCTAssertEqual(e.tag, 0x02)
        XCTAssertEqual(j, seq.body.count)
        // A JWK holds the unsigned big-endian value: no DER sign byte.
        return TestKey(priv: priv, der: der, n: Data(n.body.drop(while: { $0 == 0 })), e: Data(e.body.drop(while: { $0 == 0 })))
    }

    func sign(_ key: SecKey, header: [String: Any], payload p: [String: Any]) throws -> String {
        let input = b64(header) + "." + b64(p)
        var err: Unmanaged<CFError>?
        guard let sig = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(input.utf8) as CFData, &err) as Data? else {
            throw err!.takeRetainedValue() as Error
        }
        return input + "." + ChatGPTAuth.base64url(sig)
    }

    func jwks(_ k: TestKey, kid: String) -> Data {
        let doc: [String: Any] = ["keys": [
            ["kty": "EC", "kid": "ec1", "crv": "P-256", "x": "AA", "y": "AA"],
            ["kty": "RSA", "kid": "enc1", "use": "enc", "n": ChatGPTAuth.base64url(k.n), "e": ChatGPTAuth.base64url(k.e)],
            ["kty": "RSA", "kid": "bad1", "n": "", "e": "AQAB"],
            ["kty": "RSA", "kid": kid, "use": "sig", "alg": "RS256", "n": ChatGPTAuth.base64url(k.n), "e": ChatGPTAuth.base64url(k.e)],
        ]]
        return try! JSONSerialization.data(withJSONObject: doc)
    }

    func testJWKSWithGeneratedKey() throws {
        let k = try makeKey()
        XCTAssertEqual(k.n.count, 256)
        XCTAssertEqual(k.e, Data([0x01, 0x00, 0x01]))

        // The DER we build equals Apple's export byte for byte (leading 0x00 on a high-bit modulus).
        XCTAssertEqual(JWKS.rsaPublicKeyDER(n: k.n, e: k.e), k.der)
        XCTAssertEqual(k.n.first! & 0x80, 0x80)   // a full 2048-bit modulus always has the top bit set
        XCTAssertEqual(Array(k.der.prefix(9)), [0x30, 0x82, 0x01, 0x0a, 0x02, 0x82, 0x01, 0x01, 0x00])
        // Extra leading zeros in the JWK value do not change the DER.
        XCTAssertEqual(JWKS.rsaPublicKeyDER(n: Data([0, 0]) + k.n, e: k.e), k.der)

        let keys = JWKS.parse(jwks(k, kid: "test-kid-1"))
        XCTAssertEqual(keys.map(\.kid), ["test-kid-1"])
        XCTAssertEqual(keys.first?.n, k.n)
        XCTAssertEqual(keys.first?.e, k.e)

        let header: [String: Any] = ["alg": "RS256", "kid": "test-kid-1", "typ": "JWT"]
        let token = try sign(k.priv, header: header, payload: payload())
        let jwt = try JWT.decode(token)
        XCTAssertNoThrow(try JWKS.verify(jwt, keys: keys))
        XCTAssertNoThrow(try ChatGPTAuth.validate(jwt.claims, clientID: "oaiapp_x", nonce: "nonce-fake-1", now: now))

        // Tampered payload, same signature.
        let parts = token.split(separator: ".").map(String.init)
        let tampered = parts[0] + "." + b64(payload(aud: "oaiapp_evil")) + "." + parts[2]
        XCTAssertThrowsError(try JWKS.verify(JWT.decode(tampered), keys: keys)) { XCTAssertEqual($0 as? IDTokenError, .signature) }
        // Tampered signature.
        var sig = try XCTUnwrap(ChatGPTAuth.base64urlDecode(parts[2]))
        sig[sig.startIndex] ^= 0x01
        let badSig = parts[0] + "." + parts[1] + "." + ChatGPTAuth.base64url(sig)
        XCTAssertThrowsError(try JWKS.verify(JWT.decode(badSig), keys: keys)) { XCTAssertEqual($0 as? IDTokenError, .signature) }

        // Unknown kid.
        let other = try sign(k.priv, header: ["alg": "RS256", "kid": "test-kid-2"], payload: payload())
        XCTAssertThrowsError(try JWKS.verify(JWT.decode(other), keys: keys)) { XCTAssertEqual($0 as? IDTokenError, .unknownKey) }
        XCTAssertThrowsError(try JWKS.verify(jwt, keys: [])) { XCTAssertEqual($0 as? IDTokenError, .unknownKey) }
        // Wrong algorithm.
        let hs = try sign(k.priv, header: ["alg": "HS256", "kid": "test-kid-1"], payload: payload())
        XCTAssertThrowsError(try JWKS.verify(JWT.decode(hs), keys: keys)) { XCTAssertEqual($0 as? IDTokenError, .algorithm) }
        let none = try sign(k.priv, header: ["alg": "none", "kid": "test-kid-1"], payload: payload())
        XCTAssertThrowsError(try JWKS.verify(JWT.decode(none), keys: keys)) { XCTAssertEqual($0 as? IDTokenError, .algorithm) }
        // No kid.
        let noKid = try sign(k.priv, header: ["alg": "RS256"], payload: payload())
        XCTAssertThrowsError(try JWKS.verify(JWT.decode(noKid), keys: keys)) { XCTAssertEqual($0 as? IDTokenError, .malformed) }
        // Right kid, wrong key material.
        let k2 = try makeKey()
        let swapped = JWKS.parse(jwks(k2, kid: "test-kid-1"))
        XCTAssertThrowsError(try JWKS.verify(jwt, keys: swapped)) { XCTAssertEqual($0 as? IDTokenError, .signature) }
    }

    func testDERHelpers() {
        XCTAssertEqual(JWKS.derLength(0x7f), Data([0x7f]))
        XCTAssertEqual(JWKS.derLength(0x80), Data([0x81, 0x80]))
        XCTAssertEqual(JWKS.derLength(0x101), Data([0x82, 0x01, 0x01]))
        XCTAssertEqual(JWKS.derInteger(Data([0x01, 0x00, 0x01])), Data([0x02, 0x03, 0x01, 0x00, 0x01]))
        XCTAssertEqual(JWKS.derInteger(Data([0x80])), Data([0x02, 0x02, 0x00, 0x80]))
        XCTAssertEqual(JWKS.derInteger(Data([0x00, 0x00, 0x7f])), Data([0x02, 0x01, 0x7f]))
        XCTAssertEqual(JWKS.derInteger(Data([0x00])), Data([0x02, 0x01, 0x00]))
    }

    /// One key from https://auth.openai.com/.well-known/jwks.json (fetched 2026-12-09). Public key, not a secret.
    let liveJWKS = #"""
    {"keys":[{"kty":"RSA","kid":"5hxNB29cVIpw_H1e-1Di3NHAg9hyjKXjMVWDbYV1PtY","use":"sig","alg":"RS256","n":"ufhRE0cR7TEMsWFvqZa97AO7C6gHRMG-qPu7UPa_lUTHcwc80EtbdjQy3gw_hzi8xwoWXamyjEtCYEMeTTT1XMGg6Pm_-JANwIJ0pJMDObS41X2OnGF50aBUI4iH84_E_l8iU2FMzIsM_WR18PsKDeTrNFRKD_i4t0nE1l-O-UGW9Pt4C2XgQyUS7NmSL8l6oy4pLajcTkDNvYdDm9ld78m3cjh77huyepxrQKvbXG6cEf6L_CRvS537nGLgovp6Kknt8BoHalyxZ_mjuqx8AaCMxgZxa7Etbk7SQqSfy0_05a4zC4gkSk73DGSBbTfPRz3ac7DNnSNK5HeCIGzHpQ","e":"AQAB"}]}
    """#

    func testLiveJWKSFixtureBuildsKey() throws {
        let keys = JWKS.parse(Data(liveJWKS.utf8))
        XCTAssertEqual(keys.count, 1)
        let key = try XCTUnwrap(keys.first)
        XCTAssertEqual(key.kid, "5hxNB29cVIpw_H1e-1Di3NHAg9hyjKXjMVWDbYV1PtY")
        XCTAssertEqual(key.n.count, 256)
        XCTAssertEqual(key.e, Data([0x01, 0x00, 0x01]))
        let sec = try JWKS.secKey(key)
        let attrs = try XCTUnwrap(SecKeyCopyAttributes(sec) as? [String: Any])
        XCTAssertEqual((attrs[kSecAttrKeySizeInBits as String] as? NSNumber)?.intValue, 2048)
        XCTAssertEqual(SecKeyCopyExternalRepresentation(sec, nil) as Data?, JWKS.rsaPublicKeyDER(n: key.n, e: key.e))
        // A token signed by someone else under this kid fails the signature check.
        let k = try makeKey()
        let forged = try sign(k.priv, header: ["alg": "RS256", "kid": key.kid], payload: payload())
        XCTAssertThrowsError(try JWKS.verify(JWT.decode(forged), keys: keys)) { XCTAssertEqual($0 as? IDTokenError, .signature) }
    }

    func testJWKSParseJunk() {
        XCTAssertEqual(JWKS.parse(Data("nope".utf8)), [])
        XCTAssertEqual(JWKS.parse(Data(#"{"keys":"x"}"#.utf8)), [])
        XCTAssertEqual(JWKS.parse(Data(#"{"keys":[{"kty":"RSA","n":"AQAB","e":"AQAB"}]}"#.utf8)), [])
    }

    // MARK: 11. ChatGPTFailure

    func body(_ s: String) -> Data { Data(s.utf8) }

    func testClassifyCodes() {
        let table: [(String, ChatGPTFailure)] = [
            ("subscription_sharing_usage_limit_exceeded", .usageLimit),
            ("subscription_sharing_user_not_eligible", .notEligible),
            ("subscription_sharing_usage_unavailable", .unavailable),
            ("subscription_sharing_user_unavailable", .unavailable),
            ("subscription_sharing_invalid_user", .signedOut),
            ("subscription_sharing_unsupported_capability", .unsupported(param: "tools")),
            ("subscription_sharing_route_not_supported", .accessDenied),
            ("chatpass_v2_scope_not_authorized", .accessDenied),
            ("chatpass_v2_invalid_authorization_context", .accessDenied),
            ("model_not_found", .modelNotFound),
            ("rate_limit_exceeded", .usageLimit),
            ("insufficient_quota", .usageLimit),
        ]
        for (code, expected) in table {
            // The code wins over the status.
            for status in [400, 401, 403, 429, 500] {
                let b = body(#"{"error":{"code":"\#(code)","message":"fake message","param":"tools"}}"#)
                XCTAssertEqual(ChatGPTFailure.classify(status: status, body: b), expected, "\(code) \(status)")
            }
            XCTAssertEqual(ChatGPTFailure.classify(code: code, status: nil, param: "tools"), expected, code)
        }
        XCTAssertEqual(ChatGPTFailure.classify(code: "subscription_sharing_unsupported_capability", status: 400),
                       .unsupported(param: nil))
    }

    func testClassifyStatusAndBodies() {
        XCTAssertEqual(ChatGPTFailure.classify(status: 401, body: body(#"{"detail":"x"}"#)), .signedOut)
        XCTAssertEqual(ChatGPTFailure.classify(status: 403, body: body(#"{"detail":"x"}"#)), .accessDenied)
        XCTAssertEqual(ChatGPTFailure.classify(status: 503, body: body(#"{"detail":"x"}"#)), .unavailable)
        XCTAssertEqual(ChatGPTFailure.classify(status: 400, body: body(#"{"detail":"x"}"#)), .failed(nil))
        XCTAssertEqual(ChatGPTFailure.classify(status: 429, body: Data()), .usageLimit)
        XCTAssertEqual(ChatGPTFailure.classify(status: 404, body: Data()), .modelNotFound)
        XCTAssertEqual(ChatGPTFailure.classify(status: 500, body: body("<html>")), .unavailable)
        XCTAssertEqual(ChatGPTFailure.classify(status: 599, body: Data()), .unavailable)
        XCTAssertEqual(ChatGPTFailure.classify(status: 418, body: Data()), .failed(nil))
        // {"error": "code"} string form.
        XCTAssertEqual(ChatGPTFailure.classify(status: 400, body: body(#"{"error":"invalid_grant"}"#)), .failed(nil))
        XCTAssertEqual(ChatGPTFailure.classify(status: 401, body: body(#"{"error":"invalid_grant"}"#)), .signedOut)
        XCTAssertEqual(ChatGPTFailure.classify(status: 400, body: body(#"{"error":"insufficient_quota"}"#)), .usageLimit)
        // An unknown code with a message: the message, as one short line.
        XCTAssertEqual(ChatGPTFailure.classify(status: 400, body: body(#"{"error":{"code":"weird","message":"Bad\n  thing"}}"#)),
                       .failed("Bad thing"))
        XCTAssertEqual(ChatGPTFailure.classify(status: 400, body: body(#"{"error":{"message":"{\"raw\":1}"}}"#)), .failed(nil))
        let long = String(repeating: "a", count: 300)
        if case .failed(let s) = ChatGPTFailure.classify(code: nil, status: 400, message: long) {
            XCTAssertEqual(s?.count, 160)
            XCTAssertTrue(s?.hasSuffix("...") ?? false)
        } else { XCTFail("expected .failed") }
    }

    func testFailureMessages() {
        let all: [ChatGPTFailure] = [.usageLimit, .notEligible, .signedOut, .planOff, .unavailable, .accessDenied, .noConnection,
                                     .modelNotFound, .unsupported(param: nil), .unsupported(param: "x"), .failed(nil), .failed("Custom")]
        for f in all {
            XCTAssertFalse(f.message.isEmpty, "\(f)")
            XCTAssertFalse(f.message.contains("\u{2014}"), "\(f)")
            XCTAssertFalse(f.message.contains("\u{2013}"), "\(f)")
        }
        XCTAssertEqual(ChatGPTFailure.failed("Custom").message, "Custom")
        XCTAssertEqual(ChatGPTFailure.usageLimitMessage, ChatGPTFailure.usageLimit.message)
        XCTAssertEqual(ChatGPTFailure.signInMessages, [ChatGPTFailure.signedOut.message, ChatGPTFailure.planOff.message])
        XCTAssertFalse(ChatGPTFailure.signInMessages.contains(ChatGPTFailure.usageLimitMessage))
    }

    func testFailureFromSummaryError() {
        XCTAssertEqual(ChatGPTFailure.from(.failed(code: "subscription_sharing_usage_limit_exceeded", message: "m", param: nil)), .usageLimit)
        XCTAssertEqual(ChatGPTFailure.from(.failed(code: "subscription_sharing_unsupported_capability", message: "m", param: "reasoning")),
                       .unsupported(param: "reasoning"))
        XCTAssertEqual(ChatGPTFailure.from(.failed(code: "chatpass_v2_scope_not_authorized", message: "m", param: nil)), .accessDenied)
        XCTAssertEqual(ChatGPTFailure.from(.failed(code: "something_new", message: "Server said no", param: nil)), .failed("Server said no"))
        XCTAssertEqual(ChatGPTFailure.from(.api("Boom")), .failed("Boom"))
        XCTAssertEqual(ChatGPTFailure.from(.refusal("x")), .failed("The model refused"))
        XCTAssertEqual(ChatGPTFailure.from(.incomplete("stream_ended")), .failed(nil))
        XCTAssertEqual(ChatGPTFailure.from(.noOutput), .failed(nil))
        XCTAssertEqual(ChatGPTFailure.from(.badJSON), .failed(nil))
    }

    // MARK: 12. ModelCatalog

    func testModelCatalogParse() {
        let d = body(#"""
        {"models":[
          {"slug":"gpt-b","display_name":"GPT B","visibility":"list"},
          {"slug":"gpt-hidden","display_name":"Hidden","visibility":"hide"},
          {"slug":"gpt-a","visibility":"list"},
          {"slug":"gpt-c","display_name":"","visibility":"list"},
          {"slug":"gpt-b","display_name":"GPT B again","visibility":"list"},
          {"slug":"","display_name":"Empty","visibility":"list"},
          {"display_name":"No slug","visibility":"list"},
          {"slug":"gpt-novis","display_name":"No vis"}
        ]}
        """#)
        XCTAssertEqual(ModelCatalog.parse(d), [
            .init(slug: "gpt-b", name: "GPT B"),
            .init(slug: "gpt-a", name: "gpt-a"),
            .init(slug: "gpt-c", name: "gpt-c"),
        ])
        XCTAssertEqual(ModelCatalog.parse(body("junk")), [])
        XCTAssertEqual(ModelCatalog.parse(body(#"{"data":[]}"#)), [])
        XCTAssertEqual(ModelCatalog.parse(body(#"{"models":"x"}"#)), [])
        XCTAssertEqual(ModelCatalog.parse(Data()), [])
    }

    func testModelCatalogPick() {
        let e: [ModelCatalog.Entry] = [.init(slug: "x", name: "X"), .init(slug: "p2", name: "P2"), .init(slug: "p1", name: "P1")]
        let pref = ["p1", "p2"]
        XCTAssertEqual(ModelCatalog.pick(saved: "x", entries: e, preferred: pref), "x")
        XCTAssertEqual(ModelCatalog.pick(saved: "gone", entries: e, preferred: pref), "p1")
        XCTAssertEqual(ModelCatalog.pick(saved: nil, entries: e, preferred: pref), "p1")
        XCTAssertEqual(ModelCatalog.pick(saved: nil, entries: e, preferred: ["p2", "p1"]), "p2")
        XCTAssertEqual(ModelCatalog.pick(saved: "gone", entries: e, preferred: ["zz"]), "x")
        XCTAssertNil(ModelCatalog.pick(saved: "x", entries: [], preferred: pref))
        XCTAssertNil(ModelCatalog.pick(saved: nil, entries: []))
        // Default preferred list.
        let d: [ModelCatalog.Entry] = [.init(slug: "other", name: "O"), .init(slug: ModelCatalog.preferred[1], name: "T")]
        XCTAssertEqual(ModelCatalog.pick(saved: nil, entries: d), ModelCatalog.preferred[1])
        XCTAssertEqual(e.map(\.id), ["x", "p2", "p1"])
    }

    // MARK: 13. chatGPTBody

    func json(_ d: Data) -> [String: Any] { try! JSONSerialization.jsonObject(with: d) as! [String: Any] }

    let forbidden = ["max_output_tokens", "temperature", "top_p", "metadata", "user", "previous_response_id", "background",
                     "truncation", "prompt"]

    func testChatGPTBody() {
        let t = "[0:01] hello \"there\"\n[0:05] bye"
        let o = json(SummaryRequest.chatGPTBody(model: "gpt-6.2-sol", transcript: t))
        XCTAssertEqual(o["model"] as? String, "gpt-6.2-sol")
        XCTAssertEqual(o["store"] as? Bool, false)
        XCTAssertEqual(o["stream"] as? Bool, true)
        XCTAssertEqual(o["instructions"] as? String, SummaryRequest.instructions)
        let input = o["input"] as? [[String: Any]]
        XCTAssertEqual(input?.count, 1)
        XCTAssertEqual(input?.first?["role"] as? String, "user")
        XCTAssertEqual(input?.first?["content"] as? String, t)
        XCTAssertEqual(input?.first?.count, 2)
        let f = (o["text"] as? [String: Any])?["format"] as? [String: Any]
        XCTAssertEqual(f?["type"] as? String, "json_schema")
        XCTAssertEqual(f?["name"] as? String, "summary")
        XCTAssertEqual(f?["strict"] as? Bool, true)
        XCTAssertNotNil(f?["schema"] as? [String: Any])
        for k in forbidden { XCTAssertNil(o[k], k) }
        XCTAssertEqual(Set(o.keys), ["model", "instructions", "input", "store", "stream", "text"])

        let plain = json(SummaryRequest.chatGPTBody(model: "m", transcript: t, structured: false))
        XCTAssertNil(plain["text"])
        XCTAssertEqual(plain["stream"] as? Bool, true)
        XCTAssertEqual(plain["store"] as? Bool, false)
        XCTAssertNotNil(plain["input"] as? [[String: Any]])
        for k in forbidden { XCTAssertNil(plain[k], k) }
        XCTAssertEqual(Set(plain.keys), ["model", "instructions", "input", "store", "stream"])

        XCTAssertEqual(SummaryRequest.chatGPTBody(model: "m", transcript: t), SummaryRequest.chatGPTBody(model: "m", transcript: t))
    }

    func testOldBodyStillSendsStringInput() {
        let o = json(SummaryRequest.body(model: "m", transcript: "[0:01] hi"))
        XCTAssertEqual(o["input"] as? String, "[0:01] hi")
        XCTAssertNil(o["stream"])
        XCTAssertNotNil(o["text"])
        let msgs = json(SummaryRequest.body(model: "m", transcript: "x", inputAsMessages: true, structured: false))
        XCTAssertEqual((msgs["input"] as? [[String: Any]])?.first?["content"] as? String, "x")
        XCTAssertNil(msgs["text"])
        XCTAssertNil(msgs["stream"])
    }

    // MARK: 14. parseStream(requireCompleted:)

    let good = #"{"title":"Budget plan","summary":"We met.","keyPoints":["A"],"actionItems":[]}"#

    func line(_ obj: [String: Any]) -> [String] {
        let d = try! JSONSerialization.data(withJSONObject: obj)
        return ["event: \(obj["type"] as! String)", "data: " + String(data: d, encoding: .utf8)!, ""]
    }

    func deltas(_ text: String) -> [String] {
        stride(from: 0, to: text.count, by: 10).flatMap { i -> [String] in
            let s = text.index(text.startIndex, offsetBy: i)
            let e = text.index(s, offsetBy: min(10, text.count - i))
            return line(["type": "response.output_text.delta", "delta": String(text[s..<e])])
        }
    }

    func completed(_ text: String?) -> [String] {
        var resp: [String: Any] = ["status": "completed"]
        if let text { resp["output"] = [["type": "message", "content": [["type": "output_text", "text": text]]]] }
        return line(["type": "response.completed", "response": resp])
    }

    func testRequireCompletedWithoutCompletedThrows() {
        let lines = deltas(good)
        XCTAssertEqual(try SummaryParser.parseStream(lines).title, "Budget plan")    // default: deltas are enough
        XCTAssertThrowsError(try SummaryParser.parseStream(lines, requireCompleted: true)) {
            XCTAssertEqual($0 as? SummaryError, .incomplete("stream_ended"))
        }
        XCTAssertThrowsError(try SummaryParser.parseStream([], requireCompleted: true)) {
            XCTAssertEqual($0 as? SummaryError, .incomplete("stream_ended"))
        }
        XCTAssertThrowsError(try SummaryParser.parseStream(lines + ["data: [DONE]"], requireCompleted: true)) {
            XCTAssertEqual($0 as? SummaryError, .incomplete("stream_ended"))
        }
    }

    func testRequireCompletedWithCompletedPasses() throws {
        XCTAssertEqual(try SummaryParser.parseStream(deltas(good) + completed(good), requireCompleted: true).title, "Budget plan")
        // Completed with no output: the deltas give the result.
        XCTAssertEqual(try SummaryParser.parseStream(deltas(good) + completed(nil), requireCompleted: true).title, "Budget plan")
        // Completed only.
        XCTAssertEqual(try SummaryParser.parseStream(completed(good), requireCompleted: true).summary, "We met.")
        // Completed with nothing at all.
        XCTAssertThrowsError(try SummaryParser.parseStream(completed(nil), requireCompleted: true)) {
            XCTAssertEqual($0 as? SummaryError, .noOutput)
        }
    }

    func testStreamFailedWithCode() {
        let failed = line(["type": "response.failed", "response": ["status": "failed", "error": [
            "code": "subscription_sharing_usage_limit_exceeded", "message": "Usage limit reached"]]])
        for require in [true, false] {
            XCTAssertThrowsError(try SummaryParser.parseStream(deltas("{\"ti") + failed, requireCompleted: require)) {
                XCTAssertEqual($0 as? SummaryError, .failed(code: "subscription_sharing_usage_limit_exceeded",
                                                            message: "Usage limit reached", param: nil))
                XCTAssertEqual(ChatGPTFailure.from($0 as! SummaryError), .usageLimit)
            }
        }
        let withParam = line(["type": "response.failed", "response": ["error": [
            "code": "subscription_sharing_unsupported_capability", "message": "No", "param": "tools"]]])
        XCTAssertThrowsError(try SummaryParser.parseStream(withParam, requireCompleted: true)) {
            XCTAssertEqual($0 as? SummaryError, .failed(code: "subscription_sharing_unsupported_capability", message: "No", param: "tools"))
        }
        // The error event form, with the code at the top level.
        let err = line(["type": "error", "code": "chatpass_v2_scope_not_authorized", "message": "Denied"])
        XCTAssertThrowsError(try SummaryParser.parseStream(err, requireCompleted: true)) {
            XCTAssertEqual($0 as? SummaryError, .failed(code: "chatpass_v2_scope_not_authorized", message: "Denied", param: nil))
        }
    }

    func testStreamFailedWithoutCodeStillAPI() {
        let failed = line(["type": "response.failed", "response": ["error": ["message": "Overloaded"]]])
        for require in [true, false] {
            XCTAssertThrowsError(try SummaryParser.parseStream(failed, requireCompleted: require)) {
                XCTAssertEqual($0 as? SummaryError, .api("Overloaded"))
            }
        }
        let emptyCode = line(["type": "response.failed", "response": ["error": ["code": "", "message": "Overloaded"]]])
        XCTAssertThrowsError(try SummaryParser.parseStream(emptyCode, requireCompleted: true)) {
            XCTAssertEqual($0 as? SummaryError, .api("Overloaded"))
        }
        let noMsg = line(["type": "response.failed"])
        XCTAssertThrowsError(try SummaryParser.parseStream(noMsg, requireCompleted: true)) {
            XCTAssertEqual($0 as? SummaryError, .api("Request failed"))
        }
    }
}
