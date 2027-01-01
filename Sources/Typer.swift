import AppKit
import Carbon.HIToolbox

/// The text box being typed into. A protocol so the logic below can be tested without a real one.
protocol TextBox {
    func isReady() -> Bool
    func needsSpace() -> Bool
    func state() -> BoxState?
    func moveToEnd()
    /// The `n` UTF-16 units before the cursor; nil when the app does not tell.
    func before(_ n: Int) -> String?
    /// Replaces `old`, which ends at the cursor, by `new`. False when nothing arrived in the box.
    func replace(_ old: String, with new: String) -> Bool
    func wait(_ seconds: Double)
    /// Whether the user's own key presses would be noticed.
    var seesUser: Bool { get }
}

struct BoxState: Equatable {
    var text: String
    var cursor: Int, selected: Int // UTF-16
    /// Nothing but blank space follows the cursor.
    var atEnd: Bool {
        let units = Array(text.utf16)
        return cursor + selected >= units.count
            || String(decoding: units[max(0, cursor + selected)...], as: UTF16.self).allSatisfy(\.isWhitespace)
    }
}

/// Types speech into a text box while it is still being recognized, correcting its own words as they change.
/// It only ever deletes what it typed itself. When the user edits the box, it waits, leaves everything there
/// alone from then on, and carries on after the edit.
final class LiveTyper {
    enum Outcome { case nothingTyped, done, stuck }

    private let box: TextBox
    private let now: () -> Date
    /// Scripts where one press of delete may remove less than one visible letter: only final words are typed.
    private let appendOnly: Bool
    private var prefix = ""
    private(set) var typed = ""  // the piece that may still be corrected
    private var settled = 0      // words typed before that piece, never touched again
    private var failed = false   // the box takes no text: leave it to the end
    private var lastTyped = Date.distantPast

    // While the user edits
    private(set) var waiting = false
    private var expected: String? // the whole box as Tote left it
    private var home = false      // dictating at the end of the box, so that is where to carry on
    private var seen: BoxState?
    private var lastChange = Date.distantPast
    /// The user replaced one misheard word.
    var onLearn: ((String, String) -> Void)?

    init(box: TextBox, appendOnly: Bool, now: @escaping () -> Date = Date.init) {
        self.box = box
        self.appendOnly = appendOnly
        self.now = now
    }

    var started: Bool { settled > 0 || !typed.isEmpty }

    /// The user clicked or typed: the cursor may be anywhere.
    func userActed() {
        // A readable box is checked before every word anyway.
        if started, box.state() == nil { beginWaiting() }
    }

    private func beginWaiting() {
        settle()
        lastChange = now()
        if !waiting { seen = nil }
        waiting = true
    }

    private func settle() {
        settled += typed.split(whereSeparator: \.isWhitespace).count
        typed = ""
        prefix = ""
    }

    /// Whether to hold back now because the user is busy in the box.
    private func mustWait() -> Bool {
        if !waiting {
            guard !typed.isEmpty, box.before(typed.utf16.count) != nil else { return false }
            if matches() {
                if let s = box.state() { expected = s.text; home = s.atEnd }
                return false
            }
            if now().timeIntervalSince(lastTyped) > 0.4 { beginWaiting() } // else the app may just be slow
            return true
        }
        let quiet = now().timeIntervalSince(lastChange)
        guard let s = box.state() else {
            waiting = quiet <= 0.8
            return waiting
        }
        if s != seen {
            if seen != nil { lastChange = now() }
            seen = s
            return true
        }
        let changed = expected != nil && s.text != expected
        let need: Double
        if s.selected > 0 { need = 20 }                                                // about to be replaced
        else if changed { need = s.text.count < (expected ?? "").count ? 3 : 1.2 }     // deleted: a new word may follow
        else { need = home && !s.atEnd ? 4 : 0.8 }                                     // clicked somewhere to edit
        if quiet < need { return true }
        endWaiting(s)
        return false
    }

