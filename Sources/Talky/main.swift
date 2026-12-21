import SwiftUI
import AVFoundation

let prefs = UserDefaults.standard
struct Entry: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    let text: String
}

final class Talky: NSObject, NSApplicationDelegate, ObservableObject {
    var status: NSStatusItem!
    var window: NSWindow?
    var panel: NSPanel?
    let keys = Keys()
    let downloads = Downloads()
    @Published var loaded = false
    @Published var timeout = (prefs.object(forKey:"timeout") as? Int) ?? 300 {
        didSet { prefs.set(timeout,forKey:"timeout"); scheduleUnload() }
    }
    var ended = Date()
    let toggleItem = NSMenuItem(title:"Aufnahme starten",action:#selector(toggle),keyEquivalent:"")
    @objc func toggle() {
        if recording { held = false; stop() } else { start() }
    }
    var target: NSRunningApplication?
    @Published var canPaste = false
    let permissionItem = NSMenuItem(title:"Automatisches Einfügen aktivieren …",action:#selector(openPreferences),keyEquivalent:"")
    var held = false
    var recorder: AVAudioRecorder?
    var timer: Timer?
    var dismissal: DispatchWorkItem?
    var idle: DispatchWorkItem?
    let queue = DispatchQueue(label: "talky.speech", qos: .userInitiated)
    let speech = Speech()
    @Published var mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    @Published var tab = 0
    @Published var copied: UUID?
    @Published var busy = false
    @Published var recording = false
    @Published var message = ""
    let meter = Meter()
    @Published var choices = availableModels()
    @Published var history = (try? JSONDecoder().decode([Entry].self, from: prefs.data(forKey:"history") ?? Data())) ?? [] {
        didSet { prefs.set(try? JSONEncoder().encode(history), forKey:"history") }
    }
    @Published var model = (prefs.object(forKey: "model") as? String) ?? primary {
        didSet { prefs.set(model, forKey: "model") }
    }
    @Published var language = (prefs.object(forKey: "language") as? String) ?? "" {
        didSet { prefs.set(language, forKey: "language") }
    }
    @Published var clean = (prefs.object(forKey: "clean") as? Bool) ?? true {
        didSet { prefs.set(clean, forKey: "clean") }
    }
    @Published var remember = (prefs.object(forKey: "remember") as? Bool) ?? true {
        didSet { prefs.set(remember, forKey: "remember") }
    }
    @Published var overlay = (prefs.object(forKey: "overlay") as? Bool) ?? true {
        didSet { prefs.set(overlay, forKey: "overlay") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.autosaveName = "Talky"
        status.behavior = []
        status.isVisible = true
        icon()
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title:"Talky"))
        toggleItem.target = self
        menu.addItem(toggleItem)
        permissionItem.target = self
        permissionItem.image = NSImage(systemSymbolName:"text.cursor",accessibilityDescription:nil)
        menu.addItem(permissionItem)
        menu.addItem(.separator())
        prefs.removeObject(forKey:"shortcut")
        keys.install(self)
        NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.willSleepNotification,object:nil,queue:.main) { _ in self.cancel() }
        for (label, action, key, symbol) in [("Letztes Diktat kopieren", #selector(last), "", "doc.on.doc"), ("Verlauf", #selector(openHistory), "","clock.arrow.circlepath"), ("Einstellungen …", #selector(openPreferences), ",","gearshape"), ("Talky beenden", #selector(quit), "q","power")] {
            if key == "q" { menu.addItem(.separator()) }
            let item = menu.addItem(withTitle:label,action:action,keyEquivalent:key)
            item.target = self
            item.image = NSImage(systemSymbolName:symbol,accessibilityDescription:nil)
        }
        status.menu = menu
        refresh()
        if !choices.contains(model) { tab = 2; settings() }
        else if !mic || (!canPaste && !prefs.bool(forKey:"pasteSetupShown")) {
            prefs.set(true,forKey:"pasteSetupShown")
            settings()
        }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            if self.window?.isVisible == true { self.refresh() }
        }
    }

