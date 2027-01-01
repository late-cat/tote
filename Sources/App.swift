import AppKit
import AVFoundation
import Carbon.HIToolbox
import ServiceManagement

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum State { case idle, recording, finishing }

    private static func newEngine() -> Engine { Engine(modelDir: Bundle.main.resourceURL!.appendingPathComponent("models")) }
    private var engine = App.newEngine()
    private let recorder = Recorder()
    private let keys = HotKeys()
    private var bar: Bar!
    private var item: NSStatusItem!
    private var state = State.idle
    private var startedAt = Date.distantPast
    private var take = 0 // identifies a recording, so late callbacks from an older one are ignored
    private var live = "", stable = ""
    private var typer: LiveTyper?
    private var box = FocusedBox()
    private var warmedUp = false
    private var learned: (heard: String, meant: String)?
    private var keysSeen: UInt32 = 0
    private var fixes: (watcher: FixWatcher, timer: Timer)?
    private var inputMonitor: Any?
    private var appObserver: NSObjectProtocol?
    private var asked: Set<String> = [] // apps Tote asked access for since it was opened
    private var allowed = false
    private var pause: (at: Date, finished: Bool)?
    private var away = false // asleep or locked: nothing may be pasted
    private var ticker: Timer?
    private var recent: [String] = [] // in memory only
    private var signals: [DispatchSourceSignal] = []
    private let prefs = UserDefaults.standard

    private var choice: String { prefs.string(forKey: "language") ?? "en" } // "en", "hi", "bn" or "auto"
    private var liveLang: Lang { Lang(rawValue: choice) ?? .en }
    private var wordsFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Tote/words.txt")
    }
    private var words: String {
        ((try? String(contentsOf: wordsFile, encoding: .utf8)) ?? "")
            .split(separator: "\n").filter { !$0.hasPrefix("#") }.joined(separator: "\n")
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        prefs.register(defaults: ["live": true, "autoStop": false, "fillers": true, "commands": true, "learn": true, "micKey": true])
        bar = Bar()
        bar.onClose = { [weak self] in self?.forceStop() }
        bar.onFinish = { [weak self] in if self?.state == .recording { self?.finish() } }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        updateIcon()

        if prefs.bool(forKey: "micKey"), !MicKey.set(true) { bar.message("The mic key could not be set up. Use ⌃⌥D instead.", seconds: 10) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            if self?.prefs.bool(forKey: "micKey") == true { MicKey.set(true) }
        }
        let leave: (Notification) -> Void = { [weak self] _ in
            self?.away = true
            if self?.state == .recording { self?.finish() }
        }
        let back: (Notification) -> Void = { [weak self] _ in self?.away = false }
        let space = NSWorkspace.shared.notificationCenter, system = DistributedNotificationCenter.default()
        space.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: leave)
        space.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: back)
        system.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main, using: leave)
        system.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main, using: back)
        keys.register(1, key: kVK_F20) { [weak self] in self?.key(down: $0) }
        keys.register(2, key: kVK_ANSI_D, modifiers: controlKey | optionKey) { [weak self] in self?.key(down: $0) }
        for s in [SIGTERM, SIGINT] {
            signal(s, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: s, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }

        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        NSApp.mainMenu = SettingsWindow.mainMenu()
        // Show the window when the user opens Tote, but not when the Mac starts it at login.
        let atLogin = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !atLogin { settings.show() }
        let lang = liveLang
        engine.queue.async { [engine] in
            do { try engine.model(lang) } catch { DispatchQueue.main.async { self.bar.message(error.localizedDescription, seconds: 10) } }
        }
    }

    func applicationWillTerminate(_ n: Notification) { MicKey.set(false) }

    // MARK: Key

    /// Press once to start, press again to stop. Letting go of the key does nothing.
    private func key(down: Bool) {
        guard down else { return }
        switch state {
        case .idle: begin()
        case .recording: finish()
        case .finishing: bar.message("Still writing the last one…", seconds: 2)
        }
    }

    private func begin() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            bar.message("Tote needs the microphone. Turn it on in System Settings → Privacy & Security → Microphone.", seconds: 8)
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            return
        }
        endWatchingFixes()
        take += 1
        let id = take
        live = ""
        stable = ""
        pause = nil
        learned = nil
        warmedUp = false
        startedAt = Date()
        keysSeen = Keyboard.presses
        Focus.release()
        Focus.wakeFrontApp()
        Focus.pin()
        allowed = Access.allowed()
        if !allowed, let app = Access.front, let name = app.bundleIdentifier, name != "com.apple.systempreferences",
           asked.insert(name).inserted { Access.ask(app) }
        Log.write("start: allowed \(allowed), keys out \(CGPreflightPostEventAccess()), keys in \(CGPreflightListenEventAccess()), app \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-"), focus \(Focus.role()) \(Focus.current())")

        // The engine hears live audio for live text, and also when it has to notice the end of speech.
        let listen = prefs.bool(forKey: "live") || prefs.bool(forKey: "autoStop")
        let showLive = prefs.bool(forKey: "live")
        if listen {
            let lang = liveLang, words = self.words
            engine.queue.async { [engine] in try? engine.startLive(lang, words: words) }
        }
        do {
            try recorder.start { [weak self, engine] chunk in
                let level = (chunk.reduce(0) { $0 + $1 * $1 } / Float(max(1, chunk.count))).squareRoot()
                DispatchQueue.main.async {
                    guard let self, self.take == id, self.state == .recording else { return }
                    self.bar.level(level)
                }
                guard listen else { return }
                engine.queue.async {
                    let r = engine.pushLive(chunk)
                    let sure = engine.stableText
                    guard r.text != nil || r.ended != nil else { return }
                    DispatchQueue.main.async {
                        guard let self, self.take == id, self.state == .recording else { return }
                        if let t = r.text, t != self.live {
                            self.live = t
                            self.stable = sure
                            self.pause = nil
                            if showLive { self.showLive() }
                        }
                        if let p = r.ended { self.pause = (Date(), p > 0.5) }
                    }
                }
            }
        } catch {
            engine.queue.async { [engine] in engine.endLive() }
            bar.message("The microphone could not start: \(error.localizedDescription)")
            return
        }
        state = .recording
        updateIcon()
        // In automatic mode the language is known only at the end, so nothing is typed before that.
        if showLive, choice != "auto" {
            box = FocusedBox()
            typer = LiveTyper(box: box, appendOnly: liveLang != .en)
            typer?.onLearn = { [weak self] heard, meant in
                guard let self, self.prefs.bool(forKey: "learn") else { return }
                Corrections.add(heard, meant)
                self.learned = (heard, meant)
            }
            watchUser()
        }
        self.showLive()
        keys.register(3, key: kVK_Escape) { [weak self] down in if down { self?.cancel() } }
        ticker = .scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
    }

    /// Fillers and spoken commands, handled the same way in the live and in the final text.
    /// `weigh`: judge misheard words by their sentence, which takes a moment and must not happen on the main thread.
    private func polish(_ text: String, _ lang: Lang, weigh: Bool = false) -> String {
        let deadline = Date().addingTimeInterval(3)
        let text = Corrections.apply(text, choose: !weigh || lang != .en ? nil : {
            Chooser.pick($0, $1, $2, within: min(2, deadline.timeIntervalSinceNow))
        })
        guard lang == .en else { return text }
        let s = prefs.bool(forKey: "fillers") ? Engine.removeFillers(text) : text
        return prefs.bool(forKey: "commands") ? VoiceCommands.apply(s) : s
    }

    /// The words go into the text box; the bar shows them only when there is no box to type in.
    private func showLive() {
        if typer?.waiting == true { bar.listening(words: "Waiting while you edit") }
        else if Focus.isAway, let name = Focus.app?.localizedName { bar.listening(words: "Listening for \(name)") }
        else { bar.listening(words: typer?.started == true ? "" : live) }
    }

    private func watchUser() {
        let events: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        inputMonitor = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] e in
            if e.cgEvent?.getIntegerValueField(.eventSourceUserData) == FocusedBox.mark { return }
            if e.type == .keyDown, [kVK_F20, kVK_Escape].contains(Int(e.keyCode)) { return }
            if e.type == .keyDown, Int(e.keyCode) == kVK_ANSI_D, e.modifierFlags.contains([.control, .option]) { return }
            self?.typer?.userActed()
        })
        appObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.state == .recording else { return }
            if self.typer?.started != true { Focus.wakeFrontApp() } // a box may still be chosen there
            self.showLive()
        }
    }

    /// Keeps an eye on the box after a dictation, to learn from words fixed there.
    private func watchFixes(_ spoken: String, base: String? = nil) {
        endWatchingFixes()
        guard prefs.bool(forKey: "learn"), let read = Focus.reader() else { return }
        let watcher = FixWatcher(spoken: spoken, base: base)
        // The first look comes after half a second, when the app has taken in the last keys.
        fixes = (watcher, .scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            let found = watcher.look(read())
            if watcher.over { self.endWatchingFixes() }
            self.keep(found)
            guard self.state == .idle, let last = found.last else { return }
            self.bar.learned(last.heard, last.meant) { Corrections.remove(last.heard) }
        })
    }

    private func endWatchingFixes() {
        guard let (watcher, timer) = fixes else { return }
        fixes = nil
        timer.invalidate()
        keep(watcher.finish())
    }

    private func keep(_ found: [(heard: String, meant: String)]) {
        guard !found.isEmpty, prefs.bool(forKey: "learn") else { return }
        for (heard, meant) in found { Corrections.add(heard, meant) }
        Log.write("learned \(found.count) after the end")
    }

    private func stopTyping() {
        stopWatching()
        typer = nil
        Focus.release()
    }

    private func stopWatching() {
        if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }
        if let appObserver { NSWorkspace.shared.notificationCenter.removeObserver(appObserver) }
        inputMonitor = nil
        appObserver = nil
    }

    private func tick() {
        guard state == .recording else { return }
        if !warmedUp, liveLang == .en, Corrections.concerns(live) {
            warmedUp = true
            DispatchQueue.global().async { Chooser.warmUp() }
        }
        noticeKeys(allowing: 0)
        if let typer, !away {
            var text = live
            while text.hasSuffix(".."), text.hasSuffix(".") { text.removeLast() } // "..." only means: still talking
            let before = typer.started, waited = typer.waiting, access = Access.allowed(Focus.app)
            if access != allowed { // just allowed, or moved to another app
                allowed = access
                stopWatching()
                watchUser()
                Focus.wakeFrontApp()
                showLive()
            }
            typer.update(text: polish(text, liveLang), stable: polish(stable, liveLang))
            if typer.started != before || typer.waiting != waited { showLive() }
        }
        if prefs.bool(forKey: "autoStop"), let pause,
           Date().timeIntervalSince(pause.at) > (pause.finished ? 1.5 : 4) { finish() }
        else if Date().timeIntervalSince(startedAt) > 2 * 3600 { finish() } // forgotten: memory grows by about 230 MB an hour
    }

    /// Tells the typer when the user pressed keys. `allowing`: the one that ends the dictation.
    private func noticeKeys(allowing n: UInt32) {
        let now = Keyboard.presses
        if now &- keysSeen > n { typer?.userActed() }
        keysSeen = now
    }

    private func leaveRecording(_ next: State) {
        noticeKeys(allowing: 1)
        ticker?.invalidate()
        keys.unregister(3)
        state = next
        updateIcon()
    }

    /// The cross: stops at once, whatever Tote is doing, and leaves it ready for the next key press.
    /// Nothing said is lost: typed words stay where they are, others are kept in the menu.
    private func forceStop() {
        guard state != .idle else { return }
        Log.write("end: force stop while \(state)")
        take += 1 // results still on their way are ignored
        _ = recorder.stop()
        if state == .finishing { engine = Self.newEngine() } // the old one may be busy or stuck
        else { engine.queue.async { [engine] in engine.endLive() } }
        let text = polish(live, liveLang), typed = typer?.started == true
        if typed { watchFixes(text, base: typer?.beforeEdit) }
        live = ""
        stopTyping()
        leaveRecording(.idle)
        guard !text.isEmpty else { return }
        remember(text)
        if !typed { bar.message("Stopped. Your words are in Tote’s menu.", seconds: 3) }
    }

    private func remember(_ text: String) {
        recent.insert(text, at: 0)
        recent = Array(recent.prefix(10))
    }

    /// Esc: stops and takes back what was typed.
    private func cancel() {
        guard state == .recording else { return }
        Log.write("end: cancelled")
        _ = recorder.stop()
        engine.queue.async { [engine] in engine.endLive() }
        typer?.cancel()
        stopTyping()
        leaveRecording(.idle)
        bar.hide()
    }

    private func finish() {
        leaveRecording(.finishing)
        let id = take
        bar.working()
        // A short tail, so the last word is not cut off by a quick release.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in
            guard take == id, state == .finishing else { return }
            let pcm = recorder.stop()
            if !pcm.contains(where: { $0 != 0 }) {
                engine.queue.async { [engine] in engine.endLive() }
                stopTyping()
                state = .idle
                updateIcon()
                bar.message("No sound came from the microphone. Check the input in System Settings → Sound.", seconds: 6)
                return
            }
            let auto = choice == "auto", fixed = liveLang, words = self.words
            engine.queue.async { [engine] in
                let heard = engine.finishLive()
                let result = Result { () throws -> (String, Lang) in
                    var lang = fixed
                    if auto {
                        guard let found = try engine.detect(pcm) else { return ("", fixed) }
                        lang = found.lang
                    }
                    let text = try engine.transcribe(pcm, lang, words: words)
                    if !auto { engine.unload(except: [fixed]) }
                    return (text, lang)
                }
                let final = result.map { self.polish($0.0, $0.1, weigh: true) }, live = self.polish(heard, fixed, weigh: true)
                DispatchQueue.main.async {
                    guard self.take == id else { return }
                    self.deliver(final, live: live)
                }
            }
        }
    }

    private func deliver(_ result: Result<String, Error>, live: String) {
        defer { stopTyping() }
        state = .idle
        updateIcon()
        switch result {
        case .failure(let error):
            Log.write("end: \(error.localizedDescription)")
            if live.isEmpty { bar.message(error.localizedDescription, seconds: 8) }
            else {
                remember(live)
                if typer?.started == true { bar.hide() } else { bar.result(live) }
            }
        case .success(""):
            Log.write("end: no speech")
            typer?.cancel()
            bar.message("I didn't hear any speech.", seconds: 2)
        case .success(let text):
            remember(text)
            guard Access.allowed(Focus.app), !away else {
                Log.write("end: shown in the bar, allowed \(Access.allowed(Focus.app)), away \(away)")
                bar.result(text)
                return
            }
            var outcome = typer?.finish(final: text, live: live) ?? .nothingTyped
            if outcome != .done, Focus.isAway, let app = Focus.app {
                // The app takes no text in the background, so it has to come forward for a moment.
                app.activate()
                for _ in 0..<20 where Focus.isAway { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
                Log.write("  brought the app forward: \(!Focus.isAway)")
                if !Focus.isAway { outcome = typer?.finish(final: text, live: live) ?? .nothingTyped }
            }
            switch outcome {
            case .done:
                Log.write("end: typed live")
                watchFixes(live + " " + text)
                if box.unsure { bar.result(text, seconds: 8) }
                else if let (heard, meant) = learned { bar.learned(heard, meant) { Corrections.remove(heard) } }
                else { bar.hide() }
                return
            case .stuck:
                Log.write("end: the text box went away or takes no text")
                bar.result(text)
                return
            case .nothingTyped: break
            }
            Log.write("end: focus \(Focus.role()) \(Focus.current())")
            switch Focus.current() {
            case .textBox:
                let box = FocusedBox()
                if box.replace("", with: box.needsSpace() ? " " + text : text), !box.unsure { bar.hide(); watchFixes(text) }
                else { bar.result(text) }
            case .unknown: // perhaps a text box: try, but keep the words on screen in case it was not
                let box = FocusedBox()
                _ = box.replace("", with: box.needsSpace() ? " " + text : text)
                bar.result(text, seconds: 20)
            case .nothing:
                bar.result(text)
            }
        }
    }

    // MARK: Window

    private static let switches = [("Type while I talk", "live"), ("Stop by itself when I finish talking", "autoStop"),
                                   ("Remove “um” and “uh”", "fillers"), ("Spoken commands: “scratch that”, “new line”", "commands"),
                                   ("Learn from words I fix", "learn"), ("Use the mic (F5) key", "micKey")]

    private lazy var settings = SettingsWindow(
        options: Self.switches.map { title, key in
            .init(title: title, isOn: { [prefs] in prefs.bool(forKey: key) }, toggle: { [weak self] in self?.flip(key) })
        } + [.init(title: "Open at login", isOn: { SMAppService.mainApp.status == .enabled }, toggle: { [weak self] in self?.toggleLogin() })],
        choices: Lang.allCases.map { ($0.title, $0.rawValue) } + [("Detect automatically", "auto")],
        language: { [weak self] in self?.choice ?? "en" },
        pick: { [weak self] in self?.setLanguage($0) },
        status: { [prefs] in
            AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
                ? "Click in any text box, press \(prefs.bool(forKey: "micKey") ? "F5" : "⌃⌥D") and talk. Press it again to finish."
                : "Tote needs the microphone. Turn it on in System Settings → Privacy & Security → Microphone."
        },
        openApps: { [weak self] in self?.openAccessibility() })

    /// Opened from Applications or Spotlight while already running.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        settings.show()
        return false
    }

    @objc private func showSettings() { settings.show() }

    // MARK: Menu

    private func updateIcon() {
        let symbol = [State.idle: "mic", .recording: "mic.fill", .finishing: "waveform"][state]!
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Tote")
        item.button?.contentTintColor = state == .recording ? .systemRed : nil
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, to m: NSMenu? = nil, on: Bool = false, value: Any? = nil) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            i.state = on ? .on : .off
            i.representedObject = value
            (m ?? menu).addItem(i)
        }
        add("Press the mic key (F5) to start and stop, or ⌃⌥D", nil)
        if state == .recording {
            add("Finish dictation", #selector(finishFromMenu))
            add("Cancel dictation", #selector(cancelFromMenu))
        }
        add("Apps Tote may type in…", #selector(openAccessibility))
        menu.addItem(.separator())
        for l in Lang.allCases { add(l.title, #selector(pickLanguage), on: choice == l.rawValue, value: l.rawValue) }
        add("Detect automatically", #selector(pickLanguage), on: choice == "auto", value: "auto")
        menu.addItem(.separator())
        for (title, key) in Self.switches { add(title, #selector(toggle), on: prefs.bool(forKey: key), value: key) }
        add("Open at login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        if !recent.isEmpty {
            let sub = NSMenu()
            for t in recent { add(t.replacingOccurrences(of: "\n", with: " ").prefix(60) + (t.count > 60 ? "…" : ""), #selector(copyRecent), to: sub, value: t) }
            let i = NSMenuItem(title: "Copy a recent dictation", action: nil, keyEquivalent: "")
            i.submenu = sub
            menu.addItem(i)
        }
        add("Open Tote…", #selector(showSettings))
        add("My names and words…", #selector(editWords))
        add("Words Tote learned…", #selector(editCorrections))
        add("Transcribe an audio file…", #selector(transcribeFile))
        menu.addItem(.separator())
        add("Quit Tote", #selector(quit))
    }

    @objc private func pickLanguage(_ sender: NSMenuItem) { setLanguage(sender.representedObject as! String) }

    private func setLanguage(_ code: String) {
        prefs.set(code, forKey: "language")
        let lang = liveLang
        engine.queue.async { [engine] in _ = try? engine.model(lang) }
    }

    @objc private func toggle(_ sender: NSMenuItem) { flip(sender.representedObject as! String) }

    private func flip(_ key: String) {
        prefs.set(!prefs.bool(forKey: key), forKey: key)
        if key == "micKey" { MicKey.set(prefs.bool(forKey: key)) }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { bar.message(error.localizedDescription, seconds: 8) }
    }

    @objc private func copyRecent(_ sender: NSMenuItem) { Paster.copy(sender.representedObject as! String) }

    @objc private func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func editCorrections() {
        Corrections.prepareFile()
        NSWorkspace.shared.open(Corrections.file)
    }

    @objc private func editWords() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: wordsFile.path) {
            try? fm.createDirectory(at: wordsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? "# One unusual name or word per line, up to about 30. Save, then dictate again.\n".write(to: wordsFile, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(wordsFile)
    }

    @objc private func transcribeFile() {
        guard state == .idle else { return }
        NSApp.activate(ignoringOtherApps: true)
        let open = NSOpenPanel()
        open.allowedContentTypes = [.audio]
        guard open.runModal() == .OK, let url = open.url else { return }
        let save = NSSavePanel()
        save.allowedContentTypes = [.plainText]
        save.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + ".txt"
        guard save.runModal() == .OK, let out = save.url, state == .idle else { return }
        take += 1
        let id = take
        live = ""
        state = .finishing
        updateIcon()
        bar.working()
        let auto = choice == "auto", fixed = liveLang, words = self.words
        engine.queue.async { [engine] in
            let result = Result { () throws in
                var lang = fixed
                if auto {
                    let probe = try AudioFileReader(url)
                    var head: [Float] = []
                    while head.count < 60 * Int(sampleRate), let c = try probe.next() { head += c }
                    lang = try engine.detect(head)?.lang ?? .en
                }
                let reader = try AudioFileReader(url)
                try engine.transcribe(lang, words: words) { try reader.next() }.write(to: out, atomically: true, encoding: .utf8)
            }
            DispatchQueue.main.async {
                guard self.take == id else { return }
                self.state = .idle
                self.updateIcon()
                switch result {
                case .success: self.bar.hide(); NSWorkspace.shared.open(out)
                case .failure(let e): self.bar.message(e.localizedDescription, seconds: 8)
                }
            }
        }
    }

    @objc private func finishFromMenu() { if state == .recording { finish() } }

    @objc private func cancelFromMenu() { cancel() }

    @objc private func quit() { NSApp.terminate(nil) }
}
