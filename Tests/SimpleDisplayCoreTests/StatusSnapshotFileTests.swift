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
}
