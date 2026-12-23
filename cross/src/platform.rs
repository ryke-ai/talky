//! What differs between Windows and Linux: reading keys, sending keys and the window in front.
use crate::keys::Key;

pub use imp::*;

/// Presses the paste shortcut in the app in front.
pub fn paste(shift: bool) {
    let keys: &[Key] = if shift { &[Key::LeftControl, Key::LeftShift, Key::V] } else { &[Key::LeftControl, Key::V] };
    keys.iter().for_each(|&key| send(key, true));
    keys.iter().rev().for_each(|&key| send(key, false));
}

#[cfg(windows)]
mod imp {
    use super::Key;
    use std::{mem, path::Path, process::Command, ptr};
    use windows_sys::Win32::UI::{Input::KeyboardAndMouse::*, WindowsAndMessaging::*};

    fn code(key: Key) -> u16 {
        match key {
            Key::RightControl => VK_RCONTROL,
            Key::RightShift => VK_RSHIFT,
            Key::RightAlt => VK_RMENU,
            Key::Pause => VK_PAUSE,
            Key::F9 => VK_F9,
            Key::Escape => VK_ESCAPE,
            Key::LeftControl => VK_LCONTROL,
            Key::LeftShift => VK_LSHIFT,
            Key::LeftAlt => VK_LMENU,
            Key::LeftSuper => VK_LWIN,
            Key::RightSuper => VK_RWIN,
            Key::V => VK_V,
        }
    }

    /// Why keys cannot be read or sent here, if so.
    pub fn limit() -> Option<&'static str> {
        None
    }

    /// Polling needs no hook and no extra permission.
    pub fn down(key: Key) -> bool {
        unsafe { GetAsyncKeyState(code(key) as i32) < 0 }
    }

    pub fn send(key: Key, down: bool) {
        let extended = if matches!(key, Key::RightControl | Key::RightAlt) { KEYEVENTF_EXTENDEDKEY } else { 0 };
        let flags = extended | if down { 0 } else { KEYEVENTF_KEYUP };
        let input = INPUT { r#type: INPUT_KEYBOARD, Anonymous: INPUT_0 { ki: KEYBDINPUT { wVk: code(key), wScan: 0, dwFlags: flags, time: 0, dwExtraInfo: 0 } } };
        unsafe { SendInput(1, &input, mem::size_of::<INPUT>() as i32) };
    }

    /// The window in front, to paste only where the dictation was made.
    pub fn foreground() -> u64 {
        unsafe { GetForegroundWindow() as u64 }
    }

    /// Runs the message loop of the tray icon for a moment.
    pub fn pump() {
        unsafe {
            let mut message: MSG = mem::zeroed();
            while PeekMessageW(&mut message, ptr::null_mut(), 0, 0, PM_REMOVE) != 0 {
                TranslateMessage(&message);
                DispatchMessageW(&message);
            }
            MsgWaitForMultipleObjects(0, ptr::null(), 0, 50, QS_ALLINPUT);
        }
    }

    pub fn open(path: &Path) {
        let _ = Command::new("explorer").arg(path).spawn();
    }
}

#[cfg(target_os = "linux")]
mod imp {
    use super::Key;
    use std::{env, path::Path, process::Command, sync::OnceLock, thread, time::Duration};
    use x11rb::{connection::Connection, protocol::{xproto::{AtomEnum, ConnectionExt}, xtest::ConnectionExt as _}, rust_connection::RustConnection};

    struct Display {
        connection: RustConnection,
        root: u32,
        first: u8,
        /// Key symbols, `width` for each key code from `first` on.
        symbols: Vec<u32>,
        width: usize,
        active: u32,
    }

    fn connect() -> Option<Display> {
        let (connection, screen) = x11rb::connect(None).ok()?;
        let setup = connection.setup();
        let (root, first) = (setup.roots.get(screen)?.root, setup.min_keycode);
        let keyboard = connection.get_keyboard_mapping(first, setup.max_keycode - first + 1).ok()?.reply().ok()?;
        let active = connection.intern_atom(false, b"_NET_ACTIVE_WINDOW").ok()?.reply().ok()?.atom;
        Some(Display { connection, root, first, symbols: keyboard.keysyms, width: keyboard.keysyms_per_keycode.max(1) as usize, active })
    }

