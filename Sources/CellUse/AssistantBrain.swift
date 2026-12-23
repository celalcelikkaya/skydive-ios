import Foundation

/// What an assistant can ask the phone to do. Points are pixels in the
/// screenshot the assistant was shown.
public enum AssistantCommand: Equatable, Sendable {
    public enum Direction: String, Sendable, CaseIterable { case up, down, left, right }
    public enum Amount: String, Sendable, CaseIterable { case small, medium, large }

    case openApp(String)
    case home
    case tap(x: Int, y: Int)
    case drag(fromX: Int, fromY: Int, toX: Int, toY: Int)
    /// The direction names the content to reveal, so `down` shows what is below.
    case scroll(Direction, Amount)
    case type(String)
    case pressReturn
    case wait(Double)

    public var summary: String {
        switch self {
        case .openApp(let name): "Opening \(name)…"
        case .home: "Going to the Home Screen…"
        case .tap: "Tapping…"
        case .drag: "Dragging…"
        case .scroll: "Scrolling…"
        case .type: "Typing…"
        case .pressReturn: "Pressing Return…"
        case .wait: "Waiting for the screen…"
        }
    }
}

/// One screenshot. The host keeps `id` to reject a command chosen from an old view.
public struct AssistantScreen: Sendable {
    public let id: UUID
    public let jpeg: Data
    public let width: Int
    public let height: Int
    /// The assistant's own app is in front, so only Home and opening an app work.
    public let insideAssistant: Bool
    public init(id: UUID, jpeg: Data, width: Int, height: Int, insideAssistant: Bool) {
        self.id = id; self.jpeg = jpeg; self.width = width; self.height = height
        self.insideAssistant = insideAssistant
    }
}

public struct AssistantCall: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        /// `confirm` describes an effect the user has to approve first.
        case command(AssistantCommand, confirm: String?)
        case ask(String)
        case invalid(String)
    }
    public let id: String
    public let action: Action
    public init(id: String, action: Action) { self.id = id; self.action = action }
}

/// A turn with no calls is finished, and `text` is the reply to read out.
public struct AssistantTurn: Equatable, Sendable {
    public let text: String
    public let calls: [AssistantCall]
    public init(text: String, calls: [AssistantCall]) { self.text = text; self.calls = calls }
}

public struct AssistantResult: Equatable, Sendable {
    public let id: String
    public let ok: Bool
    public let detail: String
    public init(id: String, ok: Bool, detail: String) { self.id = id; self.ok = ok; self.detail = detail }
}

/// The part that decides what to do next. Implement this to add another model.
public protocol AssistantBrain: Sendable {
    func begin(_ request: String, screen: AssistantScreen) async throws -> AssistantTurn
    /// `heard` is anything the user said since the last turn, in their own words.
    func proceed(results: [AssistantResult], heard: [String], screen: AssistantScreen) async throws -> AssistantTurn
}

public struct AssistantError: LocalizedError, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

extension AssistantCommand {
    /// The same command format the live session already executes, so every
    /// input check applies no matter which assistant asked.
    public var wire: [String: Any] {
        switch self {
        case .openApp(let name):
            let clean = name.filter { $0 != "[" && $0 != "]" }
            return ["type": "computer.text", "text": "[[skydive:open:\(clean)]]"]
        case .home: return ["type": "computer.press", "key": "home"]
        case let .tap(x, y): return ["type": "computer.click", "x": Double(x), "y": Double(y)]
        case let .drag(a, b, c, d):
            return ["type": "computer.drag", "button": "left",
                    "from": ["x": Double(a), "y": Double(b)], "to": ["x": Double(c), "y": Double(d)]]
        case let .scroll(direction, amount):
            let size: Double = switch amount { case .small: 3; case .medium: 12; case .large: 20 }
            return switch direction {
            case .down: ["type": "computer.scroll", "dy": size]
            case .up: ["type": "computer.scroll", "dy": -size]
            // A negative dx moves the finger left, which reveals the page to the right.
            case .right: ["type": "computer.scroll", "dx": -size]
            case .left: ["type": "computer.scroll", "dx": size]
            }
        case .type(let text):
            let line = text.split(whereSeparator: \.isNewline).joined(separator: " ").replacingOccurrences(of: "\t", with: " ")
            return ["type": "computer.text", "text": line]
        case .pressReturn: return ["type": "computer.press", "key": "return"]
        case .wait(let seconds): return ["type": "computer.wait", "seconds": seconds]
        }
    }
}
