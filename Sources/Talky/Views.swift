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
                if app.locked { Image(systemName: "lock.fill").font(.system(size: 8, weight: .bold)).foregroundStyle(.mint) }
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
    var body: some View {
        Text("fn").font(.system(.body, design: .rounded).weight(.semibold))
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
                case .models: Library(app: app, downloads: app.downloads)
                case .history: History(app: app)
                case .general: General(app: app)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 644, height: 596)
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
        !app.mic ? "Mikrofon erlauben" : app.locked ? "Freihändig – Fn drücken zum Beenden"
            : app.recording ? "Ich höre zu …" : app.busy ? "Transkribiere …" : "Bereit zum Diktieren"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            hero
            Surface {
                Setting("Halten zum Diktieren", "keyboard", .indigo) { Keycap() }
                Divider()
                Setting("Doppelt tippen für freihändig", "lock.fill", .pink) {
                    HStack(spacing: 4) { Keycap(); Keycap() }
                }
                Divider()
                Setting("Mini-Overlay", "waveform", .teal) {
                    Toggle("Mini-Overlay", isOn: $app.overlay).onChange(of: app.overlay) { _, enabled in if !enabled { app.hide() } }
                }
            }
            Surface {
                Setting("Sprache", "globe", .blue) {
                    Picker("Sprache", selection: $app.language) {
                        ForEach(Self.languages, id: \.1) { Text($0.0).tag($0.1) }
                    }.fixedSize()
                }
                Divider()
                Button { app.tab = .models } label: {
                    Setting("Sprachmodell", "cpu", .purple) {
                        Text(Model.catalog.first { $0.file == app.model }?.name ?? "Modell wählen").foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if Model.canClean(app.model) {
                    Divider()
                    Setting("Füllwörter entfernen", "wand.and.stars", .orange) { Toggle("Füllwörter entfernen", isOn: $app.clean) }
                }
            }
            paste
        }.padding(.horizontal, 24)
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
            .buttonStyle(.plain).disabled(app.busy)
            .help(app.recording ? "Aufnahme beenden" : "Aufnahme starten")
            VStack(alignment: .leading, spacing: 5) {
                Text(state).font(.headline)
                Text(app.mic ? app.recording ? "Esc verwirft die Aufnahme." : "Fn halten und sprechen – oder zweimal tippen und frei sprechen." : "Zum Freigeben auf das Mikrofon klicken.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if app.recording { Wave(meter: app.meter) }
        }
        .padding(16)
        .background(LinearGradient(colors: [.indigo.opacity(0.17), .cyan.opacity(0.09)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18))
    }

    var paste: some View {
        HStack(spacing: 10) {
            Image(systemName: app.canPaste ? "checkmark.circle.fill" : "text.cursor")
                .font(.title2).foregroundStyle(app.canPaste ? .green : .indigo)
            VStack(alignment: .leading, spacing: 4) {
                Text("Automatisches Einfügen").font(.headline)
                Text(app.canPaste ? "Der Text landet direkt im aktiven Textfeld." : "macOS muss das Senden von Tasteneingaben erlauben. Talky sendet nur ⌘V.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !app.canPaste {
                Button("Aktivieren") { app.enablePaste() }
                    .buttonStyle(.borderedProminent).controlSize(.regular).tint(.indigo)
            }
        }
        .padding(12).background(.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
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
