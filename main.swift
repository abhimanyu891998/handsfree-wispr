import AppKit
import AVFoundation
import CoreAudio
import ServiceManagement
import Speech
import SQLite3

let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/HandsfreeWispr.log")
func log(_ s: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
    if let h = try? FileHandle(forWritingTo: logURL) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
    else { try? line.write(to: logURL, atomically: true, encoding: .utf8) }
}

// MARK: Wispr

enum Wispr {
    static var dry = false   // test: listen and decide, but touch nothing
    static func open(_ action: String) {
        if dry { return }
        let c = NSWorkspace.OpenConfiguration(); c.activates = false
        NSWorkspace.shared.open(URL(string: "wispr-flow://\(action)")!, configuration: c) { _, e in
            if let e { log("link failed: \(e.localizedDescription)") }
        }
    }
    struct Row { let id: String; let pasted: String? }
    /// Read-only look at the newest dictation, to learn when the paste is done and its exact text.
    static func newest() -> Row? {
        let p = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Wispr Flow/flow.sqlite").path
        var db: OpaquePointer?, st: OpaquePointer?
        defer { sqlite3_finalize(st); sqlite3_close(db) }
        guard sqlite3_open_v2(p, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(db, 200)
        guard sqlite3_prepare_v2(db, "SELECT transcriptEntityId, pastedText FROM History ORDER BY rowid DESC LIMIT 1", -1, &st, nil) == SQLITE_OK,
              sqlite3_step(st) == SQLITE_ROW, let id = sqlite3_column_text(st, 0) else { return nil }
        return Row(id: String(cString: id), pasted: sqlite3_column_text(st, 1).map { String(cString: $0) })
    }
}

enum Keys {
    static func tap(_ code: CGKeyCode) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            e?.flags = []; e?.post(tap: .cghidEventTap); usleep(3000)
        }
    }
    static func backspace(_ n: Int) { for _ in 0..<n { tap(51) } }
    static func enter() { tap(36) }
}

// MARK: Listening (on this Mac only)

