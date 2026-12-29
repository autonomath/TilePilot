import XCTest
@testable import TilePilot

final class ConfigFileStoreTests: XCTestCase {
    private var folder: URL!
    private var store: ConfigFileStore!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("TilePilotFiles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = ConfigFileStore(backupFolder: folder.appendingPathComponent("backups").path)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String, _ content: String? = nil) throws -> String {
        let url = folder.appendingPathComponent(name)
        if let content { try Data(content.utf8).write(to: url) }
        return url.path
    }

    private func bytes(_ path: String) -> String? {
        FileManager.default.contents(atPath: path).map { String(decoding: $0, as: UTF8.self) }
    }

    func testSavingKeepsACopyOfWhatWasThere() throws {
        let path = try file("skhdrc", "alt - a : one\n")
        try store.save("alt - b : two\n", to: path)
        XCTAssertEqual(bytes(path), "alt - b : two\n")
        XCTAssertEqual(store.backups().map { bytes($0.path) }, ["alt - a : one\n"])

        try store.restore(try XCTUnwrap(store.backups().first).path, to: path)
        XCTAssertEqual(bytes(path), "alt - a : one\n")
        XCTAssertEqual(store.backups().count, 2)
        XCTAssertThrowsError(try store.restore("/nowhere", to: path))
    }

    func testANewFileNeedsNoBackup() throws {
        let path = try file("new/skhdrc")
        try store.save("alt - a : one\n", to: path)
        XCTAssertEqual(bytes(path), "alt - a : one\n")
        XCTAssertEqual(store.backups().count, 0)
    }

    func testLinksStayAndTheirFileChanges() throws {
        let real = try file("dotfile", "alt - a : one\n")
        let link = try file("skhdrc")
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: real)
        try store.save("alt - b : two\n", to: link)
        XCTAssertEqual(bytes(real), "alt - b : two\n")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link), real)
        let backup = try XCTUnwrap(store.backups().first)
        XCTAssertTrue(backup.path.contains("/skhdrc-"))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: backup.path)[.type] as? FileAttributeType, .typeRegular)
        XCTAssertEqual(bytes(backup.path), "alt - a : one\n")
    }

    func testScriptsStayExecutable() throws {
        let path = try file("yabairc", "#!/bin/sh\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        try store.save("#!/bin/sh\necho\n", to: path)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int, 0o755)
    }

    func testLineEndsStayAsTheyWere() throws {
        let windows = try file("windows", "a\r\nb\r\n")
        XCTAssertEqual(try ConfigFileStore.text(at: windows), "a\nb\n")
        try store.save("a\nc\n", to: windows)
        XCTAssertEqual(bytes(windows), "a\r\nc\r\n")
        // Mixed ones come out plain, which every tool reads.
        let mixed = try file("mixed", "a\r\nb\n")
        try store.save(try ConfigFileStore.text(at: mixed), to: mixed)
        XCTAssertEqual(bytes(mixed), "a\nb\n")
    }

    func testABadByteOnlyCostsItself() throws {
        let url = folder.appendingPathComponent("latin")
        try (Data("# caf".utf8) + [0xE9] + Data("\nalt - a : one\n".utf8)).write(to: url)
        XCTAssertEqual(ConfigFileStore.readableText(at: url.path)?.split(separator: "\n").last, "alt - a : one")
        // Editing it would lose that byte.
        XCTAssertThrowsError(try ConfigFileStore.text(at: url.path))
        XCTAssertNil(ConfigFileStore.readableText(at: "/nowhere"))
    }
}

final class ManagedSectionTests: XCTestCase {
    private let section = ManagedSection(beginMarker: "# BEGIN", endMarker: "# END")

    func testOnlyTheLinesBetweenTheMarkersChange() throws {
        for newline in ["\n", "\r\n"] {
            let file = ["mine", "# BEGIN", "old", "# END", "also mine", ""].joined(separator: newline)
            XCTAssertEqual(try section.body(in: file), "old")
            XCTAssertEqual(try section.setting("new", in: file), "mine\(newline)# BEGIN\nnew\n# END\nalso mine\(newline)")
        }
    }

    func testAFileWithoutTheSectionGetsItAtTheEnd() throws {
        XCTAssertNil(try section.body(in: "mine\n"))
        XCTAssertEqual(try section.setting("new", in: "mine"), "mine\n\n# BEGIN\nnew\n# END\n")
        XCTAssertEqual(try section.setting("new", in: "mine\n"), "mine\n\n# BEGIN\nnew\n# END\n")
        XCTAssertEqual(try section.setting("new", in: ""), "# BEGIN\nnew\n# END\n")
    }

    func testBrokenMarkersStopTheSave() {
        for file in ["# BEGIN\n", "# END\n", "# END\n# BEGIN\n"] {
            XCTAssertThrowsError(try section.setting("new", in: file), file)
        }
        XCTAssertThrowsError(try section.setting("# END", in: ""))
    }
}