    fn display() -> Option<&'static Display> {
        static DISPLAY: OnceLock<Option<Display>> = OnceLock::new();
        DISPLAY.get_or_init(connect).as_ref()
    }

    /// A Wayland session hides the keyboard and the other apps from Talky, even through XWayland.
    fn wayland() -> bool {
        env::var_os("WAYLAND_DISPLAY").is_some() || env::var("XDG_SESSION_TYPE").is_ok_and(|kind| kind == "wayland")
    }

    /// Every key code that carries this key. Alt Gr has its own symbol on German layouts.
    fn codes(display: &Display, key: Key) -> Vec<u8> {
        let symbols: &[u32] = match key {
            Key::RightControl => &[0xffe4],
            Key::RightShift => &[0xffe2],
            Key::RightAlt => &[0xffea, 0xfe03],
            Key::Pause => &[0xff13],
            Key::F9 => &[0xffc6],
            Key::Escape => &[0xff1b],
            Key::LeftControl => &[0xffe3],
            Key::LeftShift => &[0xffe1],
            Key::LeftAlt => &[0xffe9],
            Key::LeftSuper => &[0xffeb],
            Key::RightSuper => &[0xffec],
            Key::V => &[0x76],
        };
        let rows = display.symbols.chunks(display.width).enumerate();
        rows.filter(|(_, row)| symbols.contains(&row[0])).map(|(index, _)| display.first + index as u8).collect()
    }

    /// Why keys cannot be read or sent here, if so.
    pub fn limit() -> Option<&'static str> {
        if wayland() {
            Some("Wayland: Taste und Einfügen gehen nicht. Aufnahme über dieses Menü, Text in der Zwischenablage.")
        } else if display().is_none() {
            Some("Kein X11-Display: Taste und Einfügen gehen nicht.")
        } else {
            None
        }
    }

    /// Polling the keyboard state needs no grab, so the key still reaches the app in front.
    pub fn down(key: Key) -> bool {
        let Some(display) = display().filter(|_| !wayland()) else { return false };
        let Some(pressed) = display.connection.query_keymap().ok().and_then(|request| request.reply().ok()) else { return false };
        codes(display, key).iter().any(|&code| pressed.keys[code as usize / 8] >> (code % 8) & 1 == 1)
    }

    pub fn send(key: Key, down: bool) {
        let Some(display) = display().filter(|_| !wayland()) else { return };
        if let Some(&code) = codes(display, key).first() {
            let _ = display.connection.xtest_fake_input(if down { 2 } else { 3 }, code, 0, display.root, 0, 0, 0);
            let _ = display.connection.flush();
        }
    }

    /// The window in front, to paste only where the dictation was made.
    pub fn foreground() -> u64 {
        let Some(display) = display() else { return 0 };
        let window = display.connection.get_property(false, display.root, display.active, AtomEnum::WINDOW, 0, 1).ok().and_then(|request| request.reply().ok());
        window.and_then(|reply| reply.value32()?.next()).unwrap_or(0) as u64
    }

    /// The tray icon runs on its own thread here.
    pub fn pump() {
        thread::sleep(Duration::from_millis(50));
    }

    pub fn open(path: &Path) {
        let _ = Command::new("xdg-open").arg(path).spawn();
    }
}

// The Mac has its own app. This only lets the shared code build and test there.
#[cfg(not(any(windows, target_os = "linux")))]
mod imp {
    use super::Key;
    use std::{path::Path, thread, time::Duration};

    pub fn limit() -> Option<&'static str> {
        Some("Diese Ausgabe läuft nur unter Windows und Linux.")
    }
    pub fn down(_: Key) -> bool {
        false
    }
    pub fn send(_: Key, _: bool) {}
    pub fn foreground() -> u64 {
        0
    }
    pub fn pump() {
        thread::sleep(Duration::from_millis(50));
    }
    pub fn open(_: &Path) {}
}
