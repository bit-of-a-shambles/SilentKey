import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum InputMode: String, CaseIterable, Identifiable {
    case english = "Dictation"
    case phrases = "My phrases"
    var id: String { rawValue }
}

enum Panel: String, Identifiable {
    case settings, phrases, download
    var id: String { rawValue }
}

@MainActor
final class Studio: ObservableObject {
    enum Phase { case idle, capturing, interpreting }
    @Published private(set) var phase = Phase.idle
    @Published private(set) var preview: CGImage?
    @Published private(set) var tracked = false
    @Published private(set) var guidance = ""
    @Published private(set) var elapsed = 0.0
    @Published private(set) var message = ""
    @Published private(set) var problem = false
    @Published private(set) var choices: [String] = []
    @Published private(set) var text = ""
    @Published private(set) var installed = ModelPack.english.installed
    @Published private(set) var wordingInstalled = ModelPack.wording.installed
    @Published private(set) var downloading: ModelPack?
    @Published private(set) var checkingWording = false
    @Published private(set) var suggestedReading: String?
    @Published var wordingEnabled = false {
        didSet {
            UserDefaults.standard.set(wordingEnabled, forKey: "wordingEnabled")
            if !wordingEnabled {
                useDraft = false
                if oldValue { Task { await recogniser.unload() } }
            }
        }
    }
    @Published var useDraft = false {
        didSet { UserDefaults.standard.set(useDraft, forKey: "useDraft") }
    }
    @Published private(set) var book = PhraseBook()
    @Published private(set) var teaching: String?
    @Published var panel: Panel?
    @Published var panelError = ""
    @Published var mode = InputMode.english {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "mode") }
    }
    private let camera = Camera()
    private let recogniser = Recogniser()
    private var captured = [CameraFrame]()
    private var timer: Task<Void, Never>?
    private var installer: Task<Void, Never>?
    private var wordingTask: Task<Void, Never>?
    private var rawChoices = [String]()
    private var skipWording = false
    private var base = ""
    private var previousTime: Double?
    private var phraseFileReadable = true
    private var started = false
    #if os(macOS)
    private let shortcut = Shortcut()
    private var target: InsertionTarget?
    private var outside = false
    private var containsShortcutTake = false
    @Published private(set) var registered = false
    @Published var shortcutEnabled = true {
        didSet {
            UserDefaults.standard.set(shortcutEnabled, forKey: "hotkey")
            registerShortcut()
        }
    }
    @Published var insertEnabled = false {
        didSet { UserDefaults.standard.set(insertEnabled, forKey: "insert") }
    }
    #endif

    var busy: Bool { phase != .idle || downloading != nil }
    var canCheckWording: Bool { mode == .english && installed && wordingInstalled && wordingEnabled }
    var otherReadings: [String] { choices.filter { base + $0 != text } }

    private var context: String {
        guard useDraft else { return "" }
        #if os(macOS)
        // The shortcut can be used in several unrelated apps. No external
        // field or mixed draft should influence a later language check.
        guard !outside, !containsShortcutTake else { return "" }
        #endif
        return String(text.suffix(160))
    }
    var needsModel: Bool { mode == .english && !installed }
    var needsExamples: Bool { mode == .phrases && teaching == nil && book.labels.isEmpty }
    var limit: Double { mode == .english ? 10 : 8 }

    func prepare() {
        guard !started else { return }
        started = true
        do { book = try LocalFiles.load() }
        catch {
            phraseFileReadable = false
            notify("Could not load your phrases. The saved file has been left untouched.", error: true)
        }
        let defaults = UserDefaults.standard
        mode = InputMode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .english
        wordingEnabled = installed && wordingInstalled && defaults.bool(forKey: "wordingEnabled")
        useDraft = wordingEnabled && defaults.bool(forKey: "useDraft")
        #if os(macOS)
        insertEnabled = defaults.bool(forKey: "insert")
        shortcutEnabled = defaults.object(forKey: "hotkey") as? Bool ?? true
        #endif
    }

    private func notify(_ value: String, error: Bool = false) {
        message = value
        problem = error
    }

    func show(_ section: Panel) {
        guard !busy else { return }
        panelError = ""
        panel = section
    }

    func change(_ next: InputMode) {
        guard !busy else { return }
        mode = next
        if next == .phrases { Task { await recogniser.unload() } }
        teaching = nil
        notify("")
    }

    func teach(_ label: String) {
        let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !clean.isEmpty else { return }
        guard phraseFileReadable else { panelError = "Cannot read the saved phrase file."; return }
        mode = .phrases
        teaching = clean
        panel = nil
        notify("Start with your lips at rest, mouth the phrase, then pause.")
    }

    func forget(_ label: String) {
        guard !busy else { return }
        var updated = book
        updated.remove(label)
        do {
            try LocalFiles.save(updated)
            book = updated
            if teaching == label { teaching = nil }
        } catch { panelError = error.localizedDescription }
    }

    func install(_ pack: ModelPack) {
        guard !busy, !pack.installed, pack == .english || installed else { return }
        downloading = pack
        panelError = ""
        installer = Task {
            defer { downloading = nil; installer = nil }
            do {
                try await recogniser.install(pack)
                switch pack {
                case .english:
                    installed = pack.installed
                    mode = .english
                    teaching = nil
                    if panel == .download { panel = nil }
                    notify("English model verified. You can dictate offline.")
                case .wording:
                    wordingInstalled = pack.installed
                    notify("Language model downloaded and verified.")
                }
            } catch {
                panelError = Task.isCancelled ? "Download cancelled." : error.localizedDescription
            }
        }
    }
    func cancelInstall() { installer?.cancel() }

    func removeModel(_ pack: ModelPack) {
        guard !busy else { return }
        panelError = ""
        phase = .interpreting
        Task {
            defer { phase = .idle }
            do {
                try await recogniser.remove(pack)
                wordingEnabled = false
                if pack == .english {
                    installed = false
                    notify("English model removed.")
                } else {
                    wordingInstalled = false
                    notify("Language model removed.")
                }
            } catch { panelError = error.localizedDescription }
        }
    }

    func action() {
        if phase == .capturing { finish(); return }
        guard !busy, panel == nil else { return }
        if needsModel { show(.download); return }
        if needsExamples { show(.phrases); return }
        start()
    }

    private func start() {
        captured.removeAll()
        skipWording = false
        previousTime = nil
        preview = nil
        tracked = false
        elapsed = 0
        guidance = "Starting camera…"
        phase = .capturing
        notify("")
        camera.start(onFrame: { [weak self] in self?.receive($0) },
                     onPreview: { [weak self] in self?.preview = $0 },
                     onError: { [weak self] in self?.fail($0) })
        guard phase == .capturing else { return }
        // Also bound a stalled camera, or a lost global key-up event.
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(18)) } catch { return }
            guard let self, self.phase == .capturing else { return }
            self.fail("Camera timed out. Try again when it is ready.")
        }
    }

    private func receive(_ frame: CameraFrame) {
        guard phase == .capturing else { return }
        tracked = frame.anchors != nil
        guidance = frame.issue ?? "Mouth your words"
        if captured.isEmpty && !tracked { return }
        if let previousTime, frame.time - previousTime < 1.0 / 40 { return }
        previousTime = frame.time
        elapsed = max(0, frame.time - (captured.first?.time ?? frame.time))
        // Bound raw memory even if a camera ignores the chosen preset or rate.
        let bytes = frame.luma.count
        guard bytes > 0, (captured.count + 1) <= (128 * 1024 * 1024) / bytes else {
            finish()
            return
        }
        if let first = captured.first, first.width != frame.width || first.height != frame.height {
            fail("The camera resolution changed. Please try again.")
            return
        }
        captured.append(frame)
        if elapsed >= limit { finish() }
    }

    private func stopCamera() {
        timer?.cancel()
        timer = nil
        camera.stop()
        captured = []
        preview = nil
        tracked = false
        elapsed = 0
    }

    func cancel() {
        guard phase != .interpreting else { return }
        if phase == .capturing { stopCamera() }
        teaching = nil
        phase = .idle
        #if os(macOS)
        outside = false
        target = nil
        #endif
        notify("Cancelled.")
    }

    private func fail(_ reason: String) {
        stopCamera()
        phase = .idle
        #if os(macOS)
        outside = false
        target = nil
        #endif
        notify(reason, error: true)
    }

    func background() {
        if phase == .capturing { cancel() }
        skipWording = true
        if checkingWording { keepOriginal(interrupted: true) }
        Task { await recogniser.unload() }
    }

    private func finish() {
        guard phase == .capturing else { return }
        let frames = captured
        stopCamera()
        phase = .interpreting
        if let label = teaching {
            do {
                var updated = book
                try updated.teach(label, using: Clip(frames).points)
                try LocalFiles.save(updated)
                book = updated
                teaching = nil
                notify("Saved example \(book.count(for: label)) for “\(label)”.")
                phase = .idle
            } catch { fail(error.localizedDescription) }
            return
        }
        Task {
            do {
                let options = try await recogniser.readings(frames, using: mode == .phrases ? book : nil)
                let raw = options.prefix(3).map(\.text)
                guard let first = raw.first else { throw ReadingError("No reading. Try again.") }
                if canCheckWording && !skipWording {
                    // Separate tasks let the camera frames go before loading the LLM.
                    checkWording(options, raw: raw, first: first)
                } else {
                    accept(raw, warning: canCheckWording ? "Check interrupted. Kept the original lip reading." : nil)
                }
            } catch { fail(error.localizedDescription) }
        }
    }

    private func checkWording(_ options: [Reading], raw: [String], first: String) {
        rawChoices = raw
        checkingWording = true
        let fragment = context
        wordingTask = Task {
            do {
                let readings = try await recogniser.corrected(options, context: fragment)
                guard !Task.isCancelled else { return }
                // Only an explicit choice can replace the top visual reading.
                let suggestion = readings.first.flatMap { $0 == first ? nil : $0 }
                accept(raw, suggestion: suggestion)
            } catch {
                guard !Task.isCancelled else { return }
                accept(raw, warning: "Kept the original lip reading. \(error.localizedDescription)")
            }
        }
    }

    func keepOriginal(interrupted: Bool = false) {
        guard checkingWording else { return }
        // A native inference already under way can finish on the actor. Its
        // cancelled task discards the result, so it cannot replace a later take.
        wordingTask?.cancel()
        accept(rawChoices, warning: interrupted ? "Check interrupted. Kept the original lip reading." : nil)
    }

    private func accept(_ readings: [String], suggestion: String? = nil, warning: String? = nil) {
        checkingWording = false
        rawChoices = []
        wordingTask = nil
        guard let best = readings.first else { fail("No reading. Try again."); return }
        base = text
        if let last = base.last, !last.isWhitespace { base += " " }
        suggestedReading = suggestion
        if let suggestion {
            let others = readings.dropFirst().filter { $0 != suggestion }
            choices = [best, suggestion] + Array(others.prefix(1))
        } else {
            choices = readings
        }
        text = base + best
        if let warning {
            notify(warning, error: true)
        } else if suggestion != nil {
            notify("Kept the original lip reading. Compare the Qwen suggestion under Other readings.")
        } else {
            notify("Review the wording before you use it.")
        }
        #if os(macOS)
        if outside {
            containsShortcutTake = true
            if insertEnabled && !canCheckWording {
                if target?.insert(best) == true { notify("Inserted in the original field.") }
                else { notify("Could not insert safely. The draft is here to copy.", error: true) }
            }
        }
        target = nil
        outside = false
        #endif
        phase = .idle
    }

    func select(_ alternative: String) {
        guard !busy, choices.contains(alternative) else { return }
        text = base + alternative
        if alternative == suggestedReading {
            notify("Using the Qwen suggestion. Check for extra or incorrect words.")
        } else if suggestedReading != nil && alternative == choices.first {
            notify("Restored the original lip reading.")
        } else {
            notify("Draft updated.")
        }
    }

    func edit(_ value: String) {
        guard phase == .idle else { return }
        choices = []
        suggestedReading = nil
        #if os(macOS)
        if value.isEmpty { containsShortcutTake = false }
        #endif
        base = ""
        text = value
        notify("")
    }

    func copy() {
        guard !text.isEmpty else { return }
        #if os(macOS)
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(text, forType: .string) else {
            notify("Could not copy the draft.", error: true)
            return
        }
        #else
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
        #endif
        notify("Copied to the clipboard.")
    }

    #if os(macOS)
    private func registerShortcut() {
        shortcut.stop()
        registered = false
        guard shortcutEnabled else { return }
        registered = shortcut.start(onPress: { [weak self] in
            guard let self, !self.busy, self.panel == nil, self.teaching == nil else { return }
            guard !self.needsModel && !self.needsExamples else {
                self.notify("Open SilentKey and set up a recognition mode first.", error: true)
                return
            }
            self.outside = true
            self.target = self.insertEnabled && !self.canCheckWording ? InsertionTarget.capture() : nil
            self.start()
        }, onRelease: { [weak self] in
            if let self, self.outside { self.finish() }
        })
    }
    #endif
}
