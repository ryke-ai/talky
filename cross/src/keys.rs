use std::time::{Duration, Instant};

/// A press shorter than this counts as a tap.
pub const TAP: Duration = Duration::from_millis(300);
/// How long a tap waits for the second one that locks the recording.
pub const WINDOW: Duration = Duration::from_millis(400);

/// The keys Talky reads or sends. The first five can be held to dictate.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Key {
    RightControl,
    RightShift,
    RightAlt,
    Pause,
    F9,
    Escape,
    LeftControl,
    LeftShift,
    LeftAlt,
    LeftSuper,
    RightSuper,
    V,
}

impl Key {
    /// Keys that do nothing on their own while held in a text field.
    pub const CHOICES: [(Key, &str, &str); 5] = [
        (Key::RightControl, "rctrl", "Rechte Strg-Taste"),
        (Key::RightShift, "rshift", "Rechte Umschalttaste"),
        (Key::RightAlt, "ralt", "Rechte Alt-Taste (Alt Gr)"),
        (Key::Pause, "pause", "Pause"),
        (Key::F9, "f9", "F9"),
    ];
    pub const MODIFIERS: [Key; 8] = [
        Key::LeftControl, Key::RightControl, Key::LeftShift, Key::RightShift,
        Key::LeftAlt, Key::RightAlt, Key::LeftSuper, Key::RightSuper,
    ];

    /// The key with this config name, or Right Ctrl.
    pub fn named(id: &str) -> (Key, &'static str) {
        let choice = Self::CHOICES.iter().find(|choice| choice.1 == id).unwrap_or(&Self::CHOICES[0]);
        (choice.0, choice.2)
    }
}

#[derive(PartialEq, Debug)]
pub enum Action {
    Start,
    Stop,
    Cancel,
    Lock,
}

/// Hold the key to dictate and release to finish. Tap it twice to keep
/// recording hands-free until the next press. A single tap is discarded.
#[derive(Default)]
pub struct Trigger {
    pub held: bool,
    pub locked: bool,
    pressed: Option<Instant>,
    tap: Option<Instant>,
}

impl Trigger {
    pub fn press(&mut self, down: bool, now: Instant, recording: bool, busy: bool) -> Option<Action> {
        if down {
            if self.tap.take().is_some() {
                self.locked = true;
                Some(Action::Lock)
            } else if recording {
                Some(Action::Stop)
            } else if !busy {
                (self.held, self.pressed) = (true, Some(now));
                Some(Action::Start)
            } else {
                None
            }
        } else if self.held {
            self.held = false;
            if !recording {
                return None;
            }
            if self.pressed.is_none_or(|pressed| now.duration_since(pressed) >= TAP) {
                return Some(Action::Stop);
            }
            self.tap = Some(now + WINDOW);
            None
        } else {
            None
        }
    }

    /// Discards a single tap once the wait for a second one is over.
    pub fn tick(&mut self, now: Instant) -> Option<Action> {
        self.tap.take_if(|end| now >= *end).map(|_| Action::Cancel)
    }

    #[cfg(test)]
    fn waiting(&self) -> bool {
        self.tap.is_some()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn trigger() {
        let now = Instant::now();
        let mut test = Trigger::default();
        assert_eq!(test.press(true, now, false, true), None);
        assert!(!test.held);

        // A long hold ends on release.
        assert_eq!(test.press(true, now, false, false), Some(Action::Start));
        assert_eq!(test.press(false, now + TAP, true, false), Some(Action::Stop));
        assert!(!test.held && !test.waiting() && !test.locked);

        // A tap waits for a second one, which locks. Releasing then changes nothing.
        let mut test = Trigger::default();
        test.press(true, now, false, false);
        assert_eq!(test.press(false, now + TAP / 2, true, false), None);
        assert!(test.waiting() && !test.locked);
        assert_eq!(test.tick(now + TAP / 2), None);
        assert_eq!(test.press(true, now + TAP, true, false), Some(Action::Lock));
        assert!(!test.waiting() && test.locked && !test.held);
        assert_eq!(test.press(false, now + TAP * 2, true, false), None);
        assert!(test.locked);
        // The next press ends the hands-free recording.
        assert_eq!(test.press(true, now + TAP * 9, true, false), Some(Action::Stop));

        // A single tap is discarded when nothing follows.
        let mut test = Trigger::default();
        test.press(true, now, false, false);
        test.press(false, now + TAP / 2, true, false);
        assert_eq!(test.tick(now + TAP / 2 + WINDOW), Some(Action::Cancel));
        assert!(!test.waiting());

        // A recording that never started ignores the release.
        let mut test = Trigger::default();
        test.press(true, now, false, false);
        assert_eq!(test.press(false, now + TAP * 2, false, false), None);
    }
}
