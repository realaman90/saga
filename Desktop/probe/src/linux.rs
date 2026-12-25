//! Looks at windows on Linux, through AT-SPI, as a screen reader does.

use std::time::{Duration, Instant};

use atspi::connection::{AccessibilityConnection, set_session_accessibility};
use atspi::proxy::accessible::{AccessibleProxy, ObjectRefExt};
use atspi::proxy::proxy_ext::ProxyExt;
use atspi::{Interface, Role};
use futures_lite::future::{block_on, or};

use crate::{Field, Look, Part};

/// Browsers only build this list when somebody has said that it is wanted.
pub fn prepare() {
    if let Err(why) = block_on(set_session_accessibility(true)) {
        println!("Couldn't ask for the list of windows: {why}");
    }
}

pub fn look(part: &str) -> Result<Vec<Look>, String> {
    let late = async {
        async_io::Timer::after(Duration::from_secs(12)).await;
        Err("nobody answered in time".to_string())
    };
    block_on(or(async { all(part).await.map_err(|error| error.to_string()) }, late))
}

type Error = Box<dyn std::error::Error + Send + Sync>;

async fn all(part: &str) -> Result<Vec<Look>, Error> {
    let bus = AccessibilityConnection::new().await?;
    let talk = bus.connection();
    let mut found = Vec::new();
    for app in bus.root_accessible_on_registry().await?.get_children().await? {
        let Ok(app) = app.into_accessible_proxy(talk).await else { continue };
        let Ok(windows) = app.get_children().await else { continue };
        for window in windows {
            let Ok(window) = window.into_accessible_proxy(talk).await else { continue };
            let name = window.name().await.unwrap_or_default();
            if name.contains(part) {
                found.push(one(talk, &app, window, name).await?);
            }
        }
    }
    Ok(found)
}

async fn attributes(part: &AccessibleProxy<'_>) -> String {
    let mut all: Vec<_> = part
        .get_attributes()
        .await
        .unwrap_or_default()
        .into_iter()
        .map(|(name, value)| format!("{name}={value}"))
        .collect();
    all.sort();
    all.join(",")
}

async fn one(
    talk: &zbus::Connection,
    app: &AccessibleProxy<'_>,
    window: AccessibleProxy<'_>,
    name: String,
) -> Result<Look, Error> {
    let started = Instant::now();
    let mut look = Look { title: name.clone(), name, ..Default::default() };
    look.marks.push(format!("app {}", app.name().await.unwrap_or_default()));
    look.marks.push(attributes(&window).await);
    // First the browser itself, then its pages. A long page may not use up the time for the browser.
    let mut pages = Vec::new();
    let mut waiting: Vec<_> = window.get_children().await?.into_iter().rev().map(|part| (part, 0)).collect();
    let mut left = 1500;
    while let Some((part, depth)) = waiting.pop() {
        if left == 0 || depth > 40 {
            look.cut = true;
            break;
        }
        left -= 1;
        if part.is_null() {
            continue;
        }
        let Ok(part) = part.into_accessible_proxy(talk).await else {
            look.cut = true;
            continue;
        };
        let Ok(role) = part.get_role().await else {
            look.cut = true;
            continue;
        };
        if role == Role::DocumentWeb {
            pages.push(part);
            continue;
        }
        let what = match role {
            Role::Button | Role::ToggleButton | Role::PushButtonMenu => "button",
            Role::Label | Role::Static | Role::Text => "text",
            Role::Entry => "edit",
            Role::MenuItem | Role::Menu | Role::MenuBar => "menu",
            // The name of a page.
            Role::PageTab | Role::Link => continue,
            Role::ToolBar => "toolbar",
            _ => "other",
        };
        // What didn't answer is not the same as what has no name.
        let name = part.name().await.unwrap_or_else(|_| {
            look.cut = true;
            String::new()
        });
        if !name.is_empty() {
            let mut more = part.get_attributes().await.unwrap_or_else(|_| {
                look.cut = true;
                Default::default()
            });
            look.around.push(Part { kind: what, name, class: more.remove("class").unwrap_or_default() });
        }
        match part.get_children().await {
            Ok(inside) => waiting.extend(inside.into_iter().rev().map(|part| (part, depth + 1))),
            Err(_) => look.cut = true,
        }
    }
    for page in pages {
        look.page += &format!("{} ", read(&page).await);
        let mut waiting = page.get_children().await.unwrap_or_default();
        waiting.reverse();
        let mut left = 400;
        while let Some(part) = waiting.pop() {
            if left == 0 {
                look.page_cut = true;
                break;
            }
            left -= 1;
            if part.is_null() {
                continue;
            }
            let Ok(part) = part.into_accessible_proxy(talk).await else {
                look.page_cut = true;
                continue;
            };
            let Ok(role) = part.get_role().await else {
                look.page_cut = true;
                continue;
            };
            let words = read(&part).await;
            if matches!(role, Role::Entry | Role::PasswordText) {
                let name = part.name().await.unwrap_or_default();
                look.fields.push(Field { name, password: role == Role::PasswordText, value: words });
            } else {
                look.page += &format!("{words} ");
            }
            match part.get_children().await {
                Ok(inside) => waiting.extend(inside.into_iter().rev()),
                Err(_) => look.page_cut = true,
            }
        }
    }
    look.took = started.elapsed();
    Ok(look)
}

async fn read(part: &AccessibleProxy<'_>) -> String {
    let Ok(can) = part.get_interfaces().await else { return String::new() };
    if !can.contains(Interface::Text) {
        return String::new();
    }
    let Ok(all) = part.proxies().await else { return String::new() };
    let Ok(text) = all.text().await else { return String::new() };
    text.get_text(0, -1).await.unwrap_or_default()
}

pub fn also() -> Vec<(String, Result<String, String>)> {
    Vec::new()
}
