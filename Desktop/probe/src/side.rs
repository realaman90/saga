//! Is this window private? The browser says so in the end of its title, or on a part of its toolbar.

use crate::Look;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Side {
    Plain,
    Private,
    /// Then it counts as private.
    Unsure,
}

const WORDS: [&str; 4] = ["incognito", "inprivate", "private browsing", "private window"];

fn says(text: &str) -> bool {
    let text = text.to_lowercase();
    WORDS.iter().any(|word| text.contains(word))
}

pub fn tell(look: &Look) -> Side {
    // The page chooses the first part of the title, so only the last part is the browser's.
    let tail = |title: &str| {
        let last = title.rsplit([',', '-', '–', '—', '|', '(', '[']).next().unwrap_or_default().to_string();
        title.contains(['-', '–', '—', '(', '[']).then_some(last)
    };
    let titled = [&look.title, &look.name].into_iter().filter_map(|title| tail(title)).any(|last| says(&last));
    let marked =
        look.around.iter().filter(|part| part.starts_with("button: ") || part.starts_with("text: ")).any(|part| {
            // A button that opens a private window doesn't make this one private.
            says(part) && !part.to_lowercase().contains("new ") && !part.to_lowercase().contains("open")
        });
    match (titled || marked, look.cut || look.around.len() < 3) {
        (true, _) => Side::Private,
        (false, true) => Side::Unsure,
        (false, false) => Side::Plain,
    }
}
