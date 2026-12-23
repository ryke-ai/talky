import SwiftUI
import AVFoundation

// MARK: Windows

extension Talky {
    @objc func settings() {
        refresh()
        choices = Model.installed
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: Preferences(app: self)))
            window.title = "Talky"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.isReleasedWhenClosed = false
            window.isMovableByWindowBackground = true
            window.animationBehavior = .none
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Shows the overlay at the bottom of the screen under the pointer.
    func show(_ title: String) {
        dismissal?.cancel()
        message = title
        guard overlay else { hide(); return }
        if panel == nil {
            let panel = NSPanel(contentRect: NSRect(origin: .zero, size: HUD.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            let view = NSHostingView(rootView: HUD(app: self))
            view.sizingOptions = []
            view.frame = NSRect(origin: .zero, size: HUD.size)
            panel.contentView = view
            self.panel = panel
        }
        guard let panel, !panel.isVisible else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - HUD.size.width / 2, y: frame.minY + 12))
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        dismissal?.cancel()
        panel?.orderOut(nil)
    }

    func flash(_ text: String) {
        guard !recording, !busy else { return }
        show(text)
        let work = DispatchWorkItem { self.hide() }
        dismissal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (text == HUD.copied ? 0.8 : 2), execute: work)
    }

    /// Asks before an edit replaces the selection. Return accepts, Escape cancels.
    func review(_ text: String, of original: String, as instruction: String, in target: NSRunningApplication?) {
        review?.close()
        let view = Review(text: text, original: original, instruction: instruction) { [weak self] accepted in
            self?.review?.close()
            self?.review = nil
            guard accepted, let self, let target else { return }
            keep(text)
            target.activate()
            deliver(text, to: target)
        }
        let window = NSPanel(contentViewController: NSHostingController(rootView: view))
        window.styleMask = [.titled, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.center()
        review = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func requestMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.refresh() } }
        } else {
            openPrivacy("Microphone")
        }
    }
}

// MARK: Overlay

final class Meter: ObservableObject {
    static let idle = Array(repeating: CGFloat(3), count: 13)
    @Published var levels = idle
    /// Adds a loudness in decibels as the newest bar.
    func push(_ decibels: Float) {
        levels = Array(levels.dropFirst()) + [max(3, min(23, CGFloat(decibels + 55) * 0.55))]
    }
}

struct Wave: View {
    @ObservedObject var meter: Meter
    var body: some View {
        HStack(spacing: 2) {
            ForEach(meter.levels.indices, id: \.self) { i in
                Capsule().frame(width: 2, height: max(2, meter.levels[i] * 0.62))
            }
        }
        .foregroundStyle(LinearGradient(colors: [.mint, .white, .cyan], startPoint: .leading, endPoint: .trailing))
        .animation(.easeOut(duration: 0.09), value: meter.levels)
    }
}

struct HUD: View {
    static let size = CGSize(width: 240, height: 42)
    static let copied = "Kopiert"
    @ObservedObject var app: Talky
    var body: some View {
        let compact = app.recording || app.message == Self.copied
        HStack(spacing: 5) {
            if app.recording {
                if app.editing || app.locked {
                    Image(systemName: app.editing ? "wand.and.stars" : "lock.fill").font(.system(size: 8, weight: .bold)).foregroundStyle(.mint)
                }
                Wave(meter: app.meter)
            } else if compact {
                Label("⌘V", systemImage: "checkmark").font(.system(size: 11, weight: .semibold))
            } else {
                Text(app.message).font(.caption).lineLimit(1).padding(.horizontal, 10)
            }
        }
        .foregroundStyle(.white)
        .frame(width: compact ? 76 : nil, height: 24)
        .background(.black.opacity(0.88), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.15), lineWidth: 0.6))
        .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
        .frame(width: Self.size.width, height: Self.size.height)
        .animation(.snappy(duration: 0.2), value: app.locked)
    }
}

// MARK: Building blocks

struct Surface<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0, content: content)
            .padding(.horizontal, 14)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(.primary.opacity(0.08), lineWidth: 0.7))
    }
}

struct Setting<Content: View>: View {
    let name, symbol: String
    let tint: Color
    @ViewBuilder let content: () -> Content
    init(_ name: String, _ symbol: String, _ tint: Color, @ViewBuilder content: @escaping () -> Content) {
        (self.name, self.symbol, self.tint, self.content) = (name, symbol, tint, content)
    }
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white).frame(width: 24, height: 24)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7))
            Text(name).fontWeight(.medium)
            Spacer()
            content().labelsHidden()
        }.frame(minHeight: 46)
    }
}

