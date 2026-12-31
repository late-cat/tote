import AppKit
final class Fake: TextBox {
  var text = "" { didSet { if !own { cursor = text.utf16.count } } }
  var cursor = 0, selected = 0, own = false, ready = true, readable = true, mangle = false, pastes = 0, deleted = 0, dead = false, seesUser = true, moves = 0
  func isReady() -> Bool { ready }
  func state() -> BoxState? { readable ? BoxState(text: text, cursor: cursor, selected: selected) : nil }
  func moveToEnd() { cursor = text.count; selected = 0; moves += 1 }
  func needsSpace() -> Bool { !(text.prefix(cursor).last?.isWhitespace ?? true) }
  func before(_ n: Int) -> String? { readable ? String(text.prefix(cursor).suffix(n)) : nil }
  func edit(_ t: String, cursor c: Int) { own = true; text = t; cursor = c; own = false }
  func replace(_ old: String, with s: String) -> Bool {
    if dead { return false }
    let s = mangle ? s.replacingOccurrences(of: "teh", with: "the ") : s
    if !old.isEmpty { deleted += old.count }
    if s.contains("\n") { pastes += 1 }
    let head = String(text.prefix(cursor)).dropLast(old.count) + s, tail = text.dropFirst(cursor + selected)
    edit(String(head + tail), cursor: head.count); selected = 0
    return true
  }
  func wait(_ s: Double) {}
}
var clock = Date(), bad = 0
func run(_ t: LiveTyper, _ s: String, _ seconds: Double) { for _ in 0..<Int(seconds / 0.25) { clock += 0.25; t.update(text: s, stable: "") } }
func check(_ n: String, _ got: String, _ want: String) { if got != want { bad += 1; print("FAIL \(n)\n  got  [\(got)]\n  want [\(want)]") } else { print("ok   \(n)") } }
func make(_ start: String = "", append: Bool = false) -> (Fake, LiveTyper) { let f = Fake(); f.text = start; return (f, LiveTyper(box: f, appendOnly: append, now: { clock })) }
func feed(_ t: LiveTyper, _ s: String, _ stable: String = "") { clock += 1; t.update(text: s, stable: stable) }
do { let (f, t) = make("Hi."); feed(t, "Hello arm"); feed(t, "Hello, um I want"); _ = t.finish(final: "Hello, I want tea.", live: "x"); check("revises, spaces, final", f.text, "Hi. Hello, I want tea.") }
do { let (f, t) = make(); feed(t, "Send the file"); f.text = "Send the BIG file"; t.userActed(); run(t, "Send the file today please", 3); _ = t.finish(final: "ZZZ", live: "Send the file today please."); check("hand edit survives", f.text, "Send the BIG file today please.") }
do { let (f, t) = make(); feed(t, "One two"); f.ready = false; feed(t, "One two three"); check("no typing outside a box", f.text, "One two"); let o = t.finish(final: "One two three.", live: "One two three."); check("reports stuck", "\(o)", "stuck") }
do { let (f, t) = make(); feed(t, "First line"); _ = t.finish(final: "First line.\n\nSecond.", live: ""); check("line breaks pasted", "\(f.text)|\(f.pastes)", "First line.\n\nSecond.|1") }
do { let (f, t) = make(append: true); feed(t, "আমি কাল", ""); check("Bengali waits for final words", f.text, ""); feed(t, "", "আমি কাল যাব।"); _ = t.finish(final: "other", live: "আমি কাল যাব। তুমি?"); check("Bengali appends only", "\(f.text)|\(f.deleted)", "আমি কাল যাব। তুমি?|0") }
do { let (f, t) = make("keep "); f.mangle = true; feed(t, "teh cat"); for _ in 0..<5 { feed(t, "that cat sat") }; _ = t.finish(final: "that cat sat down", live: "that cat sat down"); check("autocorrect: never deletes blindly", "\(f.text.hasPrefix("keep the ")) \(f.deleted)", "true 0") }
do { let (f, t) = make("old "); feed(t, "never mind"); t.cancel(); check("cancel takes back only its own", f.text, "old ") }
do { let (f, t) = make(); f.readable = false; feed(t, "a b"); feed(t, "a cd"); check("unreadable box still revises", f.text, "a cd") }
do { let (f, t) = make("mine "); f.readable = false; f.seesUser = false; feed(t, "a b"); for _ in 0..<5 { feed(t, "a cd") }; check("blind: never deletes", "\(f.deleted)", "0") }
do { let (f, t) = make(); f.dead = true; feed(t, "hello"); feed(t, "hello you"); check("dead box is noticed", "\(t.finish(final: "x", live: "x")) \(t.started)", "nothingTyped false") }
do { let (f, t) = make(); feed(t, "hello"); f.dead = true; feed(t, "hello you"); check("box that stops taking text", "\(t.finish(final: "hello you", live: "hello you"))", "stuck") }
do { let (_, t) = make(); check("nothing typed", "\(t.finish(final: "x", live: "x"))", "nothingTyped") }
for (a, b) in [("Hello there. I want tea. Scratch that. I want coffee.", "Hello there. I want coffee."), ("Scratch that.", ""), ("I want tea, scratch that.", ""), ("First point. New line. second point.", "First point.\nSecond point."), ("Dear team, new paragraph, thanks.", "Dear team\n\nThanks."), ("We sell a new line of shoes.", "We sell a new line of shoes."), ("Please delete that file.", "Please delete that file."), ("One. Two. Scratch that. Scratch that.", "")] { check("command: \(a)", VoiceCommands.apply(a), b) }
Corrections.file = URL(fileURLWithPath: NSTemporaryDirectory() + "tote-test-\(ProcessInfo.processInfo.processIdentifier).txt")
do { // the reported case: Delete is pressed, unseen by Tote, in the middle of dictation
  let (f, t) = make(); var got = ""; t.onLearn = { got = "\($0)>\($1)" }
  run(t, "Please fix the odds", 1); f.text = "Please fix the od"; run(t, "Please fix the odds in this", 0.5); f.text = "Please fix the "; run(t, "Please fix the odds in this chat", 1)
  check("waits while deleting", f.text, "Please fix the "); f.text = "Please fix the words"
  run(t, "Please fix the odds in this chat box", 3); check("carries on after the fix", f.text, "Please fix the words in this chat box"); check("learns", got, "odds>words")
  run(t, "Please fix the odds in this chat box now and then", 1); _ = t.finish(final: "ZZZ", live: "Please fix the odds in this chat box now and then stop."); check("finish keeps the fix", f.text, "Please fix the words in this chat box now and then stop.") }
