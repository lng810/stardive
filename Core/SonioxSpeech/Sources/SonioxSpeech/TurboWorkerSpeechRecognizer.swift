import Foundation
import StardiveProtocol

/// Speech recognizer backed by an OpenAI-compatible `/audio/transcriptions` endpoint.
public actor TurboWorkerSpeechRecognizer: SpeechRecognizing {
    public static let defaultEndpoint = URL(string: "https://spokenly-gemini-search.nglucas810.workers.dev/turbo/v1/audio/transcriptions")!
    public static let defaultModel = "whisper-large-v3-turbo"

    enum Failure: LocalizedError {
        case cannotStart, overrun, rejected(Int), invalidReply

        var errorDescription: String? {
            switch self {
            case .cannotStart: "Start a new speech session with 16 kHz audio."
            case .overrun: "Transcription fell behind. Start a new session."
            case .rejected(401), .rejected(403): "Whisper Worker denied access. Check your key in Settings."
            case .rejected(let code): "Whisper Worker transcription failed (HTTP \(code))."
            case .invalidReply: "Whisper Worker returned an invalid transcription."
            }
        }
    }

    public nonisolated let events: AsyncStream<SpeechEvent>
    private let output: AsyncStream<SpeechEvent>.Continuation
    private nonisolated let input: AsyncStream<Data>.Continuation
    private let audio: AsyncStream<Data>
    private let apiKey: String
    private let endpoint: URL
    private let model: String
    private let session: URLSession
    private var workers: [Task<Void, Never>] = []
    private var started = false
    private var stopped = false

    public init(apiKey: String, endpoint: URL = defaultEndpoint, model: String = defaultModel) {
        self.apiKey = apiKey
        self.endpoint = endpoint
        self.model = model
        self.session = URLSession(configuration: .ephemeral)
        (events, output) = AsyncStream.makeStream()
        (audio, input) = AsyncStream.makeStream(bufferingPolicy: .bufferingOldest(128))
    }

    public func start(sampleRate: Double) async throws {
        guard !started, !stopped, sampleRate == 16_000 else { throw Failure.cannotStart }
        started = true
        workers.append(Task { [weak self, audio] in
            var recording = CommandAudio()
            do {
                for await data in audio {
                    try Task.checkCancellation()
                    for clip in try recording.append(data) {
                        try await self?.transcribe(clip)
                    }
                }
            } catch {
                await self?.fail(error)
            }
        })
    }

    public nonisolated func append(pcm16 audio: Data) {
        guard !audio.isEmpty else { return }
        if case .dropped = input.yield(audio) {
            input.finish()
            Task { await fail(Failure.overrun) }
        }
    }

    public func stop() {
        guard !stopped else { return }
        stopped = true
        input.finish()
        workers.forEach { $0.cancel() }
        workers = []
        output.finish()
    }

    private func fail(_ error: Error) {
        guard !stopped else { return }
        output.yield(.failed(error.localizedDescription))
        stop()
    }

    private func transcribe(_ wav: Data) async throws {
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        func appendText(_ s: String) { body.append(Data(s.utf8)) }

        appendText("--\(boundary)\r\n")
        appendText("Content-Disposition: form-data; name=\"model\"\r\n\r\n")
        appendText("\(model)\r\n")

        appendText("--\(boundary)\r\n")
        appendText("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\n")
        appendText("Content-Type: audio/wav\r\n\r\n")
        body.append(wav)
        appendText("\r\n--\(boundary)--\r\n")

        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidReply }
        guard (200..<300).contains(http.statusCode) else { throw Failure.rejected(http.statusCode) }
        struct Transcript: Decodable { let text: String }
        guard let result = try? JSONDecoder().decode(Transcript.self, from: data) else { throw Failure.invalidReply }
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stopped, !text.isEmpty { output.yield(.utterance(text)) }
    }
}
