import AVFoundation

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Wraps one native session. All calls run on the same serial queue,
/// and the session stays warm between utterances.
final class Speech {
    private var session: OpaquePointer?
    private var model = ""
    var isLoaded: Bool { session != nil }
    deinit { unload() }

    func unload() {
        if let session { transcribe_session_free(session) }
        session = nil
        model = ""
    }

    func check(_ code: transcribe_status) throws {
        guard code == TRANSCRIBE_OK else {
            throw Failure(String(cString: transcribe_status_string(Int32(code.rawValue))))
        }
    }

    func load(_ name: String) throws {
        if isLoaded, model == name { return }
        unload()
        guard let url = Model.catalog.first(where: { $0.file == name })?.location else {
            throw Failure("Bitte ein Modell installieren")
        }
        try check(transcribe_init_backends_default())
        var loading = transcribe_model_load_params()
        transcribe_model_load_params_init(&loading)
        var params = transcribe_session_params()
        transcribe_session_params_init(&params)
        try check(transcribe_open(url.path, &loading, &params, &session))
        model = name
    }

    /// `vocabulary` biases models that support custom terms. Others ignore it.
    func decode(_ url: URL, model: String, language: String, clean: Bool, vocabulary: [String] = []) throws -> String {
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw Failure("Keine Aufnahme")
        }
        try file.read(into: buffer)
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 4000 else { throw Failure("Zu kurz aufgenommen") }
        let samples = UnsafeBufferPointer(start: data, count: Int(buffer.frameLength))
        guard samples.contains(where: { abs($0) > 0.003 }) else { throw Failure("Kein Mikrofonsignal") }
        try load(model)
        var params = transcribe_run_params()
        transcribe_run_params_init(&params)
        if clean { params.transcript_style = TRANSCRIBE_TRANSCRIPT_STYLE_CLEAN }
        let terms = vocabulary.prefix(40).map { UnsafePointer(strdup($0)) }
        defer { terms.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        try terms.withUnsafeBufferPointer { list in
            if !terms.isEmpty { (params.vocabulary, params.n_vocabulary) = (list.baseAddress, Int32(list.count)) }
            try language.withCString {
                params.language = language.isEmpty ? nil : $0
                try check(transcribe_run(session, data, Int32(buffer.frameLength), &params))
            }
        }
        let text = String(cString: transcribe_full_text(session)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure("Keine Sprache erkannt") }
        return text
    }
}