do { let (f, t) = make(); run(t, "one odds three", 1); t.userActed(); f.edit("one odds three", cursor: 8); run(t, "one odds three four", 1); f.edit("one words three", cursor: 9); run(t, "one odds three four five", 3); check("fix in the middle, goes on at the end", f.text, "one words three four five") }
do { let (f, t) = make(); run(t, "one two", 1); f.text = "one"; _ = t.finish(final: "one two three", live: "one two three"); check("edit right before F5", f.text, "one three") }
do { let (f, t) = make(); run(t, "a b", 1); f.ready = false; run(t, "a b c d", 3); check("away: holds", f.text, "a b"); f.ready = true; run(t, "a b c d e", 1); _ = t.finish(final: "A b c d e.", live: ""); check("back: catches up, still corrects", f.text, "A b c d e.") }
do { let (f, t) = make(); run(t, "a b", 1); f.ready = false; run(t, "a b c", 1); let o = t.finish(final: "a b c", live: "a b c"); f.ready = true; _ = t.finish(final: "a b c", live: "a b c"); check("finish away, retried in front", "\(o) \(f.text)", "stuck a b c") }
do { let (f, t) = make(); run(t, "take this", 1); f.text = ""; run(t, "take this and that", 4); check("box emptied (message sent)", f.text, "and that") }
do { let (f, t) = make(); run(t, "one two", 1); f.edit("one two", cursor: 0); f.selected = 3; run(t, "one two three", 5); check("never types over a selection", f.text, "one two") }
Corrections.add("odds", "words"); check("applies", Corrections.apply("Odds, and odds! Oddset"), "Words, and words! Oddset"); Corrections.add("hot sapp", "WhatsApp"); check("phrase", Corrections.apply("Hot sapp, hot tea and my hot sapp."), "WhatsApp, hot tea and my WhatsApp."); Corrections.remove("odds"); check("undo", Corrections.apply("odds"), "odds")
for (a, b, want) in [("I want tea", "I wants tea", "nil"), ("meet the team", "meet a team", "nil"), ("call Rohit now", "call Mohit now", "rohit>Mohit"), ("nice table here", "nice elephant here", "nil"), ("a b c", "a b c d", "nil"), ("It is odd now", "It is word now", "odd>word"), ("my arts are", "my words are", "arts>words"), ("send them now", "send then now", "nil"), ("open hot sapp now", "open WhatsApp now", "hot sapp>WhatsApp"), ("a big house here", "a bigger garden here", "nil"), ("we go home", "we go to home", "nil")] { check("learn \(a)", Corrections.learn(from: a, to: b).map { "\($0.heard)>\($0.meant)" } ?? "nil", want) }
func fixes(_ base: String?, _ spoken: String, _ steps: [(String?, Double)]) -> String {
  let w = FixWatcher(spoken: spoken, base: base, now: { clock }); var got: [String] = []
  for (text, seconds) in steps { for _ in 0..<Int(seconds / 0.5) { clock += 0.5; got += w.look(text).map { "\($0.heard)>\($0.meant)" } } }
  return got.joined(separator: " ") + (w.over ? " over" : "")
}
for (a, b, want) in [("I go on with my orc after that", "I go on with my work", "orc>work"), ("I go on with my orc after that", "I go on with my work and then", "orc>work"),
  ("please open hot sapp for me now", "please open WhatsApp", "hot sapp>WhatsApp"), ("I will come home after that", "I will", ""), ("we should buy tea and then go", "we should buy coffee", "")] {
  check("deleted back: \(b)", Corrections.learnAll(from: a, to: b).map { "\($0.heard)>\($0.meant)" }.joined(separator: " "), want)
}
do { let (f, t) = make(); var got = ""; t.onLearn = { got += "\($0)>\($1)" }
  let talk = "I go on with my orc after that"; run(t, talk, 1); f.text = "I go on with my orc"; run(t, talk + " and", 1); f.text = "I go on with my "; run(t, talk + " and then", 2.5)
  f.text = "I go on with my work"; run(t, talk + " and then I stop", 3); _ = t.finish(final: "ZZZ", live: talk + " and then I stop.")
  check("delete back, retype, talk on", "\(got) | \(f.text)", "orc>work | I go on with my work and then I stop.") }
