//! Looks at windows on Windows, through UI Automation, as a screen reader does.

use std::time::{Duration, Instant};

use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::Security::Cryptography::*;
use windows::Win32::Storage::EnhancedStorage::PKEY_AppUserModel_ID;
use windows::Win32::System::Com::*;
use windows::Win32::UI::Accessibility::*;
use windows::Win32::UI::HiDpi::*;
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::Shell::PropertiesSystem::*;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{BOOL, BSTR, Interface, PCWSTR, w};

use crate::{Field, Look, Part};

pub fn prepare() {
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        CoInitializeEx(None, COINIT_MULTITHREADED).ok().expect("COM starts");
    }
}

fn text(value: &BSTR) -> String {
    String::from_utf16_lossy(value)
}

fn automation() -> windows::core::Result<IUIAutomation> {
    unsafe {
        let all: IUIAutomation2 = CoCreateInstance(&CUIAutomation8, None, CLSCTX_INPROC_SERVER)?;
        // A browser that hangs may not take Saga with it.
        all.SetConnectionTimeout(1500)?;
        all.SetTransactionTimeout(1500)?;
        all.cast()
    }
}

fn windows_named(part: &str) -> Vec<(HWND, String)> {
    unsafe extern "system" fn each(window: HWND, list: LPARAM) -> BOOL {
        let list = unsafe { &mut *(list.0 as *mut Vec<HWND>) };
        list.push(window);
        true.into()
    }
    let mut all: Vec<HWND> = Vec::new();
    unsafe {
        let _ = EnumWindows(Some(each), LPARAM(&mut all as *mut _ as isize));
    }
    all.into_iter()
        .filter(|&window| unsafe { IsWindowVisible(window).as_bool() })
        .map(|window| (window, title(window)))
        .filter(|(_, title)| title.contains(part))
        .collect()
}

fn title(window: HWND) -> String {
    let mut text = [0u16; 1024];
    let size = unsafe { GetWindowTextW(window, &mut text) };
    String::from_utf16_lossy(&text[..size.max(0) as usize])
}

pub fn look(part: &str) -> Result<Vec<Look>, String> {
    let all = automation().map_err(|error| error.to_string())?;
    windows_named(part)
        .into_iter()
        .map(|(window, title)| one(&all, window, title).map_err(|error| error.to_string()))
        .collect()
}

fn kind(id: UIA_CONTROLTYPE_ID) -> &'static str {
    #[allow(non_upper_case_globals)]
    match id {
        UIA_ButtonControlTypeId | UIA_SplitButtonControlTypeId => "button",
        UIA_TextControlTypeId => "text",
        UIA_EditControlTypeId => "edit",
        UIA_MenuItemControlTypeId | UIA_MenuBarControlTypeId | UIA_MenuControlTypeId => "menu",
        UIA_TabControlTypeId | UIA_TabItemControlTypeId => "tab",
        UIA_HyperlinkControlTypeId => "link",
        UIA_DocumentControlTypeId => "document",
        UIA_ToolBarControlTypeId => "toolbar",
        UIA_ImageControlTypeId => "image",
        UIA_WindowControlTypeId => "window",
        _ => "other",
    }
}

