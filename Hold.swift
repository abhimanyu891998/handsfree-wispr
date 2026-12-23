import Foundation

/// "Oh, don't send this": stop, keep the text in the box, do not press Enter.
/// Built from parts, so it covers many ways to say the same thing. Checked on the end of the sentence only.
extension Phrases {
    private static let ap = "(?:'|’|&#39;)?"
    private static let lead = "(?:oh|ok|okay|actually|wait|hold on|hang on|no|nah|hey|and|but|so|just|please|um|uh|umm|uhh|sorry|alright|you know what|one sec|for now|yeah)"
    private static let it = "(?:it|this|that|these|the message|the prompt|this message|this prompt|this one|that one)"
    private static let late = "(?:yet|just yet|now|right now|right away|for now|please|ok|okay|though|through|off|at all|so soon)"
    private static let core: String = {
        let not = "(?:don\(ap)t|do not|never|not)(?: (?:actually|really|even|just|you))?"
        return "(?:" + [
            "\(not) (?:send|submit|post|sending|submitting)(?: \(it))?(?: \(late))*",
            "\(not) (?:press|hit|click|pressing|hitting)(?: the)? (?:enter|return|send)(?: button)?(?: \(late))*",
            "(?:i\(ap)m|i am) not (?:sending|submitting)(?: \(it))?(?: \(late))*",
            "(?:i )?(?:don\(ap)t|do not) (?:want|need|wanna)(?: you)? (?:to )?(?:send|submit|press enter|hit enter)(?: \(it))?(?: \(late))*",
            "no (?:need to (?:send|submit|press enter|hit enter)(?: \(it))?|enter|sending)(?: \(late))*",
            "without (?:sending|submitting|pressing enter|hitting enter)(?: \(it))?",
            "(?:leave|keep) \(it)(?: (?:there|here|for now|as a draft|as draft|in the box|in the text box|as it is|as is|like that))+",
            "(?:i\(ap)ll|i will|let me|i want to|i wanna) (?:send|submit) \(it)(?: (?:myself|later|manually|by myself|on my own))+",
            "(?:i\(ap)ll|i will|let me|i want to|i wanna) (?:check|review|edit|read|fix)(?: \(it))? (?:first|before sending|before i send(?: it)?)",
        ].joined(separator: "|") + ")"
    }()
    private static let sep = #"(?:[\s,.;:!?…"“”—–-]|&quot;|&nbsp;)+"#
    private static func rx(_ s: String) -> NSRegularExpression { try! NSRegularExpression(pattern: s.replacingOccurrences(of: " ", with: sep), options: .caseInsensitive) }
    /// 1: what stands before it. 2: the lead-in words.
    private static let find = rx("(?:^|(?<=[\\s,.;:!?…\"“”—>-]))((?:\(lead) )*)\(core)(?: over)?" + #"(?:[\s.!?,…"”]|&quot;|&nbsp;)*$"#)
    private static let findHTML = rx("(?:^|(?<=[\\s,.;:!?…\"“”—>-]))((?:\(lead) )*)\(core)(?: over)?" + #"(?:[\s.!?,…"”]|&quot;|&nbsp;)*(?=(?:\s*<[^>]+>)*\s*$)"#)

    private static func match(_ s: String, _ r: NSRegularExpression) -> (at: Range<String.Index>, lead: Bool)? {
        guard let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let a = Range(m.range, in: s) else { return nil }
        return (a, m.range(at: 1).length > 0)
    }
    /// clear: it starts its own sentence. sentence: it may belong to the prompt ("make sure the emails don't send"), so a pause before it is needed.
    static func hold(_ s: String) -> End {
        guard let m = match(s, find) else { return .none }
        let head = s[..<m.at.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        // "Don't send it yet" is said to the helper, not to the agent, also in one breath.
        if words(String(s[m.at])).filter({ $0 != "over" }).last == "yet" { return .clear }
        return m.lead || head.isEmpty || ".!?…".contains(head.last!) ? .clear : .sentence
    }
    static func holdPatience(_ e: End, words run: Double) -> Double? {
        switch e { case .clear: return 0.7; case .sentence: return run < 2.2 ? 0.9 : nil; default: return nil }
    }
    static func holdTail(_ s: String) -> Int {
        guard let m = match(s, find) else { return 0 }
        let head = s[..<m.at.lowerBound], keep = head.reversed().drop { " ,;:–—-\n\t".contains($0) }.count
        return s.count - keep
    }
    static func holdHTML(_ h: String) -> String? { match(h, findHTML).map { var o = h; o.removeSubrange($0.at); return o } }
}
