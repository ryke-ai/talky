use fancy_regex::{Regex, escape};
use serde::{Deserialize, Serialize};
use std::ops::Range;

/// How a dictation is finished before it is pasted.
#[derive(Serialize, Deserialize, Clone, Copy, PartialEq, Default, Debug)]
#[serde(rename_all = "lowercase")]
pub enum Style {
    #[default]
    Plain,
    Formal,
    Casual,
    Lower,
}

impl Style {
    pub const ALL: [(Style, &str, &str); 4] = [
        (Style::Plain, "plain", "Wie gesprochen"),
        (Style::Formal, "formal", "Förmlich"),
        (Style::Casual, "casual", "Locker"),
        (Style::Lower, "lower", "Sehr locker"),
    ];

    pub fn apply(self, text: &str) -> String {
        match self {
            Style::Plain => text.into(),
            Style::Formal => {
                let text = capitalized(text);
                if text.chars().last().is_some_and(char::is_alphanumeric) { text + "." } else { text }
            }
            Style::Casual | Style::Lower => {
                let open = if text.ends_with('.') && !text.ends_with("..") { &text[..text.len() - 1] } else { text };
                if self == Style::Lower { open.to_lowercase() } else { open.into() }
            }
        }
    }
}

/// A spoken trigger and the text it stands for.
#[derive(Serialize, Deserialize, Clone, PartialEq, Debug)]
pub struct Snippet {
    pub trigger: String,
    pub text: String,
}

fn regex(pattern: &str) -> Regex {
    Regex::new(&format!("(?i){pattern}")).expect("pattern")
}

fn capitalized(text: &str) -> String {
    let mut rest = text.chars();
    rest.next().map_or(String::new(), |first| first.to_uppercase().chain(rest).collect())
}

/// The words of a phrase in lowercase, without punctuation.
pub fn keys(text: &str) -> Vec<String> {
    text.to_lowercase().split(|c: char| !c.is_alphanumeric()).filter(|word| !word.is_empty()).map(String::from).collect()
}

/// Where the words of a stretch of text are. An apostrophe inside a word belongs to it.
fn words(text: &str, range: Range<usize>) -> Vec<Range<usize>> {
    let mut found: Vec<Range<usize>> = Vec::new();
    let mut joined = false;
    for (offset, c) in text[range.clone()].char_indices() {
        let at = range.start + offset;
        if c.is_alphanumeric() {
            match found.last_mut() {
                Some(last) if last.end == at || joined => last.end = at + c.len_utf8(),
                _ => found.push(at..at + c.len_utf8()),
            }
        }
        joined = matches!(c, '\'' | '’') && found.last().is_some_and(|last| last.end == at);
    }
    found
}

/// Replaces spoken triggers with their text. The result is not scanned
/// again, so a snippet can never set off another one.
pub fn expand(text: &str, snippets: &[Snippet]) -> String {
    let mut usable: Vec<&Snippet> = snippets.iter().filter(|snippet| !keys(&snippet.trigger).is_empty()).collect();
    usable.sort_by_key(|snippet| std::cmp::Reverse(snippet.trigger.chars().count()));
    if let Some(whole) = usable.iter().find(|snippet| keys(&snippet.trigger) == keys(text)) {
        return whole.text.clone();
    }
    if usable.is_empty() {
        return text.into();
    }
    let options: Vec<String> = usable.iter().map(|snippet| {
        let words: Vec<String> = keys(&snippet.trigger).iter().map(|word| escape(word).into_owned()).collect();
        format!("({})", words.join(r"[^\p{L}\p{N}\n]+"))
    }).collect();
    let pattern = regex(&format!(r"(?<![\p{{L}}\p{{N}}])(?:{})(?![\p{{L}}\p{{N}}])", options.join("|")));
    let (mut result, mut position) = (String::new(), 0);
    for found in pattern.captures_iter(text).flatten() {
        let range = found.get(0).unwrap().range();
        let Some(snippet) = (0..usable.len()).find(|index| found.get(index + 1).is_some()).map(|index| usable[index]) else { continue };
        result += &text[position..range.start];
        result += &snippet.text;
        position = range.end;
        // A snippet that brings its own ending replaces the spoken punctuation.
        let finished = snippet.text.chars().last().is_some_and(|c| !c.is_alphanumeric());
        if finished && text[position..].starts_with(['.', ',', '!', '?']) {
            position += 1;
        }
    }
    result + &text[position..]
}