    func refresh() {
        let allowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if allowed != mic { mic = allowed }
        let posting = CGPreflightPostEventAccess()
        if posting != canPaste { canPaste = posting }
        permissionItem.isHidden = posting
        prefs.set(posting,forKey:"lastPostingCheck")

    }
    func icon() {
        if status.button?.image == nil {
            let mark = NSImage(size:NSSize(width:18,height:18),flipped:false) { _ in
                NSColor.black.setFill()
                for (i,h) in [6,11,16,10,6].enumerated() {
                    NSBezierPath(roundedRect:NSRect(x:CGFloat(i)*3.6+0.6,y:9-CGFloat(h)/2,width:2.4,height:CGFloat(h)),xRadius:1.2,yRadius:1.2).fill()
                }
                return true
            }
            mark.isTemplate = true
            status.button?.image = mark
        }
        toggleItem.title = recording ? "Aufnahme beenden" : busy ? "Transkribiere …" : "Aufnahme starten"
        toggleItem.action = busy ? nil : #selector(toggle)
        toggleItem.image = NSImage(systemSymbolName:recording ? "stop.circle" : "mic", accessibilityDescription:nil)
        if !status.isVisible { status.isVisible = true }
        status.button?.toolTip = recording ? "Talky nimmt auf" : "Talky"
    }
    @objc func openHistory() { tab = 1; settings() }
    @objc func openPreferences() { tab = 0; settings() }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func last() { if let entry = history.first { copy(entry.text); flash("Kopiert") } else { flash("Verlauf leer") } }
    @discardableResult func copy(_ text: String) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType:.string)
    }
    func applicationWillTerminate(_ notification: Notification) {
        cancel()
        idle?.cancel()
        queue.sync { speech.unload() }
    }

    func start() {
        guard !busy, recorder == nil else { return }
        guard mic else { settings(); return }
        guard availableModels().contains(model) else { tab = 2; settings(); return }
        idle?.cancel()
        target = NSWorkspace.shared.frontmostApplication
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("talky-\(UUID()).wav")
        do {
            let audio = try AVAudioRecorder(url:url, settings:[
                AVFormatIDKey:kAudioFormatLinearPCM, AVSampleRateKey:16000.0,
                AVNumberOfChannelsKey:1, AVLinearPCMBitDepthKey:16, AVLinearPCMIsFloatKey:false
            ])
            audio.isMeteringEnabled = true
            guard audio.record() else { throw Failure("Mikrofon nicht verfügbar") }
            recorder = audio
            recording = true
            meter.levels = Array(repeating:3,count:15)
            icon()
            show("")
            timer = Timer.scheduledTimer(withTimeInterval:0.06,repeats:true) { _ in
                audio.updateMeters()
                let next = Array(self.meter.levels.dropFirst())
                self.meter.levels = next + [max(3, min(23, CGFloat(audio.averagePower(forChannel:0)+55)*0.55))]
                if !audio.isRecording || audio.currentTime >= 300 { self.held = false; self.stop() }
            }
            let name = model
            idle?.cancel()
            queue.async {
                try? self.speech.load(name)
                let ready = !self.speech.loaded.isEmpty
                DispatchQueue.main.async { self.loaded = ready }
            }
        } catch { try? FileManager.default.removeItem(at:url); flash(error.localizedDescription); scheduleUnload() }
    }
    func unload() {
        idle?.cancel()
        queue.async {
            self.speech.unload()
            DispatchQueue.main.async { self.loaded = false }
        }
    }
    func scheduleUnload() {
        idle?.cancel()
        guard !recording && !busy else { return }
        let work = DispatchWorkItem { [weak self] in self?.unload() }
        idle = work
        DispatchQueue.main.asyncAfter(deadline:.now()+max(0,Double(timeout)+ended.timeIntervalSinceNow),execute:work)
    }
    func cancel() {
        held = false
        if let recorder {
            recorder.stop()
            recorder.deleteRecording()
            reset()
            scheduleUnload()
            hide()
        }
    }
    func reset() {
        timer?.invalidate()
        timer = nil
        recorder = nil
        recording = false
        icon()
    }
    func stop() {
        guard let audio = recorder else { return }
        let duration = audio.currentTime
        audio.stop()
        reset()
        hide()
        guard duration > 0.25 else { audio.deleteRecording(); scheduleUnload(); return }
        busy = true
        icon()
        let (url, name, lang, tidy) = (audio.url, model, language, clean)
        queue.async {
            defer { try? FileManager.default.removeItem(at:url) }
            let result = Result { try self.speech.decode(url, model:name, language:lang, clean:tidy && name.hasPrefix("cohere-transcribe-2")) }
            RunLoop.main.perform {
                self.busy = false
                self.ended = Date()
                self.scheduleUnload()
                self.icon()
                switch result {
                case .success(let text):
                    self.deliver(text,to:self.target)
                    if self.remember { self.history = Array(([Entry(text:text)] + self.history).prefix(30)) }
                case .failure(let error): self.status.button?.toolTip = error.localizedDescription
                }
            }
        }
    }
}

if CommandLine.arguments.contains("--smoke-test") {
    precondition(catalog.contains { $0.file == primary })
    precondition(Set(catalog.map(\.file)).count == catalog.count)
    for item in catalog {
        precondition(item.file == item.url.lastPathComponent && item.file.hasSuffix(".gguf"))
        precondition(item.url.scheme == "https" && item.url.host == "huggingface.co")
        precondition(item.size > 0 && item.digest.count == 64 && item.digest.allSatisfy(\.isHexDigit))
    }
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
    test.held = true
    test.press(false)
    precondition(!test.held)
    try test.speech.check(transcribe_init_backends_default())
    print("Catalog, Fn state and native backend OK")
} else if CommandLine.arguments.count == 4 && CommandLine.arguments[1] == "--self-test" {
    let test = Talky()
    _ = NSApplication.shared
    test.busy = true
    test.press(true)
    precondition(!test.held)
    test.busy = false
    test.held = true
    test.press(false)
    precondition(!test.held)
    let item = catalog.first { $0.file == primary }!
    guard let file = item.location else { throw Failure("Install Cohere Transcribe 2 first") }
    try item.verify(file)
    for file in CommandLine.arguments.suffix(2) {
        let text = try test.speech.decode(URL(fileURLWithPath:file), model:primary, language:"", clean:true)
        print(text)
        test.loaded = true
        test.ended = Date(timeIntervalSinceNow:0.15-Double(test.timeout))
        test.scheduleUnload()
        let deadline = Date(timeIntervalSinceNow:6)
        while test.loaded && Date() < deadline { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05)) }
        precondition(!test.loaded && test.speech.loaded.isEmpty)
        print("Timer released model")
    }
    try test.speech.load(primary)
    test.applicationWillTerminate(Notification(name:NSApplication.willTerminateNotification))
    precondition(test.speech.loaded.isEmpty)
    print("Shutdown released model")
} else if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--test" {
    do { print(try Speech().decode(URL(fileURLWithPath:CommandLine.arguments[2]),model:primary,language:"",clean:true)) }
    catch { print(error.localizedDescription); exit(1) }
} else {
    let app = NSApplication.shared
    let delegate = Talky()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    app.run()
}
