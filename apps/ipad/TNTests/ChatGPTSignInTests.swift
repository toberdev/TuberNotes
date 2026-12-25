import Foundation
import Synchronization
import Testing
@testable import TNAssistant

/// The sign-in with a ChatGPT plan, against a fake of OpenAI's server
/// (`ChatGPTSignInSupport.swift`): each check the documents ask for, and
/// what is kept, renewed and cleared.
@Suite("ChatGPT: signing in")
@MainActor
struct ChatGPTSignInTests {
    @Test("A first sign-in registers TuberNotes, keeps the issued client ID, and spends the plan")
    func aFirstSignInRegisters() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)

        let authorize = queryFields(try #require(harness.page.shown.first))
        #expect(authorize["client_id"] == "dynamic_agent_client")
        #expect(authorize["agent_name_hint"] == "TuberNotes")
        #expect(authorize["ext_agent_host_id"]?.hasPrefix("urn:uuid:") == true)
        #expect(authorize["response_type"] == "code")
        #expect(authorize["scope"] == "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct")
        #expect(authorize["resource"] == "https://api.openai.com/v1")
        #expect(authorize["code_challenge_method"] == "S256")
        #expect(authorize["redirect_uri"] == "http://127.0.0.1:50000/auth/callback")
        #expect(authorize["id_token_hint"] == nil && authorize["login_hint"] == nil && authorize["prompt"] == nil)

        let exchange = try #require(harness.server.tokenRequests.first)
        #expect(exchange["grant_type"] == "authorization_code")
        #expect(exchange["client_id"] == "oaiapp_test", "the code is exchanged with the issued client ID")
        #expect(exchange["redirect_uri"] == authorize["redirect_uri"], "the exchange names the authorize request's redirect")
        #expect(exchange["resource"] == "https://api.openai.com/v1")

        #expect(harness.plan.status == .signedIn(ChatGPTPlan.Account(email: "reader@example.com", name: nil, planUsage: true)))
        #expect(harness.plan.usesPlan)
        #expect(harness.plan.welcomePending, "the first sign-in with plan usage says so once")
        #expect(harness.page.dismissed == 1)
        #expect(harness.listeners.all.allSatisfy { $0.isClosed }, "the listener lives only while the sign-in waits")
        let record = try #require(harness.record())
        #expect(record["clientID"] as? String == "oaiapp_test")
        #expect(record["accessToken"] as? String == "access-2")
        #expect(record["refreshToken"] as? String == "refresh-2")
        #expect(record["idToken"] is String)
        #expect(harness.host?["active"] as? String == "oaiapp_test")
        #expect(harness.host?["id"] as? String == authorize["ext_agent_host_id"])

        let relaunched = harness.makePlan()
        #expect(relaunched.usesPlan, "the next launch reads the sign-in from the keychain")
        #expect(!relaunched.welcomePending)
    }

    @Test("The welcome is said once per registration")
    func theWelcomeIsSaidOnce() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)
        harness.plan.dismissWelcome()
        #expect(!harness.plan.welcomePending)
        await harness.plan.signOut()
        await harness.plan.signIn(on: harness.page)
        #expect(!harness.plan.welcomePending)
    }

    @Test("Signing in again names the issued client and this host, with the account's hints, and no app name")
    func signingInAgainReusesTheClient() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)
        await harness.plan.signOut()
        #expect(harness.plan.status == .signedOut)
        #expect(harness.plan.isRegistered)
        await harness.plan.signIn(on: harness.page)

        #expect(harness.page.shown.count == 2)
        let first = queryFields(harness.page.shown[0]), second = queryFields(harness.page.shown[1])
        #expect(second["client_id"] == "oaiapp_test")
        #expect(second["agent_name_hint"] == nil)
        #expect(second["ext_agent_host_id"] == first["ext_agent_host_id"], "one install is one host")
        #expect(second["login_hint"] == "reader@example.com")
        #expect(second["id_token_hint"] == nil, "a sign-out clears the ID token, so there is no hint to send")
        #expect(second["state"] != first["state"] && second["nonce"] != first["nonce"] && second["code_challenge"] != first["code_challenge"],
                "every attempt has its own state, nonce and PKCE")
        #expect(harness.plan.usesPlan)
    }

    @Test("A reply with another attempt's state is refused, and no code is exchanged")
    func aStateMismatchIsRefused() async throws {
        let harness = try SignInHarness()
        harness.page.visits = [.reply { url in
            var reply = URLComponents(string: queryFields(url)["redirect_uri"]!)!
            reply.queryItems = [URLQueryItem(name: "code", value: "forged"), URLQueryItem(name: "state", value: "someone-else"),
                                URLQueryItem(name: "client_id", value: "oaiapp_test")]
            return reply.url!
        }]
        await harness.plan.signIn(on: harness.page)
        #expect(harness.plan.problem == .stateMismatch)
        #expect(harness.plan.status == .signedOut)
        #expect(harness.server.tokenRequests.isEmpty)
        #expect(harness.record() == nil)
    }

    @Test("Declining on ChatGPT's page stops the sign-in before any exchange")
    func decliningStops() async throws {
        let harness = try SignInHarness()
        harness.page.visits = [.reply { url in
            let query = queryFields(url)
            return URL(string: "\(query["redirect_uri"]!)?error=access_denied&state=\(query["state"]!)")!
        }]
        await harness.plan.signIn(on: harness.page)
        #expect(harness.plan.problem == .declined)
        #expect(harness.plan.status == .signedOut)
        #expect(harness.server.tokenRequests.isEmpty)
    }

    @Test("A first registration whose reply has no issued client ID, or the entry point's, is incomplete")
    func aMissingClientIDIsIncomplete() async throws {
        for named: String? in [nil, "dynamic_agent_client"] {
            let harness = try SignInHarness()
            harness.server.set { $0.callbackClientID = .some(named) }
            await harness.plan.signIn(on: harness.page)
            #expect(harness.plan.problem == .registrationIncomplete)
            #expect(harness.server.tokenRequests.isEmpty)
            #expect(harness.host?["active"] == nil, "nothing is registered")
        }
    }

    @Test("Signing in again with a reply naming another client ID is refused, and the registration stands")
    func aChangedClientIDIsRefused() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)
        await harness.plan.signOut()
        harness.server.set { $0.callbackClientID = .some("oaiapp_other") }
        await harness.plan.signIn(on: harness.page)
        #expect(harness.plan.problem == .clientChanged)
        #expect(harness.plan.status == .signedOut)
        #expect(harness.host?["active"] as? String == "oaiapp_test")
        #expect(harness.store.secret(named: "client.oaiapp_other") == nil)
    }

    @Test("A refused code restarts the sign-in with the client ID it was issued")
    func aRefusedCodeRestarts() async throws {
        let harness = try SignInHarness()
        harness.server.set { $0.refusedCodes = 1 }
        await harness.plan.signIn(on: harness.page)
        #expect(harness.page.shown.count == 2)
        let again = queryFields(harness.page.shown[1])
        #expect(again["client_id"] == "oaiapp_test", "the restart signs in with the issued client, not the entry point")
        #expect(again["agent_name_hint"] == nil)
        #expect(again["state"] != queryFields(harness.page.shown[0])["state"])
        #expect(harness.plan.usesPlan)
        #expect(harness.plan.problem == nil)
    }

    @Test("A second refused code ends the try, and nothing is kept")
    func twoRefusedCodesStop() async throws {
        let harness = try SignInHarness()
        harness.server.set { $0.refusedCodes = 2 }
        await harness.plan.signIn(on: harness.page)
        #expect(harness.page.shown.count == 2)
        #expect(harness.plan.problem == .refused("invalid_grant"))
        #expect(harness.plan.status == .signedOut)
        #expect(harness.record() == nil)
    }

    @Test("An ID token with another nonce is refused, and nothing is kept")
    func aNonceMismatchIsRefused() async throws {
        let harness = try SignInHarness()
        harness.server.set { $0.nonce = "another-attempt" }
        await harness.plan.signIn(on: harness.page)
        #expect(harness.plan.problem == .tokenRejected("it isn't this sign-in's"))
        #expect(harness.plan.status == .signedOut)
        #expect(harness.record() == nil)
    }

    @Test("An ID token for another client is refused")
    func anAudienceMismatchIsRefused() async throws {
        let harness = try SignInHarness()
        harness.server.set { $0.audience = "oaiapp_someone_else" }
        await harness.plan.signIn(on: harness.page)
        #expect(harness.plan.problem == .tokenRejected("it is for another app"))
        #expect(harness.record() == nil)
    }

    @Test("An ID token signed by a key OpenAI doesn't hold is refused")
    func aForgedSignatureIsRefused() async throws {
        let harness = try SignInHarness()
        let forger = try TestSigner(kid: harness.server.signer.kid)
        harness.server.set { $0.signer = forger }
        await harness.plan.signIn(on: harness.page)
        #expect(harness.plan.problem == .tokenRejected("its signature doesn't match OpenAI's key"))
        #expect(harness.record() == nil)
    }

    @Test("Without the plan's scope the sign-in is kept, but nothing is asked on the plan")
    func withoutThePlanScope() async throws {
        let harness = try SignInHarness()
        harness.server.set { $0.scope = "openid profile email offline_access resource.invoke" }
        await harness.plan.signIn(on: harness.page)
        #expect(harness.plan.status == .signedIn(ChatGPTPlan.Account(email: "reader@example.com", name: nil, planUsage: false)))
        #expect(!harness.plan.usesPlan)
        #expect(!harness.plan.welcomePending)
        await #expect(throws: AskFailure.signInEnded) { try await harness.plan.accessToken() }

        let access = AssistantAccess(keys: MemoryKeyStore(), chatGPT: harness.plan)
        #expect(!access.canAsk(.openAI), "no plan and no key: nothing to ask on")
        let keyed = AssistantAccess(keys: MemoryKeyStore([.openAI: "own-key"]), chatGPT: harness.plan)
        #expect(try await keyed.credential(for: .openAI) == .key("own-key"), "the key is the fallback")
    }

    @Test("Allowing plan usage later asks for consent again with the kept client, and the plan is used")
    func allowingPlanUsageLater() async throws {
        let harness = try SignInHarness()
        harness.server.set { $0.scope = "openid profile email offline_access resource.invoke" }
        await harness.plan.signIn(on: harness.page)
        harness.server.set { $0.scope = ChatGPTAuthority.scopes }
        await harness.plan.signIn(on: harness.page, .allowingPlanUsage)
        let again = queryFields(try #require(harness.page.shown.last))
        #expect(again["client_id"] == "oaiapp_test")
        #expect(again["prompt"] == "consent")
        #expect(again["scope"] == ChatGPTAuthority.scopes, "the whole scope set is asked for again")
        #expect(again["id_token_hint"] != nil, "signed in, the ID token is kept as the hint")
        #expect(harness.plan.usesPlan)
    }

    @Test("Coming back as another account is refused, and the kept one stands")
    func anotherAccountIsRefused() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)
        await harness.plan.signOut()
        harness.server.set { $0.subject = "user-2" }
        await harness.plan.signIn(on: harness.page)
        #expect(harness.plan.problem == .differentAccount)
        #expect(harness.plan.status == .signedOut)
        #expect(harness.record()?["subject"] as? String == "user-1")
    }

    @Test("Using another account registers anew and leaves the first registration as it was")
    func usingAnotherAccount() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)
        await harness.plan.signOut()
        harness.server.set { $0.issued = "oaiapp_second"; $0.subject = "user-2" }
        await harness.plan.signIn(on: harness.page, .anotherAccount)
        let again = queryFields(try #require(harness.page.shown.last))
        #expect(again["client_id"] == "dynamic_agent_client")
        #expect(again["ext_agent_host_id"] == queryFields(harness.page.shown[0])["ext_agent_host_id"])
        #expect(harness.plan.usesPlan)
        #expect(harness.host?["active"] as? String == "oaiapp_second")
        #expect(harness.record("oaiapp_test")?["subject"] as? String == "user-1")
        #expect(harness.record("oaiapp_test")?["accessToken"] == nil)
    }

    @Test("Closing the page changes nothing and says nothing")
    func closingThePage() async throws {
        let harness = try SignInHarness()
        harness.page.visits = [.close]
        await harness.plan.signIn(on: harness.page)
        #expect(harness.plan.status == .signedOut)
        #expect(harness.plan.problem == nil)
        #expect(harness.server.tokenRequests.isEmpty)
    }

    // MARK: Renewal

    @Test("A token about to run out is renewed first, and the rotated tokens replace the old together")
    func renewalRotates() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)
        #expect(try await harness.plan.accessToken() == "access-2", "a fresh token is sent as it is")
        #expect(harness.server.tokenRequests.count == 1)

        harness.clock.advance(3_500)
        #expect(try await harness.plan.accessToken() == "access-3")
        let refresh = try #require(harness.server.tokenRequests.last)
        #expect(refresh["grant_type"] == "refresh_token")
        #expect(refresh["client_id"] == "oaiapp_test")
        #expect(refresh["refresh_token"] == "refresh-2")
        #expect(refresh["resource"] == "https://api.openai.com/v1")
        #expect(refresh["scope"] == nil, "the grant is kept as it was")
        let record = try #require(harness.record())
        #expect(record["accessToken"] as? String == "access-3")
        #expect(record["refreshToken"] as? String == "refresh-3")
        #expect(record["expiresAt"] as? Double == harness.clock.now.timeIntervalSince1970 + 3600)

        harness.clock.advance(3_500)
        #expect(try await harness.plan.accessToken() == "access-4")
        #expect(harness.server.tokenRequests.last?["refresh_token"] == "refresh-3", "each renewal sends the token the last one left")
    }

    @Test("Two questions at once renew once")
    func renewalsAreOneAtATime() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)
        harness.clock.advance(3_500)
        async let first = harness.plan.accessToken()
        async let second = harness.plan.accessToken()
        let tokens = try await [first, second]
        #expect(tokens == ["access-3", "access-3"])
        #expect(harness.server.tokenRequests.count == 2, "one exchange, one refresh")
    }

    @Test("A refresh token that won't work again ends the session and keeps the registration")
    func aRefusedRenewalEndsTheSession() async throws {
        for code in ["invalid_grant", "refresh_token_reused", "refresh_token_expired", "refresh_token_invalidated"] {
            let harness = try SignInHarness()
            await harness.plan.signIn(on: harness.page)
            harness.clock.advance(3_500)
            harness.server.set { $0.refreshError = code }
            await #expect(throws: AskFailure.signInEnded) { try await harness.plan.accessToken() }
            #expect(harness.plan.status == .signedOut)
            #expect(harness.plan.problem == .sessionEnded)
            let record = try #require(harness.record())
            #expect(record["accessToken"] == nil && record["refreshToken"] == nil && record["idToken"] == nil)
            #expect(record["clientID"] as? String == "oaiapp_test", "the next sign-in reuses the client ID")
            #expect(harness.plan.isRegistered)
        }
    }

    @Test("An unknown client forgets the registration, so the next sign-in registers anew")
    func anUnknownClientIsForgotten() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)
        harness.clock.advance(3_500)
        harness.server.set { $0.refreshError = "invalid_client" }
        await #expect(throws: AskFailure.signInEnded) { try await harness.plan.accessToken() }
        #expect(harness.plan.problem == .registrationGone)
        #expect(!harness.plan.isRegistered)
        #expect(harness.record() == nil)
        harness.server.set { $0.refreshError = nil }
        await harness.plan.signIn(on: harness.page)
        #expect(queryFields(try #require(harness.page.shown.last))["client_id"] == "dynamic_agent_client")
    }

    @Test("Offline, a renewal forgets nothing")
    func anOfflineRenewalKeepsEverything() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)
        harness.clock.advance(3_500)
        harness.server.set { $0.refreshOffline = true }
        await #expect(throws: AskFailure.offline) { try await harness.plan.accessToken() }
        #expect(harness.plan.usesPlan)
        #expect(harness.record()?["refreshToken"] as? String == "refresh-2")
    }

    // MARK: Signing out

    @Test("Signing out revokes the refresh token, then clears the tokens and keeps the registration")
    func signingOutRevokes() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)
        await harness.plan.signOut()
        let revocation = try #require(harness.server.revocationRequests.first)
        #expect(revocation == ["token": "refresh-2", "token_type_hint": "refresh_token", "client_id": "oaiapp_test"])
        #expect(harness.plan.status == .signedOut)
        #expect(harness.plan.problem == nil)
        let record = try #require(harness.record())
        #expect(record["accessToken"] == nil && record["refreshToken"] == nil && record["idToken"] == nil)
        #expect(record["email"] as? String == "reader@example.com", "kept for the next sign-in's hint")
        #expect(harness.host?["id"] != nil)
        await #expect(throws: AskFailure.signInEnded) { try await harness.plan.accessToken() }
    }

    @Test("A revocation the server can't confirm is tried three times, and the sign-out says so")
    func anUnconfirmedRevocation() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)
        harness.server.set { $0.revocations = [503, -1, 502] }
        await harness.plan.signOut()
        #expect(harness.server.revocationRequests.count == 3)
        #expect(harness.plan.problem == .revocationUnconfirmed)
        #expect(harness.plan.status == .signedOut)
        #expect(harness.record()?["refreshToken"] == nil, "cleared here all the same")
    }

    // MARK: The pieces

    @Test("The challenge is the verifier's SHA-256 in base64url, as RFC 7636's example has it")
    func theChallenge() {
        #expect(SignInAttempt.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let attempt = SignInAttempt(redirect: URL(string: "http://127.0.0.1:1/auth/callback")!, clientID: nil, hostID: "urn:uuid:x")
        #expect(attempt.verifier.count == 43)
        #expect(attempt.state != attempt.nonce)
    }

    @Test("Every value in the authorize URL is percent-encoded strictly")
    func theAuthorizeURLEncodes() {
        let attempt = SignInAttempt(
            redirect: URL(string: "http://127.0.0.1:1455/auth/callback")!, clientID: "oaiapp_x", hostID: "urn:uuid:a",
            loginHint: "a+b@example.com"
        )
        let text = attempt.url.absoluteString
        #expect(text.hasPrefix("https://auth.openai.com/api/accounts/authorize?client_id=oaiapp_x&"))
        #expect(text.contains("login_hint=a%2Bb%40example.com"))
        #expect(text.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A1455%2Fauth%2Fcallback"))
        #expect(text.contains("scope=openid%20profile%20email%20offline_access%20resource.invoke%20chatgpt.tokens.use.direct"))
    }

    @Test("An ID token that is expired, unsigned or without a subject is refused")
    func theIDTokensChecks() throws {
        let signer = try TestSigner()
        let keys = try SigningKeys(jwks: signer.jwks)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let good: [String: Any] = [
            "iss": "https://auth.openai.com", "aud": "oaiapp_x", "sub": "user-1", "exp": 1_800_000_600, "iat": 1_800_000_000, "nonce": "n",
        ]
        func check(_ claims: [String: Any], header: [String: Any]? = nil) -> SignInProblem? {
            do {
                _ = try IDToken.verify(signer.sign(claims, header: header), keys: keys, audience: "oaiapp_x", nonce: "n", now: now)
                return nil
            } catch {
                return error
            }
        }
        #expect(check(good) == nil)
        #expect(check(good.merging(["aud": ["other", "oaiapp_x"]]) { $1 }) == nil, "an audience list naming the client holds")
        #expect(check(good.merging(["exp": 1_799_999_000]) { $1 }) == .tokenRejected("it has expired"))
        #expect(check(good.merging(["iss": "https://auth.example.com"]) { $1 }) == .tokenRejected("it isn't OpenAI's"))
        #expect(check(good.merging(["sub": " "]) { $1 }) == .tokenRejected("it names no account"))
        #expect(check(good.filter { $0.key != "iat" }) == .tokenRejected("it doesn't say when it was issued"))
        #expect(check(good.merging(["sid": ""]) { $1 }) == .tokenRejected("its session doesn't read"))
        #expect(check(good, header: ["alg": "none", "kid": signer.kid]) == .tokenRejected("it isn't signed with RS256"))
        #expect(check(good, header: ["alg": "RS256", "kid": "unknown"]) == .tokenRejected("it names a key OpenAI doesn't publish"))
    }
}

