import CellUse
import Foundation
import FoundationModels
import ImageIO
import Observation
import Vision

@MainActor protocol AssistantHost: AnyObject {
    func assistantScreen() async throws -> AssistantScreen
    /// `view` is the screenshot the command was chosen from, or nil for the current one.
    func perform(_ command: AssistantCommand, view: UUID?) async throws -> (ok: Bool, detail: String)
    func tell(_ note: SessionNote)
    func hush()
    func endFromVoice()
}

/// Turns what the user said into actions: simple requests on the phone first,
/// then the assistant.
@MainActor @Observable final class AssistantRunner {
    struct Step: Identifiable {
        let id = UUID()
        let name: String
        let milliseconds: Int
    }
    /// The latest steps with real durations, kept in memory only.
    private(set) static var steps: [Step] = []
    static let maximumTurns = 40

    @ObservationIgnored private let brain: (any AssistantBrain)?
    @ObservationIgnored private weak var host: (any AssistantHost)?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var workID = UUID()
    @ObservationIgnored private var heard: [String] = []
    @ObservationIgnored private var answer: CheckedContinuation<String?, Never>?

    init(brain: (any AssistantBrain)?, host: any AssistantHost) {
        self.brain = brain
        self.host = host
    }

    func hear(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let host else { return }
        let local = LocalCommands.parse(text)
        switch local {
        case .stop:
            let busy = work != nil
            cancel()
            host.hush()
            if busy, let note = SessionNote(.done, "Stopped.") { host.tell(note) }
            return
        case .endSession:
            cancel()
            host.endFromVoice()
            return
        default: break
        }
        if let answer {
            self.answer = nil
            answer.resume(returning: text)
            return
        }
        if work != nil {
            // A direct command replaces the task. Anything else steers it.
            guard local != nil else { heard.append(text); return }
            cancel()
        }
        let id = UUID()
        workID = id
        work = Task { [weak self] in
            await self?.run(text, local)
            guard let self, self.workID == id else { return }
            self.work = nil
            // Something said as the task was ending deserves its own turn.
            if !self.heard.isEmpty {
                let next = self.heard.joined(separator: " ")
                self.heard = []
                self.hear(next)
            }
        }
    }

    func cancel() {
        workID = UUID()
        work?.cancel()
        work = nil
        heard = []
        answer?.resume(returning: nil)
        answer = nil
    }

    private func timed<T>(_ name: String, _ body: @MainActor () async throws -> T) async rethrows -> T {
        let start = ContinuousClock.now
        defer {
            let spent = start.duration(to: .now).components
            Self.steps.append(Step(name: name, milliseconds: Int(spent.seconds * 1000 + spent.attoseconds / 1_000_000_000_000_000)))
            Self.steps = Self.steps.suffix(60)
        }
        return try await body()
    }

    private func run(_ text: String, _ local: LocalCommands.Match?) async {
        do {
            if try await runLocally(text, local) { return }
            try Task.checkCancellation()
            guard let brain else {
                throw AssistantError("I can open apps, scroll, type and tap words you name. Add a Claude key in Settings for anything more.")
            }
            try await converse(text, brain)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            let message = (error as? URLError) != nil ? "I couldn’t reach Claude. Check your connection." : error.localizedDescription
            if let note = SessionNote(.help, message) { host?.tell(note) }
        }
    }

    private func perform(_ command: AssistantCommand, view: UUID? = nil) async throws -> (ok: Bool, detail: String) {
        guard let host else { throw CancellationError() }
        if let note = SessionNote(.progress, command.summary) { host.tell(note) }
        return try await timed(command.summary) { try await host.perform(command, view: view) }
    }

    private func screen() async throws -> AssistantScreen {
        guard let host else { throw CancellationError() }
        return try await timed("Reading the screen") { try await host.assistantScreen() }
    }

    /// Returns false when the assistant should take over.
    private func runLocally(_ text: String, _ local: LocalCommands.Match?) async throws -> Bool {
        switch local {
        case .command(let command): return try await perform(command).ok
        case .tapLabel(let label):
            let screen = try await screen()
            guard !screen.insideAssistant,
                  let point = await timed("Finding text", { await ScreenText.find(label, in: screen) }) else { return false }
            return try await perform(.tap(x: point.x, y: point.y), view: screen.id).ok
        default: break
        }
        guard let command = await timed("On-device model", { await OnDeviceRouter.command(for: text) }) else { return false }
        return try await perform(command).ok
    }