fn one(all: &IUIAutomation, window: HWND, title: String) -> windows::core::Result<Look> {
    let started = Instant::now();
    let mut look = Look { title, ..Default::default() };
    unsafe {
        let mut class = [0u16; 256];
        let size = GetClassNameW(window, &mut class);
        look.marks.push(format!("class {}", String::from_utf16_lossy(&class[..size.max(0) as usize])));
        if let Ok(store) = SHGetPropertyStoreForWindow::<IPropertyStore>(window)
            && let Ok(value) = store.GetValue(&PKEY_AppUserModel_ID)
        {
            look.marks.push(format!("taskbar {value}"));
        }
        let mut hidden = 0;
        if GetWindowDisplayAffinity(window, &mut hidden).is_ok() {
            look.marks.push(format!("hidden from pictures {hidden}"));
        }
        let root = all.ElementFromHandle(window)?;
        look.name = text(&root.CurrentName()?);
        let walker = all.ControlViewWalker()?;
        let mut left = 1500;
        let mut pages = Vec::new();
        walk(&walker, &root, 0, &mut left, &mut look.cut, &mut |part| {
            let what = kind(part.CurrentControlType()?);
            if what == "document" {
                pages.push(part.clone());
                return Ok(false);
            }
            if what == "tab" {
                // The strip can hold buttons, a tab holds the name of a page.
                return Ok(part.CurrentControlType()? == UIA_TabControlTypeId);
            }
            let name = text(&part.CurrentName()?);
            if !name.is_empty() && what != "window" && what != "link" {
                look.around.push(Part { kind: what, name, class: text(&part.CurrentClassName()?) });
            }
            Ok(true)
        });
        for page in pages {
            if let Ok(words) = page.GetCurrentPatternAs::<IUIAutomationTextPattern>(UIA_TextPatternId) {
                look.page += &text(&words.DocumentRange()?.GetText(4000)?);
            }
            let mut left = 400;
            let fields = &mut look.fields;
            walk(&walker, &page, 0, &mut left, &mut look.page_cut, &mut |part| {
                if part.CurrentControlType()? == UIA_EditControlTypeId {
                    fields.push(Field {
                        name: text(&part.CurrentName()?),
                        password: part.CurrentIsPassword()?.as_bool(),
                        value: values(part),
                    });
                }
                Ok(true)
            });
        }
    }
    look.took = started.elapsed();
    Ok(look)
}

/// Every way in which a field gives away what is in it.
fn values(part: &IUIAutomationElement) -> String {
    let mut found = Vec::new();
    unsafe {
        if let Ok(value) = part.GetCurrentPatternAs::<IUIAutomationValuePattern>(UIA_ValuePatternId) {
            found.push(value.CurrentValue().map(|value| text(&value)).unwrap_or_default());
        }
        if let Ok(old) =
            part.GetCurrentPatternAs::<IUIAutomationLegacyIAccessiblePattern>(UIA_LegacyIAccessiblePatternId)
        {
            found.push(old.CurrentValue().map(|value| text(&value)).unwrap_or_default());
        }
        if let Ok(words) = part.GetCurrentPatternAs::<IUIAutomationTextPattern>(UIA_TextPatternId) {
            found.push(
                words
                    .DocumentRange()
                    .and_then(|range| range.GetText(400))
                    .map(|value| text(&value))
                    .unwrap_or_default(),
            );
        }
    }
    found.join(" | ")
}

type Visit<'a> = dyn FnMut(&IUIAutomationElement) -> windows::core::Result<bool> + 'a;

unsafe fn walk(
    walker: &IUIAutomationTreeWalker,
    from: &IUIAutomationElement,
    depth: usize,
    left: &mut usize,
    cut: &mut bool,
    visit: &mut Visit,
) {
    unsafe {
        let mut next = walker.GetFirstChildElement(from);
        while let Ok(part) = next {
            if *left == 0 || depth > 40 {
                *cut = true;
                return;
            }
            *left -= 1;
            match visit(&part) {
                Ok(true) => walk(walker, &part, depth + 1, left, cut, visit),
                Ok(false) => {}
                Err(_) => *cut = true,
            }
            next = walker.GetNextSiblingElement(&part);
        }
    }
}

pub fn also() -> Vec<(String, Result<String, String>)> {
    vec![
        ("A 4 KB key can be locked away and read again".into(), vault()),
        ("Saga's own drawing stays out of its pictures".into(), uncovered(unseen)),
        ("Saga can type into a field".into(), uncovered(typing)),
    ]
}

fn plain(error: windows::core::Error) -> String {
    error.to_string()
}

