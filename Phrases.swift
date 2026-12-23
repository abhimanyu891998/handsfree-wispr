import Foundation

/// Pure text rules. No audio, no system calls, so they can be tested on their own.
enum Phrases {
    static let greet: Set<String> = ["hey", "hay", "hi", "hei", "hej", "okay", "ok"]
    static let name: Set<String> = ["wispr", "whisper", "whispers", "whispered", "whisperer", "wisper", "wispa", "visper", "vispr", "whisky", "whispa", "westbrook", "vesper", "wesper"]
    /// "just send it" stays as a backup.
    static let send: [[String]] = [["over"], ["just", "send", "it"]]
    enum End { case none, clear, doubtful, sentence }
    /// "Over" nearly always belongs to the sentence after these: "the meeting is over", "went over".
    static let needsMore: Set<String> = Set("""
        a an the my your our is was are were be been being am it's that's he's she's isn't wasn't and or but if because of from
        go going goes went gone getting get took taken taking started starting start came coming comes hand handed handing carry carried roll rolled turned turning switched switching
        moving moved ran crossed fell jumped looked looking hovering spread very nearly almost game
        """.split(whereSeparator: { $0.isWhitespace }).map(String.init))
    /// Could be either: "all over", "right over", but also "is that right, over".
    static let maybe: Set<String> = Set("all right left way bit little just not this that these those her his their it to for with at by in on into so i you we they think thinking talk talked take turn move run pass cross fall jump look hold control bring brought come switch".split(separator: " ").map(String.init))
    /// "Hand it over", "move the files over": the verb asks for "over" a few words later.
    static let pairs: Set<String> = Set("hand handed handing move moved moving bring bringing brought take taking took carry carried switch switched switching turn turned turning send sending sent pass passed come think thinking talk talking go going win won pull pulled push pushed copy copied shift shifted transfer invite migrate port ported".split(separator: " ").map(String.init))

    /// What does the last word mean? Judged on the words alone; the caller adds the pauses.
    static func ending(_ s: String) -> End {
        let w = words(s)
        guard endsWith(s, send) else { return .none }
        guard w.last == "over", w.count > 1 else { return .clear }
        // Punctuation from the recogniser is a strong sign that the sentence had already ended.
        let head = s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: #"\s*["“]?\bover[\s.!?,…"”]*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        if let c = head.last, ".!?".contains(c) { return .clear }
        if needsMore.contains(w[w.count - 2]) { return .sentence }
        if maybe.contains(w[w.count - 2]) { return .doubtful }
        let near = w.dropLast().suffix(4)
        if near.dropLast().contains(where: pairs.contains) { return .doubtful }
        return .clear
    }
    static func isSend(_ s: String) -> Bool { ending(s) == .clear }
    /// Seconds of silence needed before sending; nil means do not send. `alone`: there was a small pause before the word.
    /// Chosen from real dictation: a pause of 0.6 s or more came after 3 in 100 words, 1 s or more after 1 in 100.
    static func patience(_ e: End, alone: Bool) -> Double? {
        switch e {
        case .none: return nil
        case .clear: return alone ? 0.35 : 0.6
        case .doubtful: return alone ? 0.5 : 1.0
        case .sentence: return alone ? 0.8 : nil
        }
    }
    static let cancel: [[String]] = [["cancel", "that"], ["cancel", "dictation"]]

    static func words(_ s: String) -> [String] {
        s.lowercased().split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
    }
    /// The wake phrase must be in the newest few words, so old speech cannot trigger it.
    static func isWake(_ s: String) -> Bool {
        let w = Array(words(s).suffix(6))
        guard w.count >= 2 else { return false }
        return (1..<w.count).contains { greet.contains(w[$0 - 1]) && name.contains(w[$0]) }
    }
    /// People stop to think. After these words the sentence is not finished, so a pause there is not the end.
    static let open: Set<String> = Set("""
        and or but so because if when while then than that which who where like as with without for from to of in on at by into about
        a an the my your our their his her its this these those some every each any more very really just also maybe is are was were be can could should would will want need make let let's
        i i'm we we're they it's um uh umm uhh hmm hm er erm wait basically actually
        """.split(whereSeparator: { $0.isWhitespace }).map(String.init))
    /// How long to wait in a pause before sending: longer in the middle of a sentence, and in a long message, where people think more.
    static func pause(_ s: String, base: Double) -> Double {
        let w = words(s); guard let last = w.last else { return base }
        return base * (open.contains(last) ? 3.5 : w.count > 25 ? 2 : 1)
    }
    /// "Wispr" alone, only as the very first word after silence. Used when "Talk freely" is on.
    static let shortName: Set<String> = ["wispr", "whisper", "wisper", "vispr", "wispa"]
    static func isShortWake(_ s: String) -> Bool { let w = words(s); return w.count <= 6 && w.first.map(shortName.contains) == true }
    static func endsWith(_ s: String, _ options: [[String]]) -> Bool {
        let w = words(s)
        return options.contains { w.count >= $0.count && Array(w.suffix($0.count)) == $0 }
    }
    /// How many characters at the end of the pasted text belong to the command.
    static func tailLength(_ pasted: String, cancel: Bool) -> Int {
        if cancel { return pasted.count }
        guard let r = pasted.range(of: #"([\s,;:–—"'“”‘’«»-]*\b(over|just\s+send\s+it)[\s.!?,…"'“”‘’«»]*)$"#,
                                   options: [.regularExpression, .caseInsensitive]) else {
            // Something slipped in while it was stopping: "Fix it. Over. Oh well". Only when "over" is a sentence of its own.
            guard let late = pasted.range(of: #"(?<=[.!?…])\s+over[.!?,…]+(?:\s+[\w'’]+[.!?,…]*){1,3}\s*$"#, options: [.regularExpression, .caseInsensitive]) else { return 0 }
            return pasted[late].count
        }
        // A quote mark that belongs to the sentence stays: Say “hi” over.
        let cut = pasted[r], keep = cut.prefix { "\"”’'»".contains($0) }.count
        return cut.count - keep
    }
    /// In follow-up time "Hey Wispr" is not needed, but people say it out of habit. Characters to drop at the start.
    static func headLength(_ s: String) -> Int {
        if let r = s.range(of: #"^\s*(?:wispr|whisper|wisper)(?:\s+flow)?\s*[,.!?…—–]+\s*"#, options: [.regularExpression, .caseInsensitive]) { return s[r].count }
        guard let r = s.range(of: #"^\s*[\w]+[\s,]+[\w]+(?:\s+flow)?[\s,.!?…—–-]*"#, options: [.regularExpression, .caseInsensitive]) else { return 0 }
        let w = words(String(s[r])); return w.count >= 2 && greet.contains(w[0]) && name.contains(w[1]) ? s[r].count : 0
    }
    static func trimHTML(_ h: String) -> String? {
        let q = #"(?:[\s.!?,…"'“”‘’«»]|&quot;|&#39;|&nbsp;)*"#
        let o = h.replacingOccurrences(of: #"(?:[\s,;:–—"'“‘«-]|&quot;|&#39;|&nbsp;)*\b(?:over|just\s+send\s+it)"# + q + #"((?:\s*<[^>]+>)*\s*)$"#, with: "$1", options: [.regularExpression, .caseInsensitive])
        return o == h ? nil : o
    }
}