struct Keycap: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key).font(.system(.body, design: .rounded).weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: Settings

struct Preferences: View {
    @ObservedObject var app: Talky
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36)
                    Text("Talky").font(.system(size: 20, weight: .bold, design: .rounded))
                }.padding(.bottom, 22).padding(.leading, 4)
                ForEach(Tab.allCases, id: \.self, content: link)
                Spacer()
                Label("Auf diesem Mac", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary).padding(10)
            }
            .padding(.horizontal, 12).padding(.top, 48).padding(.bottom, 12)
            .frame(width: 176).background(.ultraThinMaterial)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(app.tab.rawValue).font(.system(size: 24, weight: .bold))
                    .padding(.horizontal, 24).padding(.top, 34).padding(.bottom, 18)
                switch app.tab {
                case .dictate: Dictation(app: app)
                case .words: Words(app: app)
                case .snippets: Snippets(app: app)
                case .styles: Styles(app: app)
                case .models: Library(app: app, downloads: app.downloads)
                case .history: History(app: app)
                case .general: General(app: app)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 644, height: 644)
        .toggleStyle(.switch).controlSize(.small)
    }

    func link(_ tab: Tab) -> some View {
        let active = app.tab == tab
        return Button { app.tab = tab } label: {
            HStack(spacing: 10) {
                Image(systemName: tab.symbol).frame(width: 18).foregroundStyle(active ? .primary : .secondary)
                Text(tab.rawValue).fontWeight(active ? .semibold : .regular)
                Spacer()
            }
            .padding(.horizontal, 12).frame(height: 34)
            .background(.primary.opacity(active ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct Dictation: View {
    @ObservedObject var app: Talky
    static let languages = [("Automatisch", ""), ("Deutsch", "de"), ("Englisch", "en"), ("Französisch", "fr"), ("Spanisch", "es"), ("Italienisch", "it")]
    var state: String {
        !app.mic ? "Mikrofon erlauben" : app.testing ? "Mikrofontest – sag etwas" : app.editing ? "Was soll ich ändern?"
            : app.locked ? "Freihändig – Fn drücken zum Beenden" : app.recording ? "Ich höre zu …" : app.busy ? "Einen Moment …" : "Bereit zum Diktieren"
    }
    var hint: String {
        !app.mic ? "Zum Freigeben auf das Mikrofon klicken." : app.recording ? "Esc verwirft die Aufnahme."
            : "Fn halten und sprechen – oder zweimal tippen und frei sprechen."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                if !app.canPaste { paste }
                Surface {
                    Setting("Halten zum Diktieren", "keyboard", .indigo) { Keycap("fn") }
                    Divider()
                    Setting("Doppelt tippen für freihändig", "lock.fill", .pink) {
                        HStack(spacing: 4) { Keycap("fn"); Keycap("fn") }
                    }
                    Divider()
                    Setting("Markierten Text per Sprache ändern", "wand.and.stars", .purple) {
                        if let problem = Rewrite.problem {
                            Text(problem).font(.caption).foregroundStyle(.secondary)
                        } else {
                            HStack(spacing: 4) { Keycap("⌃"); Keycap("fn") }
                        }
                    }
                }
                Surface {
                    Setting("Mikrofon", "mic.fill", .red) {
                        Button("Testen") { app.testMicrophone() }.disabled(app.recording || app.busy || app.testing || !app.mic)
                        Picker("Mikrofon", selection: $app.input) {
                            Text("Systemstandard").tag("")
                            ForEach(devices, id: \.0) { Text($0.1).tag($0.0) }
                        }
                        .fixedSize()
                        .onChange(of: app.input) { _, id in app.inputName = devices.first { $0.0 == id }?.1 ?? "" }
                    }
                    Divider()
                    Setting("Empfindlichkeit", "dial.medium.fill", .pink) {
                        Text(app.gain == 0 ? "Normal" : String(format: "%+.0f dB", app.gain)).foregroundStyle(.secondary).monospacedDigit()
                        Slider(value: $app.gain, in: -12...24, step: 3).frame(width: 190)
                    }
                    Divider()
                    Setting("Sprache", "globe", .blue) {
                        Picker("Sprache", selection: $app.language) {
                            ForEach(Self.languages, id: \.1) { Text($0.0).tag($0.1) }
                        }.fixedSize()
                    }
                    Divider()
                    Button { app.tab = .models } label: {
                        Setting("Sprachmodell", "cpu", .teal) {
                            Text(Model.catalog.first { $0.file == app.model }?.name ?? "Modell wählen").foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if Model.canClean(app.model) {
                        Divider()
                        Setting("Füllwörter entfernen", "wand.and.rays", .orange) { Toggle("Füllwörter entfernen", isOn: $app.clean) }
                    }
                }
            }.padding(.horizontal, 24).padding(.bottom, 20)
        }
    }

    /// Connected microphones, plus the chosen one while it is unplugged.
    var devices: [(String, String)] {
        let connected = Recorder.devices.map { ($0.uniqueID, $0.localizedName) }
        let missing = app.input.isEmpty || connected.contains { $0.0 == app.input }
        return connected + (missing ? [] : [(app.input, "\(app.inputName) – nicht verbunden")])
    }

    var hero: some View {
        HStack(spacing: 14) {
            Button {
                if app.mic { app.toggle() } else { app.requestMicrophone() }
            } label: {
                Image(systemName: app.busy ? "ellipsis" : app.recording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 21, weight: .medium)).foregroundStyle(.white)
                    .frame(width: 48, height: 48).background(Color.indigo.gradient, in: Circle())
                    .shadow(color: .indigo.opacity(0.25), radius: 6, y: 3)
            }
            .buttonStyle(.plain).disabled(app.busy || app.testing)
            .help(app.recording ? "Aufnahme beenden" : "Aufnahme starten")
            VStack(alignment: .leading, spacing: 5) {
                Text(state).font(.headline)
                Text(hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if app.recording || app.testing { Wave(meter: app.meter) }
        }
        .padding(16)
        .background(LinearGradient(colors: [.indigo.opacity(0.17), .cyan.opacity(0.09)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18))
    }

    var paste: some View {
        HStack(spacing: 10) {
            Image(systemName: "text.cursor").font(.title2).foregroundStyle(.indigo)
            VStack(alignment: .leading, spacing: 4) {
                Text("Automatisches Einfügen").font(.headline)
                Text("macOS muss das Senden von Tasteneingaben erlauben. Bis dahin liegt jedes Diktat in der Zwischenablage.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Aktivieren") { app.enablePaste() }
                .buttonStyle(.borderedProminent).controlSize(.regular).tint(.indigo)
        }
        .padding(12).background(.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct Snippets: View {
    @ObservedObject var app: Talky
    @State private var trigger = ""
    @State private var text = ""
    @State private var edited: UUID?
    var ready: Bool { !Format.keys(trigger).isEmpty && !text.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sag den Auslöser, und Talky schreibt den Text dazu – etwa „meine Signatur“ für deine Grußformel.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                TextField("Auslöser, zum Beispiel: meine Signatur", text: $trigger).textFieldStyle(.roundedBorder)
                TextEditor(text: $text).font(.body).frame(height: 72).scrollContentBackground(.hidden).padding(6)
                    .background(.background, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.primary.opacity(0.15), lineWidth: 0.7))
                HStack {
                    Spacer()
                    if edited != nil { Button("Abbrechen", action: clear) }
                    Button(edited == nil ? "Hinzufügen" : "Sichern", action: save).buttonStyle(.borderedProminent).tint(.indigo).disabled(!ready)
                }
            }.controlSize(.regular)
            if app.snippets.isEmpty {
                ContentUnavailableView("Noch keine Textbausteine", systemImage: "text.badge.plus", description: Text("Für Grußformeln, Adressen und alles, was du oft diktierst."))
            } else {
                ScrollView {
                    Surface {
                        ForEach(app.snippets) { snippet in
                            if snippet.id != app.snippets.first?.id { Divider() }
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(snippet.trigger).fontWeight(.medium)
                                    Text(snippet.text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                                Spacer()
                                Button { (trigger, text, edited) = (snippet.trigger, snippet.text, snippet.id) } label: { Image(systemName: "pencil") }.help("Bearbeiten")
                                Button { app.snippets.removeAll { $0.id == snippet.id } } label: { Image(systemName: "trash") }.help("Löschen")
                            }.buttonStyle(.borderless).padding(.vertical, 9)
                        }
                    }.padding(.bottom, 20)
                }
            }
        }.padding(.horizontal, 24)
    }

    func save() {
        let snippet = Snippet(id: edited ?? UUID(), trigger: trigger.trimmingCharacters(in: .whitespacesAndNewlines), text: text)
        if let index = app.snippets.firstIndex(where: { $0.id == snippet.id }) { app.snippets[index] = snippet } else { app.snippets.insert(snippet, at: 0) }
        clear()
    }

    func clear() { (trigger, text, edited) = ("", "", nil) }
}

struct Styles: View {
    @ObservedObject var app: Talky
    /// Open apps that have no style of their own yet.
    var candidates: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0 != .current && $0.bundleIdentifier != nil }
            .filter { running in !app.appStyles.contains { $0.id == running.bundleIdentifier } }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Surface {
                    Setting("Standardstil", "textformat", .indigo) { picker($app.style) }
                    Divider()
                    Setting("Listen und Korrekturen erkennen", "list.number", .teal) { Toggle("Listen und Korrekturen", isOn: $app.format) }
                }
                Text("\(app.style.name): \(app.style.hint)\nListen und Korrekturen: „Erstens …, zweitens …“ wird zur nummerierten Liste, „Dienstag, nein, Mittwoch“ zu „Mittwoch“, und „streich das“ löscht den letzten Satz.")
                    .font(.caption).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text("Eigener Stil je App").font(.headline)
                    Spacer()
                    Menu("App hinzufügen") {
                        ForEach(candidates, id: \.processIdentifier) { running in
                            Button(running.localizedName ?? running.bundleIdentifier!) {
                                app.appStyles.append(AppStyle(id: running.bundleIdentifier!, name: running.localizedName ?? running.bundleIdentifier!, style: .casual))
                            }
                        }
                    }.fixedSize().disabled(candidates.isEmpty)
                }.padding(.top, 4)
                if app.appStyles.isEmpty {
                    Text("Zum Beispiel locker im Chat und förmlich in Mail. Öffne die App und füge sie hier hinzu.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Surface {
                        ForEach($app.appStyles) { $entry in
                            if entry.id != app.appStyles.first?.id { Divider() }
                            HStack(spacing: 10) {
                                icon(entry.id)
                                Text(entry.name).fontWeight(.medium)
                                Spacer()
                                picker($entry.style)
                                Button { app.appStyles.removeAll { $0.id == entry.id } } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless).help("Entfernen")
                            }.frame(minHeight: 46)
                        }
                    }
                }
            }.padding(.horizontal, 24).padding(.bottom, 20)
        }
    }

    func picker(_ style: Binding<Style>) -> some View {
        Picker("Stil", selection: style) {
            ForEach(Style.allCases) { Text($0.name).tag($0) }
        }.labelsHidden().fixedSize()
    }

    @ViewBuilder func icon(_ bundle: String) -> some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 24, height: 24)
        } else {
            Image(systemName: "app.dashed").font(.title3).frame(width: 24, height: 24).foregroundStyle(.secondary)
        }
    }
}

