import XCTest
@testable import SimpleDisplayCore

final class StatusSnapshotFileTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StatusSnapshotFileTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func path(_ name: String) -> String {
        directory.appendingPathComponent(name).path
    }

    func testWritesDataWithOwnerOnlyPermissions() throws {
        let target = path("status.json")
        let payload = Data(#"{"ok":true}"#.utf8)

        try StatusSnapshotFile.write(payload, to: target)

        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: target)), payload)
        let attributes = try FileManager.default.attributesOfItem(atPath: target)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testTightensPermissionsOfAnExistingFile() throws {
        let target = path("status.json")
        try Data("old".utf8).write(to: URL(fileURLWithPath: target))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: target)

        try StatusSnapshotFile.write(Data("new".utf8), to: target)

        let attributes = try FileManager.default.attributesOfItem(atPath: target)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(try String(contentsOfFile: target, encoding: .utf8), "new")
    }

    func testRefusesToFollowSymlink() throws {
        let victim = path("victim.txt")
        try Data("original".utf8).write(to: URL(fileURLWithPath: victim))
        let link = path("status.json")
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: victim)

        XCTAssertThrowsError(try StatusSnapshotFile.write(Data("pwned".utf8), to: link))

        XCTAssertEqual(try String(contentsOfFile: victim, encoding: .utf8), "original")
    }

    func testRefusesFileOwnedByAnotherUserAndLeavesItUnchanged() throws {
        let target = path("status.json")
        try Data("original".utf8).write(to: URL(fileURLWithPath: target))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: target)

        XCTAssertThrowsError(
            try StatusSnapshotFile.write(Data("new".utf8), to: target, ownedBy: geteuid() + 1))

        XCTAssertEqual(try String(contentsOfFile: target, encoding: .utf8), "original")
        let attributes = try FileManager.default.attributesOfItem(atPath: target)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o644)
    }

    func testRefusesHardLinkAndLeavesTargetUnchanged() throws {
        let victim = path("victim.txt")
        try Data("original".utf8).write(to: URL(fileURLWithPath: victim))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: victim)
        let link = path("status.json")
        try FileManager.default.linkItem(atPath: victim, toPath: link)

        XCTAssertThrowsError(try StatusSnapshotFile.write(Data("pwned".utf8), to: link))

        XCTAssertEqual(try String(contentsOfFile: victim, encoding: .utf8), "original")
        let attributes = try FileManager.default.attributesOfItem(atPath: victim)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o644)
    }

    func testRefusesFIFOWithoutBlocking() {
        let fifo = path("status.json")
        XCTAssertEqual(mkfifo(fifo, 0o600), 0)
        let returned = DispatchSemaphore(value: 0)

        DispatchQueue.global().async {
            do {
                try StatusSnapshotFile.write(Data("new".utf8), to: fifo)
                XCTFail("write accepted a FIFO")
            } catch {}
            returned.signal()
        }

        if returned.wait(timeout: .now() + 5) == .timedOut {
            XCTFail("write blocked on the FIFO")
            // Attaching a reader releases the blocked writer so the run can end.
            let reader = open(fifo, O_RDONLY | O_NONBLOCK)
            _ = returned.wait(timeout: .now() + 5)
            close(reader)
        }
    }

    func testRefusesFIFOWithReaderAndWritesNothing() {
        let fifo = path("status.json")
        XCTAssertEqual(mkfifo(fifo, 0o600), 0)
        let reader = open(fifo, O_RDONLY | O_NONBLOCK)
        XCTAssertGreaterThanOrEqual(reader, 0)
        defer { close(reader) }

        XCTAssertThrowsError(try StatusSnapshotFile.write(Data("new".utf8), to: fifo))

        var byte: UInt8 = 0
        XCTAssertEqual(read(reader, &byte, 1), 0)
    }

    func testShorterPayloadLeavesNoTrailingBytes() throws {
        let target = path("status.json")
        try StatusSnapshotFile.write(Data("a much longer old payload".utf8), to: target)

        try StatusSnapshotFile.write(Data("new".utf8), to: target)

        XCTAssertEqual(try String(contentsOfFile: target, encoding: .utf8), "new")
    }
}
