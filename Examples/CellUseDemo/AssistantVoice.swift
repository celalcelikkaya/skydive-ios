import AVFoundation
import Speech

/// Crosses from the audio thread. Everything here is guarded by the lock.
private final class SpeechFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var received = 0
    private var heard = false
    private var muted = false

    var stats: (buffers: Int, signal: Bool) { lock.withLock { (received, heard) } }
    func use(_ next: SFSpeechAudioBufferRecognitionRequest?) { lock.withLock { request = next } }
    func mute(_ value: Bool) { lock.withLock { muted = value } }

    func append(_ buffer: AVReadOnlyAudioPCMBuffer) {
        guard buffer.frameLength > 0 else { return }
        var signal = false
        if case .float(let channel) = buffer.channelData(0) {
            signal = channel.withUnsafeBufferPointer { samples in samples.contains { abs($0) > 0.0001 } }
        }
        let copy = AVAudioPCMBuffer(copying: buffer)
        lock.withLock {
            received += 1
            if signal { heard = true }
            if !muted { request?.append(copy) }
        }
    }
}

private final class SpeechEnd: NSObject, AVSpeechSynthesizerDelegate {
    let ended: @Sendable () -> Void
    init(_ ended: @escaping @Sendable () -> Void) { self.ended = ended }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { ended() }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { ended() }
}

/// Listens and talks with the speech features built into iOS. Recognition stays
/// on the iPhone whenever the language supports it.
@MainActor final class AssistantVoice {
    var onUtterance: ((String) -> Void)?
    private let recognizer: SFSpeechRecognizer
    private let speaks: Bool
    private let language: String
    private let feed = SpeechFeed()
    private let synthesizer = AVSpeechSynthesizer()
    private var speechEnd: SpeechEnd?
    private var engine: AVAudioEngine?
    private var task: SFSpeechRecognitionTask?
    private var turn = UUID()
    private var current = ""
    private var endpoint: Task<Void, Never>?
    private var restart: Task<Void, Never>?
    private var unmute: Task<Void, Never>?
    private(set) var speaking = false
    /// Silence that ends a request.
    private let silence = 0.7

    var stats: (buffers: Int, signal: Bool) { feed.stats }

    init(language: String, speaks: Bool) throws {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)) else {
            throw GlideError("Speech recognition isn’t available for this language.")
        }
        self.recognizer = recognizer
        self.language = language
        self.speaks = speaks
        let end = SpeechEnd { [weak self] in Task { @MainActor in self?.finishedSpeaking() } }
        speechEnd = end
        synthesizer.delegate = end
    }

    nonisolated static func authorize() async -> Bool {
        await withCheckedContinuation { reply in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in reply.resume(returning: status == .authorized) }
        }
    }

    func start() throws {
        stop()
        guard recognizer.isAvailable else { throw GlideError("Speech recognition isn’t available right now.") }
        let engine = AVAudioEngine()
        try Self.tap(engine.inputNode, feed)
        engine.prepare()
        try engine.start()
        self.engine = engine
        listen()
    }

    // Formed outside the main actor. The audio thread would trap on a closure
    // that inherited main actor isolation.
    private nonisolated static func tap(_ input: AVAudioInputNode, _ feed: SpeechFeed) throws {
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw GlideError("No microphone is available.") }
        try input.installAudioTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in feed.append(buffer) }
    }

    func stop() {
        endpoint?.cancel(); restart?.cancel(); unmute?.cancel()
        turn = UUID()
        feed.use(nil)
        feed.mute(false)
        task?.cancel(); task = nil
        current = ""
        speaking = false
        synthesizer.stopSpeaking(at: .immediate)
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    private func listen() {
        guard engine != nil else { return }
        let id = UUID()
        turn = id
        current = ""
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        feed.use(request)
        task = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            let failed = error != nil
            Task { @MainActor in self?.received(text, final: final, failed: failed, id: id) }
        }
    }

    private func received(_ text: String?, final: Bool, failed: Bool, id: UUID) {
        guard turn == id else { return }
        if let text, !text.isEmpty, text != current {
            current = text
            endpoint?.cancel()
            endpoint = Task { [weak self, silence] in
                do { try await Task.sleep(for: .seconds(silence)) } catch { return }
                self?.finishUtterance()
            }
        }
        // A long silence ends recognition with an error. Start again quietly.
        if final || failed { finishUtterance(after: failed ? 0.3 : 0) }
    }

    private func finishUtterance(after delay: Double = 0) {
        endpoint?.cancel()
        let text = current.trimmingCharacters(in: .whitespacesAndNewlines)
        turn = UUID()
        feed.use(nil)
        task?.cancel(); task = nil
        current = ""
        restart?.cancel()
        if delay > 0 {
            restart = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                self?.listen()
            }
        } else { listen() }
        if !text.isEmpty { onUtterance?(text) }
    }

    /// Without headphones the microphone would hear the reply, so pause it.
    private var hearsItself: Bool {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return outputs.isEmpty || !outputs.allSatisfy { [.headphones, .bluetoothHFP, .bluetoothLE].contains($0.portType) }
    }

    func say(_ text: String) {
        guard speaks, engine != nil else { return }
        synthesizer.stopSpeaking(at: .immediate)
        unmute?.cancel()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        if hearsItself { feed.mute(true) }
        speaking = true
        synthesizer.speak(utterance)
    }

    func hush() {
        guard speaking else { return }
        synthesizer.stopSpeaking(at: .immediate)
    }

    private func finishedSpeaking() {
        guard !synthesizer.isSpeaking else { return }
        speaking = false
        unmute?.cancel()
        unmute = Task { [weak self] in
            // Let the end of the reply leave the room first.
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            self?.feed.mute(false)
        }
    }
}
