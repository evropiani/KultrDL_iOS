import XCTest
@testable import KultrDLCore

/** A finished upload taking the place of the file it replaces. */
final class SwapInTests: XCTestCase {
    private final class Disk: @unchecked Sendable {
        var files: [String: String]
        /** Whether a rename may replace a file, as on Linux. */
        var overwrites = true
        /** Renames that fail, counted from the first. */
        var failing: Set<Int> = []
        private var renames = 0

        init(_ files: [String: String]) { self.files = files }

        func rename(_ from: String, _ to: String) throws {
            renames += 1
            if failing.contains(renames) { throw RemoteError("no") }
            guard let file = files[from] else { throw RemoteError("not there") }
            if files[to] != nil, !overwrites { throw RemoteError("in the way") }
            files[from] = nil
            files[to] = file
        }
    }

    private func swap(_ disk: Disk) async throws {
        try await swapIn(
            "a.part", "a",
            rename: { try disk.rename($0, $1) },
            exists: { disk.files[$0] != nil },
            delete: { disk.files[$0] = nil }
        )
    }

    func testReplacesInOneStepWhereTheServerCan() async throws {
        let disk = Disk(["a": "old", "a.part": "new"])
        try await swap(disk)
        XCTAssertEqual(disk.files, ["a": "new"])
    }

    func testMovesTheOldFileAsideWhereItCannot() async throws {
        let disk = Disk(["a": "old", "a.part": "new", "a.old": "left over"])
        disk.overwrites = false
        try await swap(disk)
        XCTAssertEqual(disk.files, ["a": "new"])
    }

    func testTheOldFileComesBackWhenTheSwapFails() async {
        let disk = Disk(["a": "old", "a.part": "new"])
        disk.overwrites = false
        disk.failing = [3]
        do {
            try await swap(disk)
            XCTFail("should have failed")
        } catch {}
        XCTAssertEqual(disk.files["a"], "old")
    }

    func testARefusalWithNothingInTheWayIsReported() async {
        let disk = Disk(["a.part": "new"])
        disk.failing = [1]
        do {
            try await swap(disk)
            XCTFail("should have failed")
        } catch {}
        XCTAssertEqual(disk.files, ["a.part": "new"])
    }

    func testAShortUploadIsNoticed() {
        XCTAssertThrowsError(try checkComplete(sent: 10, there: 9))
        XCTAssertNoThrow(try checkComplete(sent: 10, there: 10))
        XCTAssertNoThrow(try checkComplete(sent: 10, there: nil))
    }
}