final class Ear: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private var session: AVCaptureSession?
    private let rec = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))! // beat en-IN and en-GB in tests, also on Indian voices
    /// False when this Mac has no on-device English speech model yet.
    var ready: Bool { rec.supportsOnDeviceRecognition }
    private var req: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var gen = 0, started = Date(), lastLoud = Date.distantPast, floor: Float = 0.002
    private var pre: [AVAudioPCMBuffer] = [], preLen = 0.0
    private(set) var lastSound = Date.distantPast
    private var runStart = Date.distantPast
    /// Seconds since the last loud sound, and whether that sound was one short word said on its own.
    var quiet: Double { Date().timeIntervalSince(lastLoud) }
    var lastRun: Double { lastLoud.timeIntervalSince(runStart) }
    var shortWord: Bool { lastLoud.timeIntervalSince(runStart) < 0.9 }
    /// While Wispr dictates we listen all the time; otherwise only when there is sound.
    var always = false
    var onText: ((String) -> Void)?
    var onProblem: ((String) -> Void)?

    static func request() -> SFSpeechAudioBufferRecognitionRequest {
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = true
        r.shouldReportPartialResults = true
        r.taskHint = .dictation
        r.contextualStrings = ["Hey Wispr", "Hey Whisper", "over", "just send it", "don't send this", "cancel that"] + (App.free ? ["Wispr"] : [])
        return r
    }
    /// The built-in microphone is used on purpose: opening AirPods' microphone all day would spoil their sound.
    static func mic() -> AVCaptureDevice? {
        let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
        return all.first { $0.transportType == Int32(bitPattern: kAudioDeviceTransportTypeBuiltIn) } ?? AVCaptureDevice.default(for: .audio)
    }
    func start() {
        stop()
        guard let m = Self.mic(), let i = try? AVCaptureDeviceInput(device: m) else { onProblem?("No microphone found"); return }
        let s = AVCaptureSession(), o = AVCaptureAudioDataOutput()
        o.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
                           AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false]
        o.setSampleBufferDelegate(self, queue: .main)
        guard s.canAddInput(i), s.canAddOutput(o) else { onProblem?("Microphone is not available"); return }
        s.addInput(i); s.addOutput(o); session = s; lastSound = Date()
        DispatchQueue.global().async { s.startRunning(); log("microphone on: \(m.localizedName)") }
    }
    func stop() {
        if let s = session { DispatchQueue.global().async { s.stopRunning() } }
        session = nil; end(); pre = []; preLen = 0
    }
    func captureOutput(_ o: AVCaptureOutput, didOutput sb: CMSampleBuffer, from c: AVCaptureConnection) {
        guard session != nil, let d = sb.formatDescription else { return }
        let f = AVAudioFormat(cmAudioFormatDescription: d)
        let n = AVAudioFrameCount(sb.numSamples)
        guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: n) else { return }
        b.frameLength = n
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sb, at: 0, frameCount: Int32(n), into: b.mutableAudioBufferList) == noErr else { return }
        lastSound = Date(); take(b)
    }

    fileprivate func take(_ b: AVAudioPCMBuffer) {
        guard let d = b.floatChannelData?[0], b.frameLength > 0 else { return }
        var sum: Float = 0
        for i in 0..<Int(b.frameLength) { sum += d[i] * d[i] }
        let rms = (sum / Float(b.frameLength)).squareRoot(), secs = Double(b.frameLength) / b.format.sampleRate
        floor = rms < floor ? floor * 0.9 + rms * 0.1 : min(floor * 1.002, 0.01)
        let now = Date()
        if rms > max(floor * 2.5, 0.0015) { if now.timeIntervalSince(lastLoud) > 0.2 { runStart = now }; lastLoud = now }
        if req != nil {
            req?.append(b)
            let quiet = now.timeIntervalSince(lastLoud)
            // Apple's recogniser is happiest with short sessions. Renew only in a pause.
            if (!always && quiet > 1.5) || (now.timeIntervalSince(started) > 45 && quiet > 1.0) || now.timeIntervalSince(started) > 58 { end() }
        } else if always || now.timeIntervalSince(lastLoud) < 0.3 {
            begin(); pre.forEach { req?.append($0) }; req?.append(b)
        }
        pre.append(b); preLen += secs
        while preLen > 1.0, let x = pre.first { preLen -= Double(x.frameLength) / x.format.sampleRate; pre.removeFirst() }
    }
    private func begin() {
        gen += 1; let g = gen; started = Date()
        let r = Self.request(); req = r
        task = rec.recognitionTask(with: r) { [weak self] res, err in
            DispatchQueue.main.async {
                guard let self, g == self.gen else { return }
                if let res { self.onText?(res.bestTranscription.formattedString) }
                if let err, self.req != nil {
                    let e = err as NSError
                    if e.code != 1110 && e.code != 216 && e.code != 301 { log("speech: \(e.domain) \(e.code) \(e.localizedDescription)") }
                    self.end()
                }
            }
        }
    }
    private func end() { req?.endAudio(); req = nil; task = nil }
    /// Forget what was heard so far, so one phrase cannot trigger twice.
    func forget() { gen += 1; task?.cancel(); end(); pre = []; preLen = 0 }
}