/// The loopback listener itself, on this machine's 127.0.0.1: a real port,
/// a real request through the one transport, and nothing beyond.
@Suite("ChatGPT: the loopback listener")
struct LoopbackCallbackTests {
    @Test("It listens on 127.0.0.1, answers the redirect with the finished page, and hands over the URL")
    func itAnswersTheRedirect() async throws {
        let listener = try await LoopbackCallback.open()
        defer { listener.close() }
        #expect(listener.redirect.host == "127.0.0.1")
        #expect(listener.redirect.path == "/auth/callback")
        #expect((listener.redirect.port ?? 0) > 0)

        let transport = URLSessionTransport()
        let stray = try await transport.send(HTTPRequest(.get, url: URL(string: "http://127.0.0.1:\(listener.redirect.port!)/favicon.ico")!, headers: [:]))
        #expect(stray.status == 404)

        let reply = URL(string: listener.redirect.absoluteString + "?code=abc&state=xyz%2B1")!
        let response = try await transport.send(HTTPRequest(.get, url: reply, headers: [:]))
        #expect(response.status == 200)
        #expect(await response.text().contains("Sign-in finished"))
        let heard = try await listener.callback()
        #expect(SignInCallback(heard) == SignInCallback(reply))
        #expect(SignInCallback(heard).state == "xyz+1")
    }

