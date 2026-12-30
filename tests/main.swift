// Run by test.sh.
import AppKit

// History: saving, deleting, updating, file privacy, the 500 cap, and surviving a damaged file.
let file = URL(fileURLWithPath: CommandLine.arguments[1])
let history = History(file: file)
for text in ["first", "second", "third"] { history.put(text) }
history.delete(history.entries[1])

let reloaded = History(file: file)
precondition(reloaded.entries.map(\.text) == ["third", "first"])
precondition(try! FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as! Int == 0o600)

let note = UUID()
for text in ["long", "long note"] { reloaded.put(text, id: note) }
precondition(reloaded.entries.map(\.text) == ["long note", "third", "first"])

for i in 0..<600 { reloaded.put("\(i)") }
precondition(reloaded.entries.count == 500 && reloaded.entries[0].text == "599")

try! Data("junk".utf8).write(to: file)
precondition(History(file: file).entries.isEmpty)
precondition(FileManager.default.fileExists(atPath: file.path + ".damaged"))

// History from before the rename moves over once, and never replaces newer history.
let old = file.deletingLastPathComponent().appending(path: "old/history.json")
let new = file.deletingLastPathComponent().appending(path: "new/history.json")
History(file: old).put("from before")
History.adopt(old, as: new)
precondition(History(file: new).entries.map(\.text) == ["from before"] && !FileManager.default.fileExists(atPath: old.path))
History(file: old).put("stale")
History.adopt(old, as: new)
precondition(History(file: new).entries.map(\.text) == ["from before"])

// Talk key.
var key = TalkKey()
func check(_ got: TalkKey.Action, _ want: TalkKey.Action, line: UInt = #line) { precondition(got == want, "\(got), wanted \(want)", line: line) }

// Hold: dictate.
check(key.press(at: 0, recording: false), .startHold)
check(key.release(at: 2), .stop)
// Double tap: notes until the next tap. Letting go and typing don't stop it.
check(key.press(at: 10, recording: false), .startHold)
check(key.release(at: 10.1), .discard)
check(key.press(at: 10.3, recording: false), .startNotes)
check(key.release(at: 10.4), .none)
check(key.otherKey(), .none)
check(key.press(at: 900, recording: true), .stop)
check(key.release(at: 900.1), .none)
// The stopping tap doesn't count towards a new double tap.
check(key.press(at: 900.3, recording: false), .startHold)
check(key.release(at: 900.4), .discard)
// Two slow taps, or taps with typing between them, aren't a double tap.
check(key.press(at: 901, recording: false), .startHold)
check(key.release(at: 901.1), .discard)
check(key.otherKey(), .none)
check(key.press(at: 901.2, recording: false), .startHold)
// Special character: discard, and don't treat its release as a tap.
check(key.otherKey(), .discard)
check(key.release(at: 901.3), .none)
check(key.press(at: 901.4, recording: false), .startHold)

// Key choice: right and left keys send the same flags except for a device bit.
func event(_ code: UInt16, _ flags: UInt) -> NSEvent {
    NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: .init(rawValue: flags), timestamp: 0, windowNumber: 0,
                     context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
}
let command = NSEvent.ModifierFlags.command.rawValue
precondition(KeyChoice.rightCommand.isDown(event(54, command | 0x10)) == true)
precondition(KeyChoice.rightCommand.isDown(event(54, command | 0x08)) == false) // Released while left Command is held.
precondition(KeyChoice.rightCommand.isDown(event(55, command | 0x08)) == nil)
precondition(KeyChoice.fn.isDown(event(63, NSEvent.ModifierFlags.function.rawValue)) == true)
precondition(KeyChoice.rightOption.isDown(event(61, 0)) == false)
