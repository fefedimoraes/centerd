import Foundation

/// Case- and diacritic-insensitive fuzzy/substring window title matcher preserving MRU order on ties.
nonisolated public enum WindowFilter {

    /// Filters and ranks `windows` against `query`. Returns `windows` untouched when `query` is empty.
    public static func filter(_ windows: [AppWindow], query: String) -> [AppWindow] {
        let normalizedQuery = normalize(query)
        guard !normalizedQuery.isEmpty else { return windows }

        var scored: [(window: AppWindow, score: Int, originalIndex: Int)] = []
        for (index, window) in windows.enumerated() {
            let candidate = normalize(window.title.isEmpty ? "Untitled" : window.title)
            if let score = matchScore(query: normalizedQuery, target: candidate) {
                scored.append((window, score, index))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.originalIndex < rhs.originalIndex
        }
        return scored.map(\.window)
    }

    /// Computes a relevance score (higher is better), or `nil` if `query` does not match `target`.
    static func matchScore(query: String, target: String) -> Int? {
        if target == query {
            return 1_000
        }
        if target.hasPrefix(query) {
            return 800
        }
        if let range = target.range(of: query) {
            let isWordBoundary: Bool
            if range.lowerBound == target.startIndex {
                isWordBoundary = true
            } else {
                let before = target[target.index(before: range.lowerBound)]
                isWordBoundary = !before.isLetter && !before.isNumber
            }
            return isWordBoundary ? 600 : 400
        }

        // Subsequence match with bonus for consecutive characters and word starts.
        let queryChars = Array(query)
        let targetChars = Array(target)
        var qIndex = 0
        var score = 100
        var previousMatchIndex: Int?

        for (tIndex, ch) in targetChars.enumerated() where qIndex < queryChars.count {
            if ch == queryChars[qIndex] {
                if let prev = previousMatchIndex, prev + 1 == tIndex {
                    score += 15
                }
                if tIndex == 0 || (!targetChars[tIndex - 1].isLetter && !targetChars[tIndex - 1].isNumber) {
                    score += 10
                }
                previousMatchIndex = tIndex
                qIndex += 1
            }
        }

        guard qIndex == queryChars.count else { return nil }
        return score
    }

    private static func normalize(_ text: String) -> String {
        return
            text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }
}
