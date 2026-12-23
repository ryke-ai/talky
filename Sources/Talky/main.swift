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

/// Checks formatting, styles and snippets, with cases that must stay untouched.
func checkFormat() {
    func polished(_ text: String) -> String { Format.lists(Format.corrections(text)) }
    for (spoken, written) in [
        ("Wir treffen uns am Dienstag, nein, Mittwoch.", "Wir treffen uns am Mittwoch."),
        ("Wir treffen uns am Dienstag, nein, am Mittwoch um fünf.", "Wir treffen uns am Mittwoch um fünf."),
        ("Let's meet at 5 pm, no, 6 pm.", "Let's meet at 6 pm."),
        ("Send it to Anna, I mean Maria.", "Send it to Maria."),
        ("Das war ein Fehler. Streich das. Wir machen weiter.", "Wir machen weiter."),
        ("First sentence. Scratch that.", ""),
        ("Ich brauche drei Dinge: erstens Milch, zweitens Brot und drittens Butter.", "Ich brauche drei Dinge:\n1. Milch\n2. Brot\n3. Butter"),
        ("First, buy milk. Second, call mom. Third, sleep.", "1. Buy milk\n2. Call mom\n3. Sleep"),
        ("Punkt eins, Angebot schreiben. Punkt zwei, Rechnung senden.", "1. Angebot schreiben\n2. Rechnung senden"),
    ] { precondition(polished(spoken) == written, spoken) }
    for literal in [
        "Nein, das stimmt nicht.", "Ich meine, das passt.", "Er sagte, nein, das geht nicht.", "Kommst du mit? Nein, ich bleibe hier.",
        "Das ist, ich meine, wirklich gut.", "The first time I waited a second.", "Erstens kommt es anders.",
        "Zweitens ist das egal, erstens auch.", "Am 3. Mai 2026 um 14:30 Uhr bei Dr. Wodlei.", "let x = first(of: second)",
    ] { precondition(polished(literal) == literal, literal) }

    precondition(Style.formal.apply("das passt") == "Das passt." && Style.casual.apply("Das passt.") == "Das passt")
    precondition(Style.lower.apply("Das Passt.") == "das passt" && Style.plain.apply("Warte...") == "Warte..." && Style.casual.apply("Warte...") == "Warte...")

    let snippets = [
        Snippet(trigger: "meine Signatur", text: "Viele Grüße\nFelix"), Snippet(trigger: "Signatur", text: "meine Signatur."),
        Snippet(trigger: "Adresse", text: "Hauptstraße 1"), Snippet(trigger: "  ", text: "leer"),
    ]
    for (spoken, written) in [
        ("Meine Signatur.", "Viele Grüße\nFelix"), ("Hier kommt meine Signatur, danke.", "Hier kommt Viele Grüße\nFelix, danke."),
        ("Signatur.", "meine Signatur."), ("Bitte die Signatur. Danke", "Bitte die meine Signatur. Danke"),
        ("Signaturen sind toll", "Signaturen sind toll"), ("Die Adresse, bitte.", "Die Hauptstraße 1, bitte."), ("Nichts davon.", "Nichts davon."),
    ] { precondition(Format.expand(spoken, with: snippets) == written, spoken) }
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
    checkFormat()
    precondition(Editor.tidy("Here is the text:\n\n**Hallo** Welt") == "Hallo Welt")
    precondition(!Editor.plausible("Kürzer machen", command: "Kürzer machen.", text: "baue ein modell ein"))
    precondition(!Editor.plausible("I'm sorry, but I don't have the tools.", command: "Korrigiere das", text: "Wie ist das Wetter?"))
    precondition(Editor.plausible("Wie ist das Wetter?", command: "Korrigiere das", text: "Wie ist der Wetter?"))
    try Speech().check(transcribe_init_backends_default())
    print("Catalog, Fn state, dictionary, formatting and native backend OK")
} else if arguments.count == 4, arguments[1] == "--self-test" {
    _ = NSApplication.shared
    checkKeys()
    let test = Talky()
    let item = Model.catalog.first { $0.file == Model.primary }!
    guard let file = item.location else { throw Failure("Install Cohere Transcribe 2 first") }
    try item.verify(file)
    for file in arguments.suffix(2) {
        print(try test.speech.decode(Speech.samples(of: URL(fileURLWithPath: file)), model: Model.primary, language: "", clean: true, vocabulary: ["Talky", "Cloudlei"]))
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
} else if arguments.count == 4, arguments[1] == "--edit-test" {
    // Applies the command spoken in a sound file to a text, with the dictation and editing models.
    let start = Date()
    let command = try Speech().decode(Speech.samples(of: URL(fileURLWithPath: arguments[2])), model: pref("model", Model.primary))
    print("[\(command)]")
    print((try? Editor.rewrite(arguments[3], command: command)) ?? "–")
    print(String(format: "%.1f s", -start.timeIntervalSinceNow))
} else if arguments.contains("--check-access") {
    // Run through `open` so macOS attributes the check to Talky itself.
    print("paste \(CGPreflightPostEventAccess()), read \(AXIsProcessTrusted()), audible \(Media.audible()), editor \(Model.editor?.name ?? "none")")
    // Two seconds from the chosen microphone, to prove that capture works.
    let recorder = try Recorder(device: pref("input", ""), gain: pref("gain", 0.0))
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 2))
    var done = false
    recorder.stop { samples in
        print("microphones \(Recorder.devices.map(\.localizedName)), captured \(Double(samples.count) / Recorder.rate) s, peak \(samples.map(abs).max() ?? 0)")
        done = true
    }
    while !done { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
} else {
    let app = NSApplication.shared
    let delegate = Talky()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    // A menu bar app shows no main menu, but text fields take their shortcuts from it.
    let edit = NSMenu(title: "Bearbeiten")
    for (title, action, key) in [
        ("Widerrufen", Selector(("undo:")), "z"), ("Wiederholen", Selector(("redo:")), "Z"),
        ("Ausschneiden", #selector(NSText.cut(_:)), "x"), ("Kopieren", #selector(NSText.copy(_:)), "c"),
        ("Einsetzen", #selector(NSText.paste(_:)), "v"), ("Alles auswählen", #selector(NSText.selectAll(_:)), "a"),
        ("Schließen", #selector(NSWindow.performClose(_:)), "w"),
    ] { edit.addItem(withTitle: title, action: action, keyEquivalent: key) }
    let bar = NSMenu()
    let holder = NSMenuItem()
    holder.submenu = edit
    bar.addItem(holder)
    app.mainMenu = bar
    app.run()
}