    @Test("Closed, it stops waiting and takes no more")
    func closingStops() async throws {
        let listener = try await LoopbackCallback.open()
        let waiting = Task { try await listener.callback() }
        try await Task.sleep(for: .milliseconds(50))
        listener.close()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        await #expect(throws: AskFailure.offline) {
            _ = try await URLSessionTransport().send(HTTPRequest(.get, url: listener.redirect, headers: [:]))
        }
    }
}

/// A conversation asked on the plan: what each question goes out on.
@Suite("ChatGPT: asking on the plan")
@MainActor
struct ChatGPTAskingTests {
    private func settled(_ ask: AskSession) async {
        for _ in 0..<500 where ask.isAnswering { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(!ask.isAnswering, "the question never settled")
    }

    @Test("Signed in, GPT is asked on the plan before a pasted key, renewed when due; signed out, on the key")
    func thePlanComesFirst() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)
        let provider = ScriptedProvider { _ in ScriptedProvider.words("Fine.", every: .milliseconds(1)) }
        let access = AssistantAccess(keys: MemoryKeyStore([.openAI: "own-key"]), chatGPT: harness.plan)
        let ask = AskSession(model: .gptSol, providers: [.openAI: provider], access: access, publishInterval: .zero)
        #expect(ask.canAsk)

