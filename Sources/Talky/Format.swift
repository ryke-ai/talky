import Foundation

/// How a dictation is finished for the app it goes to.
enum Style: String, Codable, CaseIterable, Identifiable {
    case plain, formal, casual, lower
    var id: String { rawValue }
    var name: String {
        switch self {
        case .plain: "Wie gesprochen"
        case .formal: "Förmlich"
        case .casual: "Locker"
        case .lower: "Sehr locker"
        }
    }
    var hint: String {
        switch self {
        case .plain: "Talky ändert nichts."
        case .formal: "Großer Anfang, Punkt am Ende."
        case .casual: "Ohne Punkt am Ende, wie im Chat."
        case .lower: "alles klein und ohne punkt am ende"
        }
    }

    func apply(_ text: String) -> String {
        switch self {
        case .plain: return text
        case .formal:
            let text = text.prefix(1).uppercased() + text.dropFirst()
            return text.last.map { $0.isLetter || $0.isNumber } == true ? text + "." : text
        case .casual, .lower:
            let open = text.hasSuffix(".") && !text.hasSuffix("..") ? String(text.dropLast()) : text
            return self == .lower ? open.lowercased() : open
        }
    }
}

/// A style for one app, keyed by its bundle identifier.
struct AppStyle: Codable, Identifiable {
    let id: String
    var name: String
    var style: Style
}

/// A spoken trigger and the text it stands for.
struct Snippet: Codable, Identifiable {
    var id = UUID()
    var trigger: String
    var text: String
}

enum Format {
    private static func matches(_ pattern: String, in text: String, from: Int = 0) -> [NSTextCheckingResult] {
        let regex = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        let range = NSRange(location: from, length: (text as NSString).length - from)
        return regex.matches(in: text, options: [.withTransparentBounds, .withoutAnchoringBounds], range: range)
    }

    private static func capitalized(_ text: some StringProtocol) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// The words of a phrase in lowercase, without punctuation.
    static func keys(_ text: some StringProtocol) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    // MARK: Snippets

    /// Replaces spoken triggers with their text. The result is not scanned
    /// again, so a snippet can never set off another one.
    static func expand(_ text: String, with snippets: [Snippet]) -> String {
        let usable = snippets.filter { !keys($0.trigger).isEmpty }.sorted { $0.trigger.count > $1.trigger.count }
        if let whole = usable.first(where: { keys($0.trigger) == keys(text) }) { return whole.text }
        guard !usable.isEmpty else { return text }
        let options = usable.map { "(" + keys($0.trigger).map(NSRegularExpression.escapedPattern).joined(separator: "[^\\p{L}\\p{N}\\n]+") + ")" }
        let pattern = "(?<![\\p{L}\\p{N}])(?:" + options.joined(separator: "|") + ")(?![\\p{L}\\p{N}])"
        var (result, position) = ("", text.startIndex)
        for match in matches(pattern, in: text) {
            guard let range = Range(match.range, in: text),
                  let snippet = usable.indices.first(where: { match.range(at: $0 + 1).location != NSNotFound }).map({ usable[$0] }) else { continue }
            result += text[position..<range.lowerBound] + snippet.text
            position = range.upperBound
            // A snippet that brings its own ending replaces the spoken punctuation.
            let finished = snippet.text.last.map { !($0.isLetter || $0.isNumber) } ?? false
            if finished, position < text.endIndex, ".,!?".contains(text[position]) { position = text.index(after: position) }
        }
        return result + text[position...]
    }

    // MARK: Lists

    private static let counted: [[String]] = [
        ["erstens", "first(?:ly)?", "eins", "one"], ["zweitens", "second(?:ly)?", "zwei", "two"], ["drittens", "third(?:ly)?", "drei", "three"],
        ["viertens", "fourth(?:ly)?", "vier", "four"], ["fünftens", "fifth(?:ly)?", "fünf", "five"], ["sechstens", "sixth(?:ly)?", "sechs", "six"],
        ["siebtens", "seventh(?:ly)?", "sieben", "seven"], ["achtens", "eighth(?:ly)?", "acht", "eight"], ["neuntens", "ninth(?:ly)?", "neun", "nine"],
        ["zehntens", "tenth(?:ly)?", "zehn", "ten"],
    ]

