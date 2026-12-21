import SwiftUI
import AVFoundation

extension Talky {
    @objc func settings() {
        refresh()
        choices = availableModels()
        if window == nil {
            let w = NSWindow(contentViewController:NSHostingController(rootView: Preferences(app:self)))
            w.title = "Talky"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.styleMask = [.titled,.closable,.fullSizeContentView]
            w.isReleasedWhenClosed = false
            w.isMovableByWindowBackground = true
            w.animationBehavior = .none
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps:true)
        window?.makeKeyAndOrderFront(nil)
    }

    func show(_ title: String) {
        dismissal?.cancel()
        message = title
        guard overlay else { hide(); return }
        if panel == nil {
            let p = NSPanel(contentRect:NSRect(x:0,y:0,width:240,height:42),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            let view = NSHostingView(rootView:HUD(app:self))
            view.sizingOptions = []
            view.frame = NSRect(x:0,y:0,width:240,height:42)
            p.contentView = view
            panel = p
        }
        if panel?.isVisible != true, let frame = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame {
            panel?.setFrameOrigin(NSPoint(x:frame.midX-120,y:frame.minY+12))
        }
        if panel?.isVisible != true { panel?.orderFrontRegardless() }
    }
    func hide() { dismissal?.cancel(); panel?.orderOut(nil) }
    func flash(_ text: String) {
        guard !recording && !busy else { return }
        show(text)
        let work = DispatchWorkItem { self.hide() }
        dismissal = work
        DispatchQueue.main.asyncAfter(deadline:.now()+(text.hasPrefix("Kopiert") ? 0.8 : 2),execute:work)
    }
    func access() {
        if AVCaptureDevice.authorizationStatus(for:.audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for:.audio) { _ in DispatchQueue.main.async { self.refresh() } }
        } else {
            let pane = "Microphone"
            NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")!)
        }
    }
}

final class Meter: ObservableObject {
    @Published var levels = Array(repeating:CGFloat(3),count:15)
}
struct Wave: View {
    @ObservedObject var meter: Meter
    var body: some View {
        HStack(spacing:2) {
            ForEach(0..<13,id:\.self) { i in
                Capsule().frame(width:2,height:max(2,meter.levels[i+2]*0.62))
            }
        }
        .foregroundStyle(LinearGradient(colors:[.mint,.white,.cyan],startPoint:.leading,endPoint:.trailing))
        .animation(.easeOut(duration:0.09),value:meter.levels)
    }
}

struct HUD: View {
    @ObservedObject var app: Talky
    var body: some View {
        let compact = app.recording || app.message.hasPrefix("Kopiert")
        Group {
            if app.recording { Wave(meter:app.meter) }
            else if compact { Label("⌘V",systemImage:"checkmark").font(.system(size:11,weight:.semibold)) }
            else { Text(app.message).font(.caption).lineLimit(1).padding(.horizontal,10) }
        }
        .foregroundStyle(.white)
        .frame(width:compact ? 76 : nil,height:24)
        .background(.black.opacity(0.88),in:Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.15),lineWidth:0.6))
        .shadow(color:.black.opacity(0.18),radius:3,y:2)
        .frame(width:240,height:42)
    }
}

struct Tile: View {
    let symbol: String
    let color: Color
    var body: some View {
        Image(systemName:symbol).font(.system(size:12,weight:.semibold))
            .foregroundStyle(.white).frame(width:24,height:24)
            .background(color.gradient,in:RoundedRectangle(cornerRadius:7))
    }
}

struct Surface<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing:0,content:content)
            .padding(.horizontal,14)
            .background(.background.secondary,in:RoundedRectangle(cornerRadius:15))
            .overlay(RoundedRectangle(cornerRadius:15).stroke(.primary.opacity(0.08),lineWidth:0.7))
    }
}

struct Setting<Content: View>: View {
    let name: String
    let icon: String
    let tint: Color
    @ViewBuilder let content: () -> Content
    init(_ name:String,_ icon:String,_ tint:Color,@ViewBuilder content:@escaping ()->Content) {
        self.name = name; self.icon = icon; self.tint = tint; self.content = content
    }
    var body: some View {
        HStack(spacing:10) {
            Tile(symbol:icon,color:tint)
            Text(name).fontWeight(.medium)
            Spacer()
            content().labelsHidden()
        }.frame(minHeight:46)
    }
}