    private func endWaiting(_ s: BoxState) {
        waiting = false
        guard let old = expected, home, Self.related(old, s.text) else { return }
        for (heard, meant) in Corrections.learnAll(from: old, to: s.text) { onLearn?(heard, meant) }
        if !s.atEnd || s.selected > 0 { box.moveToEnd() }
        expected = s.text
    }

    /// Whether `b` is an edited `a`, and not simply another box.
    private static func related(_ a: String, _ b: String) -> Bool {
        let head = a.commonPrefix(with: b).count
        let tail = String(a.dropFirst(head).reversed()).commonPrefix(with: String(b.dropFirst(head).reversed())).count
        return a == b || (head + tail) * 2 >= max(a.count, 1)
    }

    /// Puts `s` in place of the last `n` letters typed, and remembers what the box should look like.
    private func put(_ s: String, deleting n: Int) -> Bool {
        if n == 0, s.isEmpty { return true }
        if typed.isEmpty, let state = box.state() { expected = state.text; home = state.atEnd }
        guard box.replace(String(typed.suffix(n)), with: s) else { return false }
        if home, let e = expected {
            var e = e
            while e.last?.isNewline == true { e.removeLast() } // editors often keep one at the end
            expected = String(e.dropLast(n)) + s
        }
        return true
    }

    private func rest(_ text: String) -> String {
        settled == 0 ? text : text.split(whereSeparator: \.isWhitespace).dropFirst(settled).joined(separator: " ")
    }

    private static func flat(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// `text`: everything heard so far. `stable`: the part of it that will not change any more.
    func update(text: String, stable: String) {
        guard !failed, now().timeIntervalSince(lastTyped) > 0.15, box.isReady(), !mustWait() else { return }
        let words = rest(Self.flat(appendOnly ? stable : text))
        if typed.isEmpty {
            guard !words.isEmpty else { return }
            prefix = box.needsSpace() ? " " : ""
        }
        let target = prefix + words
        guard target != typed else { return }
        let keep = target.commonPrefix(with: typed)
        let extra = typed.count - keep.count
        if extra > 0 {
            if appendOnly { return }
            guard matches() else { return settle() } // cannot see the box: never delete blindly
        }
        guard put(String(target.dropFirst(keep.count)), deleting: extra) else {
            failed = box.isReady() // otherwise the box only went out of reach for now
            return
        }
        typed = target
        lastTyped = now()
    }

    /// `final`: the accurate text. `live`: the live text once complete, used when the accurate one cannot be swapped in.
    func finish(final: String, live: String) -> Outcome {
        guard started else { return .nothingTyped }
        guard !failed else { return .stuck }
        guard box.isReady() else { return rest(live).isEmpty || rest(Self.flat(live)) == typed.trimmingCharacters(in: .whitespaces) ? .done : .stuck }
        if !waiting, !typed.isEmpty, box.before(typed.utf16.count) != nil, !settledMatch() { beginWaiting() }
        if waiting {
            if let state = box.state() { endWaiting(state) }
            waiting = false
        }
        if settled == 0, !appendOnly {
            let target = prefix + final
            let keep = target.commonPrefix(with: typed)
            let extra = typed.count - keep.count
            if extra <= 400, extra == 0 || settledMatch() {
                guard put(String(target.dropFirst(keep.count)), deleting: extra) else { return .stuck }
                typed = target
                return .done
            }
        }
        if typed.isEmpty { prefix = box.needsSpace() ? " " : "" }
        var target = prefix + rest(Self.flat(live))
        if !target.hasPrefix(typed) {
            let keep = target.commonPrefix(with: typed)
            let extra = typed.count - keep.count
            if !appendOnly, extra <= 400, settledMatch() {
                guard put(String(target.dropFirst(keep.count)), deleting: extra) else { return .stuck }
                typed = target
                return .done
            }
            settle()
            target = rest(Self.flat(live))
            if !target.isEmpty { target = " " + target }
        }
        guard put(String(target.dropFirst(typed.count)), deleting: 0) else { return .stuck }
        typed = target
        return .done
    }

    /// The box as it was before an edit that is still going on.
    var beforeEdit: String? { waiting && home ? expected : nil }

    /// Takes back what was typed, when that is safe.
    func cancel() {
        guard !typed.isEmpty, !appendOnly, typed.count <= 2000, box.isReady(), settledMatch() else { return }
        _ = box.replace(typed, with: "")
        typed = ""
    }

    private func matches() -> Bool {
        // An app that does not tell what is in the box is trusted only if nobody can have typed there unnoticed.
        guard let there = box.before(typed.utf16.count) else { return box.seesUser }
        func plain(_ s: String) -> String {
            var s = s.lowercased()
            for (a, b) in [("’", "'"), ("‘", "'"), ("“", "\""), ("”", "\""), ("\u{a0}", " ")] { s = s.replacingOccurrences(of: a, with: b) }
            return s
        }
        return plain(there) == plain(typed)
    }

    /// Like `matches`, but gives the app a moment to catch up with the last keys.
    private func settledMatch() -> Bool {
        for _ in 0..<8 {
            if matches() { return true }
            box.wait(0.06)
        }
        return false
    }
}

/// Learns from words fixed after a dictation has ended, when most fixes are made.
final class FixWatcher {
    private let spoken: String
    private let now: () -> Date
    private let start: Date
    private var base: String?
    private var seen: String?
    private var lastChange: Date
    private var known: [String: String] = [:]
    private(set) var over = false

