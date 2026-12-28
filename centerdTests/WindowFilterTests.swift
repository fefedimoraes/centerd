import CoreGraphics
import XCTest

@testable import centerd

final class WindowFilterTests: XCTestCase {

    // MARK: - WindowServerClient candidate filtering

    func testRootPartitionExcludesChromiumChildStripsEvenWhenRootHasEmptyTitle() {
        let rootWindow = WindowServerCandidate(
            wid: 100,
            parentID: 0,
            iteratorTitle: nil,
            bounds: CGRect(x: 0, y: 0, width: 1_280, height: 800),
            attributes: 0x2,
            tags: 0,
            spaceTypeMask: 0
        )
        let titleBarChild = WindowServerCandidate(
            wid: 101,
            parentID: 100,
            iteratorTitle: "Chrome Helper",
            bounds: CGRect(x: 0, y: 0, width: 1_280, height: 40),
            attributes: 0x2,
            tags: 0,
            spaceTypeMask: 0
        )
        let hiddenHelper = WindowServerCandidate(
            wid: 102,
            parentID: 0,
            iteratorTitle: "Hidden Precreated",
            bounds: CGRect(x: 0, y: 0, width: 800, height: 600),
            attributes: 0,
            tags: 0,
            spaceTypeMask: 0
        )
        let minimizedRoot = WindowServerCandidate(
            wid: 103,
            parentID: 0,
            iteratorTitle: "Docs",
            bounds: CGRect(x: 0, y: 0, width: 1_000, height: 700),
            attributes: 0,
            tags: 0x0400_0000_0000_0000,
            spaceTypeMask: 0
        )

        let filtered = WindowServerClient.filterCandidates([rootWindow, titleBarChild, hiddenHelper, minimizedRoot])
        XCTAssertEqual(filtered.map(\.wid), [100, 103])
    }

    func testFallsBackToAllCandidatesWhenAppHasNoParentZeroRoots() {
        let nonZeroParentWindow = WindowServerCandidate(
            wid: 200,
            parentID: 999,
            iteratorTitle: "Main Window",
            bounds: CGRect(x: 0, y: 0, width: 900, height: 600),
            attributes: 0x2,
            tags: 0,
            spaceTypeMask: 0
        )

        let filtered = WindowServerClient.filterCandidates([nonZeroParentWindow])
        XCTAssertEqual(filtered.map(\.wid), [200])
    }

    func testRejectsTinyUntitledSurfaces() {
        let tinyUntitled = WindowServerCandidate(
            wid: 300,
            parentID: 0,
            iteratorTitle: "",
            bounds: CGRect(x: 0, y: 0, width: 32, height: 32),
            attributes: 0x2,
            tags: 0,
            spaceTypeMask: 0
        )
        XCTAssertTrue(WindowServerClient.filterCandidates([tinyUntitled]).isEmpty)
    }

    // MARK: - Fuzzy WindowFilter ranking

    func testFuzzyFilterRanksPrefixAndWordBoundaryAheadOfSubsequenceAndPreservesMRUOnTies() {
        let windows = [
            AppWindow(id: 1, pid: 10, title: "My Great Project – Notes"),
            AppWindow(id: 2, pid: 10, title: "GitHub – Pull Requests"),
            AppWindow(id: 3, pid: 10, title: "Gmail – Inbox"),
            AppWindow(id: 4, pid: 10, title: "GitHub – Issues"),
        ]

        let filtered = WindowFilter.filter(windows, query: "git")
        // Both GitHub titles have identical prefix rank (800); MRU order (id 2 before id 4) is preserved.
        XCTAssertEqual(filtered.map(\.id), [2, 4])

        // Subsequence match finds "My Great Project" for "mgp".
        let subseq = WindowFilter.filter(windows, query: "mgp")
        XCTAssertEqual(subseq.map(\.id), [1])
    }
}