// MARK: App

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    enum State { case off, waiting, dictating, finishing }
    var state = State.off { didSet { draw() } }
    let ear = Ear(), focus = Focus(), paste = Paste()
    var fnTimer: Timer?
    /// Follow-up time: after a send, Wispr opens again for a few seconds, so the next message needs no "Hey Wispr".
    var follow: Date?, talked = false
    var followSecs: Int { get { UserDefaults.standard.object(forKey: "followSecs") as? Int ?? 0 } set { UserDefaults.standard.set(newValue, forKey: "followSecs") } }
    /// Talk freely: "Wispr" alone wakes it, a pause sends, and it listens again after each message.
    static var free: Bool { get { Wispr.dry || UserDefaults.standard.bool(forKey: "free") } set { UserDefaults.standard.set(newValue, forKey: "free") } }
    static var pauseSecs: Double { get { UserDefaults.standard.object(forKey: "pauseSecs") as? Double ?? 2 } set { UserDefaults.standard.set(newValue, forKey: "pauseSecs") } }
    var listenSecs: Int { Self.free ? 60 : followSecs }
    var prompt: String { Self.free ? "Say “Wispr”" : "Say “Hey Wispr”" }
    var pauser: Timer?, lastEnd = Phrases.End.none, lastMode = Mode.send, lastHeard = "", dryLog: [String] = []
    /// Sends when you stop talking for a while. "Don't send this" and "cancel that" keep their own, shorter wait.
    func watchPause() {
        guard Self.free, pauser == nil else { return }
        pauser = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] t in
            guard let self, self.state == .dictating, Self.free else { t.invalidate(); self?.pauser = nil; return }
            let still = Date().timeIntervalSince(self.lastText)
            guard self.talked, self.lastMode != .cancel, still > 0.5 else { return }
            let need = Phrases.pause(self.lastHeard, base: Self.pauseSecs)
            // The second half is for a noisy room: sound goes on, but no new words come.
            guard self.ear.quiet >= need || still > need + 2 else { return }
            log(String(format: "heard a pause: quiet %.2f s", self.ear.quiet))
            // It may have been "don't send": then keep all the words in the box and do not press Enter.
            if self.lastMode == .hold { self.finish(.hold, word: false); return }
            self.finish(.send, word: self.lastEnd == .clear || self.lastEnd == .doubtful)
        }
    }
    func followUp(_ app: NSRunningApplication?, sent: Date = Date()) {
        guard listenSecs > 0, state == .waiting, let app, Self.front == app else { return }
        // Wispr writes its history row when it is done with the last message. Then it can start again.
        guard let r = Wispr.newest(), r.id != before, r.pasted != nil else {
            if Date().timeIntervalSince(sent) < 2 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.followUp(app, sent: sent) } } else { log("no follow-up: Wispr was not ready") }
            return
        }
        target = app; before = r.id; began = Date(); lastText = Date(); talked = false; follow = Date().addingTimeInterval(Double(listenSecs)); lastEnd = .none; lastMode = .send
        state = .dictating; say("Keep talking, or stay quiet to stop"); ear.forget(); ear.always = true
        Wispr.open("start-hands-free"); log("follow-up open")
    }
    /// Stops Wispr and throws away anything it heard.
    func closeQuietly(_ why: String) {
        log("follow-up closed: \(why)"); state = .finishing; pending?.invalidate(); pending = nil; follow = nil; ear.forget(); ear.always = false
        paste.start(.cancel); Wispr.open("stop-hands-free")
        DispatchQueue.main.asyncAfter(deadline: .now() + (talked ? 4 : 1.5)) { self.paste.stop(); if self.state == .finishing { self.rest(self.prompt) } }
    }
    var item: NSStatusItem!
    var note = "Starting", before: String?, began = Date(), lastText = Date(), pending: Timer?, target: NSRunningApplication?, watchdog: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        ear.onText = { [weak self] in self?.heard($0) }
        ear.onProblem = { [weak self] in self?.state = .off; self?.say($0) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.state != .off else { return }; self.state = .waiting; self.ear.always = false; self.ear.start()
        }
        watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        watchFn(); draw(); permissions()
    }
    // MARK: text box
    static var front: NSRunningApplication? { NSWorkspace.shared.frontmostApplication }
    var skip: [String] { get { UserDefaults.standard.stringArray(forKey: "skipApps") ?? [] } set { UserDefaults.standard.set(newValue, forKey: "skipApps") } }
    var finds: Bool { get { !UserDefaults.standard.bool(forKey: "noFind") } set { UserDefaults.standard.set(!newValue, forKey: "noFind") } }
    /// Puts the cursor in a text box if it is not in one. Wispr pastes at the end, so this can run while you talk.
    func toBox(_ why: String, _ done: ((Bool) -> Void)? = nil) {
        guard !Wispr.dry, finds, AXIsProcessTrusted(), let a = Self.front, !skip.contains(a.bundleIdentifier ?? "") else { done?(true); return }
        let t = Date()
        focus.go(a.processIdentifier) { r in
            if case .already = r {} else { log(String(format: "text box (%@) in %@: %@, %.2f s", why, a.localizedName ?? "?", "\(r)", Date().timeIntervalSince(t))) }
            if case .unsure = r { done?(false) } else { done?(true) }
        }
    }
    /// Holding Fn alone is how Wispr is normally started. Fn with another key, or a quick tap, is ignored.
    func watchFn() {
        NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] e in
            guard let self else { return }
            self.fnTimer?.invalidate(); self.fnTimer = nil
            guard e.type == .flagsChanged, e.keyCode == 63, e.modifierFlags.intersection([.function, .command, .option, .control, .shift]) == .function, self.state != .off else { return }
            self.fnTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in self?.toBox("Fn") }
        }
    }
    func permissions() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        AVCaptureDevice.requestAccess(for: .audio) { mic in
            SFSpeechRecognizer.requestAuthorization { sp in
                DispatchQueue.main.async {
                    log("permissions: mic \(mic), speech \(sp.rawValue == 3), accessibility \(AXIsProcessTrusted())")
                    if mic && sp == .authorized { self.listen() } else { self.say("Allow Microphone and Speech Recognition in System Settings") }
                }
            }
        }
    }
    func listen() {
        guard NSWorkspace.shared.urlForApplication(toOpen: URL(string: "wispr-flow://")!) != nil else { say("Install Wispr Flow first, then choose Start listening"); return }
        guard ear.ready else { say("Turn on Dictation in System Settings > Keyboard, then choose Start listening"); return }
        state = .waiting; say(prompt); ear.always = false; ear.start()
    }
    func say(_ s: String) { note = s; draw() }

    func heard(_ s: String) {
        if s.isEmpty { return }
        lastText = Date()
        switch state {
        case .waiting:
            if Self.free, Phrases.isShortWake(s) { wake(); return }
            if Phrases.isWake(s) { wake(); return }
            let w = Phrases.words(s).suffix(3)
            if w.count == 3, let i = w.firstIndex(where: { $0 == "hey" }), i <= w.startIndex + 1 { nearMiss(Array(w[i...]).joined(separator: " ")) }
        case .dictating:
            // Right after the wake word its own last sound can still come in as a word. That is not talking.
            if !talked, follow != nil || Date().timeIntervalSince(began) - ear.quiet > 0.6 { talked = true; if follow != nil { say(Self.free ? "Dictating. Pause to send" : "Dictating. Say “over”"); log("follow-up: talking") } }
            watchPause()
            pending?.invalidate(); pending = nil
            let h = Phrases.hold(s), mode: Mode = Phrases.endsWith(s, Phrases.cancel) ? .cancel : h != .none ? .hold : .send
            let end = mode == .cancel ? .clear : mode == .hold ? h : Phrases.ending(s)
            lastEnd = end; lastMode = mode; lastHeard = s
            guard end != .none else { return }
            if Self.free, mode == .send, end == .sentence { return }   // "the game is over": the pause will send it, whole
            let seen = Date()
            pending = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
                guard let self, let need = mode == .hold ? Phrases.holdPatience(h, words: self.ear.lastRun) : Phrases.patience(end, alone: self.ear.shortWord) else { return }
                // The second half is for a noisy room, where it never gets fully quiet.
                if self.ear.quiet >= need || (end == .clear && Date().timeIntervalSince(seen) > (mode == .hold ? 2.5 : 1.5)) {
                    log(String(format: "heard the end: %@, %@, quiet %.2f s", "\(end)", self.ear.shortWord ? "pause before" : "no pause before", self.ear.quiet))
                    self.finish(mode)
                }
            }
        default: break
        }
    }
    var lastMiss = ""
    /// Only up to three words after "hey", kept to tune the wake phrase.
    func nearMiss(_ s: String) { if s != lastMiss { lastMiss = s; log("not a wake: \(s)") } }

    func wake() {
        guard Wispr.dry || AXIsProcessTrusted() else { say("Allow Accessibility in System Settings"); sound("Basso"); permissions(); return }
        follow = nil; target = Self.front; before = Wispr.newest()?.id; began = Date(); lastText = Date(); lastMiss = ""; talked = false; lastEnd = .none; lastMode = .send
        state = .dictating; say(Self.free ? "Dictating. Pause to send" : "Dictating. Say “over”")
        ear.forget(); ear.always = true
        Wispr.open("start-hands-free"); sound("Tink"); log("wake")
        toBox("wake") { ok in if !ok, self.state == .dictating { self.sound("Basso"); self.say("Click the text box you want" + (Self.free ? "" : ", then say “over”")) } }
    }
    /// `word`: a command word ended it, so it must come out of the text. After a pause "the game is over" stays whole.
    func finish(_ mode: Mode, word: Bool = true) {
        guard state == .dictating else { return }
        Mode.word = word
        if Wispr.dry { dryEnd(mode, word); return }
        state = .finishing; pending?.invalidate(); pending = nil; ear.forget(); ear.always = false; let t0 = Date()
        // Something else came to the front while you talked, such as a meeting pop-up: go back, unless you are typing there.
        guard let t = target, let f = Self.front, f != t, !t.isTerminated else { toBox("send") { ok in self.stopAndSend(mode, ok, t0) }; return }
        focus.back(to: t.processIdentifier, from: f.processIdentifier) { moved in
            log("\(f.localizedName ?? "?") was in front, went back to \(t.localizedName ?? "?"): \(moved)")
            self.toBox("send") { ok in self.stopAndSend(mode, ok, t0) }
        }
    }
    func stopAndSend(_ mode: Mode, _ box: Bool, _ t0: Date) {
        guard state == .finishing else { return }
        let app = NSWorkspace.shared.frontmostApplication?.processIdentifier
        log("\(mode)")
        if !box { Wispr.open("stop-hands-free"); fail("No text box was chosen. Your words are in Wispr’s history"); return }
        paste.start(mode, head: follow != nil); Wispr.open("stop-hands-free")
        waitForPaste(until: Date().addingTimeInterval(12)) { text, caught in
            guard let text else { self.fail("Wispr did not paste. Nothing sent"); return }
            guard Self.front?.processIdentifier == app else { self.fail("You changed windows. Nothing sent"); return }
            let n = caught ? self.paste.removed : mode.tail(text)
            log(String(format: "pasted after %.2f s, %d characters %@", Date().timeIntervalSince(t0), n, caught ? "taken out before the paste" : "deleted after the paste"))
            if !caught { Keys.backspace(n) }
            DispatchQueue.main.asyncAfter(deadline: .now() + (caught ? 0 : 0.05)) {
                if mode == .send { Keys.enter() }
                self.sound(mode == .send ? "Pop" : "Bottle"); log(String(format: "%@ %.2f s in total", mode == .send ? "sent," : mode == .hold ? "kept, not sent," : "cancelled,", Date().timeIntervalSince(t0))); self.rest(self.prompt); if mode == .send { self.followUp(self.target) }
            }
        }
    }
    /// Waits for Wispr's paste. `caught`: the command word was already taken out on the way.
    func waitForPaste(until: Date, row: Date? = nil, _ done: @escaping (_ text: String?, _ caught: Bool) -> Void) {
        var row = row
        if let t = paste.done, paste.blocked || Date().timeIntervalSince(t) > 0.12 { paste.stop(); done("", true); return }
        if paste.done == nil, let r = Wispr.newest(), r.id != before, let t = r.pasted, !t.isEmpty {
            row = row ?? Date()
            // No paste key seen: Wispr put the text in another way. Use the older, slower way.
            if Date().timeIntervalSince(row!) > 0.5 { log("paste key not seen"); paste.stop(); done(t, false); return }
        }
        if Date() > until { paste.stop(); done(nil, false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { self.waitForPaste(until: until, row: row, done) }
    }
    func fail(_ s: String) { log(s); sound("Basso"); rest(s) }
    func rest(_ s: String) { state = .waiting; ear.always = false; ear.forget(); say(s) }
    func tick() {
        // If the microphone goes silent at system level (unplugged, sleep), start it again.
        if state != .off, Date().timeIntervalSince(ear.lastSound) > 5 { log("no audio, restarting microphone"); ear.start() }
        if state != .off, finds, let a = Self.front, !skip.contains(a.bundleIdentifier ?? "") { focus.remember(a.processIdentifier) }
        guard state == .dictating else { return }
        if let r = Wispr.newest(), r.id != before, r.pasted != nil { log("ended by hand"); rest(prompt); return }
        if let f = follow, !talked {
            if Self.front != target { closeQuietly("other app"); return }
            // Someone may have just started: wait a little for the first word.
            if Date() > f, ear.quiet > 1 || Date().timeIntervalSince(f) > 4 { closeQuietly("nobody talked"); return }
        }
        if follow != nil, talked, Date().timeIntervalSince(lastText) > 45 { closeQuietly("no “over” for 45 s"); return }
        if Date().timeIntervalSince(lastText) > 45 || Date().timeIntervalSince(began) > 600 {
            Wispr.open("stop-hands-free"); fail("Quiet for too long. Stopped, nothing sent")
        }
    }
    func sound(_ n: String) { if Wispr.dry { return }; NSSound(named: n)?.play() }

    func draw() {
        guard item != nil else { return }
        let icon = [State.off: "ear.trianglebadge.exclamationmark", .waiting: "ear", .dictating: "mic.fill", .finishing: "paperplane.fill"][state]!
        item.button?.image = NSImage(systemSymbolName: icon, accessibilityDescription: "Handsfree Wispr")
        let m = NSMenu()
        m.addItem(withTitle: note, action: nil, keyEquivalent: "")
        m.addItem(.separator())
        add(m, state == .off ? "Start listening" : "Stop listening", #selector(toggle))
        add(m, "Find the text box for me", #selector(toggleFind)).state = finds ? .on : .off
        let a = add(m, "", #selector(toggleApp)); a.tag = 7; m.delegate = self
        add(m, "Talk freely: a pause sends", #selector(toggleFree)).state = Self.free ? .on : .off
        let p = NSMenuItem(title: "Pause before sending", action: nil, keyEquivalent: ""), pm = NSMenu()
        for s in [1.5, 2, 3] { let i = add(pm, "\(s.formatted()) seconds", #selector(setPause)); i.representedObject = s; i.state = Self.pauseSecs == s ? .on : .off }
        p.submenu = pm; p.isHidden = !Self.free; m.addItem(p)
        let k = NSMenuItem(title: "Keep listening after a message", action: nil, keyEquivalent: ""), km = NSMenu()
        for s in [0, 5, 10, 20, 30] { let i = add(km, s == 0 ? "Off" : "\(s) seconds", #selector(setFollow)); i.tag = s; i.state = followSecs == s ? .on : .off }
        k.submenu = km; k.isHidden = Self.free; m.addItem(k)
        let l = add(m, "Open at login", #selector(login)); l.state = SMAppService.mainApp.status == .enabled ? .on : .off
        add(m, "Show log", #selector(showLog))
        m.addItem(.separator()); add(m, "Quit Handsfree Wispr", #selector(quit))
        item.menu = m
    }
    @discardableResult func add(_ m: NSMenu, _ t: String, _ a: Selector) -> NSMenuItem { let i = m.addItem(withTitle: t, action: a, keyEquivalent: ""); i.target = self; return i }
    func menuNeedsUpdate(_ m: NSMenu) {
        guard let i = m.item(withTag: 7), let a = Self.front else { return }
        i.title = "Not in \(a.localizedName ?? "this app")"; i.representedObject = a.bundleIdentifier; i.isHidden = !finds
        i.state = skip.contains(a.bundleIdentifier ?? "") ? .on : .off
    }
    @objc func toggleFree() { Self.free.toggle(); log("talk freely: \(Self.free)"); if state == .waiting { rest(prompt) } else { draw() } }
    @objc func setPause(_ i: NSMenuItem) { if let s = i.representedObject as? Double { Self.pauseSecs = s }; draw() }
    @objc func setFollow(_ i: NSMenuItem) { followSecs = i.tag; draw() }
    @objc func toggleFind() { finds.toggle(); draw() }
    @objc func toggleApp(_ i: NSMenuItem) {
        guard let b = i.representedObject as? String else { return }
        if skip.contains(b) { skip.removeAll { $0 == b } } else { skip.append(b) }
    }
    @objc func toggle() {
        if state == .off { permissions(); return }
        if state == .dictating { Wispr.open("stop-hands-free") }
        pending?.invalidate(); pending = nil; paste.stop(); ear.stop(); state = .off; say("Not listening. Microphone is off")
    }
    @objc func login() { let s = SMAppService.mainApp; do { if s.status == .enabled { try s.unregister() } else { try s.register() } } catch { log("login item: \(error)") }; draw() }
    @objc func showLog() { NSWorkspace.shared.open(logURL) }
    @objc func quit() { ear.stop(); NSApp.terminate(nil) }
}

/// `--check list out`: run sound files through the same recogniser and rules. No microphone.
func check(_ list: String, _ out: String, _ locale: String, _ hints: Bool, _ pad: Double) {
    let files = try! String(contentsOfFile: list, encoding: .utf8).split(separator: "\n").map(String.init)
    let rec = SFSpeechRecognizer(locale: Locale(identifier: locale))!
    var res: [String] = []; var i = 0
    func next() {
        guard i < files.count else { try! (res.joined(separator: "\n") + "\n").write(toFile: out, atomically: true, encoding: .utf8); exit(0) }
        let p = files[i]; i += 1
        let f = try! AVAudioFile(forReading: URL(fileURLWithPath: p)); let r = Ear.request(); if !hints { r.contextualStrings = [] }
        let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!; try! f.read(into: b)
        var wake = false, text = "", done = false, segs = ""
        func close() { if done { return }; done = true
            res.append("\(p)\t\(wake)\t\(Phrases.isSend(text))\t\(Phrases.endsWith(text, Phrases.cancel))\t\(text)\t\(segs)"); DispatchQueue.main.async { next() } }
        let t = rec.recognitionTask(with: r) { x, e in
            if let x { text = x.bestTranscription.formattedString.isEmpty ? text : x.bestTranscription.formattedString; wake = wake || Phrases.isWake(text); if x.isFinal { segs = x.bestTranscription.segments.map { String(format: "%@@%.2f+%.2f", $0.substring, $0.timestamp, $0.duration) }.joined(separator: " "); close() } }
            if e != nil { close() }
        }
        let quiet = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: AVAudioFrameCount(b.format.sampleRate))!
        quiet.frameLength = AVAudioFrameCount(b.format.sampleRate * pad)
        for i in 0..<Int(quiet.frameLength) { quiet.floatChannelData![0][i] = Float.random(in: -0.0005...0.0005) }
        if pad > 0 { r.append(quiet) }; r.append(b); if pad > 0 { r.append(quiet) }; r.endAudio()
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { if !done { t.cancel(); close() } }
    }
    SFSpeechRecognizer.requestAuthorization { s in DispatchQueue.main.async {
        if s != .authorized { try? "not authorized \(s.rawValue)".write(toFile: out, atomically: true, encoding: .utf8); exit(1) }; next() } }
}

extension App {
    func dryEnd(_ mode: Mode, _ word: Bool) {
        dryLog.append(String(format: "%.1f %@ word:%@ [%@]", Date().timeIntervalSince(dryStart), "\(mode)", "\(word)", dryText))
        pending?.invalidate(); pending = nil; ear.forget(); ear.always = false; state = .waiting
        guard mode == .send else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in began = Date(); lastText = Date(); talked = false; follow = Date().addingTimeInterval(60); lastEnd = .none; lastMode = .send; state = .dictating; ear.forget(); ear.always = true }
    }
}
var dryStart = Date(), dryText = ""
/// `--talk sound out`: plays a sound file into the rules at normal speed, as if from the microphone. Nothing is typed or sent.
func testTalk(_ path: String, _ out: String) {
    Wispr.dry = true
    let a = App(), f = try! AVAudioFile(forReading: URL(fileURLWithPath: path)), n = AVAudioFrameCount(f.processingFormat.sampleRate / 50)
    a.state = .waiting
    a.ear.onText = { dryText = $0; let w = a.state; a.heard($0); if w == .waiting, a.state == .dictating { a.dryLog.append(String(format: "%.1f wake [%@]", Date().timeIntervalSince(dryStart), $0)) } }
    dryStart = Date(); var k = 0
    Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { t in
        while Double(k) * 0.02 < Date().timeIntervalSince(dryStart) {
            let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: n)!; k += 1
            guard (try? f.read(into: b, frameCount: n)) != nil, b.frameLength > 0 else { t.invalidate(); try? (a.dryLog.joined(separator: "\n") + "\nend\n").write(toFile: out, atomically: true, encoding: .utf8); exit(0) }
            a.ear.take(b)
        }
    }
    NSApp.run()
}

/// `--paste out`: opens a small window for a moment, pastes into it and checks what arrives. Puts the clipboard back.
func testPaste(_ out: String) {
    let b = NSPasteboard.general, old = b.string(forType: .string)
    let w = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 320, height: 80), styleMask: [.titled], backing: .buffered, defer: false), v = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 80))
    let m = NSMenu(), i = NSMenuItem(), e = NSMenu(title: "Edit"); e.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"); i.submenu = e; m.addItem(i); NSApp.mainMenu = m
    w.title = "Paste test"; w.contentView = v; NSApp.setActivationPolicy(.regular)
    let p = Paste(); var s = ""; var cases: [(String, Mode, String)] = [("Fix the bug. Oh, don’t send this. ", .hold, "Fix the bug."), ("Fix the bug. Over ", .send, "Fix the bug."), ("Avoid that \"over\"? ", .send, "Avoid that"), ("No command here ", .send, "No command here "), ("Delete me over ", .cancel, ""), ("Over. ", .send, "")]
    func next() {
        guard !cases.isEmpty else { b.clearContents(); if let old { b.setString(old, forType: .string) }; try? s.write(toFile: out, atomically: true, encoding: .utf8); exit(0) }
        let c = cases.removeFirst(); v.string = ""; b.clearContents(); b.setString(c.0, forType: .string); p.start(c.1)
        for d in [true, false] { let k = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: d); k?.flags = .maskCommand; k?.post(tap: .cghidEventTap) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { s += "\(v.string == c.2 ? "ok  " : "FAIL") [\(c.0)] \(c.1) -> [\(v.string)] caught \(p.done != nil)\n"; p.stop(); next() }
    }
    DispatchQueue.main.async { w.makeKeyAndOrderFront(nil); w.makeFirstResponder(v); NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if NSApp.isActive { next() } else { try? "window did not come to the front".write(toFile: out, atomically: true, encoding: .utf8); exit(1) } } }
    NSApp.run()
}

/// `--quiet out`: opens Wispr for 3 seconds, closes it and checks that nothing lands in the app in front.
func testQuiet(_ out: String) {
    let p = Paste(), a = Wispr.newest(), c = NSPasteboard.general.changeCount; Wispr.open("start-hands-free")
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { p.start(.cancel); Wispr.open("stop-hands-free")
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { let b = Wispr.newest()
            try? "new history row \(a?.id != b?.id), text length \(b?.id != a?.id ? b?.pasted?.count ?? -1 : -1), paste stopped \(p.done != nil), clipboard changed \(NSPasteboard.general.changeCount != c)".write(toFile: out, atomically: true, encoding: .utf8); exit(0) } }
    NSApp.run()
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let args = CommandLine.arguments
if args.count >= 3, args[1] == "--boxes" { listBoxes(args[2], args.count > 3 ? args[3] : nil) }
if args.count == 4, args[1] == "--talk" { testTalk(args[2], args[3]) }
if args.count == 3, args[1] == "--quiet" { testQuiet(args[2]) }
if args.count == 3, args[1] == "--paste" { testPaste(args[2]) }
if args.count == 7, args[1] == "--check" { check(args[2], args[3], args[4], args[5] == "hints", Double(args[6])!); app.run() }
else { let d = App(); app.delegate = d; app.run() }
