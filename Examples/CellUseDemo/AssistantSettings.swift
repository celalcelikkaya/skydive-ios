import CellUse
import Foundation
import Security
import SwiftUI

/// Who runs the session. Add a case here to offer another service.
enum AssistantProvider: String, CaseIterable, Identifiable {
    case claude, chatGPT
    static let key = "assistant.provider"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .claude: "Claude"
        case .chatGPT: "ChatGPT"
        }
    }
    var sharingNotice: String {
        switch self {
        case .claude: "Sharing screen with Claude when it works on a request"
        case .chatGPT: "Sharing screen and microphone with OpenAI"
        }
    }
    var sessionNotice: String {
        switch self {
        case .claude: "Claude sees your screen while it works on a request. Your voice is turned into text by iOS."
        case .chatGPT: "ChatGPT can hear you and see your screen during a session."
        }
    }
}

struct AssistantKeyVault {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Glide") + ".claude",
         kSecAttrAccount as String: "key"]
    }
    func read() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    func write(_ key: String) throws {
        let values: [String: Any] = [kSecValueData as String: Data(key.utf8),
                                     kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw GlideError("Unlock your iPhone to save the key.") }
    }
    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw GlideError("Couldn’t remove the key.") }
    }
}

struct AssistantSetup {
    let brain: (any AssistantBrain)?
    let language: String
    let speaks: Bool

    static let languageKey = "assistant.language"
    static let nameKey = "assistant.name"
    static let speakKey = "assistant.speak"

    static func current() -> AssistantSetup {
        let defaults = UserDefaults.standard
        let language = defaults.string(forKey: languageKey) ?? "en-US"
        let profile = ClaudeBrain.Profile(
            name: String((defaults.string(forKey: nameKey) ?? "").prefix(40)),
            languageHint: Locale(identifier: "en").localizedString(forIdentifier: language) ?? "")
        let brain = AssistantKeyVault().read().map { ClaudeBrain(key: $0, profile: profile, transport: send) }
        return AssistantSetup(brain: brain, language: language, speaks: defaults.object(forKey: speakKey) as? Bool ?? true)
    }

    private static let http: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 45
        return URLSession(configuration: configuration)
    }()

    @Sendable static func send(_ body: Data, _ headers: [String: String]) async throws -> (Int, Data) {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.httpBody = body
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await http.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
}

struct AssistantSettingsView: View {
    let sessionActive: Bool
    @AppStorage(AssistantProvider.key) private var provider = AssistantProvider.claude
    @AppStorage(AssistantSetup.languageKey) private var language = "en-US"
    @AppStorage(AssistantSetup.nameKey) private var name = ""
    @AppStorage(AssistantSetup.speakKey) private var speaks = true
    @State private var hasKey = AssistantKeyVault().read() != nil
    @State private var entry = ""
    @State private var problem = ""
    @State private var confirmRemoval = false

    var body: some View {
        Form {
            Section {
                Picker("Assistant", selection: $provider) {
                    ForEach(AssistantProvider.allCases) { Text($0.title).tag($0) }
                }
            } footer: { Text(provider.sessionNotice) }
            if provider == .claude {
                Section {
                    if hasKey {
                        Label("Key saved", systemImage: "checkmark.circle.fill")
                        Button("Remove key", role: .destructive) { confirmRemoval = true }
                    } else {
                        SecureField("Claude API key", text: $entry)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Save key") { save() }.disabled(trimmed.isEmpty)
                        Link("Get a key", destination: URL(string: "https://platform.claude.com/settings/keys")!)
                    }
                    if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                } header: { Text("Claude API key") } footer: {
                    Text("Stored in this iPhone’s Keychain. Claude API usage is billed to your account. Without a key you can still open apps, scroll, type and tap words you name, for free.")
                }
                Section("Conversation") {
                    Picker("I speak", selection: $language) {
                        Text("English").tag("en-US")
                        Text("Turkish").tag("tr-TR")
                    }
                    TextField("What should it call you?", text: $name)
                    Toggle("Speak replies", isOn: $speaks)
                }
                if !AssistantRunner.steps.isEmpty {
                    Section {
                        ForEach(AssistantRunner.steps.reversed()) { step in
                            LabeledContent(step.name, value: String(format: "%.2f s", Double(step.milliseconds) / 1000))
                        }
                    } header: { Text("Latest steps") } footer: { Text("Kept until you close the app.") }
                }
            }
        }
        .disabled(sessionActive)
        .navigationTitle("Assistant")
        .confirmationDialog("Remove the Claude key from this iPhone?", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button("Remove key", role: .destructive) {
                do { try AssistantKeyVault().clear(); hasKey = false } catch { problem = error.localizedDescription }
            }
        }
    }

    private var trimmed: String { entry.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func save() {
        do {
            try AssistantKeyVault().write(trimmed)
            entry = ""; problem = ""; hasKey = true
        } catch { problem = error.localizedDescription }
    }
}
