import XCTest
@testable import WhoAteMySpace

/// 루트의 경로 해석용 특수 디렉토리(`/.nofollow`, `/.resolve`, `/.vol`) 처리.
///
/// 최신 macOS에서 `/.nofollow`는 목록을 읽으면 `/` 전체가 나오므로, 그대로 스캔하면 디스크가
/// 두 번 집계된다. 또 디렉토리 나열로 얻은 이 항목의 URL은 `path`에 끝 `/`가 남아 경로 규칙과
/// 어긋난다. 실제 OS가 필요한 테스트는 `/.nofollow`가 없으면 `XCTSkip`으로 건너뛴다.
final class DiskScannerVirtualPathTests: XCTestCase {

    /// `DiskScannerPlanTests`와 같은 부팅 볼륨 구성(실제 마운트에 의존하지 않도록 고정).
    private let mounts: [(path: String, device: String)] = [
        ("/", "/dev/disk3s1s1"),
        ("/dev", "devfs"),
        ("/System/Volumes/Data", "/dev/disk3s5"),
        ("/Volumes/USB", "/dev/disk4s1"),
    ]
    private let firmlinks = ["Users", "Applications", "private"]

    private func plan(_ root: String) -> DiskScanner.ScanPlan {
        DiskScanner.makePlan(rootPath: root, mounts: mounts, firmlinks: firmlinks)
    }

    private func skipped(_ plan: DiskScanner.ScanPlan) -> Set<String> {
        Set(plan.rules.filter { $0.value == .skip }.keys)
    }

    private func dir(_ path: String) -> URL {
        URL(fileURLWithPath: path, isDirectory: true)
    }

    private func requireNofollow() throws {
        guard FileManager.default.fileExists(atPath: "/.nofollow/Users") else {
            throw XCTSkip("이 macOS에는 /.nofollow가 없음")
        }
    }

    /// 실제 루트 나열 결과에서 얻은 `/.nofollow` URL(끝 `/`가 남는 그 URL).
    private func listedNofollowEntry() throws -> URL {
        let entries = try FileManager.default.contentsOfDirectory(
            at: dir("/"), includingPropertiesForKeys: nil)
        guard let entry = entries.first(where: { $0.lastPathComponent == ".nofollow" }) else {
            throw XCTSkip("이 macOS에는 /.nofollow가 없음")
        }
        return entry
    }

    // MARK: - makePlan: 가상 디렉토리 규칙

    func testRootScanSkipsEveryVirtualRootDirectory() {
        // Act
        let skips = skipped(plan("/"))

        // Assert
        XCTAssertTrue(skips.isSuperset(of: ["/.nofollow", "/.resolve", "/.vol"]))
    }

    func testRootScanWithTrailingSlashSkipsVirtualRootDirectories() {
        // Arrange: makePlan은 끝 `/`가 붙은 루트도 받는다.
        let root = "/"

        // Act
        let skips = skipped(DiskScanner.makePlan(rootPath: root + "/", mounts: mounts, firmlinks: firmlinks))

        // Assert
        XCTAssertTrue(skips.isSuperset(of: DiskScanner.virtualRootDirectories))
    }

    func testNonRootScansHaveNoVirtualRootRules() {
        for root in ["/Users", "/System", "/System/Volumes/Data", "/Volumes/USB"] {
            // Act
            let rules = plan(root).rules

            // Assert
            for virtual in DiskScanner.virtualRootDirectories {
                XCTAssertNil(rules[virtual], "\(root): \(virtual)")
            }
        }
    }

    func testVirtualRulesDoNotDisturbFirmlinkRules() {
        // Act
        let plan = plan("/")

        // Assert: 가상 디렉토리 규칙이 추가돼도 firmlink 중복 방지는 그대로여야 한다.
        XCTAssertEqual(plan.rules["/System/Volumes/Data/Users"], .skip)
        XCTAssertEqual(plan.rules["/System/Volumes/Data/private"], .skip)
        XCTAssertNotEqual(plan.rules["/System/Volumes/Data"], .skip)
    }

