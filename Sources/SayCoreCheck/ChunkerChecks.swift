import Foundation
import SayCore

/// Feed text one character at a time like typing, collecting every emission.
func typing(_ c: inout PhraseChunker, _ s: String, from: String = "") -> [String] {
    var out: [String] = []
    var cur = from
    for ch in s {
        cur.append(ch)
        out += c.update(cur)
    }
    return out
}

func chunkerChecks() {
do {
    var c = PhraseChunker()
    let text = "Hello there. How are you? Fine"
    var out = typing(&c, text)
    out += c.flush(text)
    check("typed phrases then Return, no duplicates", out, ["Hello there.", "How are you?", "Fine"])
}
do {
    var c = PhraseChunker()
    let text = "Hello there."
    var out = typing(&c, text)
    check("terminator at end is not cut early", out, [])
    out += c.flush(text)
    check("Return speaks it exactly once", out, ["Hello there."])
}
do {
    var c = PhraseChunker()
    let text = "Hello there. "
    var out = typing(&c, text)
    out += c.flush(text)
    check("Return after queued phrase adds nothing", out, ["Hello there."])
}
do {
    var c = PhraseChunker()
    check("stable pause speaks tail", c.stable("Hello"), ["Hello"])
    check("same text again is deduped", c.stable("Hello"), [])
    check("added words speak only the new part", c.stable("Hello world"), ["world"])
    check("Return after stable adds nothing", c.flush("Hello world"), [])
}
do {
    var c = PhraseChunker()
    check("pending text not spoken before pause", c.update("Hello wor"), [])
    check("edited pending text speaks final form once", c.stable("Hello world"), ["Hello world"])
}
do {
    var c = PhraseChunker()
    _ = c.update("Hello there. ")
    check("edit inside spoken text is silent", c.update("Hullo there. "), [])
    check("edited spoken text not re-spoken on pause", c.stable("Hullo there. "), [])
    check("new text after edit still speaks", c.flush("Hullo there. Bye"), ["Bye"])
}
do {
    var c = PhraseChunker()
    _ = c.update("Hello there. ")
    check("full replacement starts fresh", c.flush("Brand new"), ["Brand new"])
}
do {
    var c = PhraseChunker()
    check("decimal not split", c.update("Pi is 3.14 ok"), [])
    check("decimal flush", c.flush("Pi is 3.14 ok"), ["Pi is 3.14 ok"])
}
do {
    var c = PhraseChunker()
    check("short comma not split", c.update("Well, okay"), [])
    var d = PhraseChunker()
    check("long comma split", d.update("This is a long phrase, then more"), ["This is a long phrase,"])
}
do {
    var c = PhraseChunker()
    let text = "One.\nTwo. Three"
    var out = c.update(text)
    out += c.flush(text)
    check("pasted multiline", out, ["One.", "Two.", "Three"])
}
do {
    var c = PhraseChunker()
    check("empty flush", c.flush(""), [])
    check("whitespace flush", c.flush("   "), [])
}
do {
    var c = PhraseChunker()
    _ = c.update("Hello there. How")
    c.skip("Hello there. How")
    check("Stop skips pending", c.stable("Hello there. How"), [])
    check("typing after Stop speaks new text", c.stable("Hello there. How are"), ["are"])
}
do {
    var c = PhraseChunker()
    let text = "A b. C d. "
    let first = c.update(text)
    let second = c.update(text)
    check("repeated update emits once", first + second, ["A b.", "C d."])
}
}
