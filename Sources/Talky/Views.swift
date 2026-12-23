import SwiftUI
import AVFoundation

// MARK: Windows

extension Talky {
    @objc func settings() {
        refresh()
        choices = Model.installed
        if window == nil {
            window = settingsWindow()
            window?.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// AppKit splits the window: unlike SwiftUI it keeps the sidebar at one width and never collapses it.
    func settingsWindow() -> NSWindow {
        let sidebar = NSHostingController(rootView: Sidebar(app: self))
        let detail = NSHostingController(rootView: Detail(app: self))
        detail.sceneBridgingOptions = .title
        let split = NSSplitViewController()
        let column = NSSplitViewItem(sidebarWithViewController: sidebar)
        (column.minimumThickness, column.maximumThickness, column.canCollapse) = (200, 200, false)
        split.addSplitViewItem(column)
        split.addSplitViewItem(NSSplitViewItem(viewController: detail))
        // The content is assigned after creation so the window takes the tab's name as its title.
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.contentViewController = split
        // An empty toolbar gives the window the tall title bar of System Settings.
        window.toolbar = NSToolbar()
        window.contentMinSize = NSSize(width: 720, height: 500)
        window.contentMaxSize = NSSize(width: 720, height: CGFloat.greatestFiniteMagnitude)
        window.setContentSize(NSSize(width: 720, height: 720))
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        return window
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
    func review(_ text: String, of original: String, for command: String, in target: NSRunningApplication?) {
        review?.close()
        let view = Review(text: text, original: original, command: command) { [weak self] accepted in
            self?.review?.close()
            self?.review = nil
            guard accepted, let self, let target else { return }
            keep(text)
            target.activate()
            deliver(text, to: target)
        }
        let content = NSHostingController(rootView: view)
        let window = NSPanel(contentRect: .zero, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.contentViewController = content
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        // Sized before centering, or the hidden title bar pushes the buttons out of the window.
        window.setContentSize(content.view.fittingSize)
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
        .frame(height: 16)
        // Older levels fade out towards the leading edge.
        .mask(LinearGradient(colors: [.black.opacity(0.3), .black], startPoint: .leading, endPoint: .trailing))
        .animation(.easeOut(duration: 0.09), value: meter.levels)
    }
}

struct HUD: View {
    static let size = CGSize(width: 320, height: 42)
    static let copied = "Kopiert"
    @ObservedObject var app: Talky
    var body: some View {
        let compact = app.recording || app.message == Self.copied
        HStack(spacing: 5) {
            if app.recording {
                if app.editing || app.locked {
                    Image(systemName: app.editing ? "wand.and.stars" : "lock.fill").font(.system(size: 8, weight: .bold)).opacity(0.6)
                }
                Wave(meter: app.meter)
            } else if compact {
                Label("⌘V", systemImage: "checkmark").font(.system(size: 11, weight: .semibold))
            } else {
                Text(app.message).font(.system(size: 11, weight: .medium)).lineLimit(1).padding(.horizontal, 12)
            }
        }
        .foregroundStyle(.white)
        .frame(width: compact ? 76 : nil, height: 24)
        .background(.black.opacity(0.86), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
        .frame(width: Self.size.width, height: Self.size.height)
        .animation(.snappy(duration: 0.2), value: app.locked)
    }
}

// MARK: Building blocks

/// Keys as they appear on the keyboard.
struct Keycaps: View {
    let keys: [String]
    init(_ keys: String...) { self.keys = keys }
    var body: some View {
        HStack(spacing: 4) {
            ForEach(keys.indices, id: \.self) { i in
                Text(keys[i]).font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(.primary)
                    .padding(.horizontal, 4).frame(minWidth: 24, minHeight: 22)
                    .background(.background, in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.primary.opacity(0.14), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.14), radius: 0.5, y: 1)
            }
        }
    }
}

/// A quiet symbol button at the end of a row. The title is its tooltip and accessibility label.
struct IconButton: View {
    let title, symbol: String
    let action: () -> Void
    init(_ title: String, _ symbol: String, action: @escaping () -> Void) {
        (self.title, self.symbol, self.action) = (title, symbol, action)
    }
    var body: some View {
        Button(action: action) { Label(title, systemImage: symbol).labelStyle(.iconOnly).frame(width: 18, height: 18) }
            .buttonStyle(.borderless).foregroundStyle(.secondary).help(title)
    }
}

// MARK: Settings

struct Sidebar: View {
    @ObservedObject var app: Talky
    var body: some View {
        List(selection: Binding<Tab?>(get: { app.tab }, set: { if let tab = $0 { app.tab = tab } })) {
            Section { link(.dictate); link(.history) }
            Section("Text") { link(.words); link(.snippets); link(.styles) }
            Section("Talky") { link(.models); link(.general) }
        }
        .safeAreaInset(edge: .bottom) {
            Label("Auf diesem Mac", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 16)
        }
    }

    func link(_ tab: Tab) -> some View {
        // The tag goes last, or the badge hides it and the row cannot be selected.
        Label(tab.rawValue, systemImage: tab.symbol).badge(tab == .words ? app.suggestions.count : 0).tag(tab)
    }
}

/// The settings shown next to the sidebar.
struct Detail: View {
    @ObservedObject var app: Talky
    var body: some View {
        Group {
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
        .formStyle(.grouped)
        .navigationTitle(app.tab.rawValue)
    }
}

struct Dictation: View {
    @ObservedObject var app: Talky
    static let languages = [("Automatisch", ""), ("Deutsch", "de"), ("Englisch", "en"), ("Französisch", "fr"), ("Spanisch", "es"), ("Italienisch", "it")]
    var state: String {
        !app.mic ? "Mikrofon erlauben" : app.testing ? "Mikrofontest – sag etwas" : app.editing ? "Was soll ich ändern?"
            : app.locked ? "Freihändig" : app.recording ? "Ich höre zu …" : app.busy ? "Einen Moment …" : "Bereit zum Diktieren"
    }
    var hint: String {
        !app.mic ? "Zum Freigeben auf das Mikrofon klicken." : app.locked ? "Fn beendet die Aufnahme, Esc verwirft sie."
            : app.recording ? "Esc verwirft die Aufnahme." : app.testing ? "Der Test endet von selbst." : "Halte fn gedrückt und sprich."
    }

    var body: some View {
        Form {
            Section { status }
            if !app.canPaste {
                Section {
                    LabeledContent {
                        Button("Aktivieren") { app.enablePaste() }.buttonStyle(.borderedProminent)
                    } label: {
                        Text("Automatisches Einfügen")
                        Text("macOS muss das Senden von Tasteneingaben erlauben. Bis dahin liegt jedes Diktat in der Zwischenablage.")
                    }
                }
            }
            Section("Tastenkürzel") {
                LabeledContent("Halten zum Diktieren") { Keycaps("fn") }
                LabeledContent("Zweimal tippen für freihändig") { Keycaps("fn", "fn") }
                LabeledContent("Markierten Text per Sprache ändern") {
                    if Model.editor == nil {
                        Button("Modell laden …") { app.tab = .models }
                    } else {
                        Keycaps("⌃", "fn")
                    }
                }
            }
            Section("Mikrofon") {
                Picker(selection: $app.input) {
                    Text("Systemstandard").tag("")
                    ForEach(devices, id: \.0) { Text($0.1).tag($0.0) }
                } label: {
                    Text("Eingabe")
                    // Long device names truncate, so the state gets its own line.
                    if unplugged { Text("Nicht verbunden") }
                }
                .onChange(of: app.input) { _, id in app.inputName = devices.first { $0.0 == id }?.1 ?? "" }
                LabeledContent("Empfindlichkeit") {
                    Slider(value: $app.gain, in: -12...24, step: 3).labelsHidden().frame(width: 180)
                    Text(app.gain == 0 ? "Normal" : String(format: "%+.0f dB", app.gain)).monospacedDigit().frame(width: 52, alignment: .trailing)
                }
                LabeledContent("Mikrofontest") {
                    if app.testing { Wave(meter: app.meter).foregroundStyle(.tint) }
                    Button("Testen") { app.testMicrophone() }.disabled(app.recording || app.busy || app.testing || !app.mic)
                }
            }
            Section("Erkennung") {
                Picker("Sprache", selection: $app.language) {
                    ForEach(Self.languages, id: \.1) { Text($0.0).tag($0.1) }
                }
                Button { app.tab = .models } label: {
                    LabeledContent("Sprachmodell") {
                        Text(Model.catalog.first { $0.file == app.model }?.name ?? "Modell wählen")
                        Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if Model.canClean(app.model) {
                    Toggle("Füllwörter entfernen", isOn: $app.clean)
                }
            }
        }
    }

    var unplugged: Bool { !app.input.isEmpty && !Recorder.devices.contains { $0.uniqueID == app.input } }

    /// Connected microphones, plus the chosen one while it is unplugged.
    var devices: [(String, String)] {
        Recorder.devices.map { ($0.uniqueID, $0.localizedName) } + (unplugged ? [(app.input, "\(app.inputName) – nicht verbunden")] : [])
    }

    var status: some View {
        HStack(spacing: 14) {
            Button {
                if app.mic { app.toggle() } else { app.requestMicrophone() }
            } label: {
                Image(systemName: !app.mic ? "mic.slash.fill" : app.busy ? "ellipsis" : app.recording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 18, weight: .medium)).foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(Color.accentColor.gradient, in: Circle())
            }
            .buttonStyle(.plain).disabled(app.busy || app.testing)
            .help(app.recording ? "Aufnahme beenden" : "Aufnahme starten")
            VStack(alignment: .leading, spacing: 2) {
                Text(state).font(.title3.weight(.semibold))
                Text(hint).foregroundStyle(.secondary)
            }
            Spacer()
            if app.recording { Wave(meter: app.meter).foregroundStyle(.tint) }
        }
        .padding(.vertical, 4)
    }
}

struct Snippets: View {
    @ObservedObject var app: Talky
    @State private var draft: Snippet?

    var body: some View {
        Form {
            Section {
                if app.snippets.isEmpty {
                    ContentUnavailableView("Noch keine Textbausteine", systemImage: "text.badge.plus", description: Text("Für Grußformeln, Adressen und alles, was du oft diktierst."))
                }
                ForEach(app.snippets) { snippet in
                    LabeledContent {
                        IconButton("Bearbeiten", "pencil") { draft = snippet }
                        IconButton("Löschen", "trash") { app.snippets.removeAll { $0.id == snippet.id } }
                    } label: {
                        Text(snippet.trigger).lineLimit(1)
                        Text(snippet.text).lineLimit(2)
                    }
                }
                HStack {
                    Spacer()
                    Button("Baustein hinzufügen …") { draft = Snippet(trigger: "", text: "") }
                }
            } footer: {
                Text("Sag den Auslöser, und Talky schreibt den Text dazu – etwa „meine Signatur“ für deine Grußformel.")
            }
        }
        .sheet(item: $draft) { SnippetEditor(app: app, snippet: $0) }
    }
}

/// Writes a new snippet or changes one.
struct SnippetEditor: View {
    @ObservedObject var app: Talky
    @State var snippet: Snippet
    @Environment(\.dismiss) private var dismiss
    var ready: Bool { !Format.keys(snippet.trigger).isEmpty && !snippet.text.isEmpty }

    var body: some View {
        let exists = app.snippets.contains { $0.id == snippet.id }
        VStack(alignment: .leading, spacing: 8) {
            Text(exists ? "Textbaustein bearbeiten" : "Neuer Textbaustein").font(.headline).padding(.bottom, 8)
            Text("Auslöser").foregroundStyle(.secondary)
            TextField("Auslöser", text: $snippet.trigger, prompt: Text("zum Beispiel: meine Signatur")).labelsHidden().textFieldStyle(.roundedBorder)
            Text("Text").foregroundStyle(.secondary).padding(.top, 6)
            TextEditor(text: $snippet.text).font(.body).scrollContentBackground(.hidden).padding(.horizontal, 2).padding(.vertical, 6).frame(height: 120)
                .background(.background, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.15), lineWidth: 0.5))
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                // No default shortcut: Return starts a new line in the text.
                Button(exists ? "Sichern" : "Hinzufügen", action: save).buttonStyle(.borderedProminent).disabled(!ready)
            }.padding(.top, 10)
        }
        .padding(20).frame(width: 420)
    }

    func save() {
        var saved = snippet
        saved.trigger = saved.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = app.snippets.firstIndex(where: { $0.id == saved.id }) { app.snippets[index] = saved } else { app.snippets.insert(saved, at: 0) }
        dismiss()
    }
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
        Form {
            Section {
                Picker(selection: $app.style) { styles } label: {
                    Text("Standardstil")
                    Text(app.style.hint)
                }
                Toggle(isOn: $app.format) {
                    Text("Listen und Korrekturen erkennen")
                    Text("„Erstens …, zweitens …“ wird zur nummerierten Liste, „Dienstag, nein, Mittwoch“ zu „Mittwoch“, und „streich das“ löscht den letzten Satz.")
                }
            }
            Section {
                ForEach($app.appStyles) { $entry in
                    LabeledContent {
                        Picker("Stil", selection: $entry.style) { styles }.labelsHidden().fixedSize()
                        IconButton("Entfernen", "trash") { app.appStyles.removeAll { $0.id == entry.id } }
                    } label: {
                        HStack(spacing: 8) {
                            icon(entry.id)
                            Text(entry.name).lineLimit(1)
                        }
                    }
                }
                HStack {
                    Spacer()
                    Menu("App hinzufügen") {
                        ForEach(candidates, id: \.processIdentifier) { running in
                            Button(running.localizedName ?? running.bundleIdentifier!) {
                                app.appStyles.append(AppStyle(id: running.bundleIdentifier!, name: running.localizedName ?? running.bundleIdentifier!, style: .casual))
                            }
                        }
                    }.fixedSize().disabled(candidates.isEmpty)
                }
            } header: {
                Text("Eigener Stil je App")
            } footer: {
                Text("Zum Beispiel locker im Chat und förmlich in Mail. Öffne die App und füge sie hier hinzu.")
            }
        }
    }

    var styles: some View {
        ForEach(Style.allCases) { Text($0.name).tag($0) }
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
    let text, original, command: String
    let done: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Label("Vorschlag", systemImage: "wand.and.stars").font(.headline)
                // What Talky understood, so a misheard command is obvious.
                Text("„\(command)“").font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            ScrollView {
                Text(text).textSelection(.enabled).lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            // As tall as the text, scrolling beyond the limit.
            .frame(maxHeight: 240).fixedSize(horizontal: false, vertical: true)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text("Vorher").fontWeight(.semibold)
                Text(original).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Abbrechen") { done(false) }.keyboardShortcut(.cancelAction)
                Button("Ersetzen") { done(true) }.keyboardShortcut(.defaultAction)
            }.controlSize(.large).padding(.top, 4)
        }
        .padding([.horizontal, .bottom], 20).frame(width: 460)
    }
}

struct Library: View {
    @ObservedObject var app: Talky
    @ObservedObject var downloads: Downloads
    var occupied: Bool { app.busy || app.recording }

