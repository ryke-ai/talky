import Cocoa

/// A word Talky should spell this way, with the spellings it replaces.
struct Term: Codable, Identifiable {
    var id = UUID()
    var word: String
    var heard: [String] = []
    var learned = false
    var key: String { heard.joined(separator: "|") + "→" + word }
}

/// A pasted dictation that is watched for corrections.
final class Watch {
    let text: String, prefix: String
    let field: AXUIElement
    let pid: pid_t
    let started = Date()
    var changes: [(heard: String, word: String)] = []
    init(text: String, prefix: String, field: AXUIElement, pid: pid_t) {
        (self.text, self.prefix, self.field, self.pid) = (text, prefix, field, pid)
    }
}

enum Lexicon {
    static func words(_ text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).map(String.init) }
    static func bare(_ word: String) -> String { word.trimmingCharacters(in: .punctuationCharacters.union(.symbols)) }

    // MARK: Correcting

    /// Applies the dictionary: known mishearings first, then near misses of single words.
    static func correct(_ text: String, with terms: [Term]) -> String {
        var text = text
        for term in terms {
            for heard in term.heard {
                let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: heard) + "(?![\\p{L}\\p{N}])"
                text = text.replacingOccurrences(of: pattern, with: NSRegularExpression.escapedTemplate(for: term.word), options: [.regularExpression, .caseInsensitive])
            }
        }
        let single = terms.map(\.word).filter { !$0.contains(" ") }
        guard !single.isEmpty else { return text }
        return text.split(separator: " ", omittingEmptySubsequences: false).map { token in
            let word = bare(String(token))
            guard word.count >= 4, let match = single.first(where: { resembles(word, $0) }) else { return String(token) }
            return token.replacingOccurrences(of: word, with: match)
        }.joined(separator: " ")
    }

    /// True when `word` is a miscased or slightly misspelled `term` and no real word itself.
    static func resembles(_ word: String, _ term: String) -> Bool {
        let (a, b) = (word.lowercased(), term.lowercased())
        if a == b { return word != term && term != b }
        return a.first == b.first && distance(a, b) <= (b.count >= 8 ? 2 : 1) && !known(word)
    }

    /// An ordinary German or English word. Words the user taught macOS count as names.
    static func known(_ word: String) -> Bool {
        !NSSpellChecker.shared.hasLearnedWord(word) && ["de", "en"].contains {
            NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: $0, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        }
    }

    /// Levenshtein distance.
    static func distance(_ a: String, _ b: String) -> Int {
        let (a, b) = (Array(a), Array(b))
        var row = Array(0...b.count)
        for i in a.indices {
            var diagonal = row[0]
            row[0] = i + 1
            for j in b.indices {
                let next = min(row[j] + 1, row[j + 1] + 1, diagonal + (a[i] == b[j] ? 0 : 1))
                diagonal = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[b.count]
    }

    // MARK: Learning

    /// Short word runs that differ between a dictation and its edited version,
    /// and how many words stayed. Text typed after the dictation is ignored.
    static func changes(from old: [String], to new: [String]) -> (pairs: [(heard: String, word: String)], kept: Int) {
        guard !old.isEmpty, old.count <= 300 else { return ([], 0) }
        let new = Array(new.prefix(old.count + 30))
        // Longest common subsequence of the two suffixes starting at i and j.
        var common = Array(repeating: Array(repeating: 0, count: new.count + 1), count: old.count + 1)
        for i in old.indices.reversed() {
            for j in new.indices.reversed() {
                common[i][j] = old[i] == new[j] ? common[i + 1][j + 1] + 1 : max(common[i + 1][j], common[i][j + 1])
            }
        }
        var pairs: [(heard: String, word: String)] = []
        var (removed, added, kept, i, j) = ([String](), [String](), 0, 0, 0)
        func flush() {
            let (heard, word) = (bare(removed.joined(separator: " ")), bare(added.joined(separator: " ")))
            if (1...3).contains(removed.count), (1...3).contains(added.count), heard != word { pairs.append((heard, word)) }
            (removed, added) = ([], [])
        }
        while i < old.count, j < new.count {
            if old[i] == new[j] {
                flush()
                (kept, i, j) = (kept + 1, i + 1, j + 1)
            } else if common[i + 1][j] >= common[i][j + 1] {
                removed.append(old[i])
                i += 1
            } else {
                added.append(new[j])
                j += 1
            }
        }
        // The end of the dictation changed. Whatever follows may be new typing,
        // so take the few words that come closest to what was removed.
        removed += old[i...]
        let (rest, target) = (added + new[j...], bare(removed.joined(separator: " ")).lowercased())
        func gap(_ count: Int) -> Int { distance(target, bare(rest.prefix(count).joined(separator: " ")).lowercased()) }
        added = Array(rest.prefix((1...3).min { gap($0) < gap($1) } ?? 0))
        flush()
        return (pairs, kept)
    }

    /// Only spelling fixes of names and terms are worth suggesting. Replacing
    /// one ordinary word with another is a rewording, like "ihm" to "ihn".
    static func learnable(_ heard: String, _ word: String) -> Bool {
        let (a, b) = (heard.lowercased(), word.lowercased())
        guard heard != word, word.count >= 3 else { return false }
        let (odd, name) = (!words(heard).contains(where: known), !words(word).contains(where: known))
        // Nonsense that became a name, or a near miss that is a name or at least capitalised.
        guard distance(a, b) * 2 <= max(a.count, b.count) else { return odd && name }
        return odd || name || word != b
    }

    // MARK: Reading the text field

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    /// The focused text field, unless it holds a password.
    static func focusedField() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.3)
        guard let focused = attribute(system, kAXFocusedUIElementAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let field = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.3)
        return attribute(field, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole ? nil : field
    }

    /// The text the user has selected in the focused field.
    static func selection() -> String? {
        guard let field = focusedField(), let text = attribute(field, kAXSelectedTextAttribute) as? String,
              !text.isEmpty, text.utf16.count <= 8_000 else { return nil }
        return text
    }

    static func value(of field: AXUIElement) -> String? {
        guard let text = attribute(field, kAXValueAttribute) as? String, text.utf16.count <= 20_000 else { return nil }
        return text
    }
}