    /// `spoken`: what was dictated; fixes to other words in the box are not mishearings.
    /// `base`: the box before any fix, or nil to take it from the first look.
    init(spoken: String, base: String?, now: @escaping () -> Date = Date.init) {
        self.spoken = Self.plain(spoken)
        self.base = base
        self.now = now
        start = now()
        lastChange = start
    }

    private static func plain(_ s: String) -> String {
        " " + s.lowercased().split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters) }.joined(separator: " ") + " "
    }

    /// Call about twice a second with the text of the box. Returns newly learned words.
    func look(_ text: String?) -> [(heard: String, meant: String)] {
        guard !over else { return [] }
        // Sent, closed, or too long to compare all the time.
        guard let text, text.count < 20_000, !text.allSatisfy(\.isWhitespace) else { return finish() }
        if base == nil { base = text }
        if text != seen {
            seen = text
            lastChange = now()
            return []
        }
        if now().timeIntervalSince(start) > 90 { return finish() }
        return now().timeIntervalSince(lastChange) >= 2.5 ? learn() : []
    }

    /// The last chance to learn: the message was sent, or a new dictation begins.
    func finish() -> [(heard: String, meant: String)] {
        guard !over else { return [] }
        over = true
        return now().timeIntervalSince(lastChange) >= 0.4 ? learn() : [] // else possibly half a word
    }

    private func learn() -> [(heard: String, meant: String)] {
        guard let base, let seen, seen != base else { return [] }
        let new = Corrections.learnAll(from: base, to: seen).filter { known[$0.heard] != $0.meant && spoken.contains(" \($0.heard) ") }
        for fix in new { known[fix.heard] = fix.meant }
        return new
    }
}

/// Whatever has the keyboard focus on this Mac.
///
/// macOS may drop simulated keys without a word, so the first insertion into each app tries one route after another
/// and looks whether the box really changed.
final class FocusedBox: TextBox {
    enum Route: String, CaseIterable { case keys, appKeys, selection, value }

    static let mark: Int64 = 0x546F7465 // tells our own key presses from the user's
    private static let source = CGEventSource(stateID: .privateState)
    private static var routes: [String: Route] = [:]
    /// The app does not show what is in its box, so nobody knows whether the text arrived.
    private(set) var unsure = false
    private var mine = "" // everything put into the box by the `value` route
    /// The app takes no text in the background: its words wait until it is in front again.
    private var holdsAway = false
    private let testPost: ((CGEvent) -> Void)?
    /// A box that takes text but never shows it, such as Google Docs, which draws its page itself.
    private(set) var blind = false
    private var checked = false
    private static var blindEnd: (box: AXUIElement, keys: UInt32)? // where the last words went into such a box