    // MARK: - ruleKey

    func testRuleKeyPathStripsSingleTrailingSlash() {
        XCTAssertEqual(DiskScanner.ruleKey(path: "/.nofollow/"), "/.nofollow")
    }

    func testRuleKeyPathStripsRepeatedTrailingSlashes() {
        XCTAssertEqual(DiskScanner.ruleKey(path: "/Users///"), "/Users")
    }

    func testRuleKeyPathLeavesPathsWithoutTrailingSlashAlone() {
        for path in ["/Users", "/System/Volumes/Data", "/.nofollow", "/a/b.c"] {
            XCTAssertEqual(DiskScanner.ruleKey(path: path), path)
        }
    }

    func testRuleKeyPathKeepsFilesystemRoot() {
        XCTAssertEqual(DiskScanner.ruleKey(path: "/"), "/")
        XCTAssertEqual(DiskScanner.ruleKey(path: "//"), "/", "루트를 빈 문자열로 만들면 안 됨")
    }

    func testRuleKeyPathOfEmptyStringIsEmpty() {
        XCTAssertEqual(DiskScanner.ruleKey(path: ""), "")
    }

    func testRuleKeyOfListedNofollowEntryMatchesRuleKey() throws {
        // Arrange: Foundation이 끝 `/`를 남겨 돌려주는 실제 항목.
        let entry = try listedNofollowEntry()

        // Act
        let key = DiskScanner.ruleKey(entry)

        // Assert
        XCTAssertEqual(key, "/.nofollow")
    }

    // MARK: - volumeForDirectory

    func testVolumeForDirectoryReturnsNilForSkipRule() {
        XCTAssertNil(DiskScanner.volumeForDirectory(dir("/.nofollow"), parentVolume: 1, plan: plan("/")))
    }

    func testVolumeForDirectoryReturnsMountVolumeForVolumeRule() throws {
        // Arrange
        let plan = plan("/")
        guard case .volume(let usb) = try XCTUnwrap(plan.rules["/Volumes/USB"]) else {
            return XCTFail("/Volumes/USB에는 볼륨 전환 규칙이 있어야 함")
        }

        // Act & Assert
        XCTAssertEqual(DiskScanner.volumeForDirectory(dir("/Volumes/USB"), parentVolume: 1, plan: plan), usb)
    }

    func testVolumeForDirectoryInheritsParentVolumeWithoutRule() {
        XCTAssertEqual(DiskScanner.volumeForDirectory(dir("/Users/someone"), parentVolume: 7, plan: plan("/")), 7)
    }

    func testListedNofollowEntryIsSkippedByPlan() throws {
        // Arrange
        let entry = try listedNofollowEntry()

        // Act: 스캔이 규칙 조회에 `ruleKey`를 쓰지 않으면 여기서 건너뛰지 못한다.
        let volume = DiskScanner.volumeForDirectory(entry, parentVolume: 0, plan: plan("/"))

        // Assert
        XCTAssertNil(volume)
    }

    // MARK: - strippingNofollowPrefix

    func testStrippingNofollowPrefixMapsToRealPath() {
        let cases = [
            "/.nofollow": "/",
            "/.nofollow/": "/",
            "/.nofollow/Users": "/Users",
            "/.nofollow/private/tmp": "/private/tmp",
            "/.nofollow/Users/한글 폴더": "/Users/한글 폴더",
        ]
        for (input, expected) in cases {
            XCTAssertEqual(DiskScanner.strippingNofollowPrefix(input), expected, input)
        }
    }

    func testStrippingNofollowPrefixStripsOnlyOnce() {
        // `/.nofollow/.nofollow`는 실제 하위 항목(루트의 `.nofollow`)을 가리키므로 한 겹만 뗀다.
        XCTAssertEqual(DiskScanner.strippingNofollowPrefix("/.nofollow/.nofollow"), "/.nofollow")
    }

