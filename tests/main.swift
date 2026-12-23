import CoreGraphics
import Foundation
var bad = 0, n = 0
func ck(_ c: Bool, _ m: String) { n += 1; if !c { bad += 1; print("FAIL", m) } }
for s in ["Hey Wispr", "hey, whisper", "so anyway Hey Whisper", "Hey whisper open the"] { ck(Phrases.isWake(s), s) }
for s in ["", "hey", "whisper", "she began to whisper hey", "hey can you whisper", "hey whisper one two three four five six seven", "hey there"] { ck(!Phrases.isWake(s), s) }
for s in ["fix the bug over", "Fix it. Over.", "Over", "run the tests, over!", "just send it", "I don't mind it. Over", "Mac one is the best one here over"] { ck(Phrases.ending(s) == .clear, s) }
for s in ["is that right over", "please do this over", "I don't mind it over", "hand the files over"] { ck(Phrases.ending(s) == .doubtful, s) }
for s in ["the game is over", "I went over", "it's over"] { ck(Phrases.ending(s) == .sentence && Phrases.patience(.sentence, alone: false) == nil, s) }
for s in ["over the hill", "moreover", "hand it over to me", "send it", "over there"] { ck(Phrases.ending(s) == .none, s) }
ck(Phrases.endsWith("no wait cancel that", Phrases.cancel), "cancel")
func strip(_ s: String) -> String { String(s.dropLast(Phrases.tailLength(s, cancel: false))) }
for (i, o) in [("Fix the bug. Over. ", "Fix the bug."), ("Fix the bug, over ", "Fix the bug"), ("Fix the bug?\nOver! ", "Fix the bug?"), ("Over. ", ""), ("Fix the bug. ", "Fix the bug. "),
               ("Move it over there ", "Move it over there "), ("Check the turnover. ", "Check the turnover. "), ("The game is over. Over. ", "The game is over."),
               ("Fix it. Just send it. ", "Fix it."), ("Can we avoid that \"over\"? ", "Can we avoid that"), ("Can we avoid that “over”? ", "Can we avoid that"), ("Say “hi” over. ", "Say “hi”"), ("It's fine as well. Over. Oh well", "It's fine as well."), ("Look it over. Then fix the bug", "Look it over. Then fix the bug"), ("Fix it. Over there. Go now", "Fix it. Over there. Go now"), ("Fix it. \"Over.\" ", "Fix it."), ("Say “hi” 👋🏽 over.", "Say “hi” 👋🏽")] { ck(strip(i) == o, "\(i) -> \(strip(i))") }
