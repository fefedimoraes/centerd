import Testing

@testable import Hither

@Suite struct FuzzyMatcherTests {

    @Test func emptyQueryMatchesEverythingWithZeroScore() {
        #expect(FuzzyMatcher.score("", in: "anything") == 0)
        #expect(FuzzyMatcher.score("", in: "") == 0)
    }

    @Test func nonSubsequenceReturnsNil() {
        #expect(FuzzyMatcher.score("xyz", in: "Safari") == nil)
        // Right characters, wrong order — not a subsequence.
        #expect(FuzzyMatcher.score("fs", in: "sf") == nil)
        // Query longer than the text can never match.
        #expect(FuzzyMatcher.score("chrome", in: "ch") == nil)
    }

    @Test func caseInsensitiveMatching() {
        let lower = FuzzyMatcher.score("safari", in: "Safari")
        let upper = FuzzyMatcher.score("SAFARI", in: "Safari")
        #expect(lower != nil)
        #expect(lower == upper)
    }

    @Test func exactMatchOutranksScattered() {
        // "term" appears verbatim in Terminal but only as a scattered subsequence in the other title.
        let exact = FuzzyMatcher.score("term", in: "Terminal")
        let scattered = FuzzyMatcher.score("term", in: "The extra roaming mouse")
        #expect(exact != nil)
        #expect(scattered != nil)
        #expect(exact! > scattered!)
    }

    @Test func startOfStringOutranksMidWord() {
        let atStart = FuzzyMatcher.score("saf", in: "Safari")
        let midWord = FuzzyMatcher.score("saf", in: "unsafari")
        #expect(atStart != nil && midWord != nil)
        #expect(atStart! > midWord!)
    }

    @Test func wordBoundaryOutranksBuried() {
        // Same subsequence, but one lands on a "-" boundary.
        let boundary = FuzzyMatcher.score("dev", in: "web-dev notes")
        let buried = FuzzyMatcher.score("dev", in: "wildevil")
        #expect(boundary != nil && buried != nil)
        #expect(boundary! > buried!)
    }

    @Test func camelCaseBoundaryGetsABonus() {
        let camel = FuzzyMatcher.score("m", in: "FuzzyMatcher")
        let flat = FuzzyMatcher.score("m", in: "fuzzymatcher")
        #expect(camel != nil && flat != nil)
        #expect(camel! > flat!)
    }

    @Test func shorterTextWinsTiesViaLengthPenalty() {
        // Identical match quality; the tie-break should favor the tighter title.
        let short = FuzzyMatcher.score("notes", in: "notes")
        let long = FuzzyMatcher.score("notes", in: "notes" + String(repeating: " padding", count: 20))
        #expect(short != nil && long != nil)
        #expect(short! > long!)
    }

}