    /// Turns "erstens …, zweitens …" or "number one …, number two …" into a
    /// numbered list. Needs two markers in order, each at the start of a clause.
    static func lists(_ text: String) -> String {
        let whole = text as NSString
        var (marks, from) = ([NSRange](), 0)
        for (number, word) in counted.enumerated() {
            let spoken = "(?:\(word[0])|\(word[1])|(?:punkt|nummer|number|point)\\s+(?:\(word[2])|\(word[3])|\(number + 1)))"
            let pattern = "(?:(?:^|(?<=[.!?:;,\\n]))\\s*(?:(?:und|and)\\s+)?|\\s+(?:und|and)\\s+)\(spoken)(?![\\p{L}\\p{N}])[,:.]?\\s+"
            guard let mark = matches(pattern, in: text, from: from).first?.range else { break }
            marks.append(mark)
            from = NSMaxRange(mark)
        }
        guard marks.count >= 2 else { return text }
        let items = marks.indices.map { index -> String in
            let end = index + 1 < marks.count ? marks[index + 1].location : whole.length
            var item = whole.substring(with: NSRange(location: NSMaxRange(marks[index]), length: end - NSMaxRange(marks[index])))
            item = item.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ",;")))
            for joiner in [" und", " and"] where item.lowercased().hasSuffix(joiner) { item = String(item.dropLast(joiner.count)) }
            item = item.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ",;")))
            return capitalized(item.hasSuffix(".") && !item.hasSuffix("..") ? String(item.dropLast()) : item)
        }
        guard !items.contains("") else { return text }
        var intro = whole.substring(to: marks[0].location).trimmingCharacters(in: .whitespacesAndNewlines)
        if intro.hasSuffix(",") { intro = intro.dropLast() + ":" }
        return ((intro.isEmpty ? [] : [intro]) + items.enumerated().map { "\($0 + 1). \($1)" }).joined(separator: "\n")
    }

    // MARK: Self-corrections

    /// Applies spoken corrections such as "Dienstag, nein, Mittwoch" and "scratch that".
    static func corrections(_ text: String) -> String {
        var text = text
        for _ in 0..<5 {
            guard let next = backtrack(text) else { break }
            text = next
        }
        return scratch(text)
    }

    /// Resolves the first "X, nein, Y" or "X, ich meine Y", or returns `nil`.
    /// Y takes the place of the words it shares a word with, else of the last word.
    private static func backtrack(_ text: String) -> String? {
        let meant = "(?:ich mein(?:e|te)|i mean(?:t)?)"
        let pattern = "\\s*[,–—]\\s*(?:(?:äh|ähm|uh|um)\\s*,?\\s*)?(?:(?:nein|nee|no)\\s*,\\s*(\(meant)\\s*,?\\s+)?|(\(meant)|besser gesagt|or rather)\\s*,?\\s+)"
        for match in matches(pattern, in: text) {
            guard let marker = Range(match.range, in: text) else { continue }
            let explicit = match.range(at: 1).location != NSNotFound || match.range(at: 2).location != NSNotFound
            let clause = text[..<marker.lowerBound].lastIndex(where: { ".!?;:\n".contains($0) }).map(text.index(after:)) ?? text.startIndex
            let end = text[marker.upperBound...].firstIndex(where: { ".,;!?:\n".contains($0) }) ?? text.endIndex
            let fix = keys(text[marker.upperBound..<end])
            var before: [Range<String.Index>] = []
            text.enumerateSubstrings(in: clause..<marker.lowerBound, options: .byWords) { _, range, _, _ in before.append(range) }
            guard !fix.isEmpty, !before.isEmpty else { continue }
            let old = before.map { keys(text[$0]).joined() }
            // Align on a shared word: "5 pm, no, 6 pm" replaces "5 pm", not only "pm".
            var cut: Int?
            for (offset, word) in fix.enumerated() {
                if let shared = old.lastIndex(of: word), shared - offset >= 0 { cut = shared - offset; break }
            }
            let limit = explicit ? 6 : 2
            guard cut != nil || (fix.count <= limit && before.count > fix.count) else { continue }
            let start = before[cut ?? before.count - 1].lowerBound
            let rest = text[marker.upperBound...]
            return text[..<start] + (start == clause ? capitalized(rest) : String(rest))
        }
        return nil
    }

    /// "Scratch that" and "streich das" delete the sentence before them.
    private static func scratch(_ text: String) -> String {
        var text = text
        while let match = matches("(?:^|[.!?,]\\s+|\\n)\\s*(?:scratch that|streiche? das)[.!?,]?\\s*", in: text).first, let marker = Range(match.range, in: text) {
            let start = text[..<marker.lowerBound].lastIndex(where: { ".!?\n".contains($0) }).map(text.index(after:)) ?? text.startIndex
            let head = text[..<start].trimmingCharacters(in: .whitespaces)
            text = head + (head.isEmpty || marker.upperBound == text.endIndex ? "" : " ") + text[marker.upperBound...]
        }
        return text
    }
}
