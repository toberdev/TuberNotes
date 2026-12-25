import Foundation
import Testing
@testable import TuberNotes

@Suite("Ask: code on the iPad", .serialized)
@MainActor
struct ScriptRunnerTests {
    @Test("A program gives back what it logs and returns, and its error when it has one")
    func running() async {
        #expect(await ScriptRunner.run("console.log('sum', 1/3); return {a: 2n ** 70n, b: [1, Infinity]}")
            == .output("sum 0.3333333333333333\n{\"a\":\"1180591620717411303424\",\"b\":[1,\"Infinity\"]}"))
        #expect(await ScriptRunner.run("return await Promise.resolve(7)") == .output("7"))
        guard case .failed(let why) = await ScriptRunner.run("return missing.x") else {
            Issue.record("an error ran")
            return
        }
        #expect(why.contains("missing"))
        if case .output = await ScriptRunner.run("let = (") { Issue.record("a program that doesn't parse ran") }
    }

    @Test("It has no way out: no page, no request, and nothing kept for the next")
    func noWayOut() async {
        #expect(await ScriptRunner.run("return [typeof document, typeof window, typeof RTCPeerConnection, typeof Image].join()")
            == .output("undefined,undefined,undefined,undefined"))
        for attempt in [
            "return await fetch('https://en.wikipedia.org/', {mode: 'no-cors'}).then(() => 'out', () => 'blocked')",
            "return await new Promise((done) => { const socket = new WebSocket('wss://echo.websocket.org'); socket.onopen = () => done('out'); socket.onerror = () => done('blocked') })",
            "try { importScripts('https://en.wikipedia.org/w/load.php'); return 'out' } catch { return 'blocked' }",
            "return await new Promise((done) => { const ask = new XMLHttpRequest(); ask.onload = () => done('out'); ask.onerror = () => done('blocked'); ask.open('GET', 'https://en.wikipedia.org/w/api.php?origin=*'); ask.send() })",
        ] {
            let outcome = await ScriptRunner.run(attempt)
            if outcome != .output("blocked"), case .output = outcome { Issue.record("\(outcome): \(attempt)") }
            #expect(outcome != .output("out"), "\(attempt)")
        }
        _ = await ScriptRunner.run("globalThis.kept = 1")
        #expect(await ScriptRunner.run("return typeof globalThis.kept") == .output("undefined"))
    }

    @Test("A program that never ends is stopped, and the next still runs")
    func endless() async {
        #expect(await ScriptRunner.run("while (true) {}", for: .seconds(1)) == .failed("It ran for more than 1 seconds and was stopped."))
        #expect(await ScriptRunner.run("return 1") == .output("1"))
    }
}
