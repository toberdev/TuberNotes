import Foundation
import Observation
import TNCore
import TNModel

/// One conversation, held by the tab that shows it (`Docs/Contract.md`,
/// *Custody*).
///
/// A question goes to the provider with everything before it. When the
/// answer calls its tools, they run here, what they gave goes back, and the
/// provider goes on, until it has said what it had to say. Nothing reaches
/// a provider but through `send` and `retry` (`Docs/Contract.md`, *The
/// assistant*).
///
/// What is sent is only ever added to. A model's reasoning is sealed to the
/// words, pictures, tools and results it came after, and the API refuses a
/// request that changed one of them, so `sent` is a log: a question, an
/// answer as its provider gave it, what its tools gave, and so on.
@MainActor @Observable
package final class AskSession {
    package private(set) var turns: [AskTurn] = []
    /// What the next question asks with. The pane's menu sets them; the
    /// preference keeps them.
    package var model: AskModel
    package var effort: AskEffort
    /// What the last request and its answer came to, for the context view.
    package private(set) var contextUse: ContextUse?
    /// What the answer arriving is thinking about, in the provider's words.
    package private(set) var thought: String?

    /// What the model has of the chat's earlier turns, once it has been
    /// compacted.
    package private(set) var summary: ChatSummary?
    package private(set) var isCompacting = false
    /// The last try at compacting failed, and nothing was changed.
    package private(set) var compactingFailed = false

    /// The size, in tokens, past which an answer's end compacts the chat, in
    /// a window of the size given; nil for never.
    @ObservationIgnored package var compactionLimit: @MainActor (Int) -> Int? = { AskCompaction.limit(nil, window: $0) }
    @ObservationIgnored private var compacting: Task<Void, Never>?
    /// Whether the log says who the person is.
    @ObservationIgnored private var hasContext = false

    /// Told when a turn has ended, however it did, so the chat is kept.
    @ObservationIgnored package var onSettled: (@MainActor () -> Void)?
    /// What the conversation can do. Set once, before the first question.
    @ObservationIgnored package weak var toolbox: (any AskToolbox)?

    @ObservationIgnored private let providers: [ProviderID: any AssistantProvider]
    @ObservationIgnored private let access: AssistantAccess
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var nextID: UInt64 = 1
    /// Everything sent and answered, oldest first.
    @ObservationIgnored private var sent: [RequestTurn] = []
    /// Where the last turn's own entries start in `sent`.
    @ObservationIgnored private var lastStart = 0
    /// The tools the conversation started with.
    @ObservationIgnored private var tools: [ToolDefinition]?
    /// The provider's own tools the log as it stands was made with.
    @ObservationIgnored private var hosted: Set<HostedTool> = []
    /// Those the app stood in for.
    @ObservationIgnored private var standIns: Set<HostedTool> = []
    /// The calls the last answer sent made, until what became of them is
    /// sent too: the API refuses a call that is never answered.
    @ObservationIgnored private var owed: [ToolCall] = []
    /// The step waiting for the person, and what is waiting on their word.
    @ObservationIgnored private var asked: (id: String, answer: CheckedContinuation<Bool, Never>)?
    /// How often the answer's text is published to the view while it
    /// streams. A fast answer would otherwise lay the pane out on every
    /// token, on the main thread the Pencil's lift is drawn on.
    @ObservationIgnored private let publishInterval: Duration

    /// How many times one answer may go back for more. A model that has not
    /// found what it needs by then is told to answer with what it has.
    static let maxRounds = 24

    package init(
        model: AskModel,
        effort: AskEffort = .medium,
        providers: [ProviderID: any AssistantProvider],
        access: AssistantAccess,
        publishInterval: Duration = .milliseconds(50)
    ) {
        self.model = model
        self.effort = model.effort(upTo: effort)
        self.providers = providers
        self.access = access
        self.publishInterval = publishInterval
    }

    /// A conversation asked on keys alone.
    package convenience init(
        model: AskModel,
        providers: [ProviderID: any AssistantProvider],
        keys: any KeyStore,
        publishInterval: Duration = .milliseconds(50)
    ) {
        self.init(model: model, providers: providers, access: AssistantAccess(keys: keys), publishInterval: publishInterval)
    }

    /// Whether an answer is arriving, which turns send into stop.
    package var isAnswering: Bool { turns.last?.isOpen ?? false }

    /// Whether the chosen model's provider has a key or a plan to ask on.
    package var canAsk: Bool { access.canAsk(model.provider) }

    /// Asks `question` with what `draw` gives. It runs here, at send, and
    /// only then: until this call nothing has been drawn and nothing has
    /// left the device. An empty question with nothing attached asks
    /// nothing.
    package func send(
        _ question: String,
        attaching attachments: [AskAttachment],
        draw: @escaping @MainActor () async -> [AskImage]?
    ) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty, !isAnswering else { return }
        closeLastTurn()
        let id = nextID
        nextID += 1
        lastStart = sent.count
        lastDraw = draw
        turns.append(AskTurn(id: id, question: trimmed, attachments: attachments, modelName: model.name, provider: model.provider, state: .waiting))
        start(id, model: model, effort: effort, asking: entry(for: trimmed, drawnBy: draw))
    }

    /// The entry a question is, made when it is asked: its pictures drawn,
    /// and what the app says before it.
    private func entry(for words: String, drawnBy draw: @escaping @MainActor () async -> [AskImage]?) -> @MainActor () async -> RequestTurn? {
        { [weak self] in
            guard let images = await draw(), let self else { return nil }
            let context = self.toolbox?.context(isFirst: !self.hasContext)
            if context != nil { self.hasContext = true }
            return .question(text: words, images: images, context: context)
        }
    }

    /// Whether the model asked next is given picture `number` with the
    /// conversation so far. One whose question got no answer, or that a tool
    /// gave another provider's model, does not go again.
    package func holds(picture number: Int) -> Bool {
        Self.history(sent, for: model.provider).contains { entry in
            switch entry {
            case .question(_, let images, _): images.contains { $0.number == number }
            case .results(let results): results.contains { $0.images.contains { $0.number == number } }
            case .answer: false
            }
        }
    }

    @ObservationIgnored private var lastDraw: (@MainActor () async -> [AskImage]?)?

    /// The last turn again, when its failure can be helped by asking again:
    /// from where it got to, with what its tools had already given.
    package func retry() {
        guard let last = turns.last, case .failed(let failure) = last.state, failure.isRetryable else { return }
        let hasQuestion = sent.count > lastStart
        // What had arrived of the answer that broke off is asked for anew.
        turns[turns.count - 1].parts = hasQuestion ? kept : []
        turns[turns.count - 1].state = .waiting
        let again = hasQuestion ? nil : lastDraw.map { entry(for: last.question, drawnBy: $0) }
        start(last.id, model: model, effort: effort, asking: again)
    }

    /// The parts that stood when the last whole round ended, which a retry
    /// goes on from.
    @ObservationIgnored private var kept: [AskPart] = []

    /// Stops the answer arriving. What came is kept, marked stopped.
    package func stop() {
        guard isAnswering else { return }
        let task = running
        running = nil
        settle(.stopped)
        answerProposal(false)
        task?.cancel()
    }

    /// The person's word on the change a step is asking about.
    package func answerProposal(_ goAhead: Bool) {
        guard let waiting = asked else { return }
        asked = nil
        waiting.answer.resume(returning: goAhead)
    }

    /// A new conversation. An answer arriving is stopped first.
    package func startOver() {
        stop()
        compacting?.cancel()
        compacting = nil
        isCompacting = false
        compactingFailed = false
        summary = nil
        hasContext = false
        turns = []
        sent = []
        lastStart = 0
        tools = nil
        hosted = []
        standIns = []
        contextUse = nil
        kept = []
        owed = []
    }

    /// A saved conversation, to go on from. Its earlier turns go to the
    /// provider as their words alone, or as their summary where they have
    /// one: their pictures were never kept, and the model can look again.
    package func resume(_ earlier: [AskTurn], summary: ChatSummary? = nil) {
        startOver()
        turns = earlier
        nextID = (earlier.map(\.id).max() ?? 0) + 1
        self.summary = summary
        sent = Self.log(of: earlier, after: summary)
        lastStart = sent.count
    }

    // MARK: Compacting

    /// How many of the last exchanges stay in their own words.
    static let keptExchanges = 2

    /// Whether there is anything to compact that has not just been.
    package var canCompact: Bool {
        !isAnswering && !isCompacting && canAsk && turns.contains { !$0.answer.isEmpty } && summary?.turns != turns.count
    }

    /// Has the model sum the chat up, and starts the log again from that.
    /// Nothing changes until the summary is whole, and a question put
    /// meanwhile waits for it.
    package func compact() {
        guard canCompact, let provider = providers[model.provider] else { return }
        closeLastTurn()
        // The log is closed: nothing of the last turn is still to settle.
        lastStart = sent.count
        isCompacting = true
        compactingFailed = false
        let covered = turns
        let model = self.model
        // Everything as it was last sent, so the provider's cache holds all
        // of it but the asking.
        let request = AskRequest(
            model: model, effort: effort, tools: tools ?? toolbox?.tools(standingInFor: []) ?? [], hosted: hosted,
            turns: Self.history(sent, for: model.provider) + [.question(text: AssistantPrompt.compact, images: [], context: nil)]
        )
        compacting = Task { [access] in
            var text = ""
            var isWhole = false
            do {
                let credential = try await access.credential(for: model.provider)
                for try await event in provider.answer(request, on: credential) {
                    if case .text(let more) = event { text += more }
                    if case .ended(.finished, _, _) = event { isWhole = true }
                }
            } catch {}
            guard !Task.isCancelled else { return }
            self.isCompacting = false
            self.compacting = nil
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isWhole, !text.isEmpty else {
                self.compactingFailed = true
                return
            }
            let summary = ChatSummary(text: text, turns: covered.count, made: .now)
            self.summary = summary
            self.sent = Self.log(of: covered, after: summary)
            self.lastStart = self.sent.count
            self.hasContext = false
            self.kept = []
            self.contextUse = ContextUse(of: AskRequest(model: model, tools: request.tools, turns: self.sent), counted: nil)
            self.onSettled?()
        }
    }

    /// Compacts by itself, when an answer has ended with the chat past the
    /// size the person chose.
    private func compactIfLong() {
        guard case .ended(.finished) = turns.last?.state, let used = contextUse?.used,
              let limit = compactionLimit(model.window), used >= limit
        else { return }
        compact()
    }

    /// The log a chat goes on from as words: its summary and the last few
    /// exchanges it stands for, then every one since; or, with no summary,
    /// all of them.
    static func log(of turns: [AskTurn], after summary: ChatSummary?) -> [RequestTurn] {
        var log: [RequestTurn] = []
        var rest = turns[...]
        if let summary {
            log.append(.question(text: "", images: [], context: AssistantPrompt.resuming(summary.text)))
            rest = turns.dropFirst(max(0, min(summary.turns, turns.count) - keptExchanges))
        }
        for turn in rest where !turn.answer.isEmpty {
            log.append(.question(text: turn.question, images: [], context: nil))
            log.append(.answer(text: turn.said, replay: nil))
        }
        return log
    }

    // MARK: Running a turn

    /// The last turn's entries as the next question finds them. A question
    /// that got nothing at all goes nowhere; one that broke off part way
    /// keeps what it had, its last words as words.
    private func closeLastTurn() {
        guard let last = turns.last, sent.count > lastStart else { return }
        if !owed.isEmpty {
            sent.append(.results(owed.map { ToolResult(id: $0.id, text: "This was stopped before it ran.", isError: true) }))
            owed = []
        }
        switch last.state {
        case .stopped, .failed:
            if sent.count == lastStart + 1, last.answer.isEmpty {
                sent.removeLast()
                noteContext()
            } else if let partial = words(since: kept, in: last.parts), !partial.isEmpty {
                sent.append(.answer(text: partial, replay: nil))
            }
        case .ended(.declined):
            sent.removeSubrange(lastStart...)
            noteContext()
        case .waiting, .streaming, .ended:
            break
        }
    }

    /// A question was taken out: who the person is may have gone with it.
    /// A summary's own context says nothing of that.
    private func noteContext() {
        let opening = summary.map { AssistantPrompt.resuming($0.text) }
        hasContext = sent.contains { if case .question(_, _, let context) = $0 { context != nil && context != opening } else { false } }
    }

    /// The words `parts` has past those of `before`.
    private func words(since before: [AskPart], in parts: [AskPart]) -> String? {
        func text(_ parts: [AskPart]) -> String {
            parts.compactMap { if case .words(let words) = $0 { words } else { nil } }.joined(separator: "\n\n")
        }
        return String(text(parts).dropFirst(text(before).count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Asks, runs what the answer calls for, and asks again with what that
    /// gave, until the answer ends. `asking` makes the turn's question;
    /// without one the turn goes on from what has been sent.
    private func start(
        _ id: UInt64, model: AskModel, effort: AskEffort, asking question: (@MainActor () async -> RequestTurn?)?
    ) {
        guard let provider = providers[model.provider] else {
            TNPrecondition.fail("no provider is wired for \(model.provider)")
        }
        guard access.canAsk(model.provider) else {
            settle(.failed(.noKey), turn: id)
            return
        }
        thought = nil
        if question != nil { kept = [] }
        let began = ContinuousClock.now
        running = Task { [access] in
            if let compacting = self.compacting {
                self.thought = "Making room in the chat"
                await compacting.value
                guard self.isCurrent(id) else { return }
                self.thought = nil
                self.lastStart = self.sent.count
            }
            self.offerHosted(to: model.provider, before: id)
            var credential: AskCredential?
            do {
                // A plan's token may be renewed first; nothing has been drawn.
                credential = try await access.credential(for: model.provider)
                guard self.isCurrent(id) else { return }
                if let question {
                    guard let asked = await question() else { throw AskFailure.refused("the page couldn't be drawn") }
                    guard !Task.isCancelled, self.isCurrent(id) else { return }
                    self.sent.append(asked)
                    if case .question(_, let images, _) = asked { self.update(id) { $0.images = images } }
                }
                if self.tools == nil { self.tools = self.toolbox?.tools(standingInFor: self.standIns) ?? [] }
                for round in 1... {
                    // A long answer can outlive the token it started on.
                    if round > 1 { credential = try await access.credential(for: model.provider) }
                    guard self.isCurrent(id), let credential else { return }
                    let request = AskRequest(model: model, effort: effort, tools: self.tools ?? [], hosted: self.hosted, turns: Self.history(self.sent, for: model.provider))
                    let calls: [ToolCall], reason: StopReason
                    do {
                        (calls, reason) = try await self.read(provider.answer(request, on: credential), of: request, turn: id)
                    } catch AskFailure.refused(let words) {
                        // It was a tool that was refused, not the question:
                        // asked again without it, and with the app's own.
                        let refused = HostedTool.refused(in: words).intersection(self.hosted)
                        guard !refused.isEmpty, let question, self.isCurrent(id), self.sent.count == self.lastStart + 1 else {
                            throw AskFailure.refused(words)
                        }
                        access.withhold(refused, by: model.provider)
                        self.sent.removeLast()
                        self.noteContext()
                        self.offerHosted(to: model.provider, before: id)
                        guard let again = await question() else { throw AskFailure.refused("the page couldn't be drawn") }
                        guard self.isCurrent(id) else { return }
                        self.sent.append(again)
                        if case .question(_, let images, _) = again { self.update(id) { $0.images = images } }
                        continue
                    }
                    guard self.isCurrent(id) else { return }
                    // Its provider only stopped for breath: asked again with
                    // what it has said, it goes on.
                    if reason == .paused, calls.isEmpty, round < Self.maxRounds {
                        self.kept = self.turns.last?.parts ?? []
                        continue
                    }
                    guard reason == .calls, !calls.isEmpty else {
                        self.update(id) { $0.seconds = began.duration(to: .now) / .seconds(1) }
                        self.settle(.ended(reason == .calls || reason == .paused ? .finished : reason), turn: id)
                        return
                    }
                    let results = await self.run(calls, turn: id, isLast: round >= Self.maxRounds)
                    // A stop lands while tools run: they are answered all
                    // the same, since the answer that called them is sent.
                    guard self.owns(id), !self.owed.isEmpty else { return }
                    self.owed = []
                    self.sent.append(.results(results))
                    guard self.isCurrent(id) else { return }
                    self.kept = self.turns.last?.parts ?? []
                }
            } catch is CancellationError {
                // `stop` or `startOver` settled the turn already.
            } catch {
                guard self.isCurrent(id) else { return }
                let failure = error as? AskFailure ?? .broken("the answer couldn't be read")
                self.settle(.failed(failure), turn: id)
                if failure == .signInEnded, let credential { await access.refused(credential) }
            }
        }
    }

    /// The provider's own tools as the person allows them and it has them
    /// now, and the app's for those it doesn't. They are part of what a
    /// model's reasoning is sealed behind, so when they are not those the
    /// log was made with, it starts again as words.
    private func offerHosted(to provider: ProviderID, before id: UInt64) {
        let allowed = toolbox?.hosted ?? []
        let offered = allowed.filter { access.offers($0, by: provider) }
        guard offered != hosted || allowed.subtracting(offered) != standIns, sent.count == lastStart else { return }
        hosted = offered
        standIns = allowed.subtracting(offered)
        tools = toolbox?.tools(standingInFor: standIns)
        guard !sent.isEmpty else { return }
        sent = Self.log(of: turns.filter { $0.id != id }, after: summary)
        lastStart = sent.count
        hasContext = false
    }

    /// One answer off the stream: its words published as they come, and what
    /// it calls for. It is kept as its provider gave it, for the next
    /// request, unless it was declined.
    private func read(
        _ stream: AsyncThrowingStream<AnswerEvent, any Error>, of request: AskRequest, turn id: UInt64
    ) async throws -> (calls: [ToolCall], reason: StopReason) {
        var calls: [ToolCall] = []
        var said = ""
        var pending = ""
        var lastPublish = ContinuousClock.now
        func publish() {
            guard !pending.isEmpty else { return }
            let words = pending
            pending = ""
            lastPublish = .now
            update(id) { $0.say(words); $0.state = .streaming }
        }
        defer { if isCurrent(id) { publish() } }
        for try await event in stream {
            guard isCurrent(id) else { throw CancellationError() }
            switch event {
            case .text(let text):
                said += text
                pending += text
                if thought != nil { thought = nil }
                if ContinuousClock.now - lastPublish >= publishInterval { publish() }
            case .thought(let title):
                guard thought != title else { continue }
                thought = title
                update(id) { turn in
                    turn.steps.append(AskStep(id: "thought-\(turn.steps.count)", kind: .thought, doing: title, did: title, state: .done))
                    turn.state = .streaming
                }
            case .call(let call):
                calls.append(call)
            case .hosted(let use):
                publish()
                update(id) { $0.note(use); $0.state = .streaming }
            case .cite(let title, let url):
                pending += " [\(link(title: title, url: url, in: id))]"
            case .ended(let reason, let usage, let replay):
                publish()
                thought = nil
                if reason != .declined, replay != nil || !said.isEmpty {
                    sent.append(.answer(text: said, replay: replay))
                    owed = calls
                }
                if let usage {
                    update(id) { $0.usage = $0.usage.map { $0 + usage } ?? usage }
                    contextUse = ContextUse(of: request, counted: usage.input + usage.output)
                }
                return (calls, reason)
            }
        }
        throw AskFailure.broken("the answer stopped before its end")
    }

    /// The number of a page on the web, its own when this turn has it.
    private func link(title: String, url: URL, in id: UInt64) -> Int {
        if let known = turns.last?.links.first(where: { $0.url == url && $0.number < AskLink.foundBase }) { return known.number }
        let number = (turns.flatMap(\.links).map(\.number).filter { $0 < AskLink.foundBase }.max() ?? AskLink.base) + 1
        update(id) { $0.links.append(AskLink(number: number, title: title, url: url)) }
        return number
    }

    /// An answer's calls, run together, each a step of the turn. One that
    /// needs the person's word waits for it first.
    private func run(_ calls: [ToolCall], turn id: UInt64, isLast: Bool) async -> [ToolResult] {
        guard let toolbox else {
            return calls.map { ToolResult(id: $0.id, text: "There are no tools here.", isError: true) }
        }
        guard !isLast else {
            return calls.map { ToolResult(id: $0.id, text: "That is the last look for this question. Answer now with what you have.", isError: true) }
        }
        var outcomes: [String: ToolOutcome] = [:]
        var allowed: [ToolCall] = []
        for call in calls { update(id) { $0.steps.append(toolbox.step(for: call)); $0.state = .streaming } }
        for call in calls {
            guard isCurrent(id) else { break }
            switch toolbox.permission(for: call) {
            case .allowed:
                allowed.append(call)
            case .refused(let reason):
                outcomes[call.id] = .refused(call, reason)
                step(call.id, in: id) { $0.state = .failed(reason) }
            case .ask(let proposal):
                step(call.id, in: id) { $0.state = .asking(proposal) }
                let goAhead = await withCheckedContinuation { asked = (call.id, $0) }
                guard isCurrent(id) else { break }
                if goAhead {
                    allowed.append(call)
                    step(call.id, in: id) { $0.state = .running }
                } else {
                    outcomes[call.id] = .refused(call, "The person said no to this. Go on without it.")
                    step(call.id, in: id) { $0.state = .skipped }
                }
            }
        }
        if isCurrent(id), !allowed.isEmpty {
            let ran = await toolbox.run(allowed)
            TNPrecondition.require(ran.count == allowed.count, "every call is answered: \(ran.count) for \(allowed.count)")
            for (call, outcome) in zip(allowed, ran) {
                outcomes[call.id] = outcome
                update(id) { turn in
                    if let note = outcome.note { turn.notes.append(note) }
                    if let card = outcome.card { turn.parts.append(.card(card)) }
                    if let memory = outcome.remembered { turn.remembered.append(memory) }
                    turn.images += outcome.result.images
                    turn.links += outcome.links.filter { link in !turn.links.contains { $0.number == link.number } }
                }
                step(call.id, in: id) {
                    if let did = outcome.did { $0.did = did }
                    $0.sources = outcome.sources
                    $0.state = outcome.result.isError ? .failed(outcome.result.text) : .done
                }
            }
        }
        return calls.map { call in
            outcomes[call.id]?.result ?? ToolResult(id: call.id, text: "The person stopped this before it ran.", isError: true)
        }
    }

    private func step(_ call: String, in id: UInt64, _ change: (inout AskStep) -> Void) {
        update(id) { turn in
            guard let index = turn.steps.lastIndex(where: { $0.id == call }) else { return }
            change(&turn.steps[index])
        }
    }

    /// What was sent, as `provider` can be sent it again. An answer another
    /// provider gave goes as its words alone, and so without the calls it
    /// made and what they gave.
    static func history(_ sent: [RequestTurn], for provider: ProviderID) -> [RequestTurn] {
        var history: [RequestTurn] = []
        var isForeign = false
        for entry in sent {
            switch entry {
            case .question:
                history.append(entry)
            case .answer(let text, let replay):
                isForeign = replay?.provider != provider
                if !isForeign {
                    history.append(entry)
                } else if !text.isEmpty {
                    history.append(.answer(text: text, replay: nil))
                }
            case .results:
                if !isForeign { history.append(entry) }
            }
        }
        return history
    }

    /// Whether `id` is still the last turn and still open: the currency
    /// check at every install, because a cancel lands asynchronously and a
    /// stream may have yielded already.
    private func isCurrent(_ id: UInt64) -> Bool { owns(id) && isAnswering }

    /// Whether `id` is still the last turn, open or stopped.
    private func owns(_ id: UInt64) -> Bool { turns.last?.id == id }

    private func update(_ id: UInt64, _ change: (inout AskTurn) -> Void) {
        guard let index = turns.lastIndex(where: { $0.id == id }) else { return }
        change(&turns[index])
    }

    private func settle(_ state: AskTurn.State, turn id: UInt64? = nil) {
        guard let last = turns.last, last.isOpen, id == nil || last.id == id else { return }
        thought = nil
        // A step cut off part way is not one that is still going.
        for index in turns[turns.count - 1].steps.indices {
            switch turns[turns.count - 1].steps[index].state {
            case .running, .asking: turns[turns.count - 1].steps[index].state = .skipped
            case .done, .skipped, .failed: break
            }
        }
        turns[turns.count - 1].state = state
        if id != nil { running = nil }
        onSettled?()
        compactIfLong()
    }
}

extension AskTurn {
    /// A use of the provider's own tool, as a step: a new one, or the end of
    /// one that was running, which knows no more than how it went.
    mutating func note(_ use: HostedStep) {
        let state: AskStep.State = switch use.state {
        case .running: .running
        case .done: .done
        case .failed: .failed("It didn't work.")
        }
        guard let index = steps.lastIndex(where: { $0.id == use.id }) else {
            let (doing, did) = use.words
            steps.append(AskStep(id: use.id, kind: use.kind == .code ? .code : .web, doing: doing, did: did, state: state))
            return
        }
        if use.detail != nil { (steps[index].doing, steps[index].did) = use.words }
        steps[index].state = state
    }
}

extension HostedStep {
    /// What it says while it runs, and after.
    var words: (doing: String, did: String) {
        switch kind {
        case .search:
            let what = detail.map { " for “\($0)”" } ?? ""
            return ("Searching the web" + what, "Searched the web" + what)
        case .page:
            let site = detail.flatMap(URL.init(string:)).map { AskLink(number: 0, title: "", url: $0).site } ?? "a web page"
            return ("Reading \(site)", "Read \(site)")
        case .code:
            return ("Running code", "Ran code")
        }
    }
}