    private func converse(_ text: String, _ brain: any AssistantBrain) async throws {
        var screen = try await screen()
        if let note = SessionNote(.progress, "Thinking…") { host?.tell(note) }
        var turn = try await timed("Thinking") { try await brain.begin(text, screen: screen) }
        var turns = 1
        while !turn.calls.isEmpty {
            try Task.checkCancellation()
            guard turns < Self.maximumTurns else { throw AssistantError("That took too many steps, so I stopped.") }
            var results: [AssistantResult] = []
            for (index, call) in turn.calls.enumerated() {
                // Later calls in a turn were chosen before the first one ran.
                let result = try await carryOut(call, view: index == 0 ? screen.id : nil)
                results.append(result)
                if !result.ok { break }
            }
            let words = heard
            heard = []
            screen = try await self.screen()
            turn = try await timed("Thinking") { try await brain.proceed(results: results, heard: words, screen: screen) }
            turns += 1
        }
        try Task.checkCancellation()
        if let note = SessionNote(.reply, turn.text.isEmpty ? "Done." : turn.text) { host?.tell(note) }
    }

    private func carryOut(_ call: AssistantCall, view: UUID?) async throws -> AssistantResult {
        switch call.action {
        case .invalid(let reason): return AssistantResult(id: call.id, ok: false, detail: reason)
        case .ask(let question):
            let reply = try await ask(question)
            // The words themselves go back as the user's own turn.
            heard.insert(reply, at: 0)
            return AssistantResult(id: call.id, ok: true, detail: "The user answered. Their words follow.")
        case .command(let command, let confirm):
            var view = view
            if let confirm {
                guard LocalCommands.approves(try await ask(confirm)) else {
                    return AssistantResult(id: call.id, ok: false, detail: "The user did not approve this. Don’t do it.")
                }
                // Refresh time has passed, but the same screen has to be showing.
                if view == nil { view = try await screen().id }
            }
            let result = try await perform(command, view: view)
            return AssistantResult(id: call.id, ok: result.ok, detail: result.detail)
        }
    }

    private func ask(_ question: String) async throws -> String {
        guard let host, let note = SessionNote(.help, question) else { throw CancellationError() }
        host.tell(note)
        let reply = await withCheckedContinuation { answer = $0 }
        try Task.checkCancellation()
        guard let reply else { throw CancellationError() }
        return reply
    }
}

/// Finds one piece of visible text without a network request.
enum ScreenText {
    static func find(_ label: String, in screen: AssistantScreen) async -> (x: Int, y: Int)? {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            guard (try? VNImageRequestHandler(data: screen.jpeg, options: [:]).perform([request])) != nil else { return nil }
            let wanted = LocalCommands.normalize(label)
            let matches = (request.results ?? []).filter { item in
                guard let best = item.topCandidates(1).first, best.confidence >= 0.5 else { return false }
                return LocalCommands.normalize(best.string) == wanted
            }
            // Two matches are a guess, so leave the choice to the assistant.
            guard matches.count == 1, let box = matches.first?.boundingBox else { return nil }
            return (Int(box.midX * Double(screen.width)), Int((1 - box.midY) * Double(screen.height)))
        }.value
    }
}

@Generable private struct RoutedRequest {
    @Generable enum Action { case openApp, goHome, scrollDown, scrollUp, somethingElse }
    @Guide(description: "The single action that fully covers the request, or somethingElse")
    var action: Action
    @Guide(description: "The app’s name when the action is openApp, otherwise empty")
    var appName: String
}

/// Apple’s on-device model handles short requests for free on iPhones that have
/// it. Other iPhones skip this step.
enum OnDeviceRouter {
    static func command(for text: String) async -> AssistantCommand? {
        guard text.split(separator: " ").count <= 8, SystemLanguageModel.default.isAvailable else { return nil }
        let session = LanguageModelSession(instructions: """
            Sort a spoken iPhone request into one action. Choose somethingElse unless that one action does everything \
            the user asked. Questions, and anything to do inside an app, are somethingElse.
            """)
        guard let routed = try? await session.respond(to: text, generating: RoutedRequest.self).content else { return nil }
        switch routed.action {
        case .openApp:
            let name = routed.appName.trimmingCharacters(in: .whitespacesAndNewlines)
            // Never open an app the user didn’t name.
            return !name.isEmpty && text.localizedCaseInsensitiveContains(name) ? .openApp(name.lowercased()) : nil
        case .goHome: return .home
        case .scrollDown: return .scroll(.down, .large)
        case .scrollUp: return .scroll(.up, .large)
        case .somethingElse: return nil
        }
    }
}
