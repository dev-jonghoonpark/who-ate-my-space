import XCTest
@testable import WhoAteMySpace

/// 클라우드 콘텐츠(dataless 플레이스홀더, `~/Library/CloudStorage`) 건너뛰기 검증.
///
/// 실제 `SF_DATALESS` 플래그는 File Provider만 붙일 수 있어(사용자 공간 chflags 불가)
/// 테스트에서 만들 수 없다. 그래서 dataless 양성 케이스는 다루지 않고,
/// 일반 파일·없는 경로에서 오탐이 없는지와 CloudStorage 경로 규칙, 스캔 흐름을 검증한다.
final class DiskScannerCloudSkipTests: XCTestCase {

    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskScannerCloudSkipTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot { try? FileManager.default.removeItem(at: tempRoot) }
    }

    // MARK: - Helpers

    @discardableResult
    private func makeDir(_ relative: String) throws -> URL {
        let url = tempRoot.appendingPathComponent(relative, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func makeFile(_ relative: String, bytes: Int = 64 * 1024) throws -> URL {
        let url = tempRoot.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // 0으로 채우면 APFS가 sparse로 저장할 수 있어 할당 용량이 0이 되므로 비영(非零) 바이트로 채운다.
        try Data(repeating: 0xAB, count: bytes).write(to: url)
        return url
    }

    private func scan(_ url: URL) async -> FileNode {
        await DiskScanner().scan(rootURL: url) { _, _ in }
    }

    private func child(_ node: FileNode, named name: String) -> FileNode? {
        node.children.first { $0.name == name }
    }

    // MARK: - isDataless

    func testIsDatalessFalseForRegularDirectory() throws {
        // Arrange
        let dir = try makeDir("plain")
        // Act
        let result = DiskScanner.isDataless(dir)
        // Assert
        XCTAssertFalse(result)
    }

    func testIsDatalessFalseForRegularFile() throws {
        let file = try makeFile("plain.bin")
        XCTAssertFalse(DiskScanner.isDataless(file))
    }

    func testIsDatalessFalseForMissingPath() {
        // Arrange: lstat이 실패하는 경로
        let missing = tempRoot.appendingPathComponent("does-not-exist")
        // Act & Assert: 오류는 "dataless 아님"으로 처리돼야 스캔이 정상 진행된다.
        XCTAssertFalse(DiskScanner.isDataless(missing))
    }

    func testIsDatalessDoesNotFollowSymlinkToMissingTarget() throws {
        // Arrange: 깨진 심볼릭 링크 — lstat은 링크 자체를 보므로 성공해야 한다.
        let link = tempRoot.appendingPathComponent("broken-link")
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: tempRoot.appendingPathComponent("nowhere"))
        // Act & Assert
        XCTAssertFalse(DiskScanner.isDataless(link))
    }

    func testIsDatalessHandlesNonASCIIPath() throws {
        // 실제 문제가 됐던 폴더처럼 한글 이름도 처리돼야 한다.
        let dir = try makeDir("연사자 설문폼")
        XCTAssertFalse(DiskScanner.isDataless(dir))
    }

    // MARK: - isCloudStorageMount

    func testIsCloudStorageMountMatchesHomeCloudStorage() {
        let url = URL(fileURLWithPath: "/Users/someone/Library/CloudStorage", isDirectory: true)
        XCTAssertTrue(DiskScanner.isCloudStorageMount(url))
    }

    func testIsCloudStorageMountMatchesDataVolumePath() {
        let url = URL(fileURLWithPath: "/System/Volumes/Data/Users/someone/Library/CloudStorage")
        XCTAssertTrue(DiskScanner.isCloudStorageMount(url))
    }

    func testIsCloudStorageMountMatchesTrailingSlashAndDotSegments() {
        let url = URL(fileURLWithPath: "/Users/someone/Library/./Caches/../CloudStorage/")
        XCTAssertTrue(DiskScanner.isCloudStorageMount(url))
    }

    func testIsCloudStorageMountRejectsDescendants() {
        // 하위 폴더는 매칭되면 안 된다 — 사용자가 그 안을 루트로 고르면 스캔해야 하므로.
        let url = URL(fileURLWithPath: "/Users/someone/Library/CloudStorage/GoogleDrive-x")
        XCTAssertFalse(DiskScanner.isCloudStorageMount(url))
    }

    func testIsCloudStorageMountRejectsSimilarNames() {
        let cases = [
            "/Users/someone/Library/CloudStorageBackup",
            "/Users/someone/CloudStorage",
            "/Users/someone/Documents/CloudStorage",
            "/Users/someone/Library/cloudstorage",
            "/CloudStorage",
            "/",
        ]
        for path in cases {
            XCTAssertFalse(DiskScanner.isCloudStorageMount(URL(fileURLWithPath: path)), path)
        }
    }

    // MARK: - FileNode

    func testFileNodeSkippedCloudContentsDefaultsToFalse() {
        let node = FileNode(url: URL(fileURLWithPath: "/x"), name: "x", isDirectory: true)
        XCTAssertFalse(node.skippedCloudContents)
    }

    // MARK: - Scan integration

    func testScanSkipsCloudStorageAndExcludesItsSize() async throws {
        // Arrange
        try makeFile("home/Documents/local.bin", bytes: 128 * 1024)
        try makeFile("home/Library/CloudStorage/GoogleDrive-a/remote.bin", bytes: 512 * 1024)
        let home = tempRoot.appendingPathComponent("home")

        // Act
        let root = await scan(home)

        // Assert
        let library = try XCTUnwrap(child(root, named: "Library"))
        let cloud = try XCTUnwrap(child(library, named: "CloudStorage"))
        XCTAssertTrue(cloud.skippedCloudContents)
        XCTAssertTrue(cloud.children.isEmpty, "CloudStorage 내부는 열거하지 않아야 함")
        XCTAssertLessThan(cloud.size, 512 * 1024, "건너뛴 폴더에 내부 파일 용량이 합산되면 안 됨")

        let documents = try XCTUnwrap(child(root, named: "Documents"))
        XCTAssertFalse(documents.skippedCloudContents)
        XCTAssertEqual(documents.children.map(\.name), ["local.bin"])
        XCTAssertGreaterThanOrEqual(documents.size, 128 * 1024)
    }

    func testScanSkipsCloudStorageWhenItIsTopLevelChild() async throws {
        // Arrange: 루트 바로 아래(병렬 스캔 경로)에 CloudStorage가 있는 경우
        try makeFile("Library/CloudStorage/GoogleDrive-a/remote.bin")
        let library = tempRoot.appendingPathComponent("Library")

        // Act
        let root = await scan(library)

        // Assert
        let cloud = try XCTUnwrap(child(root, named: "CloudStorage"))
        XCTAssertTrue(cloud.skippedCloudContents)
        XCTAssertTrue(cloud.children.isEmpty)
    }

    func testScanRootAtCloudStorageItselfIsScanned() async throws {
        // Arrange: 사용자가 CloudStorage를 직접 고른 경우
        try makeFile("Library/CloudStorage/GoogleDrive-a/remote.bin")
        let cloudRoot = tempRoot.appendingPathComponent("Library/CloudStorage")

        // Act
        let root = await scan(cloudRoot)

        // Assert
        XCTAssertFalse(root.skippedCloudContents)
        let drive = try XCTUnwrap(child(root, named: "GoogleDrive-a"))
        XCTAssertEqual(drive.children.map(\.name), ["remote.bin"])
    }

    func testScanRootInsideCloudStorageIsScanned() async throws {
        // Arrange
        try makeFile("Library/CloudStorage/GoogleDrive-a/sub/remote.bin")
        let driveRoot = tempRoot.appendingPathComponent("Library/CloudStorage/GoogleDrive-a")

        // Act
        let root = await scan(driveRoot)

        // Assert
        XCTAssertFalse(root.skippedCloudContents)
        let sub = try XCTUnwrap(child(root, named: "sub"))
        XCTAssertEqual(sub.children.map(\.name), ["remote.bin"])
    }

    func testScanOfOrdinaryTreeMarksNothingAsSkipped() async throws {
        // Arrange
        try makeFile("a/b/c/deep.bin")
        try makeFile("a/top.bin")
        try makeDir("empty")

        // Act
        let root = await scan(tempRoot)

        // Assert: 회귀 방지 — 일반 트리에서는 아무것도 건너뛰지 않는다.
        func assertNoneSkipped(_ node: FileNode) {
            XCTAssertFalse(node.skippedCloudContents, node.url.path)
            node.children.forEach(assertNoneSkipped)
        }
        assertNoneSkipped(root)
        let a = try XCTUnwrap(child(root, named: "a"))
        let b = try XCTUnwrap(child(a, named: "b"))
        let c = try XCTUnwrap(child(b, named: "c"))
        XCTAssertNotNil(child(c, named: "deep.bin"))
    }

    func testScanReportsFinalProgressExcludingCloudFiles() async throws {
        // Arrange
        try makeFile("home/local.bin")
        try makeFile("home/Library/CloudStorage/d/r1.bin")
        try makeFile("home/Library/CloudStorage/d/r2.bin")
        let home = tempRoot.appendingPathComponent("home")
        let lastFiles = LockedBox(0)

        // Act
        _ = await DiskScanner().scan(rootURL: home) { files, _ in lastFiles.set(files) }

        // Assert: 최종 진행률 보고에 클라우드 파일이 세어지면 안 된다.
        XCTAssertEqual(lastFiles.get(), 1)
    }
}

/// onProgress 콜백(백그라운드 호출)에서 값을 안전하게 받기 위한 상자.
private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    func set(_ v: T) { lock.lock(); value = v; lock.unlock() }
    func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
}
