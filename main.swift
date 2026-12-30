// SayFeather: hold the talk key (Right Command by default), speak, release. The text is pasted where your cursor is.
// Double-tap it for long, hands-free notes; tap once to stop.
// All speech recognition runs in-process with TinyASR. This file makes no network calls.
import AVFoundation
import AppKit
import SwiftUI

// MARK: - Speech recognition

/// Wraps one TinyASR model and one live session. Not thread-safe: call it from a single queue.
final class Recognizer {
    struct Failure: LocalizedError { let errorDescription: String? }

    private struct Event: Decodable {
        struct Word: Decodable { let text: String; let join: Bool? }
        let type: String
        let words, open, tail: [Word]?
    }

    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private let models: OpaquePointer
    private var session: OpaquePointer?
    private var final: [Event.Word] = []
    private var pending: [Event.Word] = []

    init(modelDir: String) throws {
        var err = [CChar](repeating: 0, count: 512)
        guard let m = tinyasr_load_file("\(modelDir)/en-ru-uk.tzf", "\(modelDir)/silero_vad.onnx", &err, err.count) else {
            throw Failure(errorDescription: String(cString: err))
        }
        models = m
        // Paragraph breaks are a nicety: if this file is bad, dictation still works.
        if tinyasr_set_para_file(m, "\(modelDir)/tinypar.tpar", &err, err.count) == 0 {
            NSLog("Paragraph model not loaded: %@", String(cString: err))
        }
        tinyasr_set_threads(m, 4) // Performance cores on a base M-series chip.
    }

    func start() throws {
        cancel()
        var err = [CChar](repeating: 0, count: 512)
        session = tinyasr_session_new(models, "en", nil, 0, 0, &err, err.count)
        if session == nil { throw Failure(errorDescription: String(cString: err)) }
    }

    /// Feeds 16 kHz mono audio and returns the text so far.
    func feed(_ pcm: [Float]) -> String {
        apply(tinyasr_session_push(session, pcm, pcm.count))
    }

    /// Ends the session and returns the final text.
    func finish() -> String {
        defer { cancel() }
        pending = []
        let text = apply(tinyasr_session_finish(session))
        // TinyASR adds "..." when it thinks you stopped mid-thought. Releasing the key means you're done.
        return text.hasSuffix("...") ? String(text.dropLast(3)) : text
    }

    func cancel() {
        tinyasr_session_free(session)
        session = nil
        final = []
        pending = []
    }

    private func apply(_ json: UnsafePointer<CChar>?) -> String {
        if let json {
            do {
                for e in try JSONDecoder().decode([Event].self, from: Data(String(cString: json).utf8)) {
                    switch e.type {
                    case "commit": final += e.words ?? []
                    case "replace": final = e.words ?? []
                    case "partial": pending = (e.open ?? []) + (e.tail ?? [])
                    default: break
                    }
                }
            } catch { NSLog("Unreadable TinyASR event: %@", "\(error)") }
        }
        return (final + pending).reduce(into: "") { text, w in
            if !text.isEmpty, w.join != true, text.last?.isNewline != true { text += " " }
            text += w.text
        }.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Converts any input format to the 16 kHz mono floats TinyASR wants. Keeps resampler state between calls.
final class Resampler {
    private let converter: AVAudioConverter
    init?(from input: AVAudioFormat) {
        guard let c = AVAudioConverter(from: input, to: Recognizer.format) else { return nil }
        converter = c
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * 16_000 / buffer.format.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: Recognizer.format, frameCapacity: capacity) else { return [] }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : buffer
        }
        return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
    }
}

// MARK: - Overlay

