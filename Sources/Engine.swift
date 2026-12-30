import Foundation

enum Lang: String, CaseIterable {
    case en, hi, bn
    var title: String { ["en": "English", "hi": "Hindi", "bn": "Bengali"][rawValue]! }
    var file: String { ["en": "en-ru-uk", "hi": "hi-mr-ur", "bn": "bn"][rawValue]! + ".tzf" }
}

struct EngineError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Wraps tinyasr. Every method must run on `queue`: the C objects are not thread-safe.
final class Engine {
    let queue = DispatchQueue(label: "tote.engine", qos: .userInteractive)
    private let dir: URL
    private var models: [Lang: OpaquePointer] = [:]
    private var lid: OpaquePointer?
    private var session: OpaquePointer?
    private var committed: [String] = []
    private let threads: UInt32
    /// Strong enough to win unusual names; from about 8 the engine starts inventing them.
    private let hintScore: Float = 3

    init(modelDir: URL) {
        dir = modelDir
        var n: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.perflevel0.physicalcpu", &n, &size, nil, 0)
        threads = UInt32(max(1, min(n, 4)))
    }

    deinit {
        endLive()
        for m in models.values { tinyasr_free(m) }
        if let lid { tinylid_free(lid) }
    }

    private func path(_ name: String) -> String { dir.appendingPathComponent(name).path }

    private func withError<T>(_ body: (UnsafeMutablePointer<CChar>, Int) -> T?) throws -> T {
        var err = [CChar](repeating: 0, count: 512)
        let result = err.withUnsafeMutableBufferPointer { body($0.baseAddress!, $0.count) }
        guard let result else { throw EngineError(message: String(cString: err)) }
        return result
    }

    @discardableResult
    func model(_ lang: Lang) throws -> OpaquePointer {
        if let m = models[lang] { return m }
        let m: OpaquePointer = try withError {
            tinyasr_load_file(path(lang.file), path("silero_vad.onnx"), $0, $1)
        }
        tinyasr_set_threads(m, threads)
        var err = [CChar](repeating: 0, count: 512)
        if tinyasr_set_para_file(m, path("tinypar.tpar"), &err, err.count) != 1 {
            NSLog("Tote: paragraphs unavailable: %@", String(cString: err))
        }
        models[lang] = m
        return m
    }

    /// Frees models not in `keep`. Call only when no live session is open.
    func unload(except keep: Set<Lang>) {
        guard session == nil else { return }
        for (lang, m) in models where !keep.contains(lang) {
            tinyasr_free(m)
            models[lang] = nil
        }
    }

    // MARK: Live text

    func startLive(_ lang: Lang, words: String) throws {
        endLive()
        let m = try model(lang)
        session = try withError { tinyasr_session_new(m, lang.rawValue, nil, 0, 0, $0, $1) }
        if !words.isEmpty { tinyasr_session_set_context(session, words, nil, nil, hintScore) }
    }

    /// Returns the text so far, and, at a pause, how likely (0...1) it is that the speaker has finished.
    func pushLive(_ pcm: [Float]) -> (text: String?, ended: Double?) {
        guard let session, let raw = tinyasr_session_push(session, pcm, pcm.count) else { return (nil, nil) }
        let events = Self.json(raw)
        var text: String?
        var ended: Double?
        for e in events {
            switch e["type"] as? String {
            case "commit":
                committed += Self.words(e["words"])
                text = Self.join(committed)
            case "partial":
                text = Self.join(committed + Self.words(e["open"]) + Self.words(e["tail"]))
            case "eou":
                ended = e["p"] as? Double
            default: break
            }
        }
        return (text, ended)
    }

    var stableText: String { Self.join(committed) }

    /// Closes the live session and returns all of its text.
    func finishLive() -> String {
        guard let session else { return "" }
        _ = pushLive([Float](repeating: 0, count: 9600)) // a pause, so the last sentence counts as finished
        if let raw = tinyasr_session_finish(session) {
            for e in Self.json(raw) where e["type"] as? String == "commit" { committed += Self.words(e["words"]) }
        }
        let text = Self.join(committed)
        endLive()
        return text
    }

