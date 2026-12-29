import XCTest
@testable import RideCore

final class TextSyncTests: HomeTestCase {
    func testTypingAppendsOnlyWhatIsNew() {
        XCTAssertEqual(TextSync.edits(from: "", to: "h"), [.insert("h")])
        XCTAssertEqual(TextSync.edits(from: "hel", to: "hello"), [.insert("lo")])
        XCTAssertEqual(TextSync.edits(from: "hello", to: "hello"), [])
    }

    func testBackspaceDeletesTheTail() {
        XCTAssertEqual(TextSync.edits(from: "hello", to: "hell"), [.delete(1)])
        XCTAssertEqual(TextSync.edits(from: "hello", to: ""), [.delete(5)])
    }

    func testAutocorrectAndDictationRewritesDeleteThenRetype() {
        // Autocorrect swaps a word; dictation revises "their" to "there" as it listens.
        XCTAssertEqual(TextSync.edits(from: "teh ", to: "the "), [.delete(3), .insert("he ")])
        XCTAssertEqual(TextSync.edits(from: "meet me their", to: "meet me there at 5"), [.delete(2), .insert("re at 5")])
    }

    func testAnEditInTheMiddleRetypesFromThere() {
        XCTAssertEqual(TextSync.edits(from: "abcdef", to: "abXdef"), [.delete(4), .insert("Xdef")])
    }

    func testCountsAreCharactersAPersonSees() {
        XCTAssertEqual(TextSync.edits(from: "hi 👍🏽", to: "hi "), [.delete(1)])
        XCTAssertEqual(TextSync.edits(from: "cafe", to: "café"), [.delete(1), .insert("é")])
        XCTAssertEqual(TextSync.edits(from: "", to: "👨‍👩‍👧"), [.insert("👨‍👩‍👧")])
    }

    func testLongEditsSplitUnderTheBikesLimits() {
        let long = String(repeating: "a", count: 2500)
        XCTAssertEqual(TextSync.edits(from: "", to: long), [.insert(String(repeating: "a", count: 1000)),
                                                           .insert(String(repeating: "a", count: 1000)),
                                                           .insert(String(repeating: "a", count: 500))])
        XCTAssertEqual(TextSync.edits(from: String(repeating: "b", count: 450), to: ""), [.delete(200), .delete(200), .delete(50)])
        let emoji = String(repeating: "😀", count: 1001)
        let pieces = TextSync.chunks(emoji)
        XCTAssertEqual(pieces.count, 2)
        XCTAssertEqual(pieces.map(\.count), [1000, 1])
        XCTAssertTrue(pieces.allSatisfy { $0.utf16.count <= 4096 })
    }
}
