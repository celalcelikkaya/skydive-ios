import Foundation

/// Simple requests that need no model. Anything ambiguous returns nil and goes
/// to the assistant instead of being guessed at here.
public enum LocalCommands {
    public enum Match: Equatable, Sendable {
        case command(AssistantCommand)
        /// Tap the one piece of on-screen text that matches.
        case tapLabel(String)
        case stop
        case endSession
    }

    public static func normalize(_ raw: String) -> String {
        var text = raw.lowercased().replacingOccurrences(of: "’", with: "'")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var trimmed = true
        while trimmed {
            trimmed = false
            for prefix in ["hey claude, ", "hey claude ", "claude, ", "claude ", "ok ", "okay ", "hey ", "please ", "can you ", "could you "]
            where text.hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count)); trimmed = true
            }
            for suffix in [" please", " for me", " now"] where text.hasSuffix(suffix) {
                text = String(text.dropLast(suffix.count)); trimmed = true
            }
            text = text.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ",")))
        }
        return text
    }

    public static func parse(_ raw: String) -> Match? {
        let text = normalize(raw)
        switch text {
        case "stop", "cancel", "never mind", "nevermind", "stop it", "stop that", "dur", "iptal": return .stop
        case "end session", "stop session", "stop listening", "goodbye": return .endSession
        case "go home", "home", "home screen", "go to home screen", "go to the home screen", "press home",
             "ana ekran", "ana ekrana dön": return .command(.home)
        case "scroll down", "scroll", "aşağı kaydır": return .command(.scroll(.down, .large))
        case "scroll up", "yukarı kaydır": return .command(.scroll(.up, .large))
        case "scroll down a little", "scroll down a bit": return .command(.scroll(.down, .medium))
        case "scroll up a little", "scroll up a bit": return .command(.scroll(.up, .medium))
        case "swipe left", "next page": return .command(.scroll(.right, .large))
        case "swipe right", "previous page": return .command(.scroll(.left, .large))
        case "press return", "press enter": return .command(.pressReturn)
        default: break
        }
        // Keep the user's capital letters and punctuation in dictated text.
        let original = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if original.lowercased().hasPrefix("type ") {
            let body = String(original.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            return body.isEmpty || compound(body.lowercased()) ? nil : .command(.type(body))
        }
        guard !compound(text) else { return nil }
        for prefix in ["open up ", "open the ", "open ", "launch ", "start "] where text.hasPrefix(prefix) {
            var name = String(text.dropFirst(prefix.count))
            if name.hasSuffix(" app") { name = String(name.dropLast(4)) }
            // Longer phrases describe something inside an app, not the app itself.
            let words = name.split(separator: " ")
            let vague: Set<Substring> = ["a", "an", "my", "this", "that", "it", "first", "last", "second", "new"]
            guard (1...3).contains(words.count), !words.contains(where: vague.contains) else { return nil }
            return .command(.openApp(name))
        }
        for prefix in ["tap on ", "click on ", "tap ", "click ", "press "] where text.hasPrefix(prefix) {
            let label = String(text.dropFirst(prefix.count))
            let words = label.split(separator: " ")
            let vague: Set<Substring> = ["the", "a", "this", "that", "it", "first", "last", "second", "button", "icon"]
            guard (1...4).contains(words.count), !words.contains(where: vague.contains) else { return nil }
            return .tapLabel(label)
        }
        return nil
    }

    private static func compound(_ text: String) -> Bool {
        text.contains(",") || text.contains(". ") ||
            [" and ", " then ", " to ", " with ", " in ", " on "].contains { text.contains($0) }
    }

    /// Only an unmistakable yes approves something. Everything else declines.
    public static func approves(_ raw: String) -> Bool {
        let text = normalize(raw)
        let yes: Set<String> = ["yes", "yeah", "yep", "yes do it", "do it", "go ahead", "yes go ahead", "confirm",
                                "send it", "yes send it", "sure", "evet", "onayla", "gönder", "tamam"]
        return yes.contains(text.replacingOccurrences(of: ",", with: ""))
    }
}
