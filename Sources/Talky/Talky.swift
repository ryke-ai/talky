import SwiftUI
import AVFoundation
import ServiceManagement
import Carbon.HIToolbox

let prefs = UserDefaults.standard
func pref<T>(_ key: String, _ fallback: T) -> T { prefs.object(forKey: key) as? T ?? fallback }
func stored<T: Decodable>(_ key: String, _ fallback: T) -> T {
    prefs.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } ?? fallback
}
func store<T: Encodable>(_ value: T, _ key: String) { prefs.set(try? JSONEncoder().encode(value), forKey: key) }

struct Entry: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    let text: String
}

struct Stats: Codable {
    var words = 0, count = 0
    var seconds = 0.0
    /// Time saved against typing 40 words a minute.
    var saved: TimeInterval { max(0, Double(words) / 40 * 60 - seconds) }
    mutating func add(_ text: String, _ duration: TimeInterval) {
        words += Lexicon.words(text).count
        count += 1
        seconds += duration
    }
}

enum Tab: String, CaseIterable {
    case dictate = "Diktieren", words = "Wörterbuch", snippets = "Textbausteine", styles = "Stil", models = "Modelle", history = "Verlauf", general = "Allgemein"
    var symbol: String {
        switch self {
        case .dictate: "waveform"
        case .words: "character.book.closed"
        case .snippets: "text.badge.plus"
        case .styles: "textformat"
        case .models: "square.stack.3d.up"
        case .history: "clock.arrow.circlepath"
        case .general: "gearshape"
        }
    }
}

final class Talky: NSObject, NSApplicationDelegate, ObservableObject {
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    // Settings
    @Published var model = pref("model", Model.primary) { didSet { prefs.set(model, forKey: "model") } }
    @Published var language = pref("language", "") { didSet { prefs.set(language, forKey: "language") } }
    @Published var clean = pref("clean", true) { didSet { prefs.set(clean, forKey: "clean") } }
    @Published var remember = pref("remember", true) { didSet { prefs.set(remember, forKey: "remember") } }
    @Published var overlay = pref("overlay", true) { didSet { prefs.set(overlay, forKey: "overlay") } }
    @Published var sounds = pref("sounds", true) { didSet { prefs.set(sounds, forKey: "sounds") } }
    @Published var pause = pref("pause", false) { didSet { prefs.set(pause, forKey: "pause") } }
    @Published var restore = pref("restore", true) { didSet { prefs.set(restore, forKey: "restore") } }
    @Published var learn = pref("learn", true) { didSet { prefs.set(learn, forKey: "learn") } }
    @Published var format = pref("format", false) { didSet { prefs.set(format, forKey: "format") } }
    /// The chosen microphone's identifier and name. Empty follows the system default.
    @Published var input = pref("input", "") { didSet { prefs.set(input, forKey: "input") } }
    /// Microphone sensitivity in decibels. Zero leaves the signal as it is.
    @Published var gain = pref("gain", 0.0) { didSet { prefs.set(gain, forKey: "gain"); recorder?.gain = gain } }
    var inputName = pref("inputName", "") { didSet { prefs.set(inputName, forKey: "inputName") } }
    @Published var style: Style = stored("style", .plain) { didSet { store(style, "style") } }
    @Published var appStyles: [AppStyle] = stored("appStyles", []) { didSet { store(appStyles, "appStyles") } }
    @Published var snippets: [Snippet] = stored("snippets", []) { didSet { store(snippets, "snippets") } }
    @Published var updates = pref("updates", true) { didSet { prefs.set(updates, forKey: "updates") } }
    @Published var timeout = pref("timeout", 300) {
        didSet { prefs.set(timeout, forKey: "timeout"); scheduleUnload() }
    }
    @Published var history: [Entry] = stored("history", []) { didSet { store(history, "history") } }
    @Published var terms: [Term] = stored("terms", []) { didSet { store(terms, "terms") } }
    /// Corrections Talky noticed and the user has not judged yet.
    @Published var suggestions: [Term] = stored("suggestions", []) { didSet { store(suggestions, "suggestions"); update() } }
    var dismissed: [String] = stored("dismissed", []) { didSet { store(dismissed, "dismissed") } }
    @Published var stats: Stats = stored("stats", Stats()) { didSet { store(stats, "stats") } }

