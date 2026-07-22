import Foundation

/// A lightweight in-process fuzzy matcher: a case-insensitive subsequence match with boundary and
/// consecutive-run bonuses, no dependency. Used to rank the command palette's window list.
enum FuzzyMatcher {

    /// Returns nil if `query` is not a case-insensitive subsequence of `text`; higher score = better.
    static func score(_ query: String, in text: String) -> Int? {
        if query.isEmpty { return 0 }
        let q = Array(query.lowercased())
        let t = Array(text)  // original case, for camelCase-boundary detection
        let tl = t.map { Character($0.lowercased()) }
        var qi = 0
        var score = 0
        var lastMatch = -1
        var i = 0
        while i < t.count, qi < q.count {
            if tl[i] == q[qi] {
                var pts = 10
                if lastMatch == i - 1 { pts += 15 }  // consecutive run
                if i == 0 {
                    pts += 20  // start of string
                } else {
                    let prev = t[i - 1]
                    if " -_/.".contains(prev) {
                        pts += 20  // word boundary
                    } else if t[i].isUppercase && prev.isLowercase {
                        pts += 15  // camelCase boundary
                    }
                }
                if lastMatch >= 0 { pts -= min(10, i - lastMatch - 1) }  // gap penalty
                score += pts
                lastMatch = i
                qi += 1
            }
            i += 1
        }
        guard qi == q.count else { return nil }
        return score - t.count / 20  // tie-break toward tighter/shorter matches
    }
}
