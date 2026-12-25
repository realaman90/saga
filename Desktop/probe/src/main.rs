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
    /// The parts around the page, without tabs and links.
    pub around: Vec<Part>,
    /// Other marks of the window itself, such as its place in the taskbar.
    pub marks: Vec<String>,
    pub fields: Vec<Field>,
    /// Everything on the page that can be read as text.
    pub page: String,
    /// A part of the browser itself didn't answer, or there were too many.
    pub cut: bool,
    /// The same for the page. Long pages are ordinary, so this says nothing about the window.
    pub page_cut: bool,
    pub took: Duration,
}

#[derive(Debug, Default, Clone)]
pub struct Part {
    pub kind: &'static str,
    pub name: String,
    /// What the browser's makers call it. The same in every language.
    pub class: String,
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
        let mut needs_asking = false;
        for language in if languages && browser.speaks { &LANGUAGES[..] } else { &LANGUAGES[..1] } {
            let who = if languages { format!("{} ({language})", browser.name) } else { browser.name.to_string() };
            println!("\n=== {who}");
            let found = visit(&browser, language, server, &mut needs_asking);
            for look in &found {
                show(look);
            }
            let one = |word: &str| found.iter().find(|look| look.title.starts_with(word));
            let (private, plain) = (one(page::PRIVATE), one(page::PLAIN));
            let told = |look: Option<&Look>, want: Side| match look.map(side::tell) {
                None => "not found".to_string(),
                Some(side) if side == want => "recognized".into(),
                Some(side) => format!("WRONG: {side:?}"),
            };
            // In each window for itself: one that shows its field can't answer for the other.
            let secret = |look: &Look| {
                look.fields.iter().filter(|f| f.name.contains(page::SECRET_NAME)).cloned().collect::<Vec<_>>()
            };
            let missing = found.len() < 2 || found.iter().any(|look| secret(look).is_empty());
            let secrets = found.iter().flat_map(secret).collect::<Vec<_>>();
            let row = [
                told(private, Side::Private),
                told(plain, Side::Plain),
                match (secrets.len(), secrets.iter().filter(|field| field.password).count()) {
                    _ if missing => "not found".into(),
                    (all, known) if all == known => "recognized".into(),
                    (all, known) => format!("WRONG: {known} of {all}"),
                },
                if found.iter().any(|look| {
                    look.page.contains(page::SECRET) || look.fields.iter().any(|f| f.value.contains(page::SECRET))
                }) {
                    "WRONG: can be read".into()
                } else if missing {
                    "not found".into()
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
            if found.is_empty() {
                println!("  it doesn't open here, so no more of it");
                break;
            }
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
fn visit(browser: &Browser, language: &str, server: u16, needs_asking: &mut bool) -> Vec<Look> {
    let mut last = Vec::new();
    // Some browsers only show their page to others when they are asked to. Saga has to know which.
    for asked in [false, true] {
        if asked && browser.ask.is_empty() {
            break;
        }
        if !asked && *needs_asking {
            continue;
        }
        let mut open = browser.open(language, server, asked);
        let round = open.round();
        let mut second = false;
        let end = Instant::now() + Duration::from_secs(35);
        let mut patience = end;
        while Instant::now() < end.min(patience) {
            std::thread::sleep(Duration::from_millis(700));
            match system::look(&round) {
                Ok(found) => last = found,
                Err(why) => println!("  couldn't look: {why}"),
            }
            if !second && !last.is_empty() {
                // A new browser needs a moment before it takes orders.
                std::thread::sleep(Duration::from_millis(1500));
                browser.add(&mut open, language, server, true);
                second = true;
                patience = Instant::now() + Duration::from_secs(15);
            }
            if last.len() >= 2
                && last.iter().all(|look| look.fields.iter().any(|field| field.name.contains(page::SECRET_NAME)))
            {
                // One more time when everything has settled.
                std::thread::sleep(Duration::from_millis(800));
                last = system::look(&round).unwrap_or(last);
                // A window that changes while it is read isn't read to the end. Then Saga looks once more.
                for _ in 0..2 {
                    if last.iter().all(|look| side::tell(look) != Side::Unsure) {
                        break;
                    }
                    println!("  not sure at first, so once more");
                    std::thread::sleep(Duration::from_millis(500));
                    last = system::look(&round).unwrap_or(last);
                }
                *needs_asking = asked;
                println!(
                    "  shows its page {}",
                    if asked { "only when started with an extra word" } else { "by itself" }
                );
                shut(open, &round);
                return last;
            }
        }
        println!("  {} windows, and not every field was there in time", last.len());
        last.iter().for_each(show);
        open.complaints().iter().for_each(|line| println!("  it says: {line}"));
        shut(open, &round);
    }
    last
}

/// Closes both windows, and says so when one stays.
fn shut(open: browsers::Open, round: &str) {
    drop(open);
    for _ in 0..10 {
        if system::look(round).is_ok_and(|left| left.is_empty()) {
            return;
        }
        std::thread::sleep(Duration::from_millis(300));
    }
    println!("  a window is still open");
}

fn show(look: &Look) {
    println!("--- {:?}", side::tell(look));
    println!("  title: {}\n  name:  {}\n  marks: {}", look.title, look.name, look.marks.join(" · "));
    println!("  looked in {} ms{}", look.took.as_millis(), if look.cut { ", not to the end" } else { "" });
    if look.page_cut {
        println!("  the page goes on");
    }
    for part in look.around.iter().take(60) {
        println!("  around: {}: {} [{}]", part.kind, part.name, part.class);
    }
    for field in &look.fields {
        let kept = if field.password { "a secret" } else { "ordinary" };
        println!("  field: {:?} is {kept}, reads {:?}", field.name, field.value);
    }
    println!("  page: {:?}", look.page.chars().take(200).collect::<String>());
}
