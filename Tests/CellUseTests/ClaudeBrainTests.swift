import Foundation
import Testing
@testable import CellUse

/// Records requests and answers them in order.
private actor FakeClaude {
    private var replies: [(Int, String)]
    private(set) var bodies: [Data] = []
    private(set) var headers: [[String: String]] = []
    init(_ replies: [(Int, String)]) { self.replies = replies }
    func answer(_ body: Data, _ header: [String: String]) -> (Int, Data) {
        bodies.append(body); headers.append(header)
        let next = replies.isEmpty ? (500, "{}") : replies.removeFirst()
        return (next.0, Data(next.1.utf8))
    }
    func request(_ index: Int) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: bodies[index]) as? [String: Any])
    }
    func messageData(_ index: Int) throws -> [Data] {
        let messages = try #require(request(index)["messages"] as? [[String: Any]])
        return try messages.map { try JSONSerialization.data(withJSONObject: $0, options: .sortedKeys) }
    }
    func string(_ index: Int, _ key: String) throws -> String? { try request(index)[key] as? String }
    func lastContent(_ index: Int) throws -> String {
        let messages = try #require(request(index)["messages"] as? [[String: Any]])
        let data = try JSONSerialization.data(withJSONObject: try #require(messages.last), options: .sortedKeys)
        return String(decoding: data, as: UTF8.self)
    }
}

private func toolReply(_ calls: [(id: String, name: String, input: String)]) -> (Int, String) {
    let blocks = calls.map { #"{"type":"tool_use","id":"\#($0.id)","name":"\#($0.name)","input":\#($0.input)}"# }
    let thinking = #"{"type":"thinking","thinking":"","signature":"sig"}"#
    return (200, #"{"stop_reason":"tool_use","content":[\#(([thinking] + blocks).joined(separator: ","))]}"#)
}
private func textReply(_ text: String) -> (Int, String) {
    (200, #"{"stop_reason":"end_turn","content":[{"type":"text","text":"\#(text)"}]}"#)
}
private func screen(inside: Bool = false) -> AssistantScreen {
    AssistantScreen(id: UUID(), jpeg: Data([1, 2, 3]), width: 720, height: 1558, insideAssistant: inside)
}
private func brain(_ fake: FakeClaude) -> ClaudeBrain {
    ClaudeBrain(key: "test-key", transport: { await fake.answer($0, $1) }, pause: { _ in })
}

@Test func readsActionsAndKeepsHistoryAppendOnly() async throws {
    let fake = FakeClaude([
        toolReply([("a", "tap", #"{"x":100,"y":200.4}"#), ("b", "type_text", #"{"text":"hi"}"#)]),
        textReply("Done.")
    ])
    let claude = brain(fake)
    let first = try await claude.begin("say hi", screen: screen())
    #expect(first.calls == [AssistantCall(id: "a", action: .command(.tap(x: 100, y: 200), confirm: nil)),
                            AssistantCall(id: "b", action: .command(.type("hi"), confirm: nil))])
    // The second call never ran, but it still needs an answer.
    let second = try await claude.proceed(results: [AssistantResult(id: "a", ok: false, detail: "Nothing visible changed.")],
                                          heard: ["use the other one"], screen: screen())
    #expect(second.calls.isEmpty && second.text == "Done.")
    let before = try await fake.messageData(0), after = try await fake.messageData(1)
    #expect(after.count == 3 && after[0] == before[0])
    let last = try await fake.lastContent(1)
    #expect(last.contains(#""tool_use_id":"a""#) && last.contains(#""tool_use_id":"b""#))
    #expect(last.contains("Not run.") && last.contains("The user says: use the other one"))
    #expect(await fake.headers[0]["x-api-key"] == "test-key")
}

@Test func confirmationAndBadInputAreReported() async throws {
    let fake = FakeClaude([toolReply([
        ("a", "tap", #"{"x":1,"y":2,"confirm":"Send it to Sam?"}"#), ("b", "tap", #"{"x":1}"#),
        ("c", "ask_user", #"{"question":"Which Sam?"}"#), ("d", "fly", "{}"),
        ("e", "scroll", #"{"direction":"down"}"#), ("f", "wait", #"{"seconds":90}"#)
    ])])
    let calls = try await brain(fake).begin("text Sam", screen: screen()).calls
    #expect(calls[0].action == .command(.tap(x: 1, y: 2), confirm: "Send it to Sam?"))
    guard case .invalid = calls[1].action, case .invalid = calls[3].action else { Issue.record("Accepted bad input"); return }
    #expect(calls[2].action == .ask("Which Sam?"))
    #expect(calls[4].action == .command(.scroll(.down, .large), confirm: nil))
    #expect(calls[5].action == .command(.wait(2), confirm: nil))
}

@Test func movesToTheStrongerModelAfterRepeatedFailures() async throws {
    let fake = FakeClaude([toolReply([("a", "go_home", "{}")]), toolReply([("b", "go_home", "{}")]),
                           textReply("Sorry."), textReply("Hello.")])
    let claude = brain(fake)
    _ = try await claude.begin("go", screen: screen())
    _ = try await claude.proceed(results: [AssistantResult(id: "a", ok: false, detail: "No")], heard: [], screen: screen())
    #expect(try await fake.string(1, "model") == ClaudeBrain.fastModel)
    #expect(try await fake.string(1, "fallbacks") == nil)
    _ = try await claude.proceed(results: [AssistantResult(id: "b", ok: false, detail: "No")], heard: [], screen: screen())
    #expect(try await fake.string(2, "model") == ClaudeBrain.strongModel)
    #expect(try await fake.string(2, "fallbacks") == "default")
    // A new request starts on the fast model and remembers the last reply as text.
    _ = try await claude.begin("hi", screen: screen(inside: true))
    #expect(try await fake.string(3, "model") == ClaudeBrain.fastModel)
    let last = try await fake.lastContent(3)
    #expect(last.contains("You: Sorry.") && last.contains("own app"))
}

@Test func retriesBusyServersAndExplainsFailures() async throws {
    let busy = FakeClaude([(529, "{}"), (429, "{}"), textReply("Hi.")])
    #expect(try await brain(busy).begin("hi", screen: screen()).text == "Hi.")
    #expect(await busy.bodies.count == 3)
    let denied = FakeClaude([(401, "{}")])
    await #expect(throws: AssistantError.self) { try await brain(denied).begin("hi", screen: screen()) }
    #expect(await denied.bodies.count == 1)
    let refused = FakeClaude([(200, #"{"stop_reason":"refusal","content":[]}"#)])
    await #expect(throws: AssistantError.self) { try await brain(refused).begin("hi", screen: screen()) }
}
