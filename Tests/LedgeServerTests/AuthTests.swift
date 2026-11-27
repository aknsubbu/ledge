import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeServer

@Suite struct AuthTests {
    @Test func testNoTokenIs401() async throws {
        let h = try await ServerHarness.start()
        #expect(try await h.get("/api/snapshot", headers: [:]).status == 401)
        #expect(try await h.get("/api/snapshot", headers: ["Cookie": "ledge_token=wrong", "X-Ledge": "1"]).status == 401)
    }

    @Test func testWrongHostIs403() async throws {
        let h = try await ServerHarness.start()
        let r = try await httpRequest(port: h.port, path: "/api/snapshot", host: "evil.example:\(h.port)", headers: h.authHeaders)
        #expect(r.status == 403)
        let wrongPort = try await httpRequest(port: h.port, path: "/api/snapshot", host: "127.0.0.1:1", headers: h.authHeaders)
        #expect(wrongPort.status == 403)
        // Host is checked on static paths too (DNS rebinding must not even read index.html).
        #expect(try await httpRequest(port: h.port, path: "/", host: "evil.example", headers: [:]).status == 403)
    }

    @Test func testForeignOriginIs403() async throws {
        let h = try await ServerHarness.start()
        var hdr = h.authHeaders
        hdr["Origin"] = "http://evil.example"
        #expect(try await h.get("/api/snapshot", headers: hdr).status == 403)
        hdr["Origin"] = "http://127.0.0.1:\(h.port)"
        #expect(try await h.get("/api/snapshot", headers: hdr).status == 200)
    }

    @Test func testPostWithoutXLedgeIs403() async throws {
        let h = try await ServerHarness.start()
        let r = try await h.post("/api/actions/nope", headers: ["Cookie": "ledge_token=\(h.token)"])
        #expect(r.status == 403)
    }

    @Test func testCookieTokenAccepted() async throws {
        let h = try await ServerHarness.start()
        #expect(try await h.get("/api/snapshot").status == 200)
    }

    @Test func testBearerIsAcceptedOnlyOnSessionExchange() async throws {
        let h = try await ServerHarness.start()
        let bearer = ["Authorization": "Bearer \(h.token)", "X-Ledge": "1"]
        #expect(try await h.get("/api/snapshot", headers: bearer).status == 401)

        let ok = try await h.post("/api/session", body: Data(), headers: bearer)
        #expect(ok.status == 204)
        #expect(ok.headers["set-cookie"] == "ledge_token=\(h.token); HttpOnly; SameSite=Strict; Path=/")
        let bad = try await h.post("/api/session", body: Data(), headers: ["Authorization": "Bearer nope", "X-Ledge": "1"])
        #expect(bad.status == 401)
    }

    @Test func testTokenCompareIsConstantTime() {
        #expect(constantTimeEquals("abc123", "abc123"))
        #expect(!constantTimeEquals("abc123", "abc124"))
        #expect(!constantTimeEquals("abc123", "abc12"))
        #expect(!constantTimeEquals("", "a"))
        #expect(constantTimeEquals("", ""))
    }

    @Test func testCookieParsing() {
        #expect(parseCookie("a=1; ledge_token=xyz; b=2", name: "ledge_token") == "xyz")
        #expect(parseCookie("a=1", name: "ledge_token") == nil)
        #expect(parseCookie(nil, name: "ledge_token") == nil)
    }

