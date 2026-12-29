import XCTest
@testable import WhoAteMySpace

final class FileNodeTests: XCTestCase {

    private func node(_ name: String, directory: Bool = false, size: Int64 = 0) -> FileNode {
        FileNode(url: URL(fileURLWithPath: "/nonexistent/\(name)"), name: name, isDirectory: directory, size: size)
    }

    private func attach(_ children: [FileNode], to parent: FileNode) {
        parent.children = children
        for child in children { child.parent = parent }
    }

    func testAncestryRunsFromRootToSelf() {
        let root = node("root", directory: true)
        let middle = node("middle", directory: true)
        let leaf = node("leaf")
        attach([middle], to: root)
        attach([leaf], to: middle)

        let chain = leaf.ancestry

        XCTAssertEqual(chain.map(\.name), ["root", "middle", "leaf"])
    }

    func testAncestryOfRootIsItself() {
        let root = node("root", directory: true)

        XCTAssertEqual(root.ancestry.count, 1)
        XCTAssertTrue(root.ancestry[0] === root)
    }

    func testFinalizeSortingOrdersEveryLevelBySizeDescending() {
        let root = node("root", directory: true)
        let dir = node("dir", directory: true, size: 50)
        attach([node("small", size: 1), node("big", size: 9), node("mid", size: 5)], to: dir)
        attach([node("a", size: 10), dir, node("b", size: 100)], to: root)

        root.finalizeSorting()

        XCTAssertEqual(root.children.map(\.name), ["b", "dir", "a"])
        XCTAssertEqual(dir.children.map(\.name), ["big", "mid", "small"])
    }

    func testPropagateSizeDeltaShrinksSelfAndAllAncestors() {
        let root = node("root", directory: true, size: 100)
        let dir = node("dir", directory: true, size: 60)
        attach([dir], to: root)

        dir.propagateSizeDelta(25)

        XCTAssertEqual(dir.size, 35)
        XCTAssertEqual(root.size, 75)
    }

    func testPropagateSizeDeltaNeverGoesNegative() {
        let root = node("root", directory: true, size: 10)

        root.propagateSizeDelta(500)

        XCTAssertEqual(root.size, 0)
    }

    func testRemoveChildRemovesOnlyThatNode() {
        let root = node("root", directory: true)
        let keep = node("same-name")
        let remove = node("same-name")
        attach([keep, remove], to: root)

        root.removeChild(remove)

        XCTAssertEqual(root.children.count, 1)
        XCTAssertTrue(root.children[0] === keep, "이름이 같아도 다른 객체는 남아야 함")
    }

    func testRemoveChildIgnoresUnknownNode() {
        let root = node("root", directory: true)
        attach([node("a")], to: root)

        root.removeChild(node("stranger"))

        XCTAssertEqual(root.children.count, 1)
    }

    func testIDIsStableAndUniquePerNode() {
        let first = node("x")
        let second = node("x")

        XCTAssertEqual(first.id, first.id)
        XCTAssertNotEqual(first.id, second.id)
    }
}