    var body: some View {
        Form {
            Section {
                ForEach(Model.catalog.filter { $0.edits != true }, content: row)
                if !downloads.error.isEmpty {
                    Label(downloads.error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            } header: {
                if !app.choices.contains(app.model) {
                    Text("Lade ein Modell und wähle es zum Diktieren aus. Für den Einstieg empfehlen wir Cohere Transcribe 2 Nano.")
                }
            } footer: {
                Text("Downloads von Hugging Face · handy-computer")
            }
            Section {
                ForEach(Model.catalog.filter { $0.edits == true }, content: row)
            } header: {
                Text("Markierten Text ändern")
            } footer: {
                Text("Wird nur für die Änderung geladen und danach sofort entladen.")
            }
            Section("Arbeitsspeicher") {
                Picker("Automatisch entladen", selection: $app.timeout) {
                    Text("Sofort").tag(0)
                    Text("Nach 30 Sekunden").tag(30)
                    ForEach([1, 2, 5, 10, 15, 30, 60], id: \.self) { Text("Nach \($0) Min.").tag($0 * 60) }
                }
                LabeledContent(app.loaded ? "Modell ist geladen" : "Kein Modell geladen") {
                    Button("Jetzt entladen") { app.unload() }.disabled(!app.loaded || occupied)
                }
            }
        }
    }

    func row(_ item: Model) -> some View {
        LabeledContent {
            if item.edits == true, item.location != nil {
                Label("Bereit", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else if item.file == app.model, app.choices.contains(item.file) {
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
        } label: {
            Text(item.name)
            Text(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
        }
    }
}

struct Words: View {
    @ObservedObject var app: Talky
    @State private var word = ""
    @State private var heard = ""

    var body: some View {
        Form {
            Section {
                Toggle("Wörter aus Korrekturen vorschlagen", isOn: $app.learn)
            } footer: {
                Text(app.canPaste
                    ? "Korrigierst du ein Wort direkt nach dem Diktat, schlägt Talky die Schreibweise hier vor. Dafür liest Talky kurz das Textfeld, in das es eingefügt hat. Nichts verlässt deinen Mac."
                    : "Vorschläge brauchen das automatische Einfügen. Wörter kannst du trotzdem selbst eintragen.")
            }
            Section("Neues Wort") {
                HStack {
                    TextField("Wort oder Name", text: $word, prompt: Text("Wort oder Name"))
                    TextField("Statt (optional)", text: $heard, prompt: Text("Statt (optional)"))
                    Button("Hinzufügen", action: add).disabled(word.trimmingCharacters(in: .whitespaces).isEmpty)
                }.labelsHidden().textFieldStyle(.roundedBorder).onSubmit(add)
            }
            if !app.suggestions.isEmpty {
                Section("Vorschläge") {
                    ForEach(app.suggestions) { term in
                        row(term) {
                            Button("Übernehmen") { app.resolve(term, accept: true) }
                            IconButton("Verwerfen", "xmark") { app.resolve(term, accept: false) }
                        }
                    }
                }
            }
            if !app.terms.isEmpty {
                Section("Meine Wörter") {
                    ForEach(app.terms) { term in
                        row(term) {
                            if term.learned { Text("Gelernt").font(.subheadline) }
                            IconButton("Löschen", "trash") { app.terms.removeAll { $0.id == term.id } }
                        }
                    }
                }
            } else if app.suggestions.isEmpty {
                Section {
                    ContentUnavailableView("Noch keine Wörter", systemImage: "character.book.closed", description: Text("Namen und Fachbegriffe, die Talky richtig schreiben soll."))
                }
            }
        }
    }

    func row(_ term: Term, @ViewBuilder actions: () -> some View) -> some View {
        LabeledContent(content: actions) {
            Text(term.word)
            if !term.heard.isEmpty { Text("statt " + term.heard.joined(separator: ", ")).lineLimit(2) }
        }
    }

    func add() {
        app.terms = app.terms.adding(word, heard: heard)
        (word, heard) = ("", "")
    }
}

struct General: View {
    @ObservedObject var app: Talky

    var body: some View {
        Form {
            Section {
                Toggle("Beim Anmelden starten", isOn: Binding(get: { app.login }, set: app.setLogin))
            }
            Section {
                Toggle("Mini-Overlay anzeigen", isOn: $app.overlay).onChange(of: app.overlay) { _, enabled in if !enabled { app.hide() } }
                Toggle("Töne beim freihändigen Diktieren", isOn: $app.sounds)
                Toggle(isOn: $app.pause) {
                    Text("Medien beim Diktieren pausieren")
                    Text("Braucht das automatische Einfügen.")
                }
                Toggle(isOn: $app.restore) {
                    Text("Zwischenablage wiederherstellen")
                    Text("Nach dem Einfügen liegt dort wieder, was vorher da war. Braucht das automatische Einfügen.")
                }
            }
            Section("Updates") {
                Toggle("Täglich nach Updates suchen", isOn: $app.updates)
                LabeledContent {
                    if app.release != nil {
                        Button("Herunterladen") { app.openRelease() }.buttonStyle(.borderedProminent)
                    } else {
                        Button("Jetzt prüfen") { app.checkForUpdate(force: true) }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Talky \(Talky.version)")
                            if let release = app.release {
                                Text("Version \(release.version) ist verfügbar").font(.subheadline).foregroundStyle(.secondary)
                            } else if app.current {
                                Text("Aktuell").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct History: View {
    @ObservedObject var app: Talky
    @State private var expanded: Set<UUID> = []

    var body: some View {
        Form {
            Section {
                HStack(spacing: 0) {
                    stat(app.stats.words.formatted(), "Wörter diktiert")
                    Divider()
                    stat(app.stats.count.formatted(), "Diktate")
                    Divider()
                    stat(Duration.seconds(app.stats.saved).formatted(.units(allowed: [.hours, .minutes], width: .narrow)), "gespart")
                }
            }
            Section {
                Toggle("Letzte 30 Diktate speichern", isOn: $app.remember)
            }
            Section {
                if app.history.isEmpty {
                    ContentUnavailableView("Noch keine Diktate", systemImage: "text.quote", description: Text(app.remember ? "Hier kannst du deine Texte erneut kopieren." : "Der Verlauf ist ausgeschaltet."))
                }
                ForEach(app.history, content: row)
            } header: {
                if !app.history.isEmpty {
                    HStack {
                        Text("Zuletzt diktiert")
                        Spacer()
                        Button("Verlauf löschen …", action: clear).buttonStyle(.link).font(.body)
                    }
                }
            }
        }
    }

    func row(_ item: Entry) -> some View {
        let long = item.text.count > 200 || item.text.filter(\.isNewline).count > 3
        let open = expanded.contains(item.id)
        return VStack(alignment: .leading, spacing: 6) {
            Text(item.text).lineSpacing(2).lineLimit(open ? nil : 4).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Text(item.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                if long {
                    Button(open ? "Weniger" : "Mehr") { expanded.formSymmetricDifference([item.id]) }.buttonStyle(.link)
                }
                Spacer()
                IconButton("Kopieren", app.copied == item.id ? "checkmark" : "doc.on.doc") { copy(item) }
                IconButton("Löschen", "trash") { delete(item) }
            }.font(.subheadline)
        }
        .contextMenu {
            Button("Kopieren") { copy(item) }
            Button("Löschen", role: .destructive) { delete(item) }
        }
    }

    func copy(_ item: Entry) {
        app.copy(item.text)
        app.copied = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if app.copied == item.id { app.copied = nil } }
    }

    func delete(_ item: Entry) { app.history.removeAll { $0.id == item.id } }

    func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(.title, design: .rounded, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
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