        ask.send("Check this", attaching: []) { [] }
        await settled(ask)
        harness.clock.advance(3_500)
        ask.send("And this", attaching: []) { [] }
        await settled(ask)
        await harness.plan.signOut()
        ask.send("And now", attaching: []) { [] }
        await settled(ask)

        #expect(provider.credentials == [
            .chatGPTPlan(accessToken: "access-2"),
            .chatGPTPlan(accessToken: "access-3"),
            .key("own-key"),
        ])
        #expect(ask.turns.map(\.state) == [.ended(.finished), .ended(.finished), .ended(.finished)])
    }

    @Test("With no key, a plan's question needs nothing pasted, and Claude still does")
    func noKeyNeeded() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)
        let access = AssistantAccess(keys: MemoryKeyStore(), chatGPT: harness.plan)
        #expect(access.canAsk(.openAI))
        #expect(!access.canAsk(.claude), "Claude is asked on a key alone")
        #expect(access.usesPlan(.openAI) && !access.usesPlan(.claude))
    }

    @Test("A sign-in ChatGPT no longer takes fails the turn, and a renewal it refuses ends the sign-in")
    func aRefusedSignIn() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)
        let provider = ScriptedProvider { _ in [.fail(.signInEnded, after: .zero)] }
        let access = AssistantAccess(keys: MemoryKeyStore(), chatGPT: harness.plan)
        let ask = AskSession(model: .gptSol, providers: [.openAI: provider], access: access, publishInterval: .zero)
        harness.server.set { $0.refreshError = "refresh_token_invalidated" }
        ask.send("Check this", attaching: []) { [] }
        await settled(ask)
        #expect(ask.turns.last?.state == .failed(.signInEnded))
        for _ in 0..<200 where harness.plan.usesPlan { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(harness.server.tokenRequests.last?["grant_type"] == "refresh_token", "the refusal is checked by renewing")
        #expect(harness.plan.status == .signedOut)
        #expect(harness.plan.problem == .sessionEnded)
        #expect(!ask.canAsk)
    }

    @Test("A renewal that can't reach ChatGPT fails the question as offline, and nothing is drawn")
    func anOfflineRenewal() async throws {
        let harness = try SignInHarness()
        await harness.plan.signIn(on: harness.page)
        harness.clock.advance(3_500)
        harness.server.set { $0.refreshOffline = true }
        let provider = ScriptedProvider { _ in ScriptedProvider.words("Fine.", every: .milliseconds(1)) }
        let ask = AskSession(model: .gptSol, providers: [.openAI: provider], access: AssistantAccess(keys: MemoryKeyStore(), chatGPT: harness.plan), publishInterval: .zero)
        let drawn = Mutex(false)
        ask.send("Check this", attaching: [AskAttachment(title: "Page 1")]) {
            drawn.withLock { $0 = true }
            return []
        }
        await settled(ask)
        #expect(ask.turns.last?.state == .failed(.offline))
        #expect(!drawn.withLock { $0 }, "the page is drawn only once there is something to send it on")
        #expect(provider.requests.isEmpty)
        #expect(harness.plan.usesPlan, "offline is no reason to sign out")
    }
}
