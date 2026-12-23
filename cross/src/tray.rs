use crate::{app::Event, config, platform};
use std::sync::{Arc, mpsc::{Receiver, Sender, TryRecvError}};
use tray_icon::{Icon, TrayIcon, TrayIconBuilder, menu::{CheckMenuItem, IsMenuItem, Menu, MenuEvent, MenuItem, PredefinedMenuItem, Submenu}};

/// One line of the tray menu.
#[derive(Clone, PartialEq, Debug)]
pub enum Item {
    Action { id: String, label: String, enabled: bool, checked: Option<bool> },
    Menu(String, Vec<Item>),
    Separator,
}

impl Item {
    pub fn new(id: impl Into<String>, label: impl Into<String>) -> Item {
        Item::Action { id: id.into(), label: label.into(), enabled: true, checked: None }
    }
    pub fn check(id: impl Into<String>, label: impl Into<String>, on: bool) -> Item {
        Item::Action { id: id.into(), label: label.into(), enabled: true, checked: Some(on) }
    }
    /// A line that only informs.
    pub fn note(label: impl Into<String>) -> Item {
        Item::Action { id: String::new(), label: label.into(), enabled: false, checked: None }
    }
    pub fn enabled(self, enabled: bool) -> Item {
        match self {
            Item::Action { id, label, checked, .. } => Item::Action { id, label, enabled, checked },
            other => other,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum State {
    Idle,
    Recording,
    Busy,
}

/// Everything the tray shows.
#[derive(Clone, PartialEq, Debug)]
pub struct View {
    pub state: State,
    pub tip: String,
    pub menu: Vec<Item>,
}

pub const SIZE: usize = 32;

/// The five bars of the Mac app's menu bar mark as RGBA, coloured by state.
pub fn mark(state: State) -> Vec<u8> {
    let colour = match state {
        State::Idle => [0x3b, 0x82, 0xf6],
        State::Recording => [0xef, 0x44, 0x44],
        State::Busy => [0xf5, 0x9e, 0x0b],
    };
    let scale = SIZE as f32 / 18.0;
    let inside = |x: f32, y: f32| [6.0f32, 11.0, 16.0, 10.0, 6.0].iter().enumerate().any(|(bar, height)| {
        let (centre, radius) = ((bar as f32 * 3.6 + 1.8) * scale, 1.2 * scale);
        let reach = (height / 2.0 * scale - radius).max(0.0);
        let dy = ((y - SIZE as f32 / 2.0).abs() - reach).max(0.0);
        (x - centre).powi(2) + dy.powi(2) <= radius * radius
    });
    let mut pixels = Vec::with_capacity(SIZE * SIZE * 4);
    for index in 0..SIZE * SIZE {
        // Sixteen samples per pixel smooth the edges.
        let covered = (0..16).filter(|sample| inside((index % SIZE) as f32 + (sample % 4) as f32 / 4.0 + 0.125, (index / SIZE) as f32 + (sample / 4) as f32 / 4.0 + 0.125)).count();
        pixels.extend(colour);
        pixels.push((covered * 255 / 16) as u8);
    }
    pixels
}

fn icon(state: State) -> Option<Icon> {
    Icon::from_rgba(mark(state), SIZE as u32, SIZE as u32).ok()
}

fn fill(add: &dyn Fn(&dyn IsMenuItem), items: &[Item]) {
    // An ampersand would mark a keyboard shortcut.
    let plain = |label: &str| label.replace('&', "&&");
    for item in items {
        match item {
            Item::Separator => add(&PredefinedMenuItem::separator()),
            Item::Action { id, label, enabled, checked: Some(on) } => add(&CheckMenuItem::with_id(id.as_str(), plain(label), *enabled, *on, None)),
            Item::Action { id, label, enabled, checked: None } => add(&MenuItem::with_id(id.as_str(), plain(label), *enabled, None)),
            Item::Menu(label, items) => {
                let menu = Submenu::new(plain(label), true);
                fill(&|item| drop(menu.append(item)), items);
                add(&menu);
            }
        }
    }
}

pub fn menu(items: &[Item]) -> Menu {
    let menu = Menu::new();
    fill(&|item| drop(menu.append(item)), items);
    menu
}

pub fn build() -> Result<TrayIcon, String> {
    let tray = TrayIconBuilder::new().with_id("talky").with_tooltip("Talky").with_menu(Box::new(Menu::new()));
    icon(State::Idle).into_iter().fold(tray, TrayIconBuilder::with_icon).build().map_err(|error| error.to_string())
}

/// Shows the tray icon on the main thread until the app ends. Menu clicks go to the app as events.
pub fn run(views: Receiver<View>, events: Sender<Event>) {
    MenuEvent::set_event_handler(Some(Arc::new(move |event: MenuEvent| drop(events.send(Event::Menu(event.id.0))))));
    let tray = build().inspect_err(|error| config::log(&format!("Kein Tray-Symbol: {error}"))).ok();
    let mut state = State::Idle;
    loop {
        platform::pump();
        let mut latest = None;
        loop {
            match views.try_recv() {
                Ok(view) => latest = Some(view),
                Err(TryRecvError::Empty) => break,
                Err(TryRecvError::Disconnected) => return,
            }
        }
        if let (Some(tray), Some(view)) = (&tray, latest) {
            if view.state != state {
                state = view.state;
                let _ = tray.set_icon(icon(state));
            }
            let _ = tray.set_tooltip(Some(&view.tip));
            tray.set_menu(Some(Box::new(menu(&view.menu))));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn marks() {
        let idle = mark(State::Idle);
        assert_eq!(idle.len(), SIZE * SIZE * 4);
        let alpha = |x: usize, y: usize| idle[(y * SIZE + x) * 4 + 3];
        // The middle bar is solid, the corners are clear.
        assert!(alpha(16, 16) == 255 && alpha(16, 3) > 0 && alpha(0, 0) == 0 && alpha(31, 31) == 0 && alpha(3, 3) == 0);
        assert_ne!(mark(State::Recording)[..3], idle[..3]);
    }
}