/// Shows an edit before anything is replaced.
struct Review: View {
    let text, original, instruction: String
    let done: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(instruction, systemImage: "wand.and.stars").font(.headline).lineLimit(2)
            ScrollView {
                Text(text).textSelection(.enabled).lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .frame(height: 170)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.primary.opacity(0.08), lineWidth: 0.7))
            Text("Vorher: " + original).font(.caption).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Abbrechen") { done(false) }.keyboardShortcut(.cancelAction)
                Button("Ersetzen") { done(true) }.keyboardShortcut(.defaultAction)
            }.controlSize(.large)
        }
        .padding(20).padding(.top, 8).frame(width: 460)
    }
}

struct Library: View {
    @ObservedObject var app: Talky
    @ObservedObject var downloads: Downloads
    var occupied: Bool { app.busy || app.recording }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Surface {
                    Setting("Automatisch entladen", "timer", .indigo) {
                        Picker("Entladezeit", selection: $app.timeout) {
                            Text("Sofort").tag(0)
                            Text("Nach 30 Sekunden").tag(30)
                            ForEach([1, 2, 5, 10, 15, 30, 60], id: \.self) { Text("Nach \($0) Min.").tag($0 * 60) }
                        }
                    }
                    Divider()
                    Setting(app.loaded ? "Im Speicher" : "Entladen", "memorychip", .teal) {
                        Button("Jetzt entladen") { app.unload() }.disabled(!app.loaded || occupied)
                    }
                }
                if !app.choices.contains(app.model) {
                    Text("Lade ein Modell und wähle es zum Diktieren aus. Für den Einstieg empfehlen wir Cohere Transcribe 2 Nano.").foregroundStyle(.secondary)
                }
                Text("Verfügbare Modelle").font(.headline).padding(.top, 4)
                Surface {
                    ForEach(Model.catalog) { item in
                        if item.id != Model.catalog.first?.id { Divider() }
                        row(item)
                    }
                    if !downloads.error.isEmpty { Text(downloads.error).foregroundStyle(.red) }
                }
                Text("Downloads von Hugging Face · handy-computer").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 24).padding(.bottom, 20)
        }
    }

    func row(_ item: Model) -> some View {
        HStack {
            Image(systemName: item.file.hasPrefix("cohere") ? "waveform.circle.fill" : "waveform").font(.title2).foregroundStyle(.indigo)
            VStack(alignment: .leading) {
                Text(item.name).fontWeight(.medium)
                Text(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)).foregroundStyle(.secondary).font(.caption)
            }
            Spacer()
            if item.file == app.model, app.choices.contains(item.file) {
                Label("Aktiv", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else if app.choices.contains(item.file) {
                Button("Auswählen") { app.model = item.file; app.unload() }.disabled(occupied)
            } else if downloads.active == item.file {
                ProgressView().controlSize(.small)
                Button("Abbrechen") { downloads.cancel() }
            } else {
                Button("Laden") {
                    downloads.fetch(item) {
                        app.choices = Model.installed
                        if !app.choices.contains(app.model), app.choices.contains(item.file) { app.model = item.file }
                    }
                }.disabled(downloads.active != nil)
            }
        }.frame(minHeight: 52)
    }
}

