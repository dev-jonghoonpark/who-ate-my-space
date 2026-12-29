import XCTest
@testable import WhoAteMySpace

final class FileCategoryTests: XCTestCase {

    private func category(_ name: String, directory: Bool = false) -> FileCategory {
        FileCategory.category(for: FileNode(
            url: URL(fileURLWithPath: "/nonexistent/\(name)"), name: name, isDirectory: directory
        ))
    }

    func testKnownExtensionsMapToTheirCategory() {
        XCTAssertEqual(category("photo.jpg"), .image)
        XCTAssertEqual(category("clip.mov"), .video)
        XCTAssertEqual(category("song.flac"), .audio)
        XCTAssertEqual(category("report.pdf"), .document)
        XCTAssertEqual(category("main.swift"), .code)
        XCTAssertEqual(category("backup.zip"), .archive)
        XCTAssertEqual(category("installer.pkg"), .app)
        XCTAssertEqual(category("vm.qcow2"), .disk)
    }

    func testExtensionMatchingIsCaseInsensitive() {
        XCTAssertEqual(category("PHOTO.PNG"), .image)
        XCTAssertEqual(category("Movie.Mp4"), .video)
    }

    func testOnlyLastExtensionCounts() {
        XCTAssertEqual(category("source.tar.gz"), .archive)
        XCTAssertEqual(category("photo.jpg.bak"), .other)
    }

    func testMissingOrUnknownExtensionIsOther() {
        XCTAssertEqual(category("Makefile"), .other)
        XCTAssertEqual(category("data.xyzzy"), .other)
        XCTAssertEqual(category(".hidden"), .other)
    }

    func testDiskImagesAreDiskEvenWhenAlsoListedAsApp() {
        XCTAssertEqual(category("Installer.dmg"), .disk)
        XCTAssertEqual(category("ubuntu.iso"), .disk)
        XCTAssertEqual(category("backup.sparsebundle"), .disk)
    }

    func testDirectoriesAreAlwaysFolders() {
        XCTAssertEqual(category("Photos.png", directory: true), .folder)
        XCTAssertEqual(category("MyApp.app", directory: true), .folder)
    }

    func testColorHelperMatchesCategoryColor() {
        let node = FileNode(url: URL(fileURLWithPath: "/nonexistent/a.mp3"), name: "a.mp3", isDirectory: false)

        XCTAssertEqual(FileCategory.color(for: node), FileCategory.audio.color)
    }

    func testEveryCategoryHasADistinctIDAndAName() {
        let all = FileCategory.allCases

        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        for category in all {
            XCTAssertFalse(category.displayName.isEmpty, category.rawValue)
        }
    }
}