/// Windows' own safe for one person on one computer.
fn vault() -> Result<String, String> {
    let key: Vec<u8> = (0..4096u32).map(|n| (n * 7 % 251) as u8).collect();
    let blob = |bytes: &[u8]| CRYPT_INTEGER_BLOB { cbData: bytes.len() as u32, pbData: bytes.as_ptr() as *mut u8 };
    let take = |blob: CRYPT_INTEGER_BLOB| unsafe {
        let bytes = std::slice::from_raw_parts(blob.pbData, blob.cbData as usize).to_vec();
        LocalFree(Some(HLOCAL(blob.pbData as _)));
        bytes
    };
    unsafe {
        let mut locked = CRYPT_INTEGER_BLOB::default();
        CryptProtectData(&blob(&key), PCWSTR::null(), None, None, None, CRYPTPROTECT_UI_FORBIDDEN, &mut locked)
            .map_err(plain)?;
        let locked = take(locked);
        if locked.windows(32).any(|part| part == &key[..32]) {
            return Err("the key can be read in what was saved".into());
        }
        let mut open = CRYPT_INTEGER_BLOB::default();
        CryptUnprotectData(&blob(&locked), None, None, None, None, CRYPTPROTECT_UI_FORBIDDEN, &mut open)
            .map_err(plain)?;
        if take(open) == key {
            Ok(format!("yes, {} bytes become {}", key.len(), locked.len()))
        } else {
            Err("another key came back".into())
        }
    }
}

/// Handles the window's messages for a while, so that it gets drawn.
fn breathe(time: Duration) {
    let end = Instant::now() + time;
    while Instant::now() < end {
        unsafe {
            let mut message = MSG::default();
            while PeekMessageW(&mut message, None, 0, 0, PM_REMOVE).as_bool() {
                let _ = TranslateMessage(&message);
                DispatchMessageW(&message);
            }
        }
        std::thread::sleep(Duration::from_millis(10));
    }
}

/// Windows sometimes has a page of its own over everything, such as the last steps of setting up a
/// new computer. No program may draw or type there, so nothing can be tried, and that is no answer.
fn uncovered(test: fn() -> Result<String, String>) -> Result<String, String> {
    unsafe {
        let mut class = [0u16; 256];
        let mut place = RECT::default();
        let front = GetForegroundWindow();
        let size = GetClassNameW(front, &mut class).max(0) as usize;
        let known = GetWindowRect(front, &mut place).is_ok();
        if known
            && String::from_utf16_lossy(&class[..size]) == "Windows.UI.Core.CoreWindow"
            && place.right - place.left >= GetSystemMetrics(SM_CXSCREEN)
            && place.bottom - place.top >= GetSystemMetrics(SM_CYSCREEN) - 80
        {
            return Ok(format!("NOT TRIED: a page of Windows itself, {:?}, covers the screen", title(front)));
        }
    }
    test()
}

/// Who has this place on the screen, and who is in front.
fn over(x: i32, y: i32) -> String {
    let who = |window: HWND| unsafe {
        let top = GetAncestor(window, GA_ROOT);
        let mut class = [0u16; 256];
        let size = GetClassNameW(top, &mut class);
        format!("{:?} of class {}", title(top), String::from_utf16_lossy(&class[..size.max(0) as usize]))
    };
    unsafe { format!("here is {}, in front is {}", who(WindowFromPoint(POINT { x, y })), who(GetForegroundWindow())) }
}

/// The colour of one dot in a picture of the whole screen.
fn dot(x: i32, y: i32) -> Result<u32, String> {
    unsafe {
        let screen = GetDC(None);
        let paper = CreateCompatibleDC(Some(screen));
        let picture = CreateCompatibleBitmap(screen, 1, 1);
        let old = SelectObject(paper, picture.into());
        let taken = BitBlt(paper, 0, 0, 1, 1, Some(screen), x, y, SRCCOPY | CAPTUREBLT);
        let colour = GetPixel(paper, 0, 0).0;
        SelectObject(paper, old);
        let _ = DeleteObject(picture.into());
        let _ = DeleteDC(paper);
        ReleaseDC(None, screen);
        taken.map_err(plain).map(|_| colour)
    }
}

