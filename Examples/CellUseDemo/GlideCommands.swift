import Foundation
import CellUse

// Only the live keyboard can paste. The supervised probe keeps its ASCII limit.
enum LiveText {
    static func accepts(_ text: String) -> Bool {
        (1...4096).contains(text.utf8.count) &&
        !text.unicodeScalars.contains { $0.properties.generalCategory == .control ||
            $0.properties.generalCategory == .lineSeparator || $0.properties.generalCategory == .paragraphSeparator }
    }

    static func needsPaste(_ text: String) -> Bool {
        PhoneAction.typeText(text).inputValidationError != nil
    }
}

struct GlideCursor {
    let width: Int
    let height: Int
    var x: Double?
    var y: Double?
    private(set) var dragStart: CGPoint?

    var isVerticalDrag: Bool {
        guard let start = dragStart, let x, let y else { return false }
        return abs(y - start.y) > abs(x - start.x)
    }

    // The listening surface has no remote tap targets. Only a navigation
    // request may leave it. Keep all text and touch input outside the app.
    static func permitsCommand(_ command: [String:Any], outsideApp: Bool) -> Bool {
        if outsideApp || requestsHome(command) { return true }
        switch command["type"] as? String {
        case "computer.inspect", "computer.wait", "computer.sleep": return true
        default: return false
        }
    }

    static func requestsHome(_ command: [String:Any]) -> Bool {
        guard command["modifiers"] == nil || (command["modifiers"] as? [Any])?.isEmpty == true else { return false }
        switch command["type"] as? String {
        case "computer.press": return (command["key"] as? String)?.lowercased() == "home"
        case "computer.hotkey":
            let keys = command["keys"] as? [String]
            guard keys == nil || keys?.count == 1 else { return false }
            let name = (command["name"] as? String ?? keys?.first ?? "").lowercased()
            return name == "home" || name == "show_desktop"
        default: return false
        }
    }

    static func requestsReturn(_ command: [String:Any]) -> Bool {
        command["type"] as? String == "computer.press" && (command["key"] as? String)?.lowercased() == "return" &&
            (command["modifiers"] as? [Any] ?? []).isEmpty
    }

    // A desktop drag can span several server messages, including a long hold
    // without movement. Keep a physical contact down across those messages.
    mutating func contact(_ command: [String:Any]) throws -> [PhoneInputEvent]? {
        let kind = command["type"] as? String
        let invalid = GlideError("Invalid touch sequence.")
        func point(_ x: Double?, _ y: Double?) throws -> CGPoint {
            guard let x, let y, (0...1).contains(x/Double(width)),
                  (0.055...0.95).contains(y/Double(height)) else { throw invalid }
            return CGPoint(x:x/Double(width),y:y/Double(height))
        }
        if dragStart == nil {
            if kind == "computer.release" { throw invalid }
            guard kind == "computer.drag" || kind == "computer.hold",
                  command["to"] == nil, command["x"] == nil, command["y"] == nil else { return nil }
            _ = try decode(command)
            let p = try point(x,y)
            return [.touch(x:p.x,y:p.y,phase:.began)]
        }
        switch kind {
        case "computer.move":
            let a = try point(x,y)
            _ = try decode(command)
            let b = try point(x,y)
            let count = min(12,max(1,Int(ceil(hypot(b.x-a.x,b.y-a.y)*22))))
            let slowFinish = isVerticalDrag
            return (1...count).map { i in
                let t = Double(i)/Double(count)
                let f = slowFinish ? t * (2 - t) : t
                return .touch(x:a.x+(b.x-a.x)*f,y:a.y+(b.y-a.y)*f,phase:.moved)
            }
        case "computer.release":
            let p = try point(x,y)
            dragStart = nil
            return [.touch(x:p.x,y:p.y,phase:.ended)]
        case "computer.wait","computer.sleep","computer.inspect": return nil
        default: throw invalid
        }
    }

