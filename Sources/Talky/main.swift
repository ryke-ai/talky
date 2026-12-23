import Cocoa

/// Checks the Fn state machine without a microphone.
func checkKeys() {
    // Virtual key codes 123–126 are left, right, down and up. Fn is 63.
    for arrow in CGKeyCode(123)...CGKeyCode(126) {
        precondition(!Keys.fnDown { $0 == arrow })
    }
    precondition(Keys.fnDown { $0 == 63 })
    precondition(!Keys.fnDown { _ in false })

    let test = Talky()
    test.busy = true
    test.press(true)
    precondition(!test.held)
    test.busy = false

    // A long hold ends on release.
    (test.held, test.recording, test.pressed) = (true, true, .distantPast)
    test.press(false)
    precondition(!test.held && test.tap == nil && !test.locked)

    // A tap waits for a second one, which locks. Releasing then changes nothing.
    (test.held, test.pressed) = (true, Date())
    test.press(false)
    precondition(test.tap != nil && !test.locked)
    test.press(true)
    precondition(test.tap == nil && test.locked && !test.held)
    test.press(false)
    precondition(test.locked && test.recording)
}

/// Checks dictionary correction and learning. Avoids the system spell checker.
func checkLexicon() {
    precondition(Lexicon.distance("Wodley", "Wodlei") == 1 && Lexicon.distance("", "abc") == 3)
    let terms = [Term(word: "Talky", heard: ["Talkie", "Torky"]), Term(word: "Cloudlei", heard: ["Cloud lay"])]
    precondition(Lexicon.correct("Das ist talkie, oder Torky? Cloud Lay und Talkies.", with: terms) == "Das ist Talky, oder Talky? Cloudlei und Talkies.")
    precondition(Lexicon.correct("Kein Treffer hier.", with: []) == "Kein Treffer hier.")

    let old = Lexicon.words("Ich nutze Talkie, jeden Tag bei Cloud lay.")
    let edited = Lexicon.changes(from: old, to: Lexicon.words("Ich nutze Talky, jeden Tag bei Cloudlei. Und noch mehr Text"))
    precondition(edited.pairs.map(\.heard) == ["Talkie", "Cloud lay"] && edited.pairs.map(\.word) == ["Talky", "Cloudlei"])
    precondition(edited.kept == 5)
    precondition(Lexicon.changes(from: old, to: old + ["weiter", "getippt"]).pairs.isEmpty)
    precondition(Lexicon.changes(from: old, to: []).kept == 0)

    let added = [Term]().adding(" Talky ", heard: "Talkie", learned: true).adding("Talky", heard: "talkie").adding("Talkie", heard: "Talky")
    precondition(added.count == 2 && added[1].heard == ["Talkie"] && added[0].heard.isEmpty)
    precondition(Term(word: "Talky", heard: ["Talkie"]).key == "Talkie→Talky")
}

let arguments = CommandLine.arguments
if arguments.contains("--smoke-test") {
    precondition(Model.catalog.contains { $0.file == Model.primary })
    precondition(Set(Model.catalog.map(\.file)).count == Model.catalog.count)
    for item in Model.catalog {
        precondition(item.file == item.url.lastPathComponent && item.file.hasSuffix(".gguf"))
        precondition(item.url.scheme == "https" && item.url.host == "huggingface.co")
        precondition(item.size > 0 && item.digest.count == 64 && item.digest.allSatisfy(\.isHexDigit))
    }
    checkKeys()
    checkLexicon()
    try Speech().check(transcribe_init_backends_default())
    print("Catalog, Fn state, dictionary and native backend OK")
} else if arguments.count == 4, arguments[1] == "--self-test" {
    _ = NSApplication.shared
    checkKeys()
    let test = Talky()
    let item = Model.catalog.first { $0.file == Model.primary }!
    guard let file = item.location else { throw Failure("Install Cohere Transcribe 2 first") }
    try item.verify(file)
    for file in arguments.suffix(2) {
        print(try test.speech.decode(URL(fileURLWithPath: file), model: Model.primary, language: "", clean: true, vocabulary: ["Talky", "Cloudlei"]))
        test.loaded = true
        test.ended = Date(timeIntervalSinceNow: 0.15 - Double(test.timeout))
        test.scheduleUnload()
        let deadline = Date(timeIntervalSinceNow: 6)
        while test.loaded && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        precondition(!test.loaded && !test.speech.isLoaded)
        print("Timer released model")
    }
    try test.speech.load(Model.primary)
    test.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    precondition(!test.speech.isLoaded)
    print("Shutdown released model")
} else if arguments.contains("--check-access") {
    // Run through `open` so macOS attributes the check to Talky itself.
    print("paste \(CGPreflightPostEventAccess()), read \(AXIsProcessTrusted()), audible \(Media.audible())")
} else {
    let app = NSApplication.shared
    let delegate = Talky()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    app.run()
}