let said = "open hot sapp and find the odd here"
check("fix after the end", fixes(nil, said, [(said, 2), ("open hot sapp and find the wo here", 1), ("open hot sapp and find the word here", 4)]), "odd>word")
check("two fixes at once", fixes(nil, said, [(said, 2), ("open WhatsApp and find the word here", 4)]), "hot sapp>WhatsApp odd>word")
check("fix, then sent", fixes(nil, said, [(said, 2), ("open hot sapp and find the word here", 1), ("", 1)]), "odd>word over")
check("sent without a fix, new message", fixes(nil, said, [(said, 2), ("", 1), ("open hot sapp and find the word here", 5)]), " over")
check("own words are not mishearings", fixes(nil, said, [("my hause. " + said, 2), ("my house. " + said, 4)]), "")
check("typing on is not a fix", fixes(nil, said, [(said, 2), (said + " and now some more words of mine", 4)]), "")
check("edit begun before the stop", fixes(said, said, [("open hot sapp and find the word here", 4)]), "odd>word")
check("another text", fixes(nil, said, [(said, 2), ("completely different things were written in this old place", 4)]), "")
check("ends by itself", fixes(nil, said, [(said, 95)]), " over")
try? FileManager.default.removeItem(at: Corrections.file)
// Real key events into a real text view of this process.
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
let v = NSTextView(frame: w.contentView!.bounds); w.contentView = v; w.makeFirstResponder(v)
let real = FocusedBox(post: { e in if let n = NSEvent(cgEvent: e) { if n.type == .keyDown { v.keyDown(with: n) } } })
_ = real.replace("", with: "Hello, I'll meet you at 3:30 tomorrow — okay?"); _ = real.replace("okay?", with: "yes?"); check("real key events", v.string, "Hello, I'll meet you at 3:30 tomorrow — yes?")
print(bad == 0 ? "ALL OK" : "\(bad) FAILED")