struct Preferences: View {
    @ObservedObject var app: Talky
    var modelName: String { catalog.first { $0.file == app.model }?.name ?? "Modell wählen" }
    var body: some View {
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:7) {
                    Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:36,height:36)
                    Text("Talky").font(.system(size:20,weight:.bold,design:.rounded))
                }.padding(.bottom,22).padding(.leading,4)
                nav(0,"Diktieren","waveform")
                nav(2,"Modelle","square.stack.3d.up")
                nav(1,"Verlauf","clock.arrow.circlepath")
                Spacer()
                Label("Auf diesem Mac",systemImage:"lock.fill").font(.caption).foregroundStyle(.secondary).padding(10)
            }.padding(.horizontal,12).padding(.top,48).padding(.bottom,12)
                .frame(width:176).background(.ultraThinMaterial)
            Divider()
            VStack(alignment:.leading,spacing:0) {
                Text(app.tab == 0 ? "Diktieren" : app.tab == 2 ? "Modelle" : "Verlauf")
                    .font(.system(size:24,weight:.bold)).padding(.horizontal,24).padding(.top,34).padding(.bottom,18)
                if app.tab == 0 { controls }
                else if app.tab == 2 { LibraryView(app:app,downloads:app.downloads) }
                else { history }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                .background(Color(nsColor:.windowBackgroundColor))
        }.frame(width:644,height:548)
        .toggleStyle(.switch).controlSize(.small)
    }

    func nav(_ tab:Int,_ title:String,_ symbol:String) -> some View {
        Button { app.tab = tab } label: {
            HStack(spacing:10) {
                Image(systemName:symbol).frame(width:18).foregroundStyle(app.tab == tab ? Color.primary : Color.secondary)
                Text(title).fontWeight(app.tab == tab ? .semibold : .regular)
                Spacer()
            }.padding(.horizontal,12).frame(height:34)
                .background(.primary.opacity(app.tab == tab ? 0.09 : 0),in:RoundedRectangle(cornerRadius:10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    var controls: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:14) {
                Button {
                    if app.mic { app.toggle() } else { app.access() }
                } label: {
                    Image(systemName:app.busy ? "ellipsis" : app.recording ? "stop.fill" : "mic.fill")
                        .font(.system(size:21,weight:.medium)).foregroundStyle(.white)
                        .frame(width:48,height:48).background(Color.indigo.gradient,in:Circle())
                        .shadow(color:.indigo.opacity(0.25),radius:6,y:3)
                }.buttonStyle(.plain).disabled(app.busy)
                    .help(app.recording ? "Aufnahme beenden" : "Aufnahme starten")
                VStack(alignment:.leading,spacing:5) {
                    Text(!app.mic ? "Mikrofon erlauben" : app.recording ? "Ich höre zu …" : app.busy ? "Transkribiere …" : "Bereit zum Diktieren").font(.headline)
                    Text(!app.mic ? "Zum Freigeben auf das Mikrofon klicken." : "Fn halten, sprechen und loslassen.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if app.recording { Wave(meter:app.meter) }
            }.padding(16).background(LinearGradient(colors:[.indigo.opacity(0.17),.cyan.opacity(0.09)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:18))
            Surface {
                Setting("Zum Diktieren halten","keyboard",.indigo) {
                    Text("fn").font(.system(.body,design:.rounded).weight(.semibold))
                        .padding(.horizontal,10).padding(.vertical,4)
                        .background(.primary.opacity(0.08),in:RoundedRectangle(cornerRadius:6))
                }
                Divider()
                Setting("Mini-Overlay","waveform",.teal) {
                    Toggle("Mini-Overlay",isOn:$app.overlay).onChange(of:app.overlay) { _,enabled in if !enabled { app.hide() } }
                }
            }
            Surface {
                Setting("Sprache","globe",.blue) {
                    Picker("Sprache",selection:$app.language) {
                        Text("Automatisch").tag("")
                        Text("Deutsch").tag("de")
                        Text("Englisch").tag("en")
                        Text("Französisch").tag("fr")
                        Text("Spanisch").tag("es")
                        Text("Italienisch").tag("it")
                    }.fixedSize()
                }
                Divider()
                Button { app.tab = 2 } label: {
                    Setting("Sprachmodell","cpu",.purple) {
                        Text(modelName).foregroundStyle(.secondary)
                        Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if app.model.hasPrefix("cohere-transcribe-2") {
                    Divider()
                    Setting("Füllwörter entfernen","wand.and.stars",.orange) { Toggle("Füllwörter entfernen",isOn:$app.clean) }
                }
            }
            HStack(spacing:10) {
                Image(systemName:app.canPaste ? "checkmark.circle.fill" : "text.cursor")
                    .font(.title2).foregroundStyle(app.canPaste ? Color.green : Color.indigo)
                VStack(alignment:.leading,spacing:4) {
                    Text("Automatisches Einfügen").font(.headline)
                    Text(app.canPaste ? "Fn loslassen, um den Text einzufügen." : "macOS muss das Senden von Tasteneingaben erlauben. Talky sendet nur ⌘V.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                Spacer()
                if !app.canPaste {
                    Button("Aktivieren") { app.enablePaste() }
                        .buttonStyle(.borderedProminent).controlSize(.regular).tint(.indigo)
                }
            }.padding(12).background(.indigo.opacity(0.08),in:RoundedRectangle(cornerRadius:14))
        }.padding(.horizontal,24)
    }

    var history: some View {
        VStack(spacing:12) {
            Surface {
                Setting("Letzte 30 Diktate speichern","clock",.teal) { Toggle("Verlauf speichern",isOn:$app.remember) }
            }
            if app.history.isEmpty {
                ContentUnavailableView("Noch keine Diktate",systemImage:"text.quote",description:Text(app.remember ? "Hier kannst du deine Texte erneut kopieren." : "Der Verlauf ist ausgeschaltet."))
            } else {
                ScrollView {
                    LazyVStack(spacing:10) {
                        ForEach(app.history) { item in
                            Surface {
                                HStack {
                                    Text(item.date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Button {
                                        app.copy(item.text); app.copied = item.id
                                        DispatchQueue.main.asyncAfter(deadline:.now()+1.2) { if app.copied == item.id { app.copied = nil } }
                                    } label: { Image(systemName:app.copied == item.id ? "checkmark" : "doc.on.doc") }.help("Kopieren")
                                    Button { app.history.removeAll { $0.id == item.id } } label: { Image(systemName:"trash") }.help("Löschen")
                                }.buttonStyle(.borderless).padding(.vertical,10)
                                Text(item.text).lineSpacing(3).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,14)
                            }
                        }
                    }
                }
                Button("Verlauf löschen …") {
                    let alert = NSAlert()
                    alert.messageText = "Alle Diktate löschen?"
                    alert.addButton(withTitle:"Löschen").hasDestructiveAction = true
                    alert.addButton(withTitle:"Abbrechen")
                    if let window = app.window { alert.beginSheetModal(for:window) { if $0 == .alertFirstButtonReturn { app.history = [] } } }
                }.padding(.bottom,16)
            }
        }.padding(.horizontal,24)
    }
}
