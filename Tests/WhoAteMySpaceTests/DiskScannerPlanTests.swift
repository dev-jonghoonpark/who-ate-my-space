import XCTest
@testable import WhoAteMySpace

/// `DiskScanner.makePlan`: 스캔 루트별로 어떤 경로를 건너뛰고 어디서 볼륨이 바뀌는지.
final class DiskScannerPlanTests: XCTestCase {

    /// 일반적인 macOS 부팅 볼륨 구성.
    private let mounts: [(path: String, device: String)] = [
        ("/", "/dev/disk3s1s1"),                       // 시스템 볼륨의 스냅샷
        ("/dev", "devfs"),
        ("/System/Volumes/Preboot", "/dev/disk3s2"),
        ("/System/Volumes/Update", "/dev/disk3s4"),
        ("/System/Volumes/Data", "/dev/disk3s5"),
        ("/System/Volumes/Update/mnt1", "/dev/disk3s1"), // 시스템 볼륨 원본이 한 번 더 마운트됨
        ("/Volumes/USB", "/dev/disk4s1"),
    ]
    private let firmlinks = ["Users", "Applications", "usr/local", "System/Library/Caches"]

    private func plan(_ root: String) -> DiskScanner.ScanPlan {
        DiskScanner.makePlan(rootPath: root, mounts: mounts, firmlinks: firmlinks)
    }

    private func skipped(_ plan: DiskScanner.ScanPlan) -> Set<String> {
        Set(plan.rules.filter { $0.value == .skip }.keys)
    }

    // MARK: - firmlink

    func testRootScanSkipsDataVolumeSideOfEveryFirmlink() {
        let skips = skipped(plan("/"))

        for rel in firmlinks {
            XCTAssertTrue(skips.contains("/System/Volumes/Data/\(rel)"), rel)
        }
    }

    func testRootScanDoesNotSkipDataVolumeItself() {
        let plan = plan("/")

        XCTAssertNotEqual(plan.rules["/System/Volumes/Data"], .skip,
                          "firmlink가 아닌 Data 볼륨 전용 폴더는 스캔해야 함")
    }

    func testScanningDataVolumeDirectlySkipsNothing() {
        let plan = plan("/System/Volumes/Data")

        XCTAssertTrue(skipped(plan).isEmpty)
    }

    func testOnlyFirmlinksInsideScanRootAreSkipped() {
        let skips = skipped(plan("/System"))

        XCTAssertTrue(skips.contains("/System/Volumes/Data/System/Library/Caches"))
        XCTAssertFalse(skips.contains("/System/Volumes/Data/Users"),
                       "/Users는 스캔 범위 밖이므로 Data 볼륨 쪽을 건너뛰면 안 됨")
    }

    func testFirmlinkSourceSwitchesToDataVolume() {
        let plan = plan("/")

        guard case .volume(let dataVolume)? = plan.rules["/System/Volumes/Data"] else {
            return XCTFail("Data 볼륨 마운트 지점에 볼륨 규칙이 있어야 함")
        }
        XCTAssertEqual(plan.rules["/Users"], .volume(dataVolume))
        XCTAssertNotEqual(plan.rootVolume, dataVolume)
    }

    func testRootInsideFirmlinkBelongsToDataVolume() {
        let home = plan("/Users/someone")
        let dataRoot = plan("/System/Volumes/Data")

        XCTAssertTrue(home.rules.isEmpty)
        XCTAssertNotEqual(home.rootVolume, 0)
        XCTAssertNotEqual(dataRoot.rootVolume, 0)
    }

    // MARK: - 이중 마운트

    func testSecondMountOfSameVolumeIsSkipped() {
        let plan = plan("/")

        XCTAssertEqual(plan.rules["/System/Volumes/Update/mnt1"], .skip,
                       "스냅샷(disk3s1s1)과 원본(disk3s1)은 같은 볼륨")
    }

    func testSecondMountIsScannedWhenFirstIsOutOfScope() {
        let plan = plan("/System/Volumes/Update")

        XCTAssertNotEqual(plan.rules["/System/Volumes/Update/mnt1"], .skip)
        XCTAssertNotNil(plan.rules["/System/Volumes/Update/mnt1"])
    }

    func testDistinctVolumesGetDistinctIDs() {
        let plan = plan("/")

        let ids = ["/System/Volumes/Preboot", "/System/Volumes/Update", "/System/Volumes/Data", "/Volumes/USB"]
            .compactMap { path -> Int? in
                if case .volume(let id)? = plan.rules[path] { return id }
                return nil
            }
        XCTAssertEqual(ids.count, 4)
        XCTAssertEqual(Set(ids).count, 4)
        XCTAssertFalse(ids.contains(plan.rootVolume))
    }

    func testNonDeviceMountsAreNeverDeduplicated() {
        let autofs: [(path: String, device: String)] = [
            ("/", "/dev/disk3s1s1"), ("/a", "map auto_home"), ("/b", "map auto_home"),
        ]

        let plan = DiskScanner.makePlan(rootPath: "/", mounts: autofs, firmlinks: [])

        // 가상 경로 디렉토리 규칙은 마운트와 무관하므로 제외하고 본다.
        XCTAssertTrue(skipped(plan).subtracting(DiskScanner.virtualRootDirectories).isEmpty)
    }

    // MARK: - 경계 조건

    func testTrailingSlashOnRootIsIgnored() {
        XCTAssertEqual(skipped(plan("/System/")), skipped(plan("/System")))
    }

    func testSiblingWithSharedPrefixIsNotInScope() {
        // "/Users2"는 "/Users"로 시작하지만 그 하위가 아니다.
        let plan = DiskScanner.makePlan(rootPath: "/Users2", mounts: mounts, firmlinks: firmlinks)

        XCTAssertTrue(skipped(plan).isEmpty)
    }

    func testEmptyMountTableStillSkipsFirmlinkDuplicates() {
        let plan = DiskScanner.makePlan(rootPath: "/", mounts: [], firmlinks: ["Users"])

        XCTAssertEqual(plan.rules["/System/Volumes/Data/Users"], .skip)
        XCTAssertEqual(plan.rootVolume, 0)
    }
}