/// A window on top that clicks go through and that pictures of the screen leave out.
fn unseen() -> Result<String, String> {
    const PINK: u32 = 0x00B4_32FF;
    unsafe extern "system" fn paint(window: HWND, message: u32, w: WPARAM, l: LPARAM) -> LRESULT {
        unsafe {
            if message == WM_PAINT {
                let mut paper = PAINTSTRUCT::default();
                let to = BeginPaint(window, &mut paper);
                let brush = CreateSolidBrush(COLORREF(PINK));
                FillRect(to, &RECT { left: 0, top: 0, right: 400, bottom: 400 }, brush);
                let _ = DeleteObject(brush.into());
                let _ = EndPaint(window, &paper);
                return LRESULT(0);
            }
            DefWindowProcW(window, message, w, l)
        }
    }
    unsafe {
        let class = w!("SagaProbe");
        RegisterClassW(&WNDCLASSW { lpfnWndProc: Some(paint), lpszClassName: class, ..Default::default() });
        let window = CreateWindowExW(
            WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW,
            class,
            w!("Saga"),
            WS_POPUP,
            200,
            200,
            200,
            200,
            None,
            None,
            None,
            None,
        )
        .map_err(plain)?;
        SetLayeredWindowAttributes(window, COLORREF(0), 255, LWA_ALPHA).map_err(plain)?;
        let _ = ShowWindow(window, SW_SHOWNOACTIVATE);
        let mut seen = 0;
        for _ in 0..12 {
            breathe(Duration::from_millis(400));
            seen = dot(300, 300)?;
            if seen == PINK {
                break;
            }
        }
        let hides = SetWindowDisplayAffinity(window, WDA_EXCLUDEFROMCAPTURE);
        breathe(Duration::from_millis(700));
        let hidden = dot(300, 300)?;
        let _ = DestroyWindow(window);
        hides.map_err(plain)?;
        match (seen == PINK, hidden == PINK) {
            (true, false) => Ok("yes".into()),
            (false, _) => Err(format!("the drawing wasn't there to begin with ({seen:06x}); {}", over(300, 300))),
            (_, true) => Err("the drawing is still in the picture".into()),
        }
    }
}

/// Types letters that no keyboard here has, into a field of its own.
fn typing() -> Result<String, String> {
    const WORDS: &str = "Saga åäö हिन्दी 7";
    unsafe {
        let window = CreateWindowExW(
            WS_EX_TOPMOST,
            w!("EDIT"),
            w!(""),
            WS_OVERLAPPEDWINDOW | WS_VISIBLE,
            100,
            100,
            400,
            120,
            None,
            None,
            None,
            None,
        )
        .map_err(plain)?;
        breathe(Duration::from_millis(400));
        // Windows lets nobody push a window to the front. A click brings it there, as a hand would.
        let mut place = RECT::default();
        GetWindowRect(window, &mut place).map_err(plain)?;
        let mut before = POINT::default();
        let _ = GetCursorPos(&mut before);
        let _ = SetCursorPos((place.left + place.right) / 2, (place.top + place.bottom) / 2 + 10);
        let click = [MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP].map(|flags| INPUT {
            r#type: INPUT_MOUSE,
            Anonymous: INPUT_0 { mi: MOUSEINPUT { dwFlags: flags, ..Default::default() } },
        });
        SendInput(&click, size_of::<INPUT>() as i32);
        breathe(Duration::from_millis(500));
        let front = GetForegroundWindow() == window;
        let _ = SetCursorPos(before.x, before.y);
        let keys: Vec<INPUT> = WORDS
            .encode_utf16()
            .flat_map(|unit| {
                [KEYEVENTF_UNICODE, KEYEVENTF_UNICODE | KEYEVENTF_KEYUP].map(|flags| INPUT {
                    r#type: INPUT_KEYBOARD,
                    Anonymous: INPUT_0 { ki: KEYBDINPUT { wScan: unit, dwFlags: flags, ..Default::default() } },
                })
            })
            .collect();
        let sent = SendInput(&keys, size_of::<INPUT>() as i32);
        breathe(Duration::from_millis(500));
        let typed = title(window);
        let _ = DestroyWindow(window);
        if typed == WORDS {
            Ok("yes, also å and हि".into())
        } else {
            Err(format!(
                "{typed:?} arrived, {sent} of {} keys went out, in front: {front}; {}",
                keys.len(),
                over(place.left + 200, place.top + 60)
            ))
        }
    }
}