    func endLive() {
        if let session { tinyasr_session_free(session) }
        session = nil
        committed = []
    }

    // MARK: Accurate pass

    /// `next` returns successive chunks of 16 kHz mono audio, then nil.
    func transcribe(_ lang: Lang, words: String, next: () throws -> [Float]?) throws -> String {
        let m = try model(lang)
        let f: OpaquePointer = try withError { tinyasr_file_new(m, lang.rawValue, 0, $0, $1) }
        defer { tinyasr_file_free(f) }
        if !words.isEmpty { tinyasr_file_set_context(f, words, nil, nil, hintScore) }
        var out: [String] = []
        func drain() {
            while let raw = tinyasr_file_next(f) { out += Self.words(Self.json(raw)) }
        }
        while let chunk = try next() {
            tinyasr_file_push(f, chunk, chunk.count)
            drain()
        }
        // Without a pause at the end, the engine takes the last sentence for cut off and writes "...".
        let pause = [Float](repeating: 0, count: 9600)
        tinyasr_file_push(f, pause, pause.count)
        tinyasr_file_finish(f)
        drain()
        return Self.join(out)
    }

    func transcribe(_ pcm: [Float], _ lang: Lang, words: String) throws -> String {
        var pending: [Float]? = pcm
        return try transcribe(lang, words: words) {
            defer { pending = nil }
            return pending
        }
    }

    /// Which of the three languages is spoken; nil when there is no speech.
    func detect(_ pcm: [Float]) throws -> (lang: Lang, p: Float)? {
        if lid == nil {
            let data = try Data(contentsOf: dir.appendingPathComponent("tinylid.bin"))
            let vad = try Data(contentsOf: dir.appendingPathComponent("silero_vad.onnx"))
            lid = data.withUnsafeBytes { tinylid_load($0.bindMemory(to: UInt8.self).baseAddress, data.count) }
            guard lid != nil else { throw EngineError(message: "The language detection model could not be loaded.") }
            _ = vad.withUnsafeBytes { tinylid_set_vad(lid, $0.bindMemory(to: UInt8.self).baseAddress, vad.count) }
            tinylid_set_threads(lid, threads)
        }
        var code = [CChar](repeating: 0, count: 32)
        var p: Float = 0
        guard tinylid_detect(lid, pcm, pcm.count, "en,hi,bn", &code, code.count, &p) == 1,
              let lang = Lang(rawValue: String(cString: code)) else { return nil }
        return (lang, p)
    }

    // MARK: Text

    private static func json(_ raw: UnsafePointer<CChar>) -> [[String: Any]] {
        let data = Data(bytes: raw, count: strlen(raw))
        return (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
    }

    private static func words(_ value: Any?) -> [String] {
        (value as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
    }

    static func join(_ words: [String]) -> String {
        words.joined(separator: " ")
            .replacingOccurrences(of: "[ \\t]*\\n[ \\t]*", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Drops "um", "uh" and similar sounds from English text and repairs the punctuation around them.
    static func removeFillers(_ text: String) -> String {
        let filler = "(?:um+|uh+|uhm+|erm+|hmm+)"
        func sub(_ s: String, _ pattern: String, _ with: String) -> String {
            s.replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive])
        }
        var s = sub(text, "(^|[.!?]\\s+|\\n)(?:\(filler)\\b(?!['-])[,.…]*\\s*)+", "$1\u{1}")
        s = sub(s, ",?[ ]+\(filler)\\b(?!['-]),?(?=[\\s.!?]|$)", "")
        // A sentence that lost its first word needs a new capital.
        while let r = s.range(of: "\u{1}") {
            s.removeSubrange(r)
            if r.lowerBound < s.endIndex, s[r.lowerBound] != "\u{1}" {
                s.replaceSubrange(r.lowerBound...r.lowerBound, with: s[r.lowerBound].uppercased())
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
