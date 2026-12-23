import SwiftUI
import AVFoundation

let prefs = UserDefaults.standard
func pref<T>(_ key: String, _ fallback: T) -> T { prefs.object(forKey: key) as? T ?? fallback }

struct Entry: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    let text: String
}

enum Tab: String, CaseIterable {
    case dictate = "Diktieren", models = "Modelle", history = "Verlauf"
    var symbol: String {
        switch self {
        case .dictate: "waveform"
        case .models: "square.stack.3d.up"
        case .history: "clock.arrow.circlepath"
        }
    }
}

final class Talky: NSObject, NSApplicationDelegate, ObservableObject {
    // Settings
    @Published var model = pref("model", Model.primary) { didSet { prefs.set(model, forKey: "model") } }
    @Published var language = pref("language", "") { didSet { prefs.set(language, forKey: "language") } }
    @Published var clean = pref("clean", true) { didSet { prefs.set(clean, forKey: "clean") } }
    @Published var remember = pref("remember", true) { didSet { prefs.set(remember, forKey: "remember") } }
    @Published var overlay = pref("overlay", true) { didSet { prefs.set(overlay, forKey: "overlay") } }
    @Published var timeout = pref("timeout", 300) {
        didSet { prefs.set(timeout, forKey: "timeout"); scheduleUnload() }
    }
    @Published var history = (try? JSONDecoder().decode([Entry].self, from: prefs.data(forKey: "history") ?? Data())) ?? [] {
        didSet { prefs.set(try? JSONEncoder().encode(history), forKey: "history") }
    }

    // State
    @Published var recording = false { didSet { update() } }
    @Published var busy = false { didSet { update() } }
    @Published var locked = false
    @Published var loaded = false
    @Published var mic = false
    @Published var canPaste = false
    @Published var choices = Model.installed
    @Published var tab = Tab.dictate
    @Published var copied: UUID?
    @Published var message = ""
    let meter = Meter()
    let downloads = Downloads()
    let speech = Speech()
    let queue = DispatchQueue(label: "talky.speech", qos: .userInitiated)
    var ended = Date()

    // Fn handling, see Keys.swift
    var held = false
    var pressed = Date()
    var tap: DispatchWorkItem?
    var fn: Timer?

    var status: NSStatusItem?
    var window: NSWindow?
    var panel: NSPanel?
    var recorder: AVAudioRecorder?
    var timer: Timer?
    var dismissal: DispatchWorkItem?
    var idle: DispatchWorkItem?
    lazy var toggleItem = item("Aufnahme starten", #selector(toggle), "mic")
    lazy var permissionItem = item("Automatisches Einfügen aktivieren …", #selector(openPreferences), "text.cursor")

    // MARK: Menu bar

    func applicationDidFinishLaunching(_ notification: Notification) {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.autosaveName = "Talky"
        status.isVisible = true
        status.button?.image = Self.mark
        let menu = NSMenu()
        let entries: [NSMenuItem] = [
            .sectionHeader(title: "Talky"), toggleItem, permissionItem, .separator(),
            item("Letztes Diktat kopieren", #selector(copyLast), "doc.on.doc"),
            item("Verlauf", #selector(openHistory), "clock.arrow.circlepath"),
            item("Einstellungen …", #selector(openPreferences), "gearshape", key: ","),
            .separator(),
            item("Talky beenden", #selector(quit), "power", key: "q"),
        ]
        entries.forEach(menu.addItem)
        status.menu = menu
        self.status = status

        fn = Keys.watch(fn: { [weak self] in self?.press($0) }, escape: { [weak self] in self?.cancel() })
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in self.cancel() }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            if self.window?.isVisible == true { self.refresh() }
        }
        refresh()
        update()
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

    func item(_ title: String, _ action: Selector, _ symbol: String, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    /// Mirrors the recording state in the menu. The menu bar icon itself never changes.
    func update() {
        toggleItem.title = recording ? "Aufnahme beenden" : busy ? "Transkribiere …" : "Aufnahme starten"
        toggleItem.action = busy ? nil : #selector(toggle)
        toggleItem.image = NSImage(systemSymbolName: recording ? "stop.circle" : "mic", accessibilityDescription: nil)
        status?.button?.toolTip = recording ? "Talky nimmt auf" : "Talky"
        if status?.isVisible == false { status?.isVisible = true }
    }

    func refresh() {
        // Assign only on change so an open settings window is not redrawn every poll.
        let (allowed, posting) = (AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, CGPreflightPostEventAccess())
        if allowed != mic { mic = allowed }
        if posting != canPaste { canPaste = posting }
        permissionItem.isHidden = posting
    }

    @objc func openHistory() { tab = .history; settings() }
    @objc func openPreferences() { tab = .dictate; settings() }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func copyLast() {
        if let entry = history.first { copy(entry.text) }
        flash(history.isEmpty ? "Verlauf leer" : HUD.copied)
    }
    /// Menu and button recordings are hands-free: they run until stopped.
    @objc func toggle() {
        if recording { stop() } else { start(); locked = recording }
    }

    @discardableResult func copy(_ text: String) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Recording

    func start() {
        guard !busy, recorder == nil else { return }
        guard mic else { settings(); return }
        guard Model.installed.contains(model) else { tab = .models; settings(); return }
        idle?.cancel()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("talky-\(UUID()).wav")
        do {
            let audio = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000.0,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            ])
            audio.isMeteringEnabled = true
            guard audio.record() else { throw Failure("Mikrofon nicht verfügbar") }
            recorder = audio
            recording = true
            meter.levels = Meter.idle
            show("")
            timer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { _ in
                audio.updateMeters()
                let level = max(3, min(23, CGFloat(audio.averagePower(forChannel: 0) + 55) * 0.55))
                self.meter.levels = Array(self.meter.levels.dropFirst()) + [level]
                if !audio.isRecording || audio.currentTime >= 300 { self.stop() }
            }
            // Warm the model while the user is still speaking.
            let name = model
            queue.async {
                try? self.speech.load(name)
                let ready = self.speech.isLoaded
                DispatchQueue.main.async { self.loaded = ready }
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            flash(error.localizedDescription)
            scheduleUnload()
        }
    }

    func stop() {
        guard let audio = recorder else { return }
        let duration = audio.currentTime
        audio.stop()
        reset()
        guard duration > 0.25 else { audio.deleteRecording(); scheduleUnload(); return }
        busy = true
        // Hands-free recordings may outlive an app switch, so paste where the user is now.
        let target = NSWorkspace.shared.frontmostApplication
        let (url, name, language, clean) = (audio.url, model, language, clean && Model.canClean(model))
        queue.async {
            defer { try? FileManager.default.removeItem(at: url) }
            let result = Result { try self.speech.decode(url, model: name, language: language, clean: clean) }
            RunLoop.main.perform {
                self.busy = false
                self.ended = Date()
                self.scheduleUnload()
                switch result {
                case .success(let text):
                    self.deliver(text, to: target)
                    if self.remember { self.history = Array(([Entry(text: text)] + self.history).prefix(30)) }
                case .failure(let error):
                    self.status?.button?.toolTip = error.localizedDescription
                }
            }
        }
    }

    func cancel() {
        guard let recorder else { return }
        recorder.stop()
        recorder.deleteRecording()
        reset()
        scheduleUnload()
    }

    private func reset() {
        timer?.invalidate()
        tap?.cancel()
        (timer, tap, recorder) = (nil, nil, nil)
        (held, locked, recording) = (false, false, false)
        hide()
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
}