struct Words: View {
    @ObservedObject var app: Talky
    @State private var word = ""
    @State private var heard = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Surface {
                Setting("Wörter aus Korrekturen vorschlagen", "sparkles", .purple) { Toggle("Wörter vorschlagen", isOn: $app.learn) }
            }
            Text(app.canPaste
                ? "Korrigierst du ein Wort direkt nach dem Diktat, schlägt Talky die Schreibweise hier vor. Dafür liest Talky kurz das Textfeld, in das es eingefügt hat. Nichts verlässt deinen Mac."
                : "Vorschläge brauchen das automatische Einfügen. Wörter kannst du trotzdem selbst eintragen.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Wort oder Name", text: $word)
                TextField("Statt (optional)", text: $heard)
                Button("Hinzufügen", action: add).disabled(word.trimmingCharacters(in: .whitespaces).isEmpty)
            }.textFieldStyle(.roundedBorder).controlSize(.regular).onSubmit(add)
            if app.terms.isEmpty && app.suggestions.isEmpty {
                ContentUnavailableView("Noch keine Wörter", systemImage: "character.book.closed", description: Text("Namen und Fachbegriffe, die Talky richtig schreiben soll."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !app.suggestions.isEmpty {
                            Text("Vorschläge").font(.headline)
                            list(app.suggestions, row: suggestion)
                            if !app.terms.isEmpty { Text("Meine Wörter").font(.headline).padding(.top, 4) }
                        }
                        if !app.terms.isEmpty { list(app.terms, row: row) }
                    }.padding(.bottom, 20)
                }
            }
        }.padding(.horizontal, 24)
    }

    func list(_ terms: [Term], row: @escaping (Term) -> some View) -> some View {
        Surface {
            ForEach(terms) { term in
                if term.id != terms.first?.id { Divider() }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(term.word).fontWeight(.medium)
                        if !term.heard.isEmpty {
                            Text("statt " + term.heard.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    row(term)
                }.frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder func row(_ term: Term) -> some View {
        if term.learned { Label("Gelernt", systemImage: "sparkles").font(.caption).foregroundStyle(.purple) }
        Button { app.terms.removeAll { $0.id == term.id } } label: { Image(systemName: "trash") }
            .buttonStyle(.borderless).help("Löschen")
    }

    @ViewBuilder func suggestion(_ term: Term) -> some View {
        Button("Übernehmen") { app.resolve(term, accept: true) }.buttonStyle(.borderedProminent).tint(.indigo)
        Button { app.resolve(term, accept: false) } label: { Image(systemName: "xmark") }
            .buttonStyle(.borderless).help("Verwerfen")
    }

    func add() {
        app.terms = app.terms.adding(word, heard: heard)
        (word, heard) = ("", "")
    }
}

struct General: View {
    @ObservedObject var app: Talky

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Surface {
                Setting("Beim Anmelden starten", "power", .green) {
                    Toggle("Beim Anmelden starten", isOn: Binding(get: { app.login }, set: app.setLogin))
                }
                Divider()
                Setting("Töne beim freihändigen Diktieren", "speaker.wave.2.fill", .pink) { Toggle("Töne", isOn: $app.sounds) }
                Divider()
                Setting("Mini-Overlay beim Aufnehmen", "waveform", .teal) {
                    Toggle("Mini-Overlay", isOn: $app.overlay).onChange(of: app.overlay) { _, enabled in if !enabled { app.hide() } }
                }
            }
            Surface {
                Setting("Zwischenablage wiederherstellen", "doc.on.clipboard", .blue) { Toggle("Zwischenablage wiederherstellen", isOn: $app.restore) }
                Divider()
                Setting("Medien beim Diktieren pausieren", "playpause.fill", .orange) { Toggle("Medien pausieren", isOn: $app.pause) }
            }
            Text("Nach dem Einfügen liegt wieder in der Zwischenablage, was vorher dort war. Das Diktat bleibt im Verlauf. Beides braucht das automatische Einfügen.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Surface {
                Setting("Täglich nach Updates suchen", "arrow.triangle.2.circlepath", .indigo) { Toggle("Updates", isOn: $app.updates) }
                Divider()
                Setting(app.release.map { "Talky \($0.version) ist verfügbar" } ?? "Talky \(Talky.version)", "shippingbox.fill", .teal) {
                    if app.release != nil {
                        Button("Herunterladen") { app.openRelease() }.buttonStyle(.borderedProminent).tint(.indigo)
                    } else {
                        if app.current { Text("Aktuell").foregroundStyle(.secondary) }
                        Button("Jetzt prüfen") { app.checkForUpdate(force: true) }
                    }
                }
            }
        }.padding(.horizontal, 24)
    }
}

struct History: View {
    @ObservedObject var app: Talky

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                stat("\(app.stats.words)", "Wörter diktiert")
                stat("\(app.stats.count)", "Diktate")
                stat(Duration.seconds(app.stats.saved).formatted(.units(allowed: [.hours, .minutes], width: .narrow)), "gespart")
            }
            Surface {
                Setting("Letzte 30 Diktate speichern", "clock", .teal) { Toggle("Verlauf speichern", isOn: $app.remember) }
            }
            if app.history.isEmpty {
                ContentUnavailableView("Noch keine Diktate", systemImage: "text.quote", description: Text(app.remember ? "Hier kannst du deine Texte erneut kopieren." : "Der Verlauf ist ausgeschaltet."))
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) { ForEach(app.history, content: row) }
                }
                Button("Verlauf löschen …", action: clear).padding(.bottom, 16)
            }
        }.padding(.horizontal, 24)
    }

    func row(_ item: Entry) -> some View {
        Surface {
            HStack {
                Text(item.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    app.copy(item.text)
                    app.copied = item.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if app.copied == item.id { app.copied = nil } }
                } label: { Image(systemName: app.copied == item.id ? "checkmark" : "doc.on.doc") }.help("Kopieren")
                Button { app.history.removeAll { $0.id == item.id } } label: { Image(systemName: "trash") }.help("Löschen")
            }.buttonStyle(.borderless).padding(.vertical, 10)
            Text(item.text).lineSpacing(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 14)
        }
    }

    func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 10)
        .background(.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .help("Gespart gegenüber Tippen mit 40 Wörtern pro Minute.")
    }

    func clear() {
        guard let window = app.window else { return }
        let alert = NSAlert()
        alert.messageText = "Alle Diktate löschen?"
        alert.addButton(withTitle: "Löschen").hasDestructiveAction = true
        alert.addButton(withTitle: "Abbrechen")
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { app.history = [] } }
    }
}
