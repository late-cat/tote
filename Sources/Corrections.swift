import Foundation

/// Words Tote keeps mishearing, learned when the user fixes them by hand. Kept in a small text file on this Mac.
enum Corrections {
    static var file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Tote/corrections.txt")
    private static let header = "# heard = meant, one per line. Tote adds a line when you fix a word while dictating or just after.\n"
    private static var cache: (date: Date?, map: [String: String]) = (nil, [:])

    private static func load() -> [String: String] {
        let date = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        if date != nil, date == cache.date { return cache.map }
        var map: [String: String] = [:]
        for line in ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n") where !line.hasPrefix("#") {
            let p = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if p.count == 2, !p[0].isEmpty, !p[1].isEmpty { map[p[0].lowercased()] = p[1] }
        }
        cache = (date, map)
        return map
    }

    private static func save(_ map: [String: String]) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let lines = map.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value)\n" }.joined()
        try? (header + lines).write(to: file, atomically: true, encoding: .utf8)
        cache.date = nil
    }

    static func prepareFile() { if !FileManager.default.fileExists(atPath: file.path) { save([:]) } }

    static func add(_ heard: String, _ meant: String) {
        var map = load()
        map[meant.lowercased()] = nil // the opposite rule would undo this one
        map[heard.lowercased()] = meant
        save(map)
    }

    static func remove(_ heard: String) {
        var map = load()
        map[heard.lowercased()] = nil
        save(map)
    }

    /// Whether the text holds a word that is often misheard.
    static func concerns(_ text: String) -> Bool {
        let map = load()
        return !map.isEmpty && text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.contains { map[String($0)] != nil }
    }

    /// Replaces misheard words. With `choose`, each one is judged by its sentence, because the heard word
    /// is sometimes the right one ("an odd feeling"); without a clear answer the learned word wins.
    static func apply(_ text: String, choose: ((_ sentence: String, _ heard: String, _ meant: String) -> String?)? = nil) -> String {
        let map = load()
        guard !map.isEmpty else { return text }
        func isPart(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "'" || c == "’" }
        var out = "", at = text.startIndex
        while at < text.endIndex {
            guard isPart(text[at]) else {
                out.append(text[at])
                at = text.index(after: at)
                continue
            }
            var end = text[at...].firstIndex { !isPart($0) } ?? text.endIndex
            var word = String(text[at..<end])
            // The longest known phrase wins: "hot sapp" before "hot".
            var next = end, phrase = word
            for _ in 0..<2 {
                guard next < text.endIndex, text[next] == " " else { break }
                let start = text.index(after: next)
                next = text[start...].firstIndex { !isPart($0) } ?? text.endIndex
                guard next > start else { break }
                phrase += " " + text[start..<next]
                if map[phrase.lowercased()] != nil { word = phrase; end = next }
            }
            if let meant = map[word.lowercased()] {
                let stops: Set<Character> = [".", "!", "?", "\n", "।"]
                let from = out.lastIndex(where: stops.contains).map { out.index(after: $0) } ?? out.startIndex
                let to = text[end...].firstIndex(where: stops.contains).map { text.index(after: $0) } ?? text.endIndex
                let sentence = (out[from...] + "____" + text[end..<to]).trimmingCharacters(in: .whitespacesAndNewlines)
                let pick = word.contains(" ") ? meant : choose?(sentence, word.lowercased(), meant) ?? meant
                out += word.first?.isUppercase == true ? pick.prefix(1).uppercased() + pick.dropFirst() : pick
            } else { out += word }
            at = end
        }
        return out
    }

    /// Too common to be rewritten everywhere because of one fix.
    private static let everyday = Set("""
        the and but for not you your she her his him its our they them their this that these those there here then than
        are was were has had have does did done can could will would shall should may might must what when where which
        who whom why how all any some one two now new too also just only very more most much many from with into about
        out off over get got give make made take see say said tell come came went like want need know think use yes
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// The one word (or two, run together or split) that was replaced by a similar one between two versions of a text, if that is all that changed.
    static func learn(from old: String, to new: String) -> (heard: String, meant: String)? {
        func words(_ s: String) -> [String] {
            s.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
        }
        var a = words(old)[...], b = words(new)[...]
        while let x = a.first, let y = b.first, x.lowercased() == y.lowercased() { a.removeFirst(); b.removeFirst() }
        while let x = a.last, let y = b.last, x.lowercased() == y.lowercased() { a.removeLast(); b.removeLast() }
        if a.count + b.count > 2, (1...2).contains(a.count), (1...2).contains(b.count) {
            // "hot sapp" for "WhatsApp": must sound nearly the same when run together.
            let h = a.joined().lowercased(), m = b.joined().lowercased()
            guard h.count >= 5, m.count >= 5, !a.allSatisfy({ everyday.contains($0.lowercased()) }), h.allSatisfy(\.isLetter),
                  !h.hasPrefix(m), !m.hasPrefix(h) || h == m, distance(Array(h), Array(m)) * 3 <= max(h.count, m.count) else { return nil }
            return (a.joined(separator: " ").lowercased(), b.joined(separator: " "))
        }
        guard a.count == 1, b.count == 1, let heard = a.first, let meant = b.first else { return nil }
        let h = heard.lowercased(), m = meant.lowercased()
        // Everyday little words and mere endings (want, wants) are changes of mind, not mishearings.
        guard h.count >= 3, m.count >= 3, !everyday.contains(h), h.allSatisfy(\.isLetter), !h.hasPrefix(m), !m.hasPrefix(h),
              distance(Array(h), Array(m)) <= max(2, (max(h.count, m.count) * 3 + 4) / 5) else { return nil }
        return (h, meant)
    }

    /// Every word fixed between two versions of a text, however much was typed around them.
    static func learnAll(from old: String, to new: String) -> [(heard: String, meant: String)] {
        func words(_ s: String) -> [(plain: String, key: String)] {
            s.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters) }
                .filter { !$0.isEmpty }.map { ($0, $0.lowercased()) }
        }
        var a = words(old)[...], b = words(new)[...]
        let all = min(a.count, b.count), cut = a.count
        while let x = a.first, let y = b.first, x.key == y.key { a.removeFirst(); b.removeFirst() }
        while let x = a.last, let y = b.last, x.key == y.key { a.removeLast(); b.removeLast() }
        guard !a.isEmpty, !b.isEmpty, a.count <= 600, b.count <= 600 else { return [] }
        let x = Array(a), y = Array(b)
        // The longest common run of words tells which ones stayed; what lies between them was changed.
        var same = [[Int]](repeating: [Int](repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in x.indices.reversed() {
            for j in y.indices.reversed() {
                same[i][j] = x[i].key == y[j].key ? same[i + 1][j + 1] + 1 : max(same[i + 1][j], same[i][j + 1])
            }
        }
        // Mostly different: rewritten, or another text altogether.
        guard all <= 2 || (cut - x.count + same[0][0]) * 3 >= all else { return [] }
        var found: [(heard: String, meant: String)] = [], from: [String] = [], to: [String] = [], i = 0, j = 0
        let wrongCount = x.count
        func close() {
            if let x = from.first, let y = to.first {
                if let fix = learn(from: from.joined(separator: " "), to: to.joined(separator: " ")) { found.append(fix) }
                // Deleted back to the wrong word, so the good words after it went too: "my orc after that" became "my work".
                else if from.count > 1, i == wrongCount, let fix = (from.count > 2 && to.count == 1 ? learn(from: x + " " + from[1], to: y) : nil) ?? learn(from: x, to: y) { found.append(fix) }
            }
            from = []
            to = []
        }
        while i < x.count || j < y.count {
            if i < x.count, j < y.count, x[i].key == y[j].key { close(); i += 1; j += 1 }
            else if j == y.count || (i < x.count && same[i + 1][j] >= same[i][j + 1]) { from.append(x[i].plain); i += 1 }
            else { to.append(y[j].plain); j += 1 }
        }
        close()
        return found
    }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in 1...a.count {
            var last = row[0]
            row[0] = i
            for j in 1...b.count {
                let next = min(row[j] + 1, row[j - 1] + 1, last + (a[i - 1] == b[j - 1] ? 0 : 1))
                last = row[j]
                row[j] = next
            }
        }
        return row[b.count]
    }
}
