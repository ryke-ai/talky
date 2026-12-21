import AVFoundation

let models = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3/userdata/speech/models")
let primary = "cohere-transcribe-2.0-Q8_0.gguf"
func availableModels() -> [String] {
    catalog.filter { $0.location != nil }.map { $0.file }
}

struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// All calls run on the same serial queue. Keep the session warm between utterances.
final class Speech {
    private var session: OpaquePointer?
    private(set) var loaded = ""
    func unload() {
        if let session { transcribe_session_free(session) }
        session = nil
        loaded = ""
    }
    deinit { unload() }

    func check(_ code: transcribe_status) throws {
        if code != TRANSCRIBE_OK {
            throw Failure(String(cString: transcribe_status_string(Int32(code.rawValue))))
        }
    }

    func load(_ model: String) throws {
        if loaded == model, session != nil { return }
        unload()
        guard let url = catalog.first(where: { $0.file == model })?.location else { throw Failure("Bitte ein Modell installieren") }
        try check(transcribe_init_backends_default())
        var p = transcribe_model_load_params()
        transcribe_model_load_params_init(&p)
        var s = transcribe_session_params()
        transcribe_session_params_init(&s)
        try check(transcribe_open(url.path, &p, &s, &session))
        loaded = model
    }

    func decode(_ url: URL, model: String, language: String, clean: Bool = false) throws -> String {
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { throw Failure("Keine Aufnahme") }
        try file.read(into: buffer)
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 4000 else { throw Failure("Zu kurz aufgenommen") }
        let samples = UnsafeBufferPointer(start: data, count: Int(buffer.frameLength))
        guard samples.contains(where: { abs($0) > 0.003 }) else { throw Failure("Kein Mikrofonsignal") }
        try load(model)
        var p = transcribe_run_params()
        transcribe_run_params_init(&p)
        if clean { p.transcript_style = TRANSCRIBE_TRANSCRIPT_STYLE_CLEAN }
        try language.withCString {
            p.language = language.isEmpty ? nil : $0
            try check(transcribe_run(session, data, Int32(buffer.frameLength), &p))
        }
        let text = String(cString: transcribe_full_text(session)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure("Keine Sprache erkannt") }
        return text
    }
}