const COUNTED: [[&str; 4]; 10] = [
    ["erstens", "first(?:ly)?", "eins", "one"], ["zweitens", "second(?:ly)?", "zwei", "two"], ["drittens", "third(?:ly)?", "drei", "three"],
    ["viertens", "fourth(?:ly)?", "vier", "four"], ["fünftens", "fifth(?:ly)?", "fünf", "five"], ["sechstens", "sixth(?:ly)?", "sechs", "six"],
    ["siebtens", "seventh(?:ly)?", "sieben", "seven"], ["achtens", "eighth(?:ly)?", "acht", "eight"], ["neuntens", "ninth(?:ly)?", "neun", "nine"],
    ["zehntens", "tenth(?:ly)?", "zehn", "ten"],
];

/// Turns "erstens …, zweitens …" or "number one …, number two …" into a
/// numbered list. Needs two markers in order, each at the start of a clause.
pub fn lists(text: &str) -> String {
    let (mut marks, mut from) = (Vec::<Range<usize>>::new(), 0);
    for (number, word) in COUNTED.iter().enumerate() {
        let spoken = format!(r"(?:{}|{}|(?:punkt|nummer|number|point)\s+(?:{}|{}|{}))", word[0], word[1], word[2], word[3], number + 1);
        let pattern = format!(r"(?:(?:^|(?<=[.!?:;,\n]))\s*(?:(?:und|and)\s+)?|\s+(?:und|and)\s+){spoken}(?![\p{{L}}\p{{N}}])[,:.]?\s+");
        let Ok(Some(mark)) = regex(&pattern).find_from_pos(text, from) else { break };
        from = mark.end();
        marks.push(mark.range());
    }
    if marks.len() < 2 {
        return text.into();
    }
    let trim = |item: &str| item.trim_matches(|c: char| c.is_whitespace() || c == ',' || c == ';').to_string();
    let items: Vec<String> = marks.iter().enumerate().map(|(index, mark)| {
        let end = marks.get(index + 1).map_or(text.len(), |next| next.start);
        let mut item = trim(&text[mark.end..end]);
        for joiner in [" und", " and"] {
            if item.to_lowercase().ends_with(joiner) {
                item.truncate(item.len() - joiner.len());
            }
        }
        let item = trim(&item);
        capitalized(if item.ends_with('.') && !item.ends_with("..") { &item[..item.len() - 1] } else { &item })
    }).collect();
    if items.iter().any(String::is_empty) {
        return text.into();
    }
    let mut intro = text[..marks[0].start].trim().to_string();
    if intro.ends_with(',') {
        intro.replace_range(intro.len() - 1.., ":");
    }
    let numbered = items.iter().enumerate().map(|(index, item)| format!("{}. {item}", index + 1));
    (!intro.is_empty()).then_some(intro).into_iter().chain(numbered).collect::<Vec<_>>().join("\n")
}

/// Applies spoken corrections such as "Dienstag, nein, Mittwoch" and "scratch that".
pub fn corrections(text: &str) -> String {
    let mut text = text.to_string();
    for _ in 0..5 {
        let Some(next) = backtrack(&text) else { break };
        text = next;
    }
    scratch(text)
}

/// Resolves the first "X, nein, Y" or "X, ich meine Y", or returns `None`.
/// Y takes the place of the words it shares a word with, else of the last word.
fn backtrack(text: &str) -> Option<String> {
    let meant = "(?:ich mein(?:e|te)|i mean(?:t)?)";
    let pattern = format!(r"\s*[,–—]\s*(?:(?:äh|ähm|uh|um)\s*,?\s*)?(?:(?:nein|nee|no)\s*,\s*({meant}\s*,?\s+)?|({meant}|besser gesagt|or rather)\s*,?\s+)");
    for found in regex(&pattern).captures_iter(text).flatten() {
        let marker = found.get(0).unwrap().range();
        let explicit = found.get(1).is_some() || found.get(2).is_some();
        let clause = text[..marker.start].rfind(['.', '!', '?', ';', ':', '\n']).map_or(0, |at| at + 1);
        let end = text[marker.end..].find(['.', ',', ';', '!', '?', ':', '\n']).map_or(text.len(), |at| marker.end + at);
        let fix = keys(&text[marker.end..end]);
        let before = words(text, clause..marker.start);
        if fix.is_empty() || before.is_empty() {
            continue;
        }
        let old: Vec<String> = before.iter().map(|range| keys(&text[range.clone()]).concat()).collect();
        // Align on a shared word: "5 pm, no, 6 pm" replaces "5 pm", not only "pm".
        let cut = fix.iter().enumerate().find_map(|(offset, word)| old.iter().rposition(|other| other == word)?.checked_sub(offset));
        let limit = if explicit { 6 } else { 2 };
        if cut.is_none() && !(fix.len() <= limit && before.len() > fix.len()) {
            continue;
        }
        let start = before[cut.unwrap_or(before.len() - 1)].start;
        let rest = &text[marker.end..];
        return Some(format!("{}{}", &text[..start], if start == clause { capitalized(rest) } else { rest.into() }));
    }
    None
}

