//! The page both windows show. It's served from this computer, to this computer only.

use std::io::{Read, Write};
use std::net::TcpListener;
use std::time::Duration;

/// The page's title begins with this. After it comes the round, so that no window of an earlier
/// browser is taken for one of this.
pub const PLAIN: &str = "Saga test one";
pub const PRIVATE: &str = "Saga test two";
pub const SECRET_NAME: &str = "Magic word";
/// Made up. If this can be read anywhere, a real password could be too.
pub const SECRET: &str = "plum-kettle-4471";

pub fn round_name(round: &str) -> String {
    format!("round {round}.")
}

pub fn serve() -> u16 {
    let listener = TcpListener::bind(("127.0.0.1", 0)).expect("a port on this computer");
    let port = listener.local_addr().unwrap().port();
    std::thread::spawn(move || {
        for stream in listener.incoming().flatten() {
            // A browser opens connections ahead and says nothing on them. They may not hold up the next.
            std::thread::spawn(move || {
                let mut stream = stream;
                let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
                let mut asked = [0; 2048];
                let Ok(size) = stream.read(&mut asked) else { return };
                let asked = String::from_utf8_lossy(&asked[..size]);
                // "GET /two/7 HTTP/1.1"
                let round = asked.split(['/', ' ']).nth(3).unwrap_or_default();
                let round: String = round.chars().filter(char::is_ascii_digit).collect();
                let kind = if asked.starts_with("GET /two/") { PRIVATE } else { PLAIN };
                let title = format!("{kind} {}", round_name(&round));
                // As long as a real article, because Saga may not need the end of a page to know the window.
                let long: String = (1..=700).map(|n| format!("<p>Line {n} <a href=\"/one/0\">more</a>")).collect();
                let page = format!(
                    "<!doctype html><html lang=en><meta charset=utf-8><title>{title}</title>\
                     <h1>Hello from the page</h1>\
                     <p><label>Your name <input id=name></label>\
                     <p><label>{SECRET_NAME} <input type=password value=\"{SECRET}\" autocomplete=off></label>{long}</html>"
                );
                let _ = write!(
                    stream,
                    "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{page}",
                    page.len()
                );
            });
        }
    });
    port
}