    init(post: ((CGEvent) -> Void)? = nil) { testPost = post }

    func isReady() -> Bool { Focus.isReady() && !(Focus.isAway && holdsAway) }
    /// The keyboard counter tells; only keys sent through the whole system would be counted with the user's.
    var seesUser: Bool { CGPreflightListenEventAccess() || Self.routes[Focus.app?.bundleIdentifier ?? ""] == .appKeys }
    func needsSpace() -> Bool {
        if blind { return true }
        // Nothing but the keys to stop and start again since the last words went in here.
        if let last = Self.blindEnd, let box = Focus.element(), CFEqual(last.box, box) { return Keyboard.presses &- last.keys <= 2 }
        return Focus.needsSpace()
    }
    func state() -> BoxState? { blind ? nil : Focus.state() }

    func moveToEnd() {
        Focus.moveToEnd()
        wait(0.05)
        guard let s = state(), !s.atEnd || s.selected > 0 else { return }
        guard let app = Focus.app, let e = CGEvent(keyboardEventSource: Self.source, virtualKey: CGKeyCode(kVK_DownArrow), keyDown: true),
              let up = CGEvent(keyboardEventSource: Self.source, virtualKey: CGKeyCode(kVK_DownArrow), keyDown: false) else { return }
        for k in [e, up] { // ⌘↓: the end of the text
            k.flags = .maskCommand
            k.setIntegerValueField(.eventSourceUserData, value: Self.mark)
            k.postToPid(app.processIdentifier)
        }
        wait(0.08)
        if state()?.atEnd != true { Log.write("  \(app.bundleIdentifier ?? "-"): could not go back to the end") }
    }

    func before(_ n: Int) -> String? { blind ? nil : Focus.before(n) }
    func wait(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    func replace(_ old: String, with new: String) -> Bool {
        if testPost != nil { return perform(.keys, old, new) }
        guard let id = Focus.app?.bundleIdentifier else { return false }
        let away = Focus.isAway
        let app = away ? id + " (in the background)" : id // may need another route
        defer { if blind, let box = Focus.element() { Self.blindEnd = (box, Keyboard.presses) } }
        if let route = Self.routes[app] {
            guard !checked, !blind, old.isEmpty else { return perform(route, old, new) }
            checked = true
            guard let was = Focus.snapshot() else {
                if Focus.isInWebPage { goBlind(app) }
                return perform(route, old, new)
            }
            guard perform(route, old, new) else { return false }
            if !changed(from: was), Focus.looksEmpty { goBlind(app) }
            return true
        }
        for route in Route.allCases where route != .keys || CGPreflightPostEventAccess() {
            let was = Focus.snapshot()
            guard perform(route, old, new) else {
                Log.write("  \(app): \(route) refused")
                continue
            }
            guard let was else {
                Log.write("  \(app): \(route) sent, but the box cannot be read")
                unsure = true
                return true
            }
            if changed(from: was) {
                Log.write("  \(app): \(route) works")
                Self.routes[app] = route
                checked = true
                return true
            }
            // Trying the other routes as well could write the words twice.
            if route == .appKeys, Focus.isInWebPage, Focus.looksEmpty {
                Self.routes[app] = route
                goBlind(app)
                return true
            }
            Log.write("  \(app): \(route) had no effect")
        }
        if away { holdsAway = true }
        return false
    }

    private func changed(from was: String) -> Bool {
        for _ in 0..<12 {
            wait(0.05)
            if Focus.snapshot() != was { return true }
        }
        return false
    }

    private func goBlind(_ app: String) {
        Log.write("  \(app): the box does not show its text, typing on without reading it")
        blind = true
    }

    private func perform(_ route: Route, _ old: String, _ new: String) -> Bool {
        switch route {
        case .keys, .appKeys:
            let pid = Focus.app?.processIdentifier ?? 0
            let post: (CGEvent) -> Void = testPost ?? (route == .keys ? { $0.post(tap: .cghidEventTap) } : { $0.postToPid(pid) })
            for _ in old { press(CGKeyCode(kVK_Delete), [0x7F], post) } // some text views ignore a Delete without its character
            // A typed line break would send the message in a chat box; a pasted one does not.
            if new.contains("\n"), !Focus.isAway { Paster.paste(new, post: post) }
            else { type(new.split(whereSeparator: \.isNewline).joined(separator: " "), post) }
            return true
        case .selection:
            guard let element = Focus.element() else { return false }
            return Focus.insert(new, replacing: old.utf16.count, in: element)
        case .value:
            guard let element = Focus.element(), mine.hasSuffix(old) else { return false }
            let all = mine.dropLast(old.count) + new
            guard Focus.rewrite(mine, to: String(all), in: element) else { return false }
            mine = String(all)
            return true
        }
    }

    private func type(_ s: String, _ post: (CGEvent) -> Void) {
        var chunk: [UInt16] = []
        let most = Focus.isInWebPage ? 1 : 16 // pages that handle keys themselves expect one letter at a time
        for c in s {
            let units = Array(String(c).utf16)
            if !chunk.isEmpty, chunk.count + units.count > most { press(0, chunk, post); chunk = [] } // one event carries about 20 units
            chunk += units
        }
        if !chunk.isEmpty { press(0, chunk, post) }
    }

    private func press(_ key: CGKeyCode, _ text: [UInt16], _ post: (CGEvent) -> Void) {
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: Self.source, virtualKey: key, keyDown: down) else { continue }
            e.flags = []
            e.setIntegerValueField(.eventSourceUserData, value: Self.mark)
            e.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text)
            post(e)
        }
        usleep(1000)
    }
}

