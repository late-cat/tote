import AppKit

// Tote --test <audio file> <en|hi|bn|auto> [words]: runs the engine without the interface, for checks and timing.
if CommandLine.arguments.count >= 4, CommandLine.arguments[1] == "--test" {
    let args = CommandLine.arguments
    let words = args.count > 4 ? args[4] : ""
    let engine = Engine(modelDir: Bundle.main.resourceURL!.appendingPathComponent("models"))
    func cpu() -> Double { Double(clock()) / Double(CLOCKS_PER_SEC) }
    func timed<T>(_ name: String, _ body: () throws -> T) rethrows -> T {
        let c = cpu(), t = Date()
        let r = try body()
        print(String(format: "%@: %.3f s, %.3f core-seconds", name, Date().timeIntervalSince(t), cpu() - c))
        return r
    }
    do {
        try engine.queue.sync {
            let pcm = try AudioFileReader(URL(fileURLWithPath: args[2])).all()
            print(String(format: "audio: %.1f s", Double(pcm.count) / sampleRate))
            var lang = Lang(rawValue: args[3]) ?? .en
            if args[3] == "auto", let d = try timed("detect", { try engine.detect(pcm) }) { lang = d.lang; print("detected:", d) }
            _ = try timed("load") { try engine.model(lang) }
            try engine.startLive(lang, words: words)
            var live = "", ends = 0
            timed("live") {
                for i in stride(from: 0, to: pcm.count, by: 1600) {
                    let r = engine.pushLive(Array(pcm[i..<min(i + 1600, pcm.count)]))
                    live = r.text ?? live
                    ends += (r.ended ?? 0) > 0.5 ? 1 : 0
                }
            }
            live = engine.finishLive()
            print("live text:", live, "| sentence ends:", ends)
            let text = try timed("final") { try engine.transcribe(pcm, lang, words: words) }
            print("final text:", text)
            print("cleaned:", Engine.removeFillers(text))
        }
    } catch { print("error:", error.localizedDescription); exit(1) }
    exit(0)
}

// Opened twice: the first one keeps running.
if let id = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != .current }) { exit(0) }

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