extension [Term] {
    /// Adds a word, or another mishearing of a word that is already listed.
    func adding(_ word: String, heard: String = "", learned: Bool = false) -> [Term] {
        let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
        let heard = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return self }
        func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }
        var term = first { $0.word == word } ?? Term(word: word, learned: learned)
        let taken = term.heard.contains { same($0, heard) } || contains { $0.word != word && same($0.word, heard) }
        if !heard.isEmpty, heard != word, !taken { term.heard.append(heard) }
        return [term] + filter { $0.id != term.id }
    }
}

extension Talky {

    /// Watches the field a dictation was pasted into. If the user fixes a word
    /// there, Talky suggests the spelling. The text is only held in memory.
    func observe(_ text: String, in target: NSRunningApplication) {
        finishLearning()
        guard learn, AXIsProcessTrusted() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard self.watch == nil, !self.recording, let field = Lexicon.focusedField(),
                  let value = Lexicon.value(of: field), let range = value.range(of: text, options: .backwards) else { return }
            self.watch = Watch(text: text, prefix: String(value[..<range.lowerBound]), field: field, pid: target.processIdentifier)
            self.watcher = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in self.pollLearning() }
        }
    }

    private func pollLearning() {
        guard let watch, watch.started.timeIntervalSinceNow > -90,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == watch.pid else { finishLearning(); return }
        guard let value = Lexicon.value(of: watch.field), value.hasPrefix(watch.prefix) else { return }
        let old = Lexicon.words(watch.text)
        let result = Lexicon.changes(from: old, to: Lexicon.words(String(value.dropFirst(watch.prefix.count))))
        // A sent or cleared field no longer holds the dictation. Keep the last state that did.
        if result.kept * 2 >= old.count { watch.changes = result.pairs }
    }

    func finishLearning() {
        watcher?.invalidate()
        guard let watch else { return }
        (self.watch, watcher) = (nil, nil)
        for change in watch.changes where Lexicon.learnable(change.heard, change.word) {
            suggest(Term(word: change.word, heard: [change.heard], learned: true))
        }
    }

    private func suggest(_ term: Term) {
        let listed = (terms + suggestions).contains { $0.word == term.word && $0.heard.contains(term.heard[0]) }
        guard !listed, !dismissed.contains(term.key) else { return }
        suggestions.insert(term, at: 0)
        flash("Vorschlag: \(term.word)")
    }

    /// Accepts a suggestion into the dictionary, or drops it for good.
    func resolve(_ term: Term, accept: Bool) {
        suggestions.removeAll { $0.id == term.id }
        if accept { terms = terms.adding(term.word, heard: term.heard[0], learned: true) } else { dismissed.append(term.key) }
    }
}
