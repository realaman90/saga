//! Is this window private? Only what the browser itself says counts, never what a page says.
//!
//! A browser says it in the person's own language. So the first signs need no words: Firefox marks
//! the window and a button of it, and Chrome ends the window's name with what its profile button
//! says, "(Inkognito)" with "Inkognito". The words come after that, for whatever does it otherwise.

use crate::Look;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Side {
    Plain,
    Private,
    /// It didn't answer in full. Then it counts as private.
    Unsure,
}

/// As Chrome, Edge and Firefox write it in the languages Saga speaks, in small letters.
const WORDS: [&str; 13] = [
    "incognito",
    "inkognito",
    "incógnito",
    "navigation privée",
    "गुप्त",
    "inprivate",
    "private browsing",
    "private window",
    "privat surfning",
    "privat browsing",
    "yksityinen selaus",
    "navegación privada",
    "निजी ब्राउज़िंग",
];

fn says(text: &str) -> bool {
    WORDS.iter().any(|word| text.contains(word))
}

/// "Page - Google Chrome (Incognito)" ends in "incognito".
fn bracket(name: &str) -> Option<String> {
    let inside = name.trim_end().strip_suffix([')', ']'])?;
    Some(inside.rsplit(['(', '[']).next()?.trim().to_lowercase()).filter(|word| !word.is_empty())
}

pub fn tell(look: &Look) -> Side {
    let class = |part: &&crate::Part, name: &str| part.class.split(' ').any(|class| class.ends_with(name));
    let badge = look.around.iter().find(|part| class(part, "AvatarToolbarButton")).map(|part| part.name.to_lowercase());
    let root = look.around.iter().find(|part| class(part, "BrowserRootView")).map(|part| part.name.as_str());

    let marked = look.marks.iter().any(|mark| mark.ends_with(";PrivateBrowsingAUMID"))
        || look.around.iter().any(|part| class(&part, "private-browsing-indicator-button"));
    let names = || [Some(look.title.as_str()), Some(look.name.as_str()), root].into_iter().flatten();
    let named = names().any(|name| {
        let end = bracket(name);
        // The page chooses the first part, so only what comes after the last dash is the browser's.
        let dash = [" - ", " – ", " — "].iter().filter_map(|dash| name.rfind(dash)).max();
        let tail = dash.and_then(|at| name.get(at..));
        end.as_ref().is_some_and(|word| says(word) || badge.as_ref() == Some(word))
            || tail.is_some_and(|tail| says(&tail.to_lowercase()))
            || [" - ", " – ", " — "]
                .iter()
                .any(|dash| name.split(dash).skip(1).any(|part| part.starts_with("[InPrivate]")))
    });
    // It ends as a private window of Chrome does, in a language Saga doesn't know, and the button
    // that would settle it is missing. Or the window has no name at all.
    let open = badge.is_none() && (names().any(|name| bracket(name).is_some()) || root.is_some_and(str::is_empty));
    let labelled = badge.as_deref().is_some_and(says)
        || look
            .around
            .iter()
            .any(|part| ["button", "text"].contains(&part.kind) && WORDS.contains(&part.name.to_lowercase().as_str()));

    if marked || named || labelled {
        Side::Private
    } else if look.cut || open || look.around.iter().filter(|part| part.kind == "button").count() < 4 {
        Side::Unsure
    } else {
        Side::Plain
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Part;

    fn window(title: &str, marks: &[&str], parts: &[(&'static str, &str, &str)]) -> Look {
        let usual = [
            ("button", "Back", "BackForwardButton"),
            ("button", "Reload", "ReloadButton"),
            ("button", "Close", ""),
            ("button", "New Tab", ""),
        ];
        Look {
            title: title.into(),
            name: title.into(),
            marks: marks.iter().map(|mark| mark.to_string()).collect(),
            around: usual
                .iter()
                .chain(parts)
                .map(|&(kind, name, class)| Part { kind, name: name.into(), class: class.into() })
                .collect(),
            ..Default::default()
        }
    }
    fn chrome(root: &str, badge: &str) -> Look {
        let title = root.rsplit_once(" (").map_or(root, |(title, _)| title);
        window(title, &[], &[("other", root, "BrowserRootView"), ("button", badge, "AvatarToolbarButton")])
    }

    /// Read from the real browsers on Windows in December 2026.
    #[test]
    fn chrome_in_every_language_of_saga() {
        for word in ["Incognito", "Inkognito", "Navigation privée", "गुप्त", "Incógnito"] {
            let end = if word == "Incógnito" { "incógnito" } else { word };
            assert_eq!(tell(&chrome(&format!("News - Google Chrome ({end})"), word)), Side::Private, "{word}");
        }
        assert_eq!(tell(&chrome("News - Google Chrome", "You")), Side::Plain);
    }

    #[test]
    fn a_language_saga_does_not_know() {
        assert_eq!(tell(&chrome("ニュース - Google Chrome (シークレット)", "シークレット")), Side::Private);
        assert_eq!(tell(&chrome("Новости - Google Chrome (Инкогнито)", "Инкогнито")), Side::Private);
    }

    #[test]
    fn a_missing_button_is_not_an_answer() {
        let root = "ニュース - Google Chrome (シークレット)";
        assert_eq!(tell(&window("ニュース - Google Chrome", &[], &[("other", root, "BrowserRootView")])), Side::Unsure);
        assert_eq!(tell(&window("News", &[], &[("other", "", "BrowserRootView")])), Side::Unsure);
    }

    #[test]
    fn a_page_can_not_call_itself_private() {
        assert_eq!(tell(&chrome("How [InPrivate] works - Google Chrome", "You")), Side::Plain);
        assert_eq!(tell(&chrome("Incognito, explained (Incognito) - Google Chrome", "You")), Side::Plain);
    }

    #[test]
    fn edge_and_firefox() {
        for title in ["News - [InPrivate] - Microsoft Edge", "News - [InPrivate]: Microsoft Edge"] {
            assert_eq!(tell(&window(title, &[], &[])), Side::Private);
        }
        assert_eq!(
            tell(&window(
                "News - Profile 1 - Microsoft Edge",
                &[],
                &[("button", "Profile 1", "EdgeAvatarToolbarButton")]
            )),
            Side::Plain
        );
        assert_eq!(tell(&window("News — Mozilla Firefox Private Browsing", &[], &[])), Side::Private);
        assert_eq!(tell(&window("News — Mozilla Firefox", &["taskbar 308046B0AF4A39CB"], &[])), Side::Plain);
        // In a language Saga doesn't know, by its two marks.
        assert_eq!(
            tell(&window("ニュース — Firefox", &["taskbar 308046B0AF4A39CB;PrivateBrowsingAUMID"], &[])),
            Side::Private
        );
        assert_eq!(
            tell(&window(
                "ニュース — Firefox",
                &[],
                &[("button", "…", "private-browsing-indicator-button toolbarbutton-1")]
            )),
            Side::Private
        );
    }

    #[test]
    fn a_page_about_private_windows_is_not_one() {
        for title in [
            "How to use Incognito - Google Chrome",
            "What is (Incognito) - Google Chrome",
            "Private Browsing — Mozilla Firefox",
        ] {
            assert_eq!(tell(&window(title, &[], &[("button", "New Incognito window", "")])), Side::Plain, "{title}");
        }
    }

    #[test]
    fn no_full_answer_is_no_plain_window() {
        assert_eq!(tell(&Look { cut: true, ..window("News - Google Chrome", &[], &[]) }), Side::Unsure);
        assert_eq!(tell(&Look { title: "News - Google Chrome".into(), ..Default::default() }), Side::Unsure);
    }
}
