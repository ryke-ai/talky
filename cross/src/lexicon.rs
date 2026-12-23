use fancy_regex::{NoExpand, Regex, escape};
use serde::{Deserialize, Serialize};

/// A word Talky should spell this way, with the spellings it replaces.
#[derive(Serialize, Deserialize, Clone, PartialEq, Debug)]
pub struct Term {
    pub word: String,
    #[serde(default)]
    pub heard: Vec<String>,
}

fn bare(word: &str) -> &str {
    word.trim_matches(|c: char| !c.is_alphanumeric())
}

/// Applies the dictionary: known mishearings first, then the casing of listed words.
/// Unlike the Mac app it leaves near misses alone, because it has no spell checker to ask.
pub fn correct(text: &str, terms: &[Term]) -> String {
    let mut text = text.to_string();
    for term in terms {
        for heard in term.heard.iter().filter(|heard| !heard.trim().is_empty()) {
            let pattern = format!(r"(?i)(?<![\p{{L}}\p{{N}}]){}(?![\p{{L}}\p{{N}}])", escape(heard));
            if let Ok(pattern) = Regex::new(&pattern) {
                text = pattern.replace_all(&text, NoExpand(&term.word)).into_owned();
            }
        }
    }
    let cased = |word: &str| {
        let lower = word.to_lowercase();
        terms.iter().map(|term| term.word.as_str()).find(|term| word.chars().count() >= 4 && *term != word && *term != lower && term.to_lowercase() == lower)
    };
    text.split(' ').map(|token| {
        let word = bare(token);
        cased(word).map_or(token.to_string(), |term| token.replace(word, term))
    }).collect::<Vec<_>>().join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    // The replacement cases of checkLexicon() in Sources/Talky/main.swift.
    #[test]
    fn corrects() {
        let term = |word: &str, heard: &[&str]| Term { word: word.into(), heard: heard.iter().map(|&heard| heard.into()).collect() };
        let terms = [term("Talky", &["Talkie", "Torky"]), term("Cloudlei", &["Cloud lay"])];
        assert_eq!(correct("Das ist talkie, oder Torky? Cloud Lay und Talkies.", &terms), "Das ist Talky, oder Talky? Cloudlei und Talkies.");
        assert_eq!(correct("Kein Treffer hier.", &[]), "Kein Treffer hier.");
        assert_eq!(correct("Mit TALKY und cloudlei, nicht mit Talk.", &terms), "Mit Talky und Cloudlei, nicht mit Talk.");
        assert_eq!(correct("Preis: $1", &[term("$1", &["ein Dollar"])]), "Preis: $1");
    }
}
