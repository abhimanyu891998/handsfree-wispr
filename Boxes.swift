import CoreGraphics
import Foundation

/// Rules for choosing a text box. No Mac calls here, so they can be tested.
struct Box: Equatable {
    var name: String       // label, placeholder and similar, joined
    var area: Bool         // made for several lines
    var web: Bool          // inside a page or an Electron app
    var frame: CGRect      // y grows downwards
}
enum Boxes {
    static let good = ["message", "prompt", "ask ", "ask,", "reply", "chat", "compose", "comment", "describe", "anything", "follow-up", "follow up", "write", "send to", "body", "caption", "what's", "note"]
    static let bad = ["search", "filter", "find", "address", "url", "location", "rename", "title", "subject", "recipient", "email", "password", "editor content", "accessible", "replace", "go to", "name", "terminal"]
    static func isBad(_ n: String) -> Bool { let n = n.lowercased(); return bad.contains { n.contains($0) } && !good.contains { n.contains($0) } }
    static func score(_ b: Box, in w: CGRect) -> Double {
        let n = b.name.lowercased() + " "
        var s = 0.0
        if good.contains(where: { n.contains($0) }) { s += 3 } else if isBad(n) { s -= 3 }
        if b.area { s += 1 }
        s += Double((b.frame.midY - w.minY) / max(w.height, 1)) + Double(b.frame.width / max(w.width, 1))
        return s
    }
    /// The box to use, or nil when it is not clear which one is meant.
    static func pick(_ all: [Box], in w: CGRect) -> Int? {
        var i = all.indices.filter { all[$0].frame.width >= 60 && all[$0].frame.height >= 12 && all[$0].frame.intersects(w) }
        if i.contains(where: { all[$0].web }) { i = i.filter { all[$0].web } }
        let r = i.map { ($0, score(all[$0], in: w)) }.sorted { $0.1 > $1.1 }
        guard let a = r.first else { return nil }
        if r.count == 1 { return all[a.0].web || !isBad(all[a.0].name) ? a.0 : nil }
        return a.1 > 0 && a.1 - r[1].1 >= 0.75 ? a.0 : nil
    }
}