/// Small pill at the bottom of the screen showing live text. Never takes focus from the app you're typing in.
final class Overlay {
    private let label = NSTextField(wrappingLabelWithString: "")
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 64),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)

    init() {
        let background = NSVisualEffectView(frame: panel.contentLayoutRect)
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 16
        label.frame = background.bounds.insetBy(dx: 18, dy: 12)
        label.font = .systemFont(ofSize: 15)
        label.alignment = .center
        background.addSubview(label)
        panel.contentView = background
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    func show(_ text: String) {
        label.stringValue = text.count > 120 ? "…" + text.suffix(120) : text // Newest words matter most.
        if !panel.isVisible, let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.midX - panel.frame.width / 2, y: screen.minY + 40))
        }
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {

    private let asrQueue = DispatchQueue(label: "asr", qos: .userInteractive)
    private let overlay = Overlay()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let model = Model()
    private var window: NSWindow?
    private var recognizer: Recognizer?
    private var audio: AVAudioEngine?
    private var state: Model.State {
        get { model.state }
        set {
            model.state = newValue
            updateIcon()
            if newValue != .recording, let activity = awake {
                ProcessInfo.processInfo.endActivity(activity)
                awake = nil
            }
        }
    }
    private var startedAt = Date.distantPast
    private var hideToken = 0
    private var talkKey = TalkKey()
    private var notes = false // Hands-free: runs until stopped.
    private var recordingID = UUID()
    private var lastSaved = Date.distantPast
    private var awake: NSObjectProtocol?
    private var deviceObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ note: Notification) {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open SayFeather", action: #selector(showWindow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Copy Last Dictation", action: #selector(copyLast), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit SayFeather", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        statusItem.menu = menu
        updateIcon()
        addMainMenu()
        model.toggle = { [weak self] in
            guard let self else { return }
            self.state == .recording ? self.end() : self.begin(notes: true)
        }
        showWindow()

        AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { self.model.micAllowed = ok } }
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        model.keyAllowed = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        waitForAccessibility()

        asrQueue.async {
            let loaded = Result { try Recognizer(modelDir: Bundle.main.resourcePath! + "/models") }
            DispatchQueue.main.async {
                switch loaded {
                case .success(let r): self.recognizer = r; self.state = .idle
                case .failure(let e): self.flash("The speech model failed to load: \(e.localizedDescription)")
                }
            }
        }
    }

    /// Key monitors only work if added after permission is granted, so check until it is.
    private func waitForAccessibility() {
        guard AXIsProcessTrusted() else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.waitForAccessibility() }
            return
        }
        model.keyAllowed = true
        NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown, .leftMouseDown]) { [weak self] e in self?.handleKey(e) }
        // Global monitors skip our own window, so watch that separately.
        NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .leftMouseDown]) { [weak self] e in self?.handleKey(e); return e }
    }

    private func handleKey(_ e: NSEvent) {
        let action: TalkKey.Action
        if e.type != .flagsChanged {
            action = talkKey.otherKey()
        } else if let isDown = model.talkKey.isDown(e), !isDown {
            action = talkKey.release(at: e.timestamp)
        } else if model.talkKey.isDown(e) == nil {
            action = talkKey.otherKey() // Another modifier: part of a shortcut.
        } else if state == .idle || state == .recording {
            action = talkKey.press(at: e.timestamp, recording: state == .recording)
        } else { return }
        switch action {
        case .none: break
        case .startHold: begin(notes: false)
        case .startNotes: begin(notes: true)
        case .stop: end()
        case .discard: cancel()
        }
    }

    private func begin(notes: Bool) {
        guard state == .idle, let recognizer else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            return flash("Allow the microphone in System Settings › Privacy & Security")
        }
        asrQueue.async {
            do { try recognizer.start() } catch { DispatchQueue.main.async { self.cancel(); self.flash(error.localizedDescription) } }
        }
        do { try startAudio(recognizer) } catch { return flash(error.localizedDescription) }
        self.notes = notes
        recordingID = UUID()
        startedAt = Date()
        lastSaved = startedAt
        state = .recording
        hideToken += 1
        model.problem = nil
        model.liveText = ""
        if notes { awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Recording notes") }
        if !NSApp.isActive { overlay.show(notes ? notesStatus("Listening…") : "Listening…") }
    }

    private func startAudio(_ recognizer: Recognizer) throws {
        let engine = AVAudioEngine() // New each time, so it follows the current input device.
        let input = engine.inputNode.outputFormat(forBus: 0)
        guard input.sampleRate > 0, input.channelCount > 0, let resampler = Resampler(from: input) else {
            throw Recognizer.Failure(errorDescription: "No microphone found")
        }
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: input) { @Sendable [asrQueue] buffer, _ in // Runs on the audio thread.
            let pcm = resampler.convert(buffer)
            asrQueue.async {
                let text = recognizer.feed(pcm)
                DispatchQueue.main.async { if self.state == .recording, !text.isEmpty { self.gotText(text) } }
            }
        }
        do { try engine.start() } catch {
            engine.inputNode.removeTap(onBus: 0)
            throw Recognizer.Failure(errorDescription: "Microphone error: \(error.localizedDescription)")
        }
        audio = engine
        // Plugging in or removing a headset stops the engine. Carry on with the new microphone.
        deviceObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self, weak engine] _ in
            guard let self, let engine, self.audio === engine, !engine.isRunning else { return }
            self.stopAudio()
            do { try self.startAudio(recognizer) } catch {
                self.end() // Keep what was said so far.
                self.flash("The microphone was disconnected")
            }
        }
    }

    private func gotText(_ text: String) {
        // Only the end is shown: laying out an hour of text many times a second would be slow.
        model.liveText = text.count > 300 ? "…" + text.suffix(300) : text
        NSApp.isActive ? overlay.hide() : overlay.show(notes ? notesStatus(text) : text)
        // A crash or power cut should cost seconds, not the whole recording.
        if notes, Date().timeIntervalSince(lastSaved) > 15 {
            lastSaved = Date()
            model.history.put(text, id: recordingID)
        }
    }

    private func notesStatus(_ text: String) -> String {
        let time = Duration.seconds(Date().timeIntervalSince(startedAt)).formatted(.time(pattern: .minuteSecond))
        return "● Notes \(time) · tap \(model.talkKey.short) to stop\n" + (text.count > 55 ? "…" + text.suffix(55) : text)
    }

    private func end() {
        guard state == .recording, let recognizer else { return }
        let pasteWhenDone = !NSApp.isActive // Dictated into our own window: history is enough.
        state = .finishing
        // Audio arrives in ~0.1 s buffers: wait for the one holding the last syllable.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            self.stopAudio()
            self.asrQueue.async {
                let text = recognizer.finish()
                DispatchQueue.main.async {
                    self.state = .idle
                    self.model.liveText = ""
                    if text.isEmpty { return self.flash("Didn't catch that") }
                    self.overlay.hide()
                    self.model.history.put(text, id: self.recordingID)
                    if pasteWhenDone { self.paste(text) }
                }
            }
        }
    }

    private func cancel() {
        guard state == .recording else { return }
        stopAudio()
        asrQueue.async { [recognizer] in recognizer?.cancel() }
        state = .idle
        model.liveText = ""
        overlay.hide()
    }

    @objc private func showWindow() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 620),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "SayFeather"
            w.contentView = NSHostingView(rootView: MainView(model: model))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            w.setFrameAutosaveName("main")
            window = w
        }
        NSApp.setActivationPolicy(.regular) // Dock icon while the window is open.
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ note: Notification) { NSApp.setActivationPolicy(.accessory) } // Keeps running in the menu bar.

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { showWindow(); return false }

    /// Without this, Cmd+C, Cmd+V and Cmd+W don't work in the window.
    private func addMainMenu() {
        let main = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        add("SayFeather", [("Quit SayFeather", #selector(NSApplication.terminate), "q")])
        add("Edit", [("Cut", #selector(NSText.cut), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                     ("Paste", #selector(NSText.paste), "v"), ("Select All", #selector(NSText.selectAll), "a")])
        add("Window", [("Close", #selector(NSWindow.performClose), "w"), ("Minimize", #selector(NSWindow.performMiniaturize), "m")])
        NSApp.mainMenu = main
    }

    /// Quitting mid-recording keeps what was said.
    func applicationWillTerminate(_ note: Notification) {
        guard state == .recording, let recognizer else { return }
        stopAudio()
        let text = asrQueue.sync { recognizer.finish() }
        if !text.isEmpty { model.history.put(text, id: recordingID) }
    }

    private func stopAudio() {
        audio?.inputNode.removeTap(onBus: 0)
        audio?.stop()
        audio = nil
        if let deviceObserver { NotificationCenter.default.removeObserver(deviceObserver) }
        deviceObserver = nil
    }

    /// Pastes through the clipboard (works in every app), then puts the old clipboard back.
    private func paste(_ text: String) {
        let board = NSPasteboard.general
        let saved = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        board.clearContents()
        board.setString(text, forType: .string)
        board.setString("", forType: .init("org.nspasteboard.TransientType")) // Clipboard managers skip it.
        let ours = board.changeCount

        // ponytail: key 9 is V on QWERTY; look up the layout if Dvorak users complain.
        for down in [true, false] {
            let key = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: down)
            key?.flags = .maskCommand
            key?.post(tap: .cghidEventTap)
        }
        // ponytail: fixed delay, since macOS doesn't say when a paste was read. Raise it if a slow app pastes old text.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard board.changeCount == ours else { return } // You copied something meanwhile: keep that.
            board.clearContents()
            board.writeObjects(saved)
        }
    }

    @objc private func copyLast() {
        guard let last = model.history.entries.first else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(last.text, forType: .string)
    }

    private func flash(_ message: String) {
        model.problem = message
        if !NSApp.isActive { overlay.show(message) }
        hideToken += 1
        let token = hideToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            guard self.hideToken == token else { return }
            self.overlay.hide()
            if self.recognizer != nil { self.model.problem = nil } // A failed model load stays on screen.
        }
    }

    private func updateIcon() {
        let name = switch state { case .recording: "mic.fill"; case .loading, .finishing: "ellipsis"; case .idle: "mic" }
        statusItem.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "SayFeather")
    }
}

// MARK: - Command line: SayFeather --transcribe file.wav

/// Runs a file through the same path as the microphone. Used by test.sh.
func transcribe(_ path: String) throws {
    let t0 = Date()
    let recognizer = try Recognizer(modelDir: Bundle.main.resourcePath! + "/models")
    let t1 = Date()
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    guard let resampler = Resampler(from: file.processingFormat),
          let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096)
    else { throw Recognizer.Failure(errorDescription: "Unsupported audio format") }
    try recognizer.start()
    while file.framePosition < file.length {
        try file.read(into: buffer, frameCount: 4096)
        _ = recognizer.feed(resampler.convert(buffer))
    }
    let t2 = Date()
    print(recognizer.finish())
    let ms = { (a: Date, b: Date) in Int(b.timeIntervalSince(a) * 1000) }
    let seconds = Double(file.length) / file.processingFormat.sampleRate
    FileHandle.standardError.write(Data(String(format: "audio %.1f s | load %d ms | live decode %d ms | final pass %d ms\n",
                                               seconds, ms(t0, t1), ms(t1, t2), ms(t2, Date())).utf8))
}

let args = CommandLine.arguments
if args.count == 3, args[1] == "--transcribe" {
    do { try transcribe(args[2]) } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        exit(1)
    }
} else {
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