    @Test func testTokenIsGeneratedOnceAs32HexBytesWithMode0600() throws {
        let file = try makeTempDir().appendingPathComponent("token")
        let t1 = try TokenStore.loadOrCreate(at: file)
        #expect(t1.count == 64)
        #expect(t1.allSatisfy { $0.isHexDigit })
        #expect(try TokenStore.loadOrCreate(at: file) == t1)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }
}

@Suite struct LoopbackAuthTests {
    @Test func testFilterSetsClientKindWindow() throws {
        let auth = LoopbackAuth(token: "t")
        let info = AppInfoSlice(version: "1", port: 47821, displayName: "Mac", connectedClients: 0)
        let raw = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(info))
        let env = AnySliceEnvelope(rev: 1, status: .ok, updatedAt: 1, data: raw)
        let out = auth.filter(sliceName: "appinfo", env, principal: .loopback)
        #expect(out.data?["client"]?["kind"]?.stringValue == "window")
        #expect(out.data?["port"]?.intValue == 47821)
        // Other slices pass through unchanged.
        let note = AnySliceEnvelope(rev: 1, status: .ok, updatedAt: 1, data: .object(["text": .string("x")]))
        #expect(auth.filter(sliceName: "note", note, principal: .loopback) == note)
    }

    // MARK: deny by default, ambiguous paths (parser-differential review finding)

    /// A listener with a marker route: any response containing `HANDLER:` proves that handler ran.
    private func echoHarness() async throws -> ServerHarness {
        try await ServerHarness.start(extraRoutes: { router in
            router.get("api/echo") { _, _ in "HANDLER:api-echo" }
            router.get("echo/:x") { _, _ in "HANDLER:echo-x" }
        })
    }

    private func neverServesHandlerWithoutCookie(_ paths: [String]) async throws {
        let h = try await echoHarness()
        for path in paths {
            let r = try await h.get(path, headers: ["X-Ledge": "1"])   // no cookie
            #expect([400, 401, 403, 404].contains(r.status), "\(path) gave \(r.status)")
            #expect(!r.text.contains("HANDLER:"), "\(path) reached a handler without a cookie")
            #expect(!r.text.contains("\"slices\""), "\(path) leaked the snapshot")
        }
    }