    private func swipe(_ from: CGPoint, _ to: CGPoint) throws -> PhoneAction {
        let action = PhoneAction.swipe(fromX:from.x/Double(width),fromY:from.y/Double(height),
            toX:to.x/Double(width),toY:to.y/Double(height),duration:0.35)
        guard action.inputValidationError == nil,
              min(from.y,to.y) >= Double(height)*0.055, max(from.y,to.y) <= Double(height)*0.95 else {
            throw GlideError("Swipe outside app area.")
        }
        return action
    }

    mutating func decode(_ command: [String:Any]) throws -> PhoneAction? {
        let invalid = GlideError("Unsupported control request")
        func axis(_ value: Any?, _ previous: Double?, _ limit: Int) throws -> Double? {
            guard let value else { return previous }
            let axis = value as? [String:Any]
            var n = value as? Double ?? axis?["absolute"] as? Double
            if let delta = axis?["relative"] as? Double, let previous { n = previous + delta }
            guard let n, n.isFinite, n >= 0, n < Double(limit) else { throw invalid }
            return n
        }
        guard (command["modifiers"] as? [Any] ?? []).isEmpty else { throw invalid }
        switch command["type"] as? String {
        case "computer.move","computer.click":
            let a = try axis(command["x"],x,width)
            let b = try axis(command["y"],y,height)
            x = a; y = b
            if command["type"] as? String == "computer.move" { return nil }
            guard let a, let b, (command["button"] as? String ?? "left") == "left",
                  ((command["count"] ?? command["clicks"]) as? Int ?? 1) == 1,
                  (0.055...0.95).contains(b/Double(height)) else { throw invalid }
            return .tap(x:a/Double(width),y:b/Double(height))
        case "computer.drag","computer.hold":
            let button = (command["button"] ?? command["key"]) as? String
            guard button == "left" || (button == nil && command["type"] as? String == "computer.drag") else { throw invalid }
            let from = command["from"] as? [String:Any]
            guard let a = try axis(from?["x"],x,width), let b = try axis(from?["y"],y,height) else { throw invalid }
            let start = CGPoint(x:a,y:b)
            let end = command["to"] as? [String:Any] ?? command
            if end["x"] == nil && end["y"] == nil {
                dragStart = start; x = a; y = b
                return nil
            }
            dragStart = nil
            guard let c = try axis(end["x"],a,width), let d = try axis(end["y"],b,height) else { throw invalid }
            let action = try swipe(start,CGPoint(x:c,y:d))
            x = c; y = d
            return action
        case "computer.scroll":
            let dx = (command["dx"] ?? command["delta_x"]) as? Double ?? 0
            let vertical = (command["dy"] ?? command["delta_y"] ?? command["y"]) as? Double ?? 0
            guard dx.isFinite, vertical.isFinite else { throw invalid }
            if abs(dx) > abs(vertical) {
                let start = dx < 0 ? 0.8 : 0.2
                return .swipe(fromX:start,fromY:0.5,toX:1-start,toY:0.5,duration:0.35)
            }
            let dy = vertical
            // One bounded gesture per fresh screen. The list's content
            // displacement can differ from finger travel on iOS.
            guard dy != 0 else { throw invalid }
            let distance: Double
            switch abs(dy) {
            case ...3: distance = 0.08
            case ...12: distance = 0.25
            default: distance = 0.64
            }
            let start = 0.5 + (dy < 0 ? distance : -distance) / 2
            return .swipe(fromX:0.5,fromY:start,toX:0.5,toY:1-start,duration:distance < 0.4 ? 0.23 : 0.30)
        case "computer.hotkey":
            guard command["name"] as? String == "spotlight" else { throw invalid }
            // Spotlight gesture on the Home Screen.
            return .swipe(fromX:0.5,fromY:0.3,toX:0.5,toY:0.77,duration:0.3)
        case "computer.press":
            guard let value = command["character"] as? String, value.count == 1,
                  LiveText.accepts(value) else { throw invalid }
            return .typeText(value)
        case "computer.text":
            guard !QuickLaunch.reserved(command) else { throw invalid }
            guard let text = command["text"] as? String, LiveText.accepts(text) else { throw invalid }
            return .typeText(text)
        case "computer.release":
            defer { dragStart = nil }
            guard let start = dragStart, let x, let y else { return nil }
            return try swipe(start,CGPoint(x:x,y:y))
        default: throw invalid
        }
    }
}

