import Cocoa
import Carbon.HIToolbox

final class Keys {
    private var poll: Timer?

    func install(_ app: Talky) {
        poll?.invalidate()
        var previous = NSEvent.modifierFlags.contains(.function)
        let timer = Timer(timeInterval:0.025,repeats:true) { [weak app] _ in
            let down = NSEvent.modifierFlags.contains(.function)
            guard down != previous else { return }
            previous = down
            app?.press(down)
        }
        RunLoop.main.add(timer,forMode:.common)
        poll = timer
    }
}

extension Talky {
    func press(_ down: Bool) {
        if down {
            guard !held, !recording, !busy else { return }
            held = true
            start()
        } else if held {
            held = false
            stop()
        }
    }

    @objc func enablePaste() {
        // Only a deliberate click in Talky may start the macOS approval flow.
        guard !CGPreflightPostEventAccess() else { refresh(); return }
        let requestedBefore = prefs.bool(forKey:"requestedPosting")
        prefs.set(true,forKey:"requestedPosting")
        let granted = CGRequestPostEventAccess()
        refresh()
        if !granted && requestedBefore {
            NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
    }

    func deliver(_ text: String, to target: NSRunningApplication?) {
        guard copy(text) else { return }
        refresh()
        guard canPaste else { return }
        guard let target, target != NSRunningApplication.current else { return }
        paste(into:target, change:NSPasteboard.general.changeCount, attempts:20)
    }

    // Wait for the pasteboard and for any physically held modifiers to clear.
    // Never replay a paste into a new app or after another copy.
    func paste(into target: NSRunningApplication, change:Int, attempts:Int) {
        DispatchQueue.main.asyncAfter(deadline:.now()+0.04) {
            guard change == NSPasteboard.general.changeCount, !self.recording, !self.busy else { return }
            guard target.isActive, !target.isTerminated,
                  target.processIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  !IsSecureEventInputEnabled(), CGPreflightPostEventAccess() else {
                return
            }
            if !NSEvent.modifierFlags.intersection([.command,.control,.option,.shift,.function]).isEmpty {
                if attempts > 0 { self.paste(into:target,change:change,attempts:attempts-1) }
                return
            }
            guard let source = CGEventSource(stateID:.combinedSessionState),
                  let down = CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(kVK_ANSI_V),keyDown:true),
                  let up = CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(kVK_ANSI_V),keyDown:false)
            else { return }
            for event in [down,up] {
                event.flags = .maskCommand
                event.postToPid(target.processIdentifier)
            }
        }
    }
}
