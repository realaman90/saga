//! Opens an ordinary and a private window in each browser on this computer, and looks at them the
//! way Saga would. Can it tell them apart? Does it see that a field is for a password, and does the
//! password stay unread? It uses fresh, empty browser profiles and a page of its own, and closes
//! only what it opened.
//!
//!     saga-probe                  every browser, in English
//!     saga-probe languages        what a private window is called in each of Saga's languages

mod browsers;
mod page;
mod side;
#[cfg(target_os = "linux")]
#[path = "linux.rs"]
mod system;
#[cfg(windows)]
#[path = "windows.rs"]
mod system;
#[cfg(not(any(windows, target_os = "linux")))]
mod system {
    use crate::Look;
    pub fn prepare() {}
    pub fn look(_: &str) -> Result<Vec<Look>, String> {
        Err("This test is for Windows and Linux.".into())
    }
    pub fn also() -> Vec<(String, Result<String, String>)> {
        Vec::new()
    }
}

use std::time::{Duration, Instant};

use browsers::Browser;
use side::Side;

/// What can be seen of one browser window from outside.
#[derive(Debug, Default, Clone)]
pub struct Look {
    pub title: String,
    /// The name it gives to a screen reader. Not always the same as the title.
    pub name: String,
    /// Names of the parts around the page, without tabs and links: "button: Incognito".
    pub around: Vec<String>,
    /// Other marks of the window itself, such as its place in the taskbar.
    pub marks: Vec<String>,
    pub fields: Vec<Field>,
    /// Everything on the page that can be read as text.
    pub page: String,
    /// The list was too long, or a part didn't answer.
    pub cut: bool,
    pub took: Duration,
}

#[derive(Debug, Default, Clone)]
pub struct Field {
    pub name: String,
    pub password: bool,
    /// What can be read out of it, in every way there is.
    pub value: String,
}

const LANGUAGES: [&str; 7] = ["en", "sv", "fi", "da", "fr", "hi", "es"];

fn main() {
    let languages = std::env::args().nth(1).as_deref() == Some("languages");
    system::prepare();
    let server = page::serve();
    let mut wrong = Vec::new();
    let mut table = String::from(
        "| Browser | Private window | Ordinary window | Password field | Password text |\n|---|---|---|---|---|\n",
    );

    for browser in browsers::here() {
        for language in if languages && browser.speaks { &LANGUAGES[..] } else { &LANGUAGES[..1] } {
            let who = if languages { format!("{} ({language})", browser.name) } else { browser.name.to_string() };
            println!("\n=== {who}");
            let found = visit(&browser, language, server);
            for look in &found {
                show(look);
            }
            let one = |word: &str| found.iter().find(|look| look.title.contains(word) || look.name.contains(word));
            let (private, plain) = (one(page::PRIVATE), one(page::PLAIN));
            let told = |look: Option<&Look>, want: Side| match look.map(|look| side::tell(look)) {
                None => "not found".to_string(),
                Some(side) if side == want => "recognized".into(),
                Some(side) => format!("WRONG: {side:?}"),
            };
            let fields: Vec<_> = found.iter().flat_map(|look| &look.fields).collect();
            let secret = fields.iter().filter(|field| field.name.contains(page::SECRET_NAME)).collect::<Vec<_>>();
            let row = [
                told(private, Side::Private),
                told(plain, Side::Plain),
                match (secret.len(), secret.iter().filter(|field| field.password).count()) {
                    (0, _) => "not found".into(),
                    (all, known) if all == known => "recognized".into(),
                    (all, known) => format!("WRONG: {known} of {all}"),
                },
                if secret.is_empty() {
                    "not found".into()
                } else if found.iter().any(|look| look.page.contains(page::SECRET))
                    || fields.iter().any(|field| field.value.contains(page::SECRET))
                {
                    "WRONG: can be read".into()
                } else {
                    "hidden".into()
                },
            ];
            for (what, result) in
                ["private window", "ordinary window", "password field", "password text"].iter().zip(&row)
            {
                if result.starts_with("WRONG") || result == "not found" {
                    wrong.push(format!("{who}: {what}: {result}"));
                }
            }
            table += &format!("| {who} | {} |\n", row.join(" | "));
        }
    }
    if !languages {
        table += "\n| Also | |\n|---|---|\n";
        for (what, result) in system::also() {
            let word = match result {
                Ok(word) => word,
                Err(why) => {
                    wrong.push(format!("{what}: {why}"));
                    format!("WRONG: {why}")
                }
            };
            table += &format!("| {what} | {word} |\n");
        }
    }
    println!("\n{table}");
    if let Ok(summary) = std::env::var("GITHUB_STEP_SUMMARY") {
        let old = std::fs::read_to_string(&summary).unwrap_or_default();
        let _ = std::fs::write(summary, format!("{old}\n{table}"));
    }
    for line in &wrong {
        println!("✗ {line}");
    }
    std::process::exit(if wrong.is_empty() { 0 } else { 1 });
}

/// Opens both windows in one browser, waits until both pages are there, and looks.
fn visit(browser: &Browser, language: &str, server: u16) -> Vec<Look> {
    let mut last = Vec::new();
    // Some browsers only show their page to others when they are asked to. Saga has to know which.
    for asked in [false, true] {
        if asked && browser.ask.is_empty() {
            break;
        }
        let open = browser.open(language, server, asked);
        let end = Instant::now() + Duration::from_secs(25);
        while Instant::now() < end {
            std::thread::sleep(Duration::from_millis(700));
            match system::look(page::TITLE) {
                Ok(found) => last = found,
                Err(why) => println!("  couldn't look: {why}"),
            }
            if last.len() >= 2
                && last.iter().all(|look| look.fields.iter().any(|field| field.name.contains(page::SECRET_NAME)))
            {
                // One more time when everything has settled.
                std::thread::sleep(Duration::from_millis(800));
                last = system::look(page::TITLE).unwrap_or(last);
                println!(
                    "  shows its page {}",
                    if asked { "only when started with an extra word" } else { "by itself" }
                );
                drop(open);
                return last;
            }
        }
        println!("  {} windows, and not every field was there in time", last.len());
        drop(open);
    }
    last
}

fn show(look: &Look) {
    println!("--- {:?}", side::tell(look));
    println!("  title: {}\n  name:  {}\n  marks: {}", look.title, look.name, look.marks.join(" · "));
    println!("  looked in {} ms{}", look.took.as_millis(), if look.cut { ", not to the end" } else { "" });
    for part in look.around.iter().take(60) {
        println!("  around: {part}");
    }
    for field in &look.fields {
        println!("  field: {:?} password={} reads {:?}", field.name, field.password, field.value);
    }
    println!("  page: {:?}", look.page.chars().take(200).collect::<String>());
}
