import XCTest
@testable import WhoAteMySpace

/// 실제 임시 폴더를 스캔하면서 뷰 모델의 상태 전이를 검증한다.
@MainActor
final class ScanViewModelTests: XCTestCase {

    private var directory: URL!

    override func setUp() async throws {
        let created = FileManager.default.temporaryDirectory
            .appendingPathComponent("WhoAteMySpaceVMTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: created, withIntermediateDirectories: true)
        directory = DiskScanner.resolvedURL(created)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: directory)
    }

    @discardableResult
    private func makeFolder(_ name: String, files: [String: Int]) throws -> URL {
        let folder = directory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (file, bytes) in files {
            try Data(repeating: 7, count: bytes).write(to: folder.appendingPathComponent(file))
        }
        return folder
    }

    /// 조건이 참이 될 때까지 메인 액터를 양보하며 기다린다.
    private func waitUntil(
        timeout: TimeInterval = 10, _ condition: () -> Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("조건이 시간 안에 충족되지 않음", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private func loadedModel(scanning url: URL) async -> ScanViewModel {
        let model = ScanViewModel()
        model.scan(url: url)
        await waitUntil { model.state == .loaded }
        return model
    }

    // MARK: - 스캔 수명 주기

    func testInitialState() {
        let model = ScanViewModel()

        XCTAssertEqual(model.state, .idle)
        XCTAssertNil(model.scanRoot)
        XCTAssertNil(model.currentRoot)
        XCTAssertFalse(model.canZoomOut)
    }

    func testScanMovesFromScanningToLoaded() async throws {
        try makeFolder("a", files: ["one.bin": 5000, "two.bin": 3000])
        let model = ScanViewModel()

        model.scan(url: directory)
        XCTAssertEqual(model.state, .scanning)
        await waitUntil { model.state == .loaded }

        let root = try XCTUnwrap(model.scanRoot)
        XCTAssertEqual(root.url.path, directory.path)
        XCTAssertTrue(model.currentRoot === root)
        XCTAssertEqual(root.children.map(\.name), ["a"])
        XCTAssertNil(model.errorMessage)
    }

    func testProgressReachesFinalFileCount() async throws {
        try makeFolder("a", files: ["one.bin": 5000, "two.bin": 3000, "three.bin": 100])

        let model = await loadedModel(scanning: directory)

        await waitUntil { model.progressFiles == 3 }
    }

    func testCancelReturnsToIdleAndStaysThere() async throws {
        try makeFolder("a", files: ["one.bin": 5000])
        let model = ScanViewModel()

        model.scan(url: directory)
        model.cancelScan()
        try await Task.sleep(nanoseconds: 300_000_000) // 취소된 스캔이 끝날 시간을 준다.

        XCTAssertEqual(model.state, .idle)
        XCTAssertNil(model.scanRoot, "취소된 스캔의 결과가 뒤늦게 들어오면 안 됨")
    }

    func testStartingNewScanDiscardsPreviousOne() async throws {
        let first = try makeFolder("first", files: ["a.bin": 5000])
        let second = try makeFolder("second", files: ["b.bin": 5000])
        let model = ScanViewModel()

        model.scan(url: first)
        model.scan(url: second)
        await waitUntil { model.state == .loaded }
        try await Task.sleep(nanoseconds: 300_000_000) // 첫 스캔이 뒤늦게 끝나도 상태가 유지돼야 한다.

        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.scanRoot?.url.path, second.path)
        XCTAssertEqual(model.progressFiles, 1)
    }

    func testCancelThenScanAgainIsNotResetByOldScan() async throws {
        let first = try makeFolder("first", files: ["a.bin": 5000])
        let second = try makeFolder("second", files: ["b.bin": 5000, "c.bin": 5000])
        let model = ScanViewModel()

        model.scan(url: first)
        model.cancelScan()
        model.scan(url: second)
        XCTAssertEqual(model.state, .scanning)
        await waitUntil { model.state == .loaded }
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.scanRoot?.url.path, second.path)
    }

    func testRescanScansSameRootAgain() async throws {
        try makeFolder("a", files: ["one.bin": 5000])
        let model = await loadedModel(scanning: directory)
        let firstRoot = model.scanRoot
        try makeFolder("b", files: ["new.bin": 5000])

        model.rescan()
        await waitUntil { model.state == .loaded }

        XCTAssertFalse(model.scanRoot === firstRoot)
        XCTAssertEqual(Set(model.scanRoot?.children.map(\.name) ?? []), ["a", "b"])
    }

    func testRescanWithoutPreviousScanDoesNothing() {
        let model = ScanViewModel()

        model.rescan()

        XCTAssertEqual(model.state, .idle)
    }

    // MARK: - 탐색

    func testZoomIntoFolderAndBackOut() async throws {
        try makeFolder("a", files: ["one.bin": 5000])
        let model = await loadedModel(scanning: directory)
        let folder = try XCTUnwrap(model.scanRoot?.children.first)

        model.zoom(into: folder)

        XCTAssertTrue(model.currentRoot === folder)
        XCTAssertTrue(model.canZoomOut)

        model.zoomOut()

        XCTAssertTrue(model.currentRoot === model.scanRoot)
        XCTAssertFalse(model.canZoomOut)
    }

    func testZoomIgnoresFilesAndEmptyFolders() async throws {
        try makeFolder("a", files: ["one.bin": 5000])
        try makeFolder("empty", files: [:])
        let model = await loadedModel(scanning: directory)
        let root = try XCTUnwrap(model.scanRoot)
        let file = try XCTUnwrap(root.children.first { $0.name == "a" }?.children.first)
        let empty = try XCTUnwrap(root.children.first { $0.name == "empty" })

        model.zoom(into: file)
        model.zoom(into: empty)

        XCTAssertTrue(model.currentRoot === root)
    }

    func testZoomOutAtRootStaysAtRoot() async throws {
        try makeFolder("a", files: ["one.bin": 5000])
        let model = await loadedModel(scanning: directory)

        model.zoomOut()

        XCTAssertTrue(model.currentRoot === model.scanRoot)
    }

    func testNavigateJumpsToAnyAncestor() async throws {
        try makeFolder("a/b", files: ["deep.bin": 5000])
        let model = await loadedModel(scanning: directory)
        let a = try XCTUnwrap(model.scanRoot?.children.first)
        let b = try XCTUnwrap(a.children.first)
        model.zoom(into: b)

        model.navigate(to: a)

        XCTAssertTrue(model.currentRoot === a)
    }

    // MARK: - 삭제

    func testTrashingScanRootIsRefusedWithoutTouchingDisk() async throws {
        try makeFolder("a", files: ["one.bin": 5000])
        let model = await loadedModel(scanning: directory)
        let root = try XCTUnwrap(model.scanRoot)

        model.trash(root)

        XCTAssertNotNil(model.errorMessage)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertTrue(model.scanRoot === root)
    }

    // MARK: - 내보내기

    func testCopyAIPromptWithoutScanDoesNothing() {
        let model = ScanViewModel()

        model.copyAIPrompt()

        XCTAssertNil(model.infoMessage)
    }
}
