import AppKit

/// send: press Enter. hold: leave the text in the box. cancel: throw the text away.
enum Mode {
    case send, hold, cancel
    /// False when a pause ended the message: then there is no "over" to take out.
    static var word = true
    func tail(_ s: String) -> Int { self != .cancel && !Mode.word ? 0 : self == .hold ? Phrases.holdTail(s) : Phrases.tailLength(s, cancel: self == .cancel) }
}
/// Takes the command word out of Wispr's text while it is on its way to the app, so it never appears.
/// Runs only between "over" and the paste, and only acts on a Command-V that another program sent.
final class Paste {
    private var tap: CFMachPort?, src: CFRunLoopSource?
    private var mode = Mode.send, head = false
    private(set) var done: Date?, removed = 0, blocked = false
    private let board = NSPasteboard.general

    func start(_ mode: Mode, head: Bool = false) {
        self.head = head
        stop(); self.mode = mode; done = nil; removed = 0; blocked = false
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: 1 << CGEventType.keyDown.rawValue, callback: { _, type, e, me in
            let p = Unmanaged<Paste>.fromOpaque(me!).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let t = p.tap { CGEvent.tapEnable(tap: t, enable: true) } }
            else if p.done == nil, e.getIntegerValueField(.keyboardEventKeycode) == 9, e.flags.contains(.maskCommand), e.getIntegerValueField(.eventSourceUnixProcessID) != 0 {
                p.trim(); if p.blocked { return nil }
            }
            return Unmanaged.passUnretained(e)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { log("cannot watch for the paste"); return }
        src = CFMachPortCreateRunLoopSource(nil, tap, 0); CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
    }
    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let src { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes) }
        tap = nil; src = nil
    }
    private func trim() {
        done = Date()
        if mode == .cancel { blocked = true; return }
        guard let s = board.string(forType: .string) else { return }
        let hold = mode == .hold, n = mode.tail(s), k = head ? Phrases.headLength(s) : 0; guard n + k > 0 else { return }
        let text = String(s.dropLast(n).dropFirst(k)), html = k > 0 ? nil : board.string(forType: .html).flatMap(hold ? Phrases.holdHTML : Phrases.trimHTML)
        removed = n + k
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { blocked = true; return }
        board.clearContents(); board.setString(text, forType: .string); if let html { board.setString(html, forType: .html) }
    }
}
