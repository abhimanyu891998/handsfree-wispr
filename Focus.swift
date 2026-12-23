import AppKit

/// Finds the text box in the app in front and puts the cursor there. Never clicks or moves the mouse.
final class Focus {
    enum Result { case already, moved(String), unsure(Int), none }
    let q = DispatchQueue(label: "focus")
    private var last: [pid_t: AXUIElement] = [:]      // the box used last in each app
    static let roles = ["AXTextArea", "AXTextField", "AXComboBox", "AXSearchField"]

    static func get(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
    static func str(_ e: AXUIElement, _ a: String) -> String { get(e, a) as? String ?? "" }
    static func elem(_ e: AXUIElement, _ a: String) -> AXUIElement? { guard let v = get(e, a), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }; return (v as! AXUIElement) }
    static func frame(_ e: AXUIElement) -> CGRect {
        var p = CGPoint.zero, s = CGSize.zero
        guard let a = get(e, "AXPosition"), let b = get(e, "AXSize"), CFGetTypeID(a) == AXValueGetTypeID(), CFGetTypeID(b) == AXValueGetTypeID() else { return .zero }
        AXValueGetValue(a as! AXValue, .cgPoint, &p); AXValueGetValue(b as! AXValue, .cgSize, &s); return CGRect(origin: p, size: s)
    }
    static func isText(_ e: AXUIElement) -> Bool { roles.contains(str(e, "AXRole")) }
    static func usable(_ e: AXUIElement) -> Bool {
        var ok: DarwinBoolean = false
        return str(e, "AXSubrole") != "AXSecureTextField" && (get(e, "AXEnabled") as? Bool ?? true)
            && AXUIElementIsAttributeSettable(e, "AXValue" as CFString, &ok) == .success && ok.boolValue
    }
    static func name(_ e: AXUIElement) -> String {
        ["AXTitle", "AXDescription", "AXPlaceholderValue", "AXHelp", "AXRoleDescription"].map { str(e, $0) }.filter { !$0.isEmpty && $0 != "text entry area" && $0 != "text field" }.joined(separator: " / ")
    }
    /// Electron apps only describe their window when asked to.
    static func app(_ pid: pid_t) -> AXUIElement {
        let a = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(a, 0.4)
        AXUIElementSetAttributeValue(a, "AXManualAccessibility" as CFString, kCFBooleanTrue); return a
    }
    /// Chrome-type browsers use another switch. Only used when no page could be read. It stays on until that browser quits.
    static func wakeBrowser(_ a: AXUIElement) { AXUIElementSetAttributeValue(a, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
    static func search(_ web: AXUIElement) -> [AXUIElement] {
        let p: [String: Any] = ["AXDirection": "AXDirectionNext", "AXImmediateDescendantsOnly": false, "AXResultsLimit": 60, "AXVisibleOnly": false, "AXSearchKey": "AXTextFieldSearchKey"]
        var v: AnyObject?
        return AXUIElementCopyParameterizedAttributeValue(web, "AXUIElementsForSearchPredicate" as CFString, p as CFDictionary, &v) == .success ? (v as? [AXUIElement] ?? []) : []
    }
    /// All text boxes in a window, looking for at most `limit` seconds.
    static func find(_ win: AXUIElement, limit: Double = 0.8, trail: ((Int, String, CGRect) -> Void)? = nil) -> (boxes: [(AXUIElement, Box)], seen: Int, web: Bool) {
        var line: [(AXUIElement, Bool)] = [(win, false)], i = 0, out: [(AXUIElement, Box)] = [], anyWeb = false
        let end = Date().addingTimeInterval(limit)
        func add(_ e: AXUIElement, _ role: String, _ web: Bool) {
            if usable(e), !out.contains(where: { CFEqual($0.0, e) }) { out.append((e, Box(name: name(e), area: role == "AXTextArea", web: web, frame: frame(e)))) }
        }
        while i < line.count, i < 8000, Date() < end {
            let (e, web) = line[i]; i += 1
            let role = str(e, "AXRole"); if let trail { trail(i, role + "/" + str(e, "AXSubrole"), frame(e)) }
            if roles.contains(role) { add(e, role, web); continue }
            let isWeb = role == "AXWebArea"; anyWeb = anyWeb || isWeb
            if isWeb { let f = search(e); if !f.isEmpty { f.forEach { add($0, str($0, "AXRole"), true) }; continue } }
            if ["AXStaticText", "AXImage", "AXButton", "AXMenuBar"].contains(role) { continue }
            (get(e, "AXChildren") as? [AXUIElement])?.forEach { line.append(($0, web || isWeb)) }
        }
        return (out, i, anyWeb)
    }

    /// Called every second: remembers the box you are typing in. Its text is never read.
    func remember(_ pid: pid_t) {
        q.async {
            let a = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(a, 0.2)
            if let f = Self.elem(a, "AXFocusedUIElement"), Self.isText(f), Self.usable(f), !Boxes.isBad(Self.name(f)) { self.last[pid] = f }
            self.last = self.last.filter { NSRunningApplication(processIdentifier: $0.key) != nil }
        }
    }
    func go(_ pid: pid_t, _ done: @escaping (Result) -> Void) {
        q.async { let r = self.run(pid); DispatchQueue.main.async { done(r) } }
    }
    func back(to: pid_t, from: pid_t, _ done: @escaping (Bool) -> Void) {
        q.async {
            var ok = false
            if !self.inBox(Self.app(from)) {
                AXUIElementSetAttributeValue(Self.app(to), "AXFrontmost" as CFString, kCFBooleanTrue)
                for _ in 0..<20 where !ok { usleep(25_000); ok = DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication?.processIdentifier == to } }
            }
            DispatchQueue.main.async { done(ok) }
        }
    }
    func inBox(_ a: AXUIElement) -> Bool { Self.elem(a, "AXFocusedUIElement").map(Self.isText) ?? false }
    func run(_ pid: pid_t) -> Result {
        let a = Self.app(pid)
        if inBox(a) { return .already }
        guard let win = Self.elem(a, "AXFocusedWindow") ?? Self.elem(a, "AXMainWindow") else { return .none }
        let w = Self.frame(win)
        if let l = last[pid], Self.isText(l), Self.usable(l), let lw = Self.elem(l, "AXWindow"), CFEqual(lw, win), Self.frame(l).intersects(w), Self.frame(l).height > 0, put(l, a) { return .moved("last used") }
        var f = Self.find(win)
        // A page that has just been asked to describe itself needs a moment.
        if !f.web { Self.wakeBrowser(a) }
        for _ in 0..<16 where !f.boxes.contains(where: { $0.1.web }) && (f.boxes.isEmpty || !f.web) && Boxes.pick(f.boxes.map { $0.1 }, in: w) == nil {
            usleep(150_000); if inBox(a) { return .already }; f = Self.find(win)
        }
        if f.boxes.isEmpty { return .none }
        guard let i = Boxes.pick(f.boxes.map { $0.1 }, in: w) else { return .unsure(f.boxes.count) }
        return put(f.boxes[i].0, a) ? .moved("found") : .unsure(f.boxes.count)
    }
    /// Puts the cursor in the box, after any text that is already there, and checks that it worked.
    func put(_ e: AXUIElement, _ a: AXUIElement) -> Bool {
        AXUIElementSetAttributeValue(e, "AXFocused" as CFString, kCFBooleanTrue)
        for _ in 0..<12 { usleep(25_000); if inBox(a) { break } }
        guard inBox(a) else { return false }
        if let n = Self.get(e, "AXNumberOfCharacters") as? Int, n > 0, let r = Self.get(e, "AXSelectedTextRange"), CFGetTypeID(r) == AXValueGetTypeID() {
            var c = CFRange(); AXValueGetValue(r as! AXValue, .cfRange, &c)
            if c.location == 0 { var z = CFRange(location: n, length: 0); if let v = AXValueCreate(.cfRange, &z) { AXUIElementSetAttributeValue(e, "AXSelectedTextRange" as CFString, v) } }
        }
        return true
    }
}

/// `--boxes out [app name]`: list the text boxes it can see. Puts the cursor nowhere unless an app name is given.
func listBoxes(_ out: String, _ only: String?) {
    var s = "trusted \(AXIsProcessTrusted())\n"
    for r in NSWorkspace.shared.runningApplications where r.activationPolicy == .regular && (only == nil || r.localizedName == only || "\(r.processIdentifier)" == only) {
        let t = Date(), a = Focus.app(r.processIdentifier)
        guard let w = Focus.elem(a, "AXFocusedWindow") ?? Focus.elem(a, "AXMainWindow") else { s += "\n\(r.localizedName ?? "?"): no window\n"; continue }
        let foc = Focus.elem(a, "AXFocusedUIElement").map { Focus.str($0, "AXRole") } ?? "-"
        var f = Focus.find(w); if f.boxes.isEmpty { usleep(500_000); f = Focus.find(w) }
        let p = Boxes.pick(f.boxes.map { $0.1 }, in: Focus.frame(w))
        s += String(format: "\n%@: %.2f s, %d parts, web %@, cursor in %@, window %@\n", r.localizedName ?? "?", Date().timeIntervalSince(t), f.seen, "\(f.web)", foc, "\(Focus.frame(w))")
        for (i, b) in f.boxes.enumerated() { s += String(format: "  %@ %.2f %@ %@ [%@]\n", i == p ? "PICK" : "    ", Boxes.score(b.1, in: Focus.frame(w)), b.1.area ? "area" : "line", "\(b.1.frame)", String(b.1.name.prefix(70))) }
        if only != nil, f.boxes.isEmpty { _ = Focus.find(w, limit: 5) { i, r, f in s += "  \(i) \(r) \(f)\n" } }
        guard only != nil else { continue }
        let x = Focus(), t0 = Date(); s += "  result \(x.run(r.processIdentifier)) in \(Date().timeIntervalSince(t0))\n"
        let b = Focus.find(w).boxes.filter { $0.1.web }
        if let e = Focus.elem(a, "AXFocusedUIElement"), let v = Focus.get(e, "AXSelectedTextRange") { s += "  cursor \(v) of \(Focus.get(e, "AXNumberOfCharacters") ?? 0 as AnyObject)\n" }
        if CommandLine.arguments.last == "last", b.count == 2, let e = Focus.elem(b[1].0, "AXParent") {
            _ = x.put(b[1].0, a); x.remember(r.processIdentifier); x.q.sync {}
            AXUIElementSetAttributeValue(b[1].0, "AXFocused" as CFString, kCFBooleanFalse); AXUIElementSetAttributeValue(e, "AXFocused" as CFString, kCFBooleanTrue); usleep(200_000)
            s += "  left the box: \(!x.inBox(a)); \(x.run(r.processIdentifier)); right box: \(Focus.elem(a, "AXFocusedUIElement").map { CFEqual($0, b[1].0) } ?? false)\n"
        }
    }
    try? s.write(toFile: out, atomically: true, encoding: .utf8); exit(0)
}
