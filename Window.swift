import AppKit
import SwiftUI

/// Past dictations, newest first. Text only, kept on this Mac, readable only by you.
final class History: ObservableObject {
    struct Entry: Codable, Identifiable, Equatable {
        var id = UUID()
        var date = Date()
        var text: String
    }

    @Published private(set) var entries: [Entry] = []
    private let file: URL

    static var defaultFile: URL {
        let file = URL.applicationSupportDirectory.appending(path: "VicoZero/history.json")
        adopt(URL.applicationSupportDirectory.appending(path: "SayFeather/history.json"), as: file)
        return file
    }

    /// The app used to be called SayFeather: bring its history along. Moved, so Clear really clears it.
    static func adopt(_ old: URL, as new: URL) {
        let files = FileManager.default
        guard !files.fileExists(atPath: new.path), files.fileExists(atPath: old.path) else { return }
        do {
            try files.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try files.moveItem(at: old, to: new)
        } catch { NSLog("Could not move the old history: %@", "\(error)") }
    }

    init(file: URL = History.defaultFile) {
        self.file = file
        guard let data = try? Data(contentsOf: file) else { return } // First run.
        do { entries = try JSONDecoder().decode([Entry].self, from: data) } catch {
            // Keep the unreadable file: the next save would overwrite it.
            let backup = file.appendingPathExtension("damaged")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: file, to: backup)
            NSLog("History was unreadable, moved to %@: %@", backup.path, "\(error)")
        }
    }

    // ponytail: rewrites the whole file each time. Fine for 500 short texts; use SQLite if the cap goes.
    /// Adds an entry, or updates it if it's there: long recordings are saved as they go.
    func put(_ text: String, id: UUID = UUID()) {
        if let i = entries.firstIndex(where: { $0.id == id }) { entries[i].text = text }
        else { entries = Array(([Entry(id: id, text: text)] + entries).prefix(500)) }
        save()
    }
    func delete(_ entry: Entry) { entries.removeAll { $0.id == entry.id }; save() }
    func clear() { entries = []; save() }

    private func save() {
        do {
            let folder = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(entries).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch { NSLog("Could not save history: %@", "\(error)") }
    }
}

/// What the window shows. The App owns it and updates it on the main thread.
final class Model: ObservableObject {
    enum State { case loading, idle, recording, finishing }
    @Published var state = State.loading
    @Published var liveText = ""
    @Published var talkKey = KeyChoice(rawValue: UserDefaults.standard.string(forKey: "talkKey")
        ?? UserDefaults(suiteName: "io.github.sayfeather")?.string(forKey: "talkKey") ?? "") ?? .rightCommand {
        didSet { UserDefaults.standard.set(talkKey.rawValue, forKey: "talkKey") }
    }
    @Published var problem: String?
    @Published var micAllowed = true
    @Published var keyAllowed = true
    // View state lives here because @State is a macro that needs full Xcode to compile.
    @Published var search = ""
    @Published var copied: UUID?
    @Published var confirmingClear = false
    let history: History
    var toggle: () -> Void = {}
    init(history: History = History()) { self.history = history }
}

struct MainView: View {
    @ObservedObject var model: Model
    @ObservedObject var history: History

    init(model: Model) { self.model = model; history = model.history }

    private var shown: [History.Entry] {
        model.search.isEmpty ? history.entries : history.entries.filter { $0.text.localizedCaseInsensitiveContains(model.search) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.micAllowed {
                permission("VicoZero can't hear you. Allow the microphone.", pane: "Privacy_Microphone")
            }
            if !model.keyAllowed {
                permission("\(model.talkKey.short) won't work until you allow Accessibility. Already on? Remove VicoZero with the – button, then add it again.", pane: "Privacy_Accessibility")
            }
            recorder.padding(24)
            Divider()
            historyList
        }
        .frame(minWidth: 420, minHeight: 480)
    }

    private var recorder: some View {
        VStack(spacing: 14) {
            Button(action: model.toggle) {
                Image(systemName: model.state == .recording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.white)
                    .frame(width: 68, height: 68)
                    .background(Circle().fill(model.state == .recording ? Color.red : Color.accentColor))
            }
            .buttonStyle(.plain)
            .disabled(model.state == .loading || model.state == .finishing)
            .accessibilityLabel(model.state == .recording ? "Stop recording" : "Start recording")

            Text(status)
                .font(model.liveText.isEmpty ? .callout : .body)
                .foregroundStyle(model.liveText.isEmpty ? .secondary : .primary)
                .multilineTextAlignment(.center)
                .lineLimit(6)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .top)

            Picker("Shortcut key", selection: $model.talkKey) {
                ForEach(KeyChoice.allCases) { Text($0.name).tag($0) }
            }
            .fixedSize()
            .disabled(model.state == .recording) // Else the new key couldn't tell how recording began.
            if let warning = model.talkKey.warning {
                Text(warning).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
    }

    private var status: String {
        if let problem = model.problem { return problem }
        if !model.liveText.isEmpty { return model.liveText }
        switch model.state {
        case .loading: return "Loading the speech model…"
        case .recording: return "Listening…"
        case .finishing: return "Finishing…"
        case .idle: return "Click to record. In any app, hold \(model.talkKey.short) to dictate or double-tap it for long notes."
        }
    }

    private var historyList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("History").font(.headline)
                Spacer()
                TextField("Search", text: $model.search).textFieldStyle(.roundedBorder).frame(width: 160)
                Button("Clear…") { model.confirmingClear = true }.disabled(history.entries.isEmpty)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .confirmationDialog("Delete all past dictations?", isPresented: $model.confirmingClear) {
                Button("Delete All", role: .destructive) { history.clear() }
            } message: { Text("This can't be undone.") }

            if shown.isEmpty {
                Text(history.entries.isEmpty ? "Your dictations will appear here." : "No matches.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { entry in row(entry); Divider().padding(.leading, 16) }
                    }
                }
            }
        }
    }

    private func row(_ entry: History.Entry) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Text(entry.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.text, forType: .string)
                model.copied = entry.id
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if model.copied == entry.id { model.copied = nil } }
            } label: { Image(systemName: model.copied == entry.id ? "checkmark" : "doc.on.doc").frame(width: 18) }
                .help("Copy").accessibilityLabel("Copy")
            Button { history.delete(entry) } label: { Image(systemName: "trash").frame(width: 18) }
                .help("Delete").accessibilityLabel("Delete")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func permission(_ text: String, pane: String) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Open Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.12))
    }
}