    func testStrippingNofollowPrefixLeavesOtherPathsAlone() {
        let paths = [
            "/", "", "/Users", "/.nofollowX", "/.nofollowX/a", "/Users/.nofollow",
            "/Volumes/USB/.nofollow/a", ".nofollow/a", "/.resolve/1/a", "/.vol/1/2",
        ]
        for path in paths {
            XCTAssertEqual(DiskScanner.strippingNofollowPrefix(path), path, path)
        }
    }

    // MARK: - resolvedURL

    func testResolvedURLOfNofollowRootIsFilesystemRoot() throws {
        try requireNofollow()

        // Act & Assert: realpath는 접두사를 남기므로 떼어냈는지 실제 OS에서 확인.
        XCTAssertEqual(DiskScanner.resolvedURL(dir("/.nofollow")).path, "/")
        XCTAssertEqual(DiskScanner.resolvedURL(dir("/.nofollow/Users")).path, "/Users")
    }

    func testResolvedURLFollowsSymlinksUnderNofollow() throws {
        try requireNofollow()

        // `/.nofollow/tmp` → realpath `/.nofollow/private/tmp` → `/private/tmp`
        XCTAssertEqual(DiskScanner.resolvedURL(dir("/.nofollow/tmp")).path, "/private/tmp")
    }

    func testResolvedURLStripsPrefixEvenWhenRealpathFails() {
        // Arrange: 없는 경로라 realpath가 실패하는 경우(오류 처리 경로).
        let missing = "/.nofollow/does-not-exist-\(UUID().uuidString)"

        // Act
        let resolved = DiskScanner.resolvedURL(URL(fileURLWithPath: missing))

        // Assert
        XCTAssertEqual(resolved.path, String(missing.dropFirst("/.nofollow".count)))
    }

    func testResolvedURLLeavesOrdinaryPathsAlone() {
        XCTAssertEqual(DiskScanner.resolvedURL(dir("/Users")).path, "/Users")
    }

    func testPlanForNofollowRootMatchesRealRootPlan() throws {
        try requireNofollow()

        // Arrange: 이전에는 `/.nofollow` 루트 플랜에 firmlink 규칙이 하나도 맞지 않았다.
        let root = DiskScanner.resolvedURL(dir("/.nofollow")).path

        // Act
        let nofollowPlan = plan(root)

        // Assert
        XCTAssertEqual(nofollowPlan.rules, plan("/").rules)
    }

    // MARK: - 통합: 실제 스캔

    func testScanThroughNofollowEqualsScanOfRealPath() async throws {
        try requireNofollow()

        // Arrange: 임시 폴더에 작은 트리를 만든다(무작위 바이트로 압축·sparse 방지).
        let created = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskScannerVirtualPathTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: created.appendingPathComponent("sub"), withIntermediateDirectories: true)
        // 만든 뒤에 실제 경로로 바꿔야 realpath가 성공한다(/var → /private/var).
        let real = DiskScanner.resolvedURL(created)
        defer { try? FileManager.default.removeItem(at: real) }
        for (name, bytes) in [("a.bin", 50_000), ("sub/b.bin", 120_000)] {
            try Data((0..<bytes).map { _ in UInt8.random(in: 0...255) })
                .write(to: real.appendingPathComponent(name))
        }
        let viaNofollow = URL(fileURLWithPath: "/.nofollow" + real.path)

        // Act
        let direct = await DiskScanner().scan(rootURL: real) { _, _ in }
        let mirrored = await DiskScanner().scan(rootURL: viaNofollow) { _, _ in }

        // Assert: 같은 실제 경로·같은 트리·같은 용량이어야 한다.
        XCTAssertEqual(mirrored.url.path, real.path)
        XCTAssertEqual(mirrored.size, direct.size)
        XCTAssertEqual(mirrored.children.map(\.name), direct.children.map(\.name))
        XCTAssertFalse(mirrored.url.path.hasPrefix("/.nofollow"))
    }
}