    // State
    @Published var recording = false { didSet { update() } }
    @Published var busy = false { didSet { update() } }
    @Published var locked = false
    /// The recording is an instruction for `selection`, not a dictation.
    @Published var editing = false
    @Published var testing = false
    var selection = ""
    @Published var loaded = false
    @Published var mic = false
    @Published var canPaste = false
    @Published var login = false
    @Published var choices = Model.installed
    @Published var tab = Tab.dictate
    @Published var copied: UUID?
    @Published var message = ""
    @Published var release: Release? { didSet { update() } }
    @Published var current = false
    let meter = Meter()
    let downloads = Downloads()
    let speech = Speech()
    let queue = DispatchQueue(label: "talky.speech", qos: .userInitiated)
    var ended = Date()
    var last: String?

    // Fn handling, see Keys.swift
    var held = false
    var pressed = Date()
    var tap: DispatchWorkItem?
    var fn: Timer?

    // Learning from corrections, see Lexicon.swift
    var watch: Watch?
    var watcher: Timer?

    var status: NSStatusItem?
    var window: NSWindow?
    var panel: NSPanel?
    var review: NSWindow?
    var recorder: Recorder?
    var timer: Timer?
    var dismissal: DispatchWorkItem?
    var idle: DispatchWorkItem?
    /// `nil` until this recording has looked for playing media.
    var pausedMedia: Bool?
    lazy var toggleItem = item("Aufnahme starten", #selector(toggle), "mic")
    lazy var permissionItem = item("Automatisches Einfügen aktivieren …", #selector(openPreferences), "text.cursor")
    lazy var releaseItem = item("", #selector(openRelease), "arrow.down.circle")
    lazy var suggestionItem = item("", #selector(openWords), "sparkles")

    // MARK: Menu bar

    func applicationDidFinishLaunching(_ notification: Notification) {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.autosaveName = "Talky"
        status.isVisible = true
        status.button?.image = Self.mark
        status.menu = makeMenu()
        self.status = status

        fn = Keys.watch(fn: { [weak self] in self?.press($0) }, escape: { [weak self] in self?.cancel() })
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in self.cancel() }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            if self.window?.isVisible == true { self.refresh() }
        }
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in self.checkForUpdate() }
        refresh()
        update()
        checkForUpdate()
        if !choices.contains(model) {
            tab = .models
            settings()
        } else if !mic || (!canPaste && !prefs.bool(forKey: "pasteSetupShown")) {
            prefs.set(true, forKey: "pasteSetupShown")
            settings()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        cancel()
        idle?.cancel()
        queue.sync { speech.unload() }
    }

    static let mark: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            for (i, height) in [6.0, 11, 16, 10, 6].enumerated() {
                NSBezierPath(roundedRect: NSRect(x: Double(i) * 3.6 + 0.6, y: 9 - height / 2, width: 2.4, height: height), xRadius: 1.2, yRadius: 1.2).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }()

    /// Actions first. Notices stay hidden until they apply and sit next to the settings.
    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let entries: [NSMenuItem] = [
            toggleItem,
            item("Markierten Text ändern", #selector(edit), "wand.and.stars"),
            .separator(),
            item("Letztes Diktat einfügen", #selector(pasteLast), "text.insert"),
            item("Letztes Diktat kopieren", #selector(copyLast), "doc.on.doc"),
            item("Verlauf", #selector(openHistory), "clock.arrow.circlepath"),
            .separator(),
            permissionItem, suggestionItem, releaseItem,
            item("Einstellungen …", #selector(openPreferences), "gearshape", key: ","),
            .separator(),
            item("Talky beenden", #selector(quit), "power", key: "q"),
        ]
        entries.forEach(menu.addItem)
        return menu
    }

    func item(_ title: String, _ action: Selector, _ symbol: String, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    /// Mirrors the current state in the menu. The menu bar icon itself never changes.
    func update() {
        toggleItem.title = recording ? "Aufnahme beenden" : busy ? "Transkribiere …" : "Aufnahme starten"
        toggleItem.action = busy ? nil : #selector(toggle)
        toggleItem.image = NSImage(systemSymbolName: recording ? "stop.circle" : "mic", accessibilityDescription: nil)
        releaseItem.title = "Talky \(release?.version ?? "") ist verfügbar …"
        releaseItem.isHidden = release == nil
        suggestionItem.title = suggestions.count == 1 ? "Wortvorschlag prüfen …" : "\(suggestions.count) Wortvorschläge prüfen …"
        suggestionItem.isHidden = suggestions.isEmpty
        status?.button?.toolTip = recording ? "Talky nimmt auf" : "Talky"
        if status?.isVisible == false { status?.isVisible = true }
    }

    func refresh() {
        // Assign only on change so an open settings window is not redrawn every poll.
        let allowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let posting = CGPreflightPostEventAccess()
        let starts = SMAppService.mainApp.status == .enabled
        if allowed != mic { mic = allowed }
        if posting != canPaste { canPaste = posting }
        if starts != login { login = starts }
        permissionItem.isHidden = posting
    }

    func setLogin(_ enabled: Bool) {
        if enabled { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        refresh()
    }

    @objc func openWords() { tab = .words; settings() }
    @objc func openHistory() { tab = .history; settings() }
    @objc func openPreferences() { tab = .dictate; settings() }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func copyLast() {
        if let text = last ?? history.first?.text { copy(text); flash(HUD.copied) } else { flash("Verlauf leer") }
    }
    /// Inserts the last dictation again, for when it landed in the wrong place.
    @objc func pasteLast() {
        guard let text = last ?? history.first?.text else { flash("Verlauf leer"); return }
        deliver(text, to: NSWorkspace.shared.frontmostApplication)
    }
    /// Menu and button recordings are hands-free: they run until stopped.
    @objc func toggle() {
        if recording { stop() } else { start(); locked = recording }
    }
    @objc func edit() {
        guard !recording else { return }
        start(editing: true)
        locked = recording
    }

    @discardableResult func copy(_ text: String, transient: Bool = false) -> Bool {
        let board = NSPasteboard.general
        board.clearContents()
        // Asks clipboard managers not to keep text that is about to be replaced again.
        if transient { board.setString("", forType: .init("org.nspasteboard.TransientType")) }
        return board.setString(text, forType: .string)
    }

    /// Feedback for hands-free dictation, where nobody is watching the overlay.
    func cue(_ name: NSSound.Name) {
        guard sounds, let sound = NSSound(named: name) else { return }
        sound.volume = 0.4
        sound.play()
    }

    // MARK: Recording

    func start(editing: Bool = false) {
        if testing { cancel() }
        guard !busy, recorder == nil else { return }
        guard mic else { settings(); return }
        guard Model.installed.contains(model) else { tab = .models; settings(); return }
        // Editing needs a model that follows instructions. Offer the download if it is missing.
        if editing, Model.editor == nil { tab = .models; settings(); return }
        idle?.cancel()
        finishLearning()
        do {
            let audio = try Recorder(device: input, gain: gain)
            audio.lost = { [weak self] in self?.stop() }
            recorder = audio
            self.editing = editing
            recording = true
            if editing { grabSelection() }
            meter.levels = Meter.idle
            show("")
            timer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { _ in
                self.meter.push(audio.level)
                // Wait until this is clearly a dictation and not Fn used with another key.
                if self.pausedMedia == nil, self.held || self.locked, audio.duration > 0.35 {
                    self.pausedMedia = self.pause && self.canPaste && Media.pause()
                }
                if audio.duration >= 300 { self.stop() }
            }
            // Warm the model while the user is still speaking.
            let name = editing ? Model.editor?.file ?? model : model
            queue.async {
                _ = try? self.speech.load(name)
                let ready = self.speech.isLoaded
                DispatchQueue.main.async { self.loaded = ready }
            }
        } catch {
            flash(error.localizedDescription)
            scheduleUnload()
        }
    }

    func stop() {
        guard let audio = recorder else { return }
        let (duration, editing, selection) = (audio.duration, editing, selection)
        if locked { cue("Pop") }
        reset()
        guard duration > 0.25 else { audio.stop(); scheduleUnload(); return }
        // Hands-free recordings may outlive an app switch, so paste where the user is now.
        let target = NSWorkspace.shared.frontmostApplication
        if editing, selection.isEmpty { audio.stop(); flash("Kein Text markiert"); scheduleUnload(); return }
        busy = true
        if editing { show("Schreibe um …") }
        let (name, language, clean, vocabulary) = (model, language, clean && Model.canClean(model), Model.takesWords(model) ? terms.map(\.word) : [])
        audio.stop { samples in
            self.queue.async {
                let result = Result {
                    // An edit is one step: the model hears the instruction and returns the new text.
                    guard editing else { return try self.speech.decode(samples, model: name, language: language, clean: clean, vocabulary: vocabulary) }
                    guard let editor = Model.editor else { throw Failure("Modell zum Bearbeiten fehlt") }
                    return Speech.tidy(try self.speech.decode(samples, model: editor.file, instruction: Speech.edit(selection)))
                }
                RunLoop.main.perform {
                    self.busy = false
                    self.ended = Date()
                    self.scheduleUnload()
                    switch result {
                    case .success(let text) where editing:
                        self.hide()
                        self.review(text, of: selection, in: target)
                    case .success(let heard):
                        let text = self.polish(heard, for: target)
                        guard !text.isEmpty else { return }
                        self.stats.add(text, duration)
                        self.keep(text)
                        self.deliver(text, to: target)
                    case .failure(let error):
                        self.hide()
                        self.status?.button?.toolTip = error.localizedDescription
                    }
                }
            }
        }
    }

    /// Discards the recording.
    func cancel() {
        guard let recorder else { return }
        if locked { cue("Funk") }
        recorder.stop()
        reset()
        scheduleUnload()
    }

    private func reset() {
        timer?.invalidate()
        tap?.cancel()
        if pausedMedia == true { Media.toggle() }
        (timer, tap, recorder, pausedMedia) = (nil, nil, nil, nil)
        (held, locked, editing, testing, recording, selection) = (false, false, false, false, false, "")
        hide()
    }

    /// Shows the input level for a few seconds without transcribing anything.
    func testMicrophone() {
        guard recorder == nil, !busy, mic else { return }
        guard let audio = try? Recorder(device: input, gain: gain) else { flash("Mikrofon nicht verfügbar"); return }
        audio.lost = { [weak self] in self?.cancel() }
        (recorder, testing, meter.levels) = (audio, true, Meter.idle)
        timer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { _ in self.meter.push(audio.level) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if self.recorder === audio { self.cancel() } }
    }

    // MARK: Text

    /// Everything between the model's words and the text that gets pasted.
    func polish(_ heard: String, for app: NSRunningApplication?) -> String {
        let text = format ? Format.lists(Format.corrections(heard)) : heard
        let style = appStyles.first { $0.id == app?.bundleIdentifier }?.style ?? style
        // Snippets come last and are inserted exactly as written.
        return Format.expand(style.apply(Lexicon.correct(text, with: terms)), with: snippets)
    }

    func keep(_ text: String) {
        last = text
        if remember { history = Array(([Entry(text: text)] + history).prefix(30)) }
    }

    // MARK: Editing by voice

    /// Reads the selection for an edit. Apps that do not report it are asked with ⌘C.
    private func grabSelection() {
        selection = Lexicon.selection() ?? ""
        guard selection.isEmpty, canPaste, let target = NSWorkspace.shared.frontmostApplication, target != .current else { return }
        let board = NSPasteboard.general
        let saved = board.snapshot()
        board.clearContents()
        let change = board.changeCount
        Keys.command(kVK_ANSI_C, to: target.processIdentifier)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if board.changeCount != change, self.editing { self.selection = board.string(forType: .string) ?? "" }
            board.restore(saved)
        }
    }

    // MARK: Model memory

    func unload() {
        idle?.cancel()
        queue.async {
            self.speech.unload()
            DispatchQueue.main.async { self.loaded = false }
        }
    }

    /// Frees the model once `timeout` seconds have passed since the last transcription.
    func scheduleUnload() {
        idle?.cancel()
        guard !recording, !busy else { return }
        let work = DispatchWorkItem { [weak self] in self?.unload() }
        idle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, Double(timeout) + ended.timeIntervalSinceNow), execute: work)
    }

    // MARK: Updates

    struct Release: Decodable {
        let tag_name: String
        let html_url: URL
        var version: String { String(tag_name.dropFirst()) }
    }

    /// Asks GitHub for the newest release, at most once a day unless forced.
    func checkForUpdate(force: Bool = false) {
        let now = Date().timeIntervalSince1970
        guard force || (updates && now - prefs.double(forKey: "updateChecked") > 86_400) else { return }
        prefs.set(now, forKey: "updateChecked")
        let url = URL(string: "https://api.github.com/repos/ryke-ai/talky/releases/latest")!
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data, let latest = try? JSONDecoder().decode(Release.self, from: data),
                  latest.html_url.scheme == "https", latest.html_url.host == "github.com" else { return }
            DispatchQueue.main.async {
                let newer = latest.version.compare(Self.version, options: .numeric) == .orderedDescending
                self.release = newer ? latest : nil
                self.current = !newer
            }
        }.resume()
    }

    @objc func openRelease() {
        if let release { NSWorkspace.shared.open(release.html_url) }
    }
}