for (i, o) in [("<p>Fix it. Over </p>", "<p>Fix it.</p>"), ("<ul><li>a</li><li>b, over.</li></ul>", "<ul><li>a</li><li>b</li></ul>"), ("<span>Avoid that &quot;over&quot;? </span>", "<span>Avoid that</span>")] { ck(Phrases.trimHTML(i) == o, "\(i) -> \(Phrases.trimHTML(i) ?? "nil")") }
ck(Phrases.trimHTML("<p>over there</p>") == nil, "html without the word")
for s in ["Fix the bug. Oh, don't send this.", "fix the bug okay don't send it yet", "Fix it. Do not press enter", "fix it wait don’t hit enter", "Fix it. Leave it there for now.", "Fix it, actually I'll send it myself", "fix it oh let me check it first", "Fix it. Don't submit this, over.", "Fix it. I don't want to send this right now", "Don't send that", "Fix it. No need to send it", "Fix it. I'm not sending this yet"] { ck(Phrases.hold(s) == .clear, "hold: \(s) \(Phrases.hold(s))") }
for s in ["make the button huge don't send it yet", "add nine cans don’t send this yet", "make it red do not send yet"] { ck(Phrases.hold(s) == .clear, "yet: \(s)") }
for s in ["make sure the emails don't send", "if the test fails do not send it", "save the draft without sending"] { ck(Phrases.hold(s) == .sentence, "maybe hold: \(s)") }
for s in ["don't send the invoice to Ravi", "why did it not send the email", "don't send this to the client before Friday", "fix the bug over", "leave it alone", "send it", "is the button not sending data", "keep this simple", "let me know"] { ck(Phrases.hold(s) == .none, "no hold: \(s)") }
for (i, o) in [("Fix the bug. Oh, don't send this. ", "Fix the bug."), ("Fix the bug, okay, don’t send it yet. ", "Fix the bug"), ("Fix the bug? Leave it there. ", "Fix the bug?"), ("Don't send this. ", ""), ("Fix it. Don't submit this. Over. ", "Fix it."), ("Fix it ", "Fix it ")] { let g = String(i.dropLast(Phrases.holdTail(i))); ck(g == o, "hold cut \(i) -> \(g)") }
ck(Phrases.holdHTML("<p>Fix it. Oh, don&#39;t send this.</p>") == "<p>Fix it. </p>", "hold html \(Phrases.holdHTML("<p>Fix it. Oh, don&#39;t send this.</p>") ?? "nil")")
for (i, o) in [("Hey Wispr, fix the bug", "fix the bug"), ("Hey Whisper. Fix the bug", "Fix the bug"), ("Hey Wispr Flow, fix it", "fix it"), ("Hey Ravi, fix it", "Hey Ravi, fix it"), ("Okay fix it", "Okay fix it"), ("Fix it", "Fix it")] { let g = String(i.dropFirst(Phrases.headLength(i))); ck(g == o, "head \(i) -> \(g)") }
for (s, x) in [("Turn the lights off", 2.0), ("Make the button bigger and", 7), ("I want the page to be, um", 7), ("Add nine cans.", 2), (Array(repeating: "word", count: 30).joined(separator: " "), 4)] { ck(Phrases.pause(s, base: 2) == x, "pause \(s)") }
for s in ["Wispr", "whisper make it dark", "Whisper, add nine cans"] { ck(Phrases.isShortWake(s), "short wake \(s)") }
for s in ["", "I use Wispr", "whispering", "the whisper model", "Whisper is a speech model that people use a lot"] { ck(!Phrases.isShortWake(s), "no short wake \(s)") }
for (i, o) in [("Wispr, fix the bug", "fix the bug"), ("Whisper. Fix it", "Fix it"), ("Whisper models are slow", "Whisper models are slow")] { let g = String(i.dropFirst(Phrases.headLength(i))); ck(g == o, "short head \(i) -> \(g)") }
let win = CGRect(x: 0, y: 0, width: 1400, height: 900)
func bx(_ n: String, _ area: Bool, _ web: Bool, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Box { Box(name: n, area: area, web: web, frame: CGRect(x: x, y: y, width: w, height: h)) }
func pk(_ b: [Box], _ want: Int?, _ m: String) { let g = Boxes.pick(b, in: win); ck(g == want, "\(m): \(String(describing: g))") }
pk([], nil, "nothing")
pk([bx("Search threads", false, true, 10, 60, 200, 28), bx("Ask anything", true, true, 400, 780, 700, 80)], 1, "chat app")
pk([bx("Address and search bar", false, false, 200, 40, 800, 30)], nil, "browser bar alone")
pk([bx("Address and search bar", false, false, 200, 40, 800, 30), bx("Search", true, true, 400, 400, 500, 40)], 1, "search page")
pk([bx("Message #general", true, true, 300, 820, 600, 50), bx("Reply to thread", true, true, 920, 820, 400, 50)], nil, "two message boxes")
pk([bx("Email", false, true, 400, 300, 300, 30), bx("Password hint", false, true, 400, 350, 300, 30)], nil, "form")
pk([bx("", true, true, 0, 0, 1, 1), bx("Message input", true, true, 900, 800, 400, 60)], 1, "hidden box")
pk([bx("", true, false, 0, 40, 1400, 860)], 0, "plain editor")
print("\(n - bad)/\(n) rules passed"); exit(bad == 0 ? 0 : 1)
