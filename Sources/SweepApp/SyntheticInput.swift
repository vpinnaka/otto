import AppKit

/// Diagnostics only (`--steps`, which needs a pretend home folder): puts mouse
/// and key events into Otto's own event queue. From there they take the same
/// path as events from the real mouse and keyboard, so a scripted check can
/// click the menu bar icon and press keys without taking over the screen.
@MainActor
enum SyntheticInput {

    /// A click in the middle of a view: button down, then button up.
    static func click(_ view: NSView, right: Bool = false) -> Bool {
        guard let window = view.window else { return false }
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let types: [NSEvent.EventType] = right ? [.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp]
        for (index, type) in types.enumerated() {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: index == 0 ? 1 : 0)
            else { return false }
            NSApp.postEvent(event, atStart: false)
        }
        return true
    }

    enum Key: String {
        case escape, `return`

        var code: UInt16 { self == .escape ? 53 : 36 }
        var characters: String { self == .escape ? "\u{1B}" : "\r" }
    }

    /// A key, pressed and let go, sent to whichever window has the keyboard.
    /// Says `false` when no window of Otto's has it, as when Otto isn't in front.
    static func press(_ key: Key) -> Bool {
        press(characters: key.characters, code: key.code)
    }

    /// Text, typed a character at a time.
    static func type(_ text: String) -> Bool {
        for character in text {
            // The key code is only a label here; the character is what is typed.
            guard press(characters: String(character), code: 0) else { return false }
        }
        return true
    }

    private static func press(characters: String, code: UInt16) -> Bool {
        guard let window = NSApp.keyWindow else { return false }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code)
            else { return false }
            NSApp.postEvent(event, atStart: false)
        }
        return true
    }
}