// Keep the session alive while the target app changes orientation, the
// input service reattaches, or the display waits for a fresh frame.
enum GlideControlState: Equatable {
    case disconnected, paused, ready

    static func captureIsFresh(_ receivedAt: Date, now: Date) -> Bool {
        (0...1.5).contains(now.timeIntervalSince(receivedAt))
    }

    static func evaluate(sameDevice: Bool, channelOpen: Bool, background: Bool,
                         inputReady: Bool, freshFrame: Bool) -> Self {
        guard sameDevice, channelOpen else { return .disconnected }
        return background && inputReady && freshFrame ? .ready : .paused
    }
}

// A screenshot can still be in flight when a swipe ends. Require the prior
// capture to have arrived after lift, and allow the page animation to settle.
// Reject commands already queued against the old view, even in the same batch.
struct NavigationFeedback {
    private(set) var pending: Date?
    private var publishedAt = -Double.infinity

    private(set) var tap = false
    private(set) var target: CGPoint?

    mutating func began(at lift: Date, tap: Bool = false, target: CGPoint? = nil) {
        self.target = target
        self.tap = tap
        pending = lift
    }

    // Start motion comparison on the first post-lift navigation frame.
    // Only a confirmed switch change can make a single tap frame actionable.
    func canSample(previous: Date, frame: Date) -> Bool {
        guard let pending else { return true }
        return frame > pending && frame > previous && (!tap || target != nil || previous > pending)
    }

    func ready(previous: Date, frame: Date, switchChanged: Bool = false) -> Bool {
        guard let pending else { return true }
        guard frame > pending, frame > previous else { return false }
        return previous > pending || (tap && target != nil && switchChanged)
    }

    mutating func published(at time: Double) {
        guard pending != nil else { return }
        pending = nil
        tap = false
        target = nil
        publishedAt = time
    }

    func accepts(arrival: Double, kind: String?) -> Bool {
        switch kind {
        case "computer.inspect", "computer.sleep", "computer.wait": return true
        default: return pending == nil && arrival >= publishedAt
        }
    }
}

// Local routing never forwards a supplied URL, shortcut name or arguments.
// Named requests resolve locally against the paired phone's installed apps.
enum QuickLaunch: Hashable {
    case clock, spotify, maps, installedApp(String)
    var pairedTarget: UInt32? {
        switch self {
        case .clock: 1
        case .spotify: 2
        case .maps: 3
        case .installedApp: nil
        }
    }

    static func reserved(_ command: [String:Any]) -> Bool {
        command["type"] as? String == "computer.text" &&
            (command["text"] as? String)?.lowercased().hasPrefix("[[skydive:") == true
    }

    static func parse(_ command: [String:Any]) -> Self? {
        if reserved(command) {
            guard command["modifiers"] == nil || (command["modifiers"] as? [Any])?.isEmpty == true else { return nil }
            guard let text = command["text"] as? String else { return nil }
            switch text {
            case "[[skydive:clock]]": return .clock
            case "[[skydive:spotify]]": return .spotify
            case "[[skydive:maps]]": return .maps
            default:
                let prefix = "[[skydive:open:"
                guard text.hasPrefix(prefix), text.hasSuffix("]]") else { return nil }
                let name = text.dropFirst(prefix.count).dropLast(2).trimmingCharacters(in:.whitespaces)
                guard !name.isEmpty, name.utf8.count <= 160,
                      !name.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains),
                      !name.contains("["), !name.contains("]") else { return nil }
                return .installedApp(name.lowercased())
            }
        }
        guard command["type"] as? String == "computer.press",
              command["modifiers"] == nil || (command["modifiers"] as? [Any])?.isEmpty == true,
              command["character"] == nil, command["keys"] == nil,
              (command["count"] as? Int ?? 1) == 1,
              let key = command["key"] as? String else { return nil }
        switch key.lowercased() {
        case "f1": return .clock
        case "f2": return .spotify
        case "f3": return .maps
        default: return nil
        }
    }
}