enum VoiceCommands {
    /// "scratch that" removes the sentence before it; "new line" and "new paragraph" break the line.
    /// They count only when said on their own, between pauses, so "a new line of shoes" stays as it is.
    static func apply(_ text: String) -> String {
        var s = text
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        while let r = s.range(of: "(?:^|(?<=[.!?,…\\n])\\s*)(?:scratch|delete) that(?:[.!?,…]+\\s*|$)", options: options) {
            let head = s[..<r.lowerBound].replacingOccurrences(of: "[.!?,…\\s]+$", with: "", options: .regularExpression)
            let cut = head.range(of: "[.!?…]\\s+|\\n", options: [.regularExpression, .backwards])
            // `.backwards` is ignored for patterns, so look for the last one by hand.
            var start = head.startIndex, from = head.startIndex
            if cut != nil {
                while let m = head.range(of: "[.!?…]\\s+|\\n", options: .regularExpression, range: from..<head.endIndex) {
                    start = m.upperBound
                    from = m.upperBound
                }
            }
            s = String(head[..<start]) + s[r.upperBound...]
        }
        while let r = s.range(of: "(?:^|(?<=[.!?,…\\n])\\s*)new (?:line|paragraph)(?:[.!?,…]+\\s*|$)", options: options) {
            let isParagraph = s[r].lowercased().contains("paragraph")
            var head = String(s[..<r.lowerBound])
            if head.hasSuffix(",") { head.removeLast() }
            let tail = s[r.upperBound...]
            s = head + (isParagraph ? "\n\n" : "\n") + tail.prefix(1).uppercased() + tail.dropFirst()
        }
        return s.trimmingCharacters(in: .whitespaces)
    }
}

/// A short diary for finding problems. It never contains what was said.
enum Log {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Tote.log")
    static func write(_ s: String) {
        let line = Data("\(Date().formatted(.iso8601)) \(s)\n".utf8)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        if size > 0, size < 200_000, let h = try? FileHandle(forWritingTo: url) {
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: line)
            try? h.close()
        } else { try? line.write(to: url) }
    }
}
