import Foundation
import CryptoKit

struct Model: Decodable, Identifiable {
    let name, file, digest: String
    let size: Int64
    let url: URL
    /// A language model that rewrites selected text. It cannot transcribe.
    var edits: Bool?
    var id: String { file }

    static let primary = "cohere-transcribe-2.0-Q8_0.gguf"
    static let catalog = (try? JSONDecoder().decode([Model].self, from: Data(contentsOf: Bundle.main.url(forResource: "Models", withExtension: "json")!))) ?? []
    /// The installed models to dictate with.
    static var installed: [String] { catalog.filter { $0.edits != true && $0.location != nil }.map(\.file) }
    /// The installed model that edits text by voice, if any.
    static var editor: Model? { catalog.first { $0.edits == true && $0.location != nil } }
    /// Only Cohere Transcribe 2 can drop filler words.
    static func canClean(_ file: String) -> Bool { file.hasPrefix("cohere-transcribe-2") }
    /// Whisper models answer a word list with nonsense in runtime 0.6.0, so they get none.
    static func takesWords(_ file: String) -> Bool { !file.hasPrefix("whisper") }

    private static let home = FileManager.default.homeDirectoryForCurrentUser
    static let folder = home.appendingPathComponent("Library/Application Support/Talky/Models")
    /// T3 Code keeps compatible models here and marks checked files with `.verified`.
    static let shared = home.appendingPathComponent(".t3/userdata/speech/models")

    var destination: URL { Self.folder.appendingPathComponent(file) }
    var location: URL? {
        let shared = Self.shared.appendingPathComponent(file)
        let verified = FileManager.default.fileExists(atPath: shared.path + ".verified")
        return ((verified ? [shared] : []) + [destination]).first {
            (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(size)
        }
    }

    func verify(_ path: URL) throws {
        let data = try Data(contentsOf: path, options: .alwaysMapped)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == size, hash == digest else { throw Failure("Download unvollständig oder beschädigt.") }
    }
}

final class Downloads: ObservableObject {
    @Published var active: String?
    @Published var error = ""
    private var task: URLSessionDownloadTask?

    func cancel() { task?.cancel() }

    func fetch(_ model: Model, done: @escaping () -> Void) {
        guard active == nil else { return }
        active = model.file
        error = ""
        task = URLSession.shared.downloadTask(with: model.url) { source, response, failure in
            var message = ""
            do {
                if let failure { throw failure }
                guard let source, (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("Download nicht verfügbar.") }
                try model.verify(source)
                try FileManager.default.createDirectory(at: Model.folder, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: model.destination)
                try FileManager.default.moveItem(at: source, to: model.destination)
            } catch {
                if (error as? URLError)?.code != .cancelled { message = error.localizedDescription }
            }
            DispatchQueue.main.async { [message] in
                self.error = message
                self.active = nil
                self.task = nil
                done()
            }
        }
        task?.resume()
    }
}
