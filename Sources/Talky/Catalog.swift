import SwiftUI
import CryptoKit

let localModels = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Talky/Models")
struct Model: Decodable, Identifiable {
    let name, file, digest: String
    let size: Int64
    let url: URL
    var id: String { file }
    var destination: URL { localModels.appendingPathComponent(file) }
    var location: URL? {
        let t3 = models.appendingPathComponent(file)
        for path in [t3,destination] {
            if path == t3 && !FileManager.default.fileExists(atPath:path.path+".verified") { continue }
            if (try? path.resourceValues(forKeys:[.fileSizeKey]).fileSize) == Int(size) { return path }
        }
        return nil
    }
    func verify(_ path: URL) throws {
        let data = try Data(contentsOf:path,options:.alwaysMapped)
        guard data.count == size, SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined() == digest else { throw Failure("Download unvollständig oder beschädigt.") }
    }
}
let catalog = (try? JSONDecoder().decode([Model].self,from:Data(contentsOf:Bundle.main.url(forResource:"Models",withExtension:"json")!))) ?? []

final class Downloads: ObservableObject {
    @Published var active: String?
    @Published var error = ""
    var task: URLSessionDownloadTask?
    func fetch(_ model: Model, done: @escaping () -> Void) {
        guard active == nil else { return }
        active = model.file
        error = ""
        task = URLSession.shared.downloadTask(with:model.url) { source,response,err in
            var failure = ""
            do {
                if let err { throw err }
                guard let source, (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("Download nicht verfügbar.") }
                try model.verify(source)
                try FileManager.default.createDirectory(at:localModels,withIntermediateDirectories:true)
                try FileManager.default.moveItem(at:source,to:model.destination)
            } catch { if (error as? URLError)?.code != .cancelled { failure = error.localizedDescription } }
            let result = failure
            DispatchQueue.main.async {
                self.error = result
                self.active = nil
                self.task = nil
                done()
            }
        }
        task?.resume()
    }
}

struct LibraryView: View {
    @ObservedObject var app: Talky
    @ObservedObject var downloads: Downloads
    var body: some View {
        ScrollView {
          VStack(alignment:.leading,spacing:14) {
            Surface {
                Setting("Automatisch entladen","timer",.indigo) {
                Picker("Entladezeit",selection:$app.timeout) {
                    Text("Sofort").tag(0)
                    Text("Nach 30 Sekunden").tag(30)
                    ForEach([1,2,5,10,15,30,60],id:\.self) { m in Text("Nach \(m) Min.").tag(m*60) }
                }
                }
                Divider()
                Setting(app.loaded ? "Im Speicher" : "Entladen","memorychip",.teal) {
                    Button("Jetzt entladen") { app.unload() }.disabled(!app.loaded || app.busy || app.recording)
                }
            }
            if !app.choices.contains(app.model) {
                Text("Lade ein Modell und wähle es zum Diktieren aus. Für den Einstieg empfehlen wir Cohere Transcribe 2 Nano.").foregroundStyle(.secondary)
            }
            Text("Verfügbare Modelle").font(.headline).padding(.top,4)
            Surface {
                ForEach(catalog) { item in
                    if item.id != catalog.first?.id { Divider() }
                    HStack {
                        Image(systemName:item.file.hasPrefix("cohere") ? "waveform.circle.fill" : "waveform" ).font(.title2).foregroundStyle(.indigo)
                        VStack(alignment:.leading) {
                            Text(item.name).fontWeight(.medium)
                            Text(ByteCountFormatter.string(fromByteCount:item.size,countStyle:.file)).foregroundStyle(.secondary).font(.caption)
                        }
                        Spacer()
                        if app.choices.contains(item.file) {
                            if item.file == app.model { Label("Aktiv",systemImage:"checkmark.circle.fill").foregroundStyle(.green) }
                            else { Button("Auswählen") { app.model = item.file; app.unload() }.disabled(app.busy || app.recording) }
                        } else if downloads.active == item.file {
                            ProgressView().controlSize(.small)
                            Button("Abbrechen") { downloads.task?.cancel() }
                        } else {
                            Button("Laden") { downloads.fetch(item) {
                                app.choices = availableModels()
                                if !app.choices.contains(app.model), app.choices.contains(item.file) {
                                    app.model = item.file
                                }
                            } }.disabled(downloads.active != nil)
                        }
                    }.frame(minHeight:52)
                }
                if !downloads.error.isEmpty { Text(downloads.error).foregroundStyle(.red) }
            }
            Text("Downloads von Hugging Face · handy-computer").font(.caption).foregroundStyle(.secondary)
          }.padding(.horizontal,24).padding(.bottom,20)
        }
    }
}
