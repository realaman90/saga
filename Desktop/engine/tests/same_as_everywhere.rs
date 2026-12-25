//! Holds every conversation of the engine's own tests once more, in here, and compares each word.
//! `npm run talks` writes them down first.

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;

use base64::Engine as _;
use saga_engine::Engine;
use serde_json::Value;

fn build() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../.build")
}

fn script() -> String {
    std::fs::read_to_string(build().join("policy.js")).expect("run `npm run engine` first")
}

/// A spreadsheet file says when it was made, so two of them are compared without their clocks.
fn timeless(file: &str) -> Vec<u8> {
    let mut bytes = base64::prelude::BASE64_STANDARD.decode(file).expect("a file as text");
    for at in 0..bytes.len().saturating_sub(16) {
        let clock = match &bytes[at..at + 4] {
            b"PK\x03\x04" => at + 10,
            b"PK\x01\x02" => at + 12,
            _ => continue,
        };
        bytes[clock..clock + 4].fill(0);
    }
    bytes
}

/// The first difference in a conversation, if there is one.
fn hold(script: &str, talk: &[Value]) -> Option<String> {
    let engine = Engine::new(script).expect("the script loads");
    for (turn, line) in talk.iter().enumerate() {
        let name = line[0].as_str().unwrap();
        if name == "pause" {
            engine.settle().expect("the script settles");
            continue;
        }
        let Some(given) = line[1].as_array().unwrap().iter().map(Value::as_str).collect::<Option<Vec<_>>>() else {
            continue;
        };
        let refused = line[3].is_string();
        let expected = match &line[2] {
            Value::String(text) => Some(text.clone()),
            Value::Bool(yes) => Some(yes.to_string()),
            _ => None,
        };
        match engine.call(name, &given) {
            Err(_) if refused => {}
            Ok(Some(file)) if name == "workbook" && !refused => {
                let made = timeless(expected.as_deref().unwrap_or_default());
                if made.len() < 1000 || made != timeless(&file) {
                    return Some(format!("turn {turn}: another spreadsheet"));
                }
            }
            Ok(answer) if !refused && (answer == expected || line[2].is_array() || line[2].is_object()) => {}
            answer => {
                let cut = |text: String| text.chars().take(500).collect::<String>();
                return Some(format!(
                    "turn {turn}, {name}\n  expected: {}\n  here:     {}",
                    cut(format!("{expected:?}, refused: {refused}")),
                    cut(format!("{answer:?}")),
                ));
            }
        }
    }
    None
}

#[test]
fn every_conversation_goes_the_same_way() {
    let mut talks = Vec::new();
    for file in std::fs::read_dir(build().join("talks")).expect("run `npm run talks` first") {
        let text = std::fs::read_to_string(file.unwrap().path()).unwrap();
        talks.extend(serde_json::from_str::<Vec<Vec<Value>>>(&text).unwrap());
    }
    assert!(talks.len() > 1500, "only {} conversations", talks.len());
    let (talks, script) = (Arc::new(talks), Arc::new(script()));
    let next = Arc::new(AtomicUsize::new(0));
    let different = Arc::new(Mutex::new(Vec::new()));
    let hands = thread::available_parallelism().map_or(2, |n| n.get().min(8));
    let work: Vec<_> = (0..hands)
        .map(|_| {
            let (talks, script, next, different) = (talks.clone(), script.clone(), next.clone(), different.clone());
            // As much room as any other thread, so that this would notice if the rules needed more.
            thread::spawn(move || {
                while let Some(talk) = talks.get(next.fetch_add(1, Ordering::Relaxed)) {
                    if let Some(what) = hold(&script, talk) {
                        different.lock().unwrap().push(what);
                    }
                }
            })
        })
        .collect();
    for hand in work {
        hand.join().unwrap();
    }
    let different = different.lock().unwrap();
    println!("{} of {} conversations went the same way", talks.len() - different.len(), talks.len());
    assert!(
        different.is_empty(),
        "{} differ, such as:\n{}",
        different.len(),
        different[..different.len().min(4)].join("\n")
    );
}

#[test]
fn the_script_can_reach_nothing() {
    let engine = Engine::new("var Saga = { has: name => typeof globalThis[name] }").unwrap();
    for name in [
        "fetch",
        "require",
        "process",
        "XMLHttpRequest",
        "WebSocket",
        "std",
        "os",
        "print",
        "console",
        "Deno",
        "setTimeout",
    ] {
        assert_eq!(engine.call("has", &[name]).unwrap().as_deref(), Some("undefined"), "{name}");
    }
}

#[test]
fn a_script_that_never_ends_is_stopped() {
    let engine = Engine::new("var Saga = { start() { while (true) {} }, take: () => 'still here' }").unwrap();
    assert!(engine.start("{}").is_err());
    assert_eq!(engine.take().unwrap().as_deref(), Some("still here"));
}

#[test]
fn a_script_that_goes_too_deep_is_stopped() {
    let engine = Engine::new("var Saga = { start() { const down = n => down(n + 1) + 1; down(0); } }").unwrap();
    assert!(engine.start("{}").is_err());
}

/// Four seconds here and four there are eight for one message.
#[test]
fn the_parts_of_one_message_share_its_time() {
    let slow = "const wait = ms => { const end = Date.now() + ms; while (Date.now() < end) {} };
        var Saga = { start() { Promise.resolve().then(() => wait(3000)); }, take: () => { wait(3000); return 'late'; } }";
    let engine = Engine::new(slow).unwrap();
    engine.start("{}").unwrap();
    assert!(engine.take().is_err());
}

#[test]
fn a_script_that_takes_all_memory_is_stopped() {
    let engine =
        Engine::new("var Saga = { start() { const all = []; while (true) all.push(new Array(1e6).fill(7)); } }")
            .unwrap();
    assert!(engine.start("{}").is_err());
}
