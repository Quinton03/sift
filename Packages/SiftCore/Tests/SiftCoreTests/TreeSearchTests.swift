import XCTest
@testable import SiftCore

private func uid(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

final class FolderTreeTests: XCTestCase {
    // Lab(1, blue) > Ops(2) > Weekly(3); Lab > Notes(4); Home(5, green); Zed(6, no color)
    func tree() -> FolderTree {
        let nodes = [
            FolderNode(id: uid(3), name: "Weekly", parentID: uid(2), sortIndex: 0),
            FolderNode(id: uid(2), name: "Ops meetings", parentID: uid(1), sortIndex: 0, createdAt: Date(timeIntervalSince1970: 10)),
            FolderNode(id: uid(4), name: "Notes", parentID: uid(1), sortIndex: 0, createdAt: Date(timeIntervalSince1970: 20)),
            FolderNode(id: uid(1), name: "Lab", colorHex: "#5f7c99", sortIndex: 0),
            FolderNode(id: uid(5), name: "Home", colorHex: "#6f8c68", sortIndex: 1),
            FolderNode(id: uid(6), name: "Zed", sortIndex: 2),
        ]
        let recs = [
            RecordingRef(id: uid(100), folderID: nil),
            RecordingRef(id: uid(101), folderID: uid(1)),
            RecordingRef(id: uid(102), folderID: uid(2)),
            RecordingRef(id: uid(103), folderID: uid(3)),
            RecordingRef(id: uid(104), folderID: uid(3)),
            RecordingRef(id: uid(105), folderID: uid(5)),
        ]
        return FolderTree(nodes: nodes, recordings: recs)
    }

    func testChildrenSorting() {
        let t = tree()
        XCTAssertEqual(t.children(of: nil).map(\.name), ["Lab", "Home", "Zed"])
        XCTAssertEqual(t.children(of: uid(1)).map(\.name), ["Ops meetings", "Notes"]) // createdAt tiebreak
        let t2 = FolderTree(nodes: [
            FolderNode(id: uid(1), name: "b"), FolderNode(id: uid(2), name: "a"),
            FolderNode(id: uid(3), name: "c", sortIndex: -1),
        ])
        XCTAssertEqual(t2.children(of: nil).map(\.name), ["c", "a", "b"]) // sortIndex, then name
    }

    func testDepthPathAndLabel() {
        let t = tree()
        XCTAssertEqual(t.depth(of: uid(1)), 0)
        XCTAssertEqual(t.depth(of: uid(3)), 2)
        XCTAssertEqual(t.path(to: uid(3)).map(\.name), ["Lab", "Ops meetings", "Weekly"])
        XCTAssertEqual(t.pathLabel(of: uid(2)), "Lab / Ops meetings")
        XCTAssertEqual(t.pathLabel(of: nil), "Inbox")
        XCTAssertEqual(t.pathLabel(of: uid(5)), "Home")
        XCTAssertNil(t.node(uid(99)))
        XCTAssertEqual(t.node(uid(5))?.name, "Home")
    }

    func testColors() {
        let t = tree()
        XCTAssertEqual(t.effectiveColor(of: uid(3)), "#5f7c99")
        XCTAssertEqual(t.effectiveColor(of: uid(5)), "#6f8c68")
        XCTAssertEqual(t.effectiveColor(of: uid(6)), FolderPalette.fallback)
        XCTAssertEqual(t.effectiveColor(of: nil), FolderPalette.fallback)
        XCTAssertEqual(FolderPalette.defaultNew, "#8a6f9e")
    }

    func testCounts() {
        let t = tree()
        XCTAssertEqual(t.directCount(of: nil), 1)
        XCTAssertEqual(t.directCount(of: uid(3)), 2)
        XCTAssertEqual(t.deepCount(of: uid(1)), 4)
        XCTAssertEqual(t.deepCount(of: uid(2)), 3)
        XCTAssertEqual(t.deepCount(of: uid(4)), 0)
        XCTAssertEqual(t.descendants(of: uid(1)), [uid(2), uid(3), uid(4)])
        XCTAssertEqual(t.descendants(of: uid(3)), [])
    }

    func testVisibleRows() {
        let t = tree()
        let closed = t.visibleRows(open: [])
        XCTAssertEqual(closed.map(\.node.name), ["Lab", "Home", "Zed"])
        XCTAssertEqual(closed.map(\.hasChildren), [true, false, false])
        XCTAssertEqual(closed.map(\.isOpen), [false, false, false])
        let one = t.visibleRows(open: [uid(1)])
        XCTAssertEqual(one.map(\.node.name), ["Lab", "Ops meetings", "Notes", "Home", "Zed"])
        XCTAssertEqual(one.map(\.depth), [0, 1, 1, 0, 0])
        XCTAssertTrue(one[0].isOpen)
        XCTAssertTrue(one[1].hasChildren)
        XCTAssertFalse(one[1].isOpen)
        // a child's id in open without its parent open stays hidden
        XCTAssertEqual(t.visibleRows(open: [uid(2)]).count, 3)
        let all = t.visibleRows(open: [uid(1), uid(2)])
        XCTAssertEqual(all.map(\.node.name), ["Lab", "Ops meetings", "Weekly", "Notes", "Home", "Zed"])
        XCTAssertEqual(all.map(\.depth), [0, 1, 2, 1, 0, 0])
    }

    func testPickRows() {
        let t = tree()
        XCTAssertEqual(t.pickRows(excluding: nil).count, 6)
        let ex = t.pickRows(excluding: uid(2))
        XCTAssertEqual(ex.map(\.node.name), ["Lab", "Notes", "Home", "Zed"])
        XCTAssertEqual(ex.map(\.depth), [0, 1, 0, 0])
        XCTAssertEqual(t.pickRows(excluding: uid(1)).map(\.node.name), ["Home", "Zed"])
    }

    func testCanMoveAndColorAfterMove() {
        let t = tree()
        XCTAssertFalse(t.canMove(folder: uid(1), to: uid(1)))
        XCTAssertFalse(t.canMove(folder: uid(1), to: uid(3)))
        XCTAssertFalse(t.canMove(folder: uid(2), to: uid(3)))
        XCTAssertTrue(t.canMove(folder: uid(3), to: uid(1)))
        XCTAssertTrue(t.canMove(folder: uid(2), to: uid(5)))
        XCTAssertTrue(t.canMove(folder: uid(1), to: nil))
        XCTAssertTrue(t.canMove(folder: uid(3), to: nil))
        XCTAssertEqual(t.colorAfterMove(folder: uid(3), to: nil), "#5f7c99")
        XCTAssertEqual(t.colorAfterMove(folder: uid(6), to: nil), FolderPalette.fallback)
        XCTAssertNil(t.colorAfterMove(folder: uid(5), to: uid(1)))
    }

    func testOrphanParentTreatedAsTopLevel() {
        let t = FolderTree(nodes: [FolderNode(id: uid(1), name: "A", parentID: uid(77))])
        XCTAssertEqual(t.children(of: nil).count, 1)
    }
}

final class SearchTests: XCTestCase {
    func doc(_ n: Int, title: String = "", summary: String = "", kp: [String] = [], actions: [String] = [], tr: String = "", t: Double = 0) -> SearchDoc {
        SearchDoc(id: uid(n), title: title, summary: summary, keyPoints: kp, actions: actions, transcript: tr, createdAt: Date(timeIntervalSince1970: t))
    }

    func testFoldAndTerms() {
        XCTAssertEqual(Search.fold("  Café   AU\tLait \n"), "cafe au lait")
        XCTAssertEqual(Search.terms("  Budget   Ünit "), ["budget", "unit"])
        XCTAssertEqual(Search.terms("   "), [])
    }

    func testEachField() {
        let docs = [
            doc(1, title: "Budget review"),
            doc(2, summary: "We discussed the budget"),
            doc(3, kp: ["Budget is tight"]),
            doc(4, actions: ["Send budget"]),
            doc(5, tr: "the budget came up"),
            doc(6, title: "Other"),
        ]
        XCTAssertEqual(Set(Search.recordings("budget", in: docs)), [uid(1), uid(2), uid(3), uid(4), uid(5)])
    }

    func testEmptyQuery() {
        XCTAssertEqual(Search.recordings("", in: [doc(1, title: "a")]), [])
        XCTAssertEqual(Search.recordings("  ", in: [doc(1, title: "a")]), [])
    }

    func testAndAcrossFields() {
        let docs = [doc(1, title: "Hiring", tr: "salary talk"), doc(2, title: "Hiring"), doc(3, tr: "salary")]
        XCTAssertEqual(Search.recordings("hiring salary", in: docs), [uid(1)])
    }

    func testRanking() {
        let docs = [
            doc(1, tr: "plan", t: 300),
            doc(2, summary: "plan", t: 100),
            doc(3, title: "plan", t: 50),
            doc(4, title: "plan", t: 200),
            doc(5, kp: ["plan"], t: 400),
        ]
        XCTAssertEqual(Search.recordings("plan", in: docs), [uid(4), uid(3), uid(5), uid(2), uid(1)])
    }

    func testDiacritics() {
        let docs = [doc(1, title: "Café notes"), doc(2, title: "cafe plans")]
        XCTAssertEqual(Set(Search.recordings("cafe", in: docs)), [uid(1), uid(2)])
        XCTAssertEqual(Set(Search.recordings("CAFÉ", in: docs)), [uid(1), uid(2)])
    }

    func testFoldersTreeOrder() {
        let nodes = [
            FolderNode(id: uid(3), name: "Team notes", parentID: uid(1)),
            FolderNode(id: uid(2), name: "Notes", sortIndex: 1),
            FolderNode(id: uid(1), name: "Lab", sortIndex: 0),
            FolderNode(id: uid(4), name: "Other", sortIndex: 2),
        ]
        XCTAssertEqual(Search.folders("notes", in: nodes), [uid(3), uid(2)])
        XCTAssertEqual(Search.folders("team notes", in: nodes), [uid(3)])
        XCTAssertEqual(Search.folders("", in: nodes), [])
    }

    func testMatches() {
        XCTAssertTrue(Search.matches(terms: ["a", "b"], foldedText: "xa yb"))
        XCTAssertFalse(Search.matches(terms: ["a", "c"], foldedText: "xa yb"))
    }
}
