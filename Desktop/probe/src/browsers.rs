//! Which browsers are here, and how to open two windows in one of them.

use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::time::Duration;

pub struct Browser {
    pub name: &'static str,
    program: PathBuf,
    kind: Kind,
    /// The extra word that makes it show its page to others.
    pub ask: &'static str,
    /// It can be started in another language.
    pub speaks: bool,
}

#[derive(Clone, Copy, PartialEq)]
enum Kind {
    Chrome,
    Edge,
    Firefox,
}

#[cfg(windows)]
const PLACES: [(&str, Kind, &str); 4] = [
    ("Chrome", Kind::Chrome, r"Google\Chrome\Application\chrome.exe"),
    ("Edge", Kind::Edge, r"Microsoft\Edge\Application\msedge.exe"),
    ("Firefox", Kind::Firefox, r"Mozilla Firefox\firefox.exe"),
    ("Brave", Kind::Chrome, r"BraveSoftware\Brave-Browser\Application\brave.exe"),
];
#[cfg(not(windows))]
const PLACES: [(&str, Kind, &str); 5] = [
    ("Chrome", Kind::Chrome, "google-chrome"),
    ("Edge", Kind::Edge, "microsoft-edge"),
    ("Firefox", Kind::Firefox, "firefox"),
    ("Chromium", Kind::Chrome, "chromium"),
    ("Brave", Kind::Chrome, "brave-browser"),
];

fn folders() -> Vec<PathBuf> {
    if cfg!(windows) {
        ["ProgramFiles", "ProgramFiles(x86)", "LOCALAPPDATA"]
            .iter()
            .filter_map(std::env::var_os)
            .map(PathBuf::from)
            .collect()
    } else {
        std::env::var_os("PATH").map(|path| std::env::split_paths(&path).collect()).unwrap_or_default()
    }
}

pub fn here() -> Vec<Browser> {
    PLACES
        .iter()
        .filter_map(|&(name, kind, place)| {
            let program = folders().into_iter().map(|folder| folder.join(place)).find(|file| file.is_file());
            if program.is_none() {
                println!("{name} isn't here.");
            }
            let firefox = kind == Kind::Firefox;
            Some(Browser {
                name,
                program: program?,
                kind,
                ask: if firefox { "" } else { "--force-renderer-accessibility" },
                speaks: !firefox,
            })
        })
        .collect()
}

/// The windows of one round. They close when this goes away.
pub struct Open {
    started: Vec<Child>,
    profile: PathBuf,
    count: usize,
    asked: bool,
}

impl Open {
    /// The end of the title of every page in this round.
    pub fn round(&self) -> String {
        crate::page::round_name(&self.count.to_string())
    }

    /// What the browser wrote when it didn't work. The end of it.
    pub fn complaints(&self) -> Vec<String> {
        let all = std::fs::read(self.profile.join("complaints")).unwrap_or_default();
        let all =
            String::from_utf8_lossy(&all).lines().map(|line| line.chars().take(300).collect()).collect::<Vec<_>>();
        all[all.len().saturating_sub(12)..].to_vec()
    }
}

impl Browser {
    /// Starts it with an empty profile and an ordinary window.
    pub fn open(&self, language: &str, server: u16, asked: bool) -> Open {
        static COUNT: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
        let count = COUNT.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let profile = std::env::temp_dir().join(format!("saga-probe-{}-{count}", std::process::id()));
        std::fs::create_dir_all(&profile).expect("a folder for the profile");
        if self.kind == Kind::Firefox {
            // An empty profile starts with a welcome page and questions.
            let quiet = [
                "browser.aboutwelcome.enabled",
                "browser.preonboarding.enabled",
                "browser.shell.checkDefaultBrowser",
                "datareporting.policy.dataSubmissionEnabled",
                "datareporting.healthreport.uploadEnabled",
                "app.normandy.enabled",
                "app.update.auto",
            ];
            let mut words: String = quiet.iter().map(|name| format!("user_pref(\"{name}\", false);\n")).collect();
            words += "user_pref(\"browser.startup.homepage_override.mstone\", \"ignore\");\n";
            std::fs::write(profile.join("user.js"), words).expect("settings for the profile");
        }
        let mut open = Open { started: Vec::new(), profile, count, asked };
        self.add(&mut open, language, server, false);
        open
    }

    /// One more window out of the same browser, as a person would open it. The browser has to be
    /// there already, or it starts a second time.
    pub fn add(&self, open: &mut Open, language: &str, server: u16, private: bool) {
        let (profile, count) = (&open.profile, open.count);
        {
            let mut run = Command::new(&self.program);
            let page = format!("http://127.0.0.1:{server}/{}/{count}", if private { "two" } else { "one" });
            if self.kind == Kind::Firefox {
                // On Windows the program that is started leaves at once, and the browser stays.
                if cfg!(windows) {
                    run.arg("-wait-for-browser");
                }
                run.arg("-profile").arg(profile).arg(if private { "-private-window" } else { "-new-window" }).arg(page);
            } else {
                run.arg(format!("--user-data-dir={}", profile.display()))
                    .args(["--no-first-run", "--no-default-browser-check", "--disable-sync", "--new-window"])
                    .arg(format!("--lang={language}"));
                run.env("LANGUAGE", language);
                if open.asked {
                    run.arg(self.ask);
                }
                if private {
                    run.arg(if self.kind == Kind::Edge { "--inprivate" } else { "--incognito" });
                }
                run.arg(page);
            }
            #[cfg(unix)]
            std::os::unix::process::CommandExt::process_group(&mut run, 0);
            let complaints = std::fs::OpenOptions::new().create(true).append(true).open(profile.join("complaints"));
            let run = run.stdin(Stdio::null()).stdout(Stdio::null());
            let run = run.stderr(complaints.map_or_else(|_| Stdio::null(), Stdio::from));
            open.started.push(run.spawn().expect("the browser starts"));
        }
    }
}

impl Drop for Open {
    fn drop(&mut self) {
        for child in &mut self.started {
            let id = child.id();
            #[cfg(windows)]
            let _ = Command::new("taskkill").args(["/F", "/T", "/PID", &id.to_string()]).output();
            #[cfg(unix)]
            let _ = Command::new("kill").args(["-KILL", "--", &format!("-{id}")]).output();
            let _ = child.kill();
            let _ = child.wait();
        }
        // The files are free again a moment after the browser is gone.
        for _ in 0..10 {
            std::thread::sleep(Duration::from_millis(300));
            if std::fs::remove_dir_all(&self.profile).is_ok() {
                break;
            }
        }
    }
}
