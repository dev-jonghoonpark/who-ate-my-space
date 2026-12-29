import XCTest
@testable import WhoAteMySpace

/// `TreemapLayoutTests`가 다루지 않는 경계 조건.
final class TreemapLayoutEdgeTests: XCTestCase {

    private let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)

    private func root(childSizes: [Int64]) -> FileNode {
        let root = FileNode(url: URL(fileURLWithPath: "/r"), name: "r", isDirectory: true)
        for (index, size) in childSizes.enumerated() {
            let child = FileNode(url: URL(fileURLWithPath: "/r/f\(index)"), name: "f\(index)",
                                 isDirectory: false, size: size)
            child.parent = root
            root.children.append(child)
            root.size += size
        }
        root.finalizeSorting()
        return root
    }

    func testEmptyBoundsProduceNothing() {
        let node = root(childSizes: [10, 5])

        XCTAssertTrue(TreemapLayout.layout(root: node, in: .zero).isEmpty)
        XCTAssertTrue(TreemapLayout.layout(root: node, in: CGRect(x: 0, y: 0, width: 100, height: 0)).isEmpty)
    }

    func testRootIsAlwaysFirstAtDepthZeroWithFullBounds() {
        let rects = TreemapLayout.layout(root: root(childSizes: [10, 5]), in: bounds)

        XCTAssertEqual(rects.first?.depth, 0)
        XCTAssertEqual(rects.first?.rect, bounds)
    }

    func testSingleFileRootProducesOneRect() {
        let file = FileNode(url: URL(fileURLWithPath: "/f"), name: "f", isDirectory: false, size: 10)

        let rects = TreemapLayout.layout(root: file, in: bounds)

        XCTAssertEqual(rects.count, 1)
    }

    func testEmptyDirectoryProducesOnlyItself() {
        let rects = TreemapLayout.layout(root: root(childSizes: []), in: bounds)

        XCTAssertEqual(rects.count, 1)
    }

    func testZeroSizedChildrenAreNotDrawn() {
        let node = root(childSizes: [100, 0, 0])

        let rects = TreemapLayout.layout(root: node, in: bounds)

        XCTAssertEqual(rects.filter { $0.depth == 1 }.count, 1)
    }

    func testAllZeroSizedChildrenProduceOnlyRoot() {
        let rects = TreemapLayout.layout(root: root(childSizes: [0, 0]), in: bounds)

        XCTAssertEqual(rects.count, 1)
    }

    func testMaxDepthZeroStopsAtRoot() {
        var config = TreemapLayout.Config()
        config.maxDepth = 0

        let rects = TreemapLayout.layout(root: root(childSizes: [10, 5]), in: bounds, config: config)

        XCTAssertEqual(rects.count, 1)
    }

    func testChildrenThinnerThanMinSideAreDropped() {
        // 1,000,000 : 1 비율이면 작은 쪽은 1픽셀도 안 된다.
        let node = root(childSizes: [1_000_000, 1])

        let rects = TreemapLayout.layout(root: node, in: bounds)

        let drawn = rects.filter { $0.depth == 1 }
        XCTAssertEqual(drawn.map(\.node.name), ["f0"])
    }

    func testTooSmallContainerDoesNotDescend() {
        let tiny = CGRect(x: 0, y: 0, width: 6, height: 6) // 패딩 2씩 빼면 minSide(4) 이하

        let rects = TreemapLayout.layout(root: root(childSizes: [10, 5]), in: tiny)

        XCTAssertEqual(rects.count, 1)
    }

    func testManyEqualChildrenAllFitWithoutOverlap() {
        var config = TreemapLayout.Config()
        config.padding = 0
        config.headerHeight = 0
        config.minSide = 0
        let node = root(childSizes: Array(repeating: 10, count: 200))

        let rects = TreemapLayout.layout(root: node, in: bounds, config: config).filter { $0.depth == 1 }

        XCTAssertEqual(rects.count, 200)
        let area = rects.reduce(0.0) { $0 + Double($1.rect.width * $1.rect.height) }
        XCTAssertEqual(area, Double(bounds.width * bounds.height), accuracy: 1)
        for rect in rects.map(\.rect) {
            XCTAssertTrue(bounds.insetBy(dx: -0.5, dy: -0.5).contains(rect))
        }
    }
}