    @Test func testDoubleSlashApiPathIsRejectedOrAuthenticated() async throws {
        let paths = ["//api/snapshot", "//api/echo", "/api//echo", "///api/echo", "/api/echo//"]
        try await neverServesHandlerWithoutCookie(paths)
        let h = try await echoHarness()
        for path in paths { #expect(try await h.get(path).status == 400, "\(path)") }   // refused even with a cookie
    }

    @Test func testPercentEncodedApiPrefixIsRejectedOrAuthenticated() async throws {
        let paths = ["/%61pi/snapshot", "/%61pi/echo", "/a%70i/echo", "/%41PI/echo", "/api/%65cho", "/%2561pi/echo"]
        // Without a cookie none of these may reach a handler (they fail the exact public list: 401, or the guard: 400).
        // With a cookie, routing may legitimately decode `%61` to `a`: that request is authenticated.
        try await neverServesHandlerWithoutCookie(paths)
    }

    @Test func testEncodedSlashInApiPathRejected() async throws {
        let paths = ["/api%2Fsnapshot", "/api%2fsnapshot", "/api/%2fecho", "/echo%2Fapi", "/api%5Cecho", "/api/echo%00"]
        try await neverServesHandlerWithoutCookie(paths)
        let h = try await echoHarness()
        for path in paths { #expect(try await h.get(path).status == 400, "\(path)") }
    }

    @Test func testDotSegmentsRejected() async throws {
        let paths = ["/./api/echo", "/static/../api/echo", "/api/../api/echo", "/api/./echo", "/api/echo/..", "/%2e/api/echo", "/.%2e/api/echo", "/api/.%2e/echo"]
        try await neverServesHandlerWithoutCookie(paths)
        let h = try await echoHarness()
        for path in paths { #expect(try await h.get(path).status == 400, "\(path)") }
    }

    @Test func testUnknownPathWithoutTokenIs401NotAllow() async throws {
        let h = try await echoHarness()
        for path in ["/anything", "/missing.js", "/assets/", "/assets/a/b.js", "/api", "/api/nothing", "/echo/1", "/pair", "/index.html/"] {
            let r = try await h.get(path, headers: ["X-Ledge": "1"])
            #expect(r.status == 401, "\(path) gave \(r.status)")
        }
        // A non-GET to a public path is not public either.
        let post = try await h.post("/", headers: ["X-Ledge": "1"])
        #expect(post.status == 401)
        // Sanity: the same extra route works with the cookie.
        #expect(try await h.get("/api/echo").text == "HANDLER:api-echo")
    }

    @Test func testStaticPublicListIsExact() {
        for ok in ["/", "/index.html", "/favicon.ico", "/assets/index-C1aSjDV5.js", "/assets/index-D64VDMd1.css", "/assets/a_b-c.1.woff2"] {
            #expect(RequestGuard.isPublicStaticPath(ok), "\(ok)")
        }
        for no in ["", "/api", "/api/snapshot", "/assets", "/assets/", "/assets/a/b.js", "/assets/.hidden", "/assets/..",
                   "/assets/a%20b.js", "/Index.html", "/index.html/", "/favicon.ico/x", "/favicon.png", "/index.htm", "//", "/assets//a.js",
                   "/robots.txt", "/pair", "/manifest.webmanifest"] {
            #expect(!RequestGuard.isPublicStaticPath(no), "\(no)")
        }
    }

    @Test func testRequestGuardReasons() {
        for good in ["/", "/api/snapshot", "/assets/a%20b.js", "/api/actions/claude.decide", "/a/b/"] {
            #expect(RequestGuard.rejectionReason(rawPath: good) == nil, "\(good)")
        }
        for bad in ["", "api", "//a", "/a//b", "/a/./b", "/a/../b", "/a\\b", "/a%2fb", "/a%2Fb", "/a%2eb", "/a%5cb", "/a%00b", "/a%25b",
                    "/a%zz", "/a%2", "/a%", "/a\u{0}b", "/a\nb", "/a\u{7F}b"] {
            #expect(RequestGuard.rejectionReason(rawPath: bad) != nil, "\(bad.debugDescription)")
        }
    }

    @Test func testSessionEndpointChecksBearerInHandler() async throws {
        // A policy that waves everything through must not let the handler mint a cookie without the bearer.
        let h = try await ServerHarness.start(policy: FakePolicy())
        let noBearer = try await h.post("/api/session", body: Data(), headers: ["X-Ledge": "1"])
        #expect(noBearer.status == 401)
        #expect(noBearer.headers["set-cookie"] == nil)
        let wrong = try await h.post("/api/session", body: Data(), headers: ["X-Ledge": "1", "Authorization": "Bearer nope"])
        #expect(wrong.status == 401)
        #expect(wrong.headers["set-cookie"] == nil)
        let cookieOnly = try await h.post("/api/session", body: Data(), headers: h.authHeaders)
        #expect(cookieOnly.status == 401)
        let ok = try await h.post("/api/session", body: Data(), headers: ["X-Ledge": "1", "Authorization": "Bearer \(h.token)"])
        #expect(ok.status == 204)
        #expect(ok.headers["set-cookie"]?.hasPrefix("ledge_token=\(h.token)") == true)
    }

    @Test func testAllowsEverythingForLoopback() {
        let auth = LoopbackAuth(token: "t")
        #expect(auth.allows(action: "settings.set", principal: .loopback))
        #expect(!auth.allows(action: "settings.set", principal: .device(id: "d", scope: .control)))
    }
}

@Suite struct AuthPolicyTests {
    @Test func testRateLimitedDecisionYields429WithRetryAfter() async throws {
        var policy = FakePolicy()
        policy.authorizeFn = { _ in .rateLimited(retryAfter: 7) }
        let h = try await ServerHarness.start(policy: policy)
        let r = try await h.get("/api/snapshot", headers: [:])
        #expect(r.status == 429)
        #expect(r.headers["retry-after"] == "7")
    }

    @Test func testDenyDecisionUsesItsStatusAndCode() async throws {
        var policy = FakePolicy()
        policy.authorizeFn = { _ in .deny(status: 418, code: "teapot") }
        let h = try await ServerHarness.start(policy: policy)
        let r = try await h.get("/api/snapshot", headers: [:])
        #expect(r.status == 418)
        #expect((r.json?["error"] as? [String: Any])?["code"] as? String == "teapot")
    }
}
