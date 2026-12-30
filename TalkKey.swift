import AppKit

/// Which key to use. Each is a modifier that does nothing when pressed alone.
enum KeyChoice: String, CaseIterable, Identifiable {
    case rightCommand, rightOption, fn
    var id: Self { self }

    var name: String {
        switch self { case .rightCommand: "Right Command ⌘"; case .rightOption: "Right Option ⌥"; case .fn: "Fn 🌐" }
    }
    var short: String {
        switch self { case .rightCommand: "Right ⌘"; case .rightOption: "Right ⌥"; case .fn: "Fn" }
    }
    /// Other apps that commonly use the same key.
    var warning: String? {
        switch self {
        case .rightCommand: nil
        case .rightOption: "Some other apps also open when you double-tap Option."
        case .fn: "Wispr Flow uses Fn too. In System Settings › Keyboard, set the 🌐 key to Do Nothing."
        }
    }

    /// True or false if this event is our key going down or up; nil if it's another key.
    func isDown(_ e: NSEvent) -> Bool? {
        let (code, mask): (UInt16, UInt) = switch self {
        case .rightCommand: (54, UInt(NX_DEVICERCMDKEYMASK))
        case .rightOption: (61, UInt(NX_DEVICERALTKEYMASK))
        case .fn: (63, NSEvent.ModifierFlags.function.rawValue)
        }
        return e.keyCode == code ? e.modifierFlags.rawValue & mask != 0 : nil
    }
}

/// Turns presses of the talk key into actions. Hold to dictate; double-tap for hands-free notes, then tap to stop.
struct TalkKey {
    enum Action { case none, startHold, startNotes, stop, discard }

    private static let tapLength = 0.3 // Anything shorter is a tap, not dictation.
    private static let doubleTapGap = 0.4
    private var heldSince: TimeInterval?
    private var lastTap = -TimeInterval.infinity

    mutating func press(at time: TimeInterval, recording: Bool) -> Action {
        let isDoubleTap = time - lastTap < Self.doubleTapGap
        lastTap = -.infinity
        if recording { return .stop }
        if isDoubleTap { return .startNotes }
        heldSince = time
        return .startHold
    }

    mutating func release(at time: TimeInterval) -> Action {
        guard let start = heldSince else { return .none } // In notes mode, letting go does nothing.
        heldSince = nil
        guard time - start < Self.tapLength else { return .stop }
        lastTap = time
        return .discard
    }

    /// Talk key plus a letter or click is a shortcut, not dictation. Typing during notes is fine.
    mutating func otherKey() -> Action {
        lastTap = -.infinity
        guard heldSince != nil else { return .none }
        heldSince = nil
        return .discard
    }
}