/// "Scratch that" and "streich das" delete the sentence before them.
fn scratch(mut text: String) -> String {
    let pattern = regex(r"(?:^|[.!?,]\s+|\n)\s*(?:scratch that|streiche? das)[.!?,]?\s*");
    while let Ok(Some(found)) = pattern.find(&text) {
        let marker = found.range();
        let start = text[..marker.start].rfind(['.', '!', '?', '\n']).map_or(0, |at| at + 1);
        let head = text[..start].trim_matches([' ', '\t']);
        let gap = if head.is_empty() || marker.end == text.len() { "" } else { " " };
        text = format!("{head}{gap}{}", &text[marker.end..]);
    }
    text
}

#[cfg(test)]
mod tests {
    use super::*;

    // The same cases as checkFormat() in Sources/Talky/main.swift.
    #[test]
    fn polished() {
        for (spoken, written) in [
            ("Wir treffen uns am Dienstag, nein, Mittwoch.", "Wir treffen uns am Mittwoch."),
            ("Wir treffen uns am Dienstag, nein, am Mittwoch um fünf.", "Wir treffen uns am Mittwoch um fünf."),
            ("Let's meet at 5 pm, no, 6 pm.", "Let's meet at 6 pm."),
            ("Send it to Anna, I mean Maria.", "Send it to Maria."),
            ("Das war ein Fehler. Streich das. Wir machen weiter.", "Wir machen weiter."),
            ("First sentence. Scratch that.", ""),
            ("Ich brauche drei Dinge: erstens Milch, zweitens Brot und drittens Butter.", "Ich brauche drei Dinge:\n1. Milch\n2. Brot\n3. Butter"),
            ("First, buy milk. Second, call mom. Third, sleep.", "1. Buy milk\n2. Call mom\n3. Sleep"),
            ("Punkt eins, Angebot schreiben. Punkt zwei, Rechnung senden.", "1. Angebot schreiben\n2. Rechnung senden"),
        ] {
            assert_eq!(lists(&corrections(spoken)), written, "{spoken}");
        }
        for literal in [
            "Nein, das stimmt nicht.", "Ich meine, das passt.", "Er sagte, nein, das geht nicht.", "Kommst du mit? Nein, ich bleibe hier.",
            "Das ist, ich meine, wirklich gut.", "The first time I waited a second.", "Erstens kommt es anders.",
            "Zweitens ist das egal, erstens auch.", "Am 3. Mai 2026 um 14:30 Uhr bei Dr. Wodlei.", "let x = first(of: second)",
        ] {
            assert_eq!(lists(&corrections(literal)), literal);
        }
    }

    #[test]
    fn styles() {
        assert_eq!(Style::Formal.apply("das passt"), "Das passt.");
        assert_eq!(Style::Casual.apply("Das passt."), "Das passt");
        assert_eq!(Style::Lower.apply("Das Passt."), "das passt");
        assert_eq!(Style::Plain.apply("Warte..."), "Warte...");
        assert_eq!(Style::Casual.apply("Warte..."), "Warte...");
    }

    #[test]
    fn snippets() {
        let snippet = |trigger: &str, text: &str| Snippet { trigger: trigger.into(), text: text.into() };
        let snippets = [
            snippet("meine Signatur", "Viele Grüße\nFelix"), snippet("Signatur", "meine Signatur."),
            snippet("Adresse", "Hauptstraße 1"), snippet("  ", "leer"),
        ];
        for (spoken, written) in [
            ("Meine Signatur.", "Viele Grüße\nFelix"), ("Hier kommt meine Signatur, danke.", "Hier kommt Viele Grüße\nFelix, danke."),
            ("Signatur.", "meine Signatur."), ("Bitte die Signatur. Danke", "Bitte die meine Signatur. Danke"),
            ("Signaturen sind toll", "Signaturen sind toll"), ("Die Adresse, bitte.", "Die Hauptstraße 1, bitte."), ("Nichts davon.", "Nichts davon."),
        ] {
            assert_eq!(expand(spoken, &snippets), written, "{spoken}");
        }
    }
}
