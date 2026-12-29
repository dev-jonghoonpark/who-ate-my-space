import XCTest
@testable import WhoAteMySpace

/// 실제 임시 폴더를 스캔하는 통합 테스트.
final class DiskScannerTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        let created = FileManager.default.temporaryDirectory
            .appendingPathComponent("WhoAteMySpaceTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: created, withIntermediateDirectories: true)
        // 임시 폴더는 /var → /private/var 링크 아래에 있으므로, 스캐너와 같은 실제 경로로 맞춘다.
        directory = DiskScanner.resolvedURL(created)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func write(_ relativePath: String, bytes: Int) throws -> URL {
        let url = directory.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // 압축·중복 제거가 되지 않도록 무작위 데이터를 쓴다.
        let data = Data((0..<bytes).map { _ in UInt8.random(in: 0...255) })
        try data.write(to: url)
        return url
    }

    private func scan(_ url: URL) async -> FileNode {
        await DiskScanner().scan(rootURL: url, onProgress: { _, _ in })
    }

    private func child(_ node: FileNode, _ name: String) -> FileNode? {
        node.children.first { $0.name == name }
    }

    func testScanBuildsTreeWithSizesSortedDescending() async throws {
        _ = try write("small.bin", bytes: 10_000)
        _ = try write("sub/large.bin", bytes: 200_000)

        let root = await scan(directory)

        XCTAssertTrue(root.isDirectory)
        XCTAssertEqual(root.children.map(\.name), ["sub", "small.bin"])
        let sub = try XCTUnwrap(child(root, "sub"))
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(child(sub, "large.bin")).size, 200_000)
        XCTAssertGreaterThanOrEqual(root.size, 210_000)
        XCTAssertTrue(sub.parent === root)
    }

    func testHardLinksAreCountedOnce() async throws {
        let original = try write("a/original.bin", bytes: 300_000)
        let link = directory.appendingPathComponent("b/link.bin")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.linkItem(at: original, to: link)

        let root = await scan(directory)

        let sizes = [
            try XCTUnwrap(child(try XCTUnwrap(child(root, "a")), "original.bin")).size,
            try XCTUnwrap(child(try XCTUnwrap(child(root, "b")), "link.bin")).size,
        ]
        XCTAssertEqual(sizes.filter { $0 == 0 }.count, 1, "둘 중 하나만 용량이 잡혀야 함: \(sizes)")
        XCTAssertGreaterThanOrEqual(sizes.max() ?? 0, 300_000)
        XCTAssertLessThan(root.size, 600_000)
    }

    func testClonesAreCountedOnce() async throws {
        let original = try write("original.bin", bytes: 400_000)
        let clone = directory.appendingPathComponent("clone.bin")
        guard clonefile(original.path, clone.path, 0) == 0 else {
            throw XCTSkip("이 볼륨은 클론을 지원하지 않음")
        }

        let root = await scan(directory)

        XCTAssertLessThan(root.size, 800_000, "클론은 한 번만 집계")
        XCTAssertGreaterThanOrEqual(root.size, 400_000)
    }

    func testSymbolicLinksAreNotFollowed() async throws {
        _ = try write("target/data.bin", bytes: 100_000)
        try FileManager.default.createSymbolicLink(
            at: directory.appendingPathComponent("shortcut"),
            withDestinationURL: directory.appendingPathComponent("target")
        )

        let root = await scan(directory)

        let shortcut = try XCTUnwrap(child(root, "shortcut"))
        XCTAssertFalse(shortcut.isDirectory)
        XCTAssertTrue(shortcut.children.isEmpty)
        XCTAssertLessThan(root.size, 200_000)
    }

    func testScanRootGivenThroughSymlinkIsResolved() async throws {
        _ = try write("real/data.bin", bytes: 50_000)
        let alias = directory.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: directory.appendingPathComponent("real"))

        let root = await scan(alias)

        XCTAssertTrue(root.isDirectory, "링크가 아니라 실제 폴더를 스캔해야 함")
        XCTAssertEqual(root.url.path, directory.appendingPathComponent("real").path)
        XCTAssertEqual(root.children.map(\.name), ["data.bin"])
    }

    func testEmptyDirectory() async {
        let root = await scan(directory)

        XCTAssertTrue(root.children.isEmpty)
        XCTAssertFalse(root.hadAccessError)
    }

    func testUnreadableDirectoryIsMarkedAndScanContinues() async throws {
        _ = try write("locked/secret.bin", bytes: 10_000)
        _ = try write("open.bin", bytes: 10_000)
        let locked = directory.appendingPathComponent("locked")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        let root = await scan(directory)

        XCTAssertEqual(child(root, "locked")?.hadAccessError, true)
        XCTAssertNotNil(child(root, "open.bin"))
    }

    func testSingleFileRoot() async throws {
        let url = try write("only.bin", bytes: 20_000)

        let root = await scan(url)

        XCTAssertFalse(root.isDirectory)
        XCTAssertGreaterThanOrEqual(root.size, 20_000)
    }

    func testProgressReportsFinalTotals() async throws {
        _ = try write("a.bin", bytes: 10_000)
        _ = try write("d/b.bin", bytes: 10_000)
        let lastFiles = Counter()

        _ = await DiskScanner().scan(rootURL: directory) { files, _ in lastFiles.set(files) }

        XCTAssertEqual(lastFiles.value, 2)
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var stored = 0
        func set(_ v: Int) { lock.lock(); stored = v; lock.unlock() }
        var value: Int { lock.lock(); defer { lock.unlock() }; return stored }
    }
}
