import Foundation

/// 스캔 결과를 외부(파일, 클립보드, AI 도구)로 내보내기 위한 요약 리포트.
///
/// 전체 트리는 수백만 노드라 그대로 내보내면 쓸 수 없다. 용량이 큰 항목만 남기고
/// 나머지는 폴더별 "작은 항목 N개"로 합쳐, AI에게 통째로 붙여 넣을 수 있는 크기로 줄인다.
struct AnalysisReport: Encodable {

    struct Item: Encodable {
        let name: String
        let path: String
        /// "folder" 또는 "file".
        let type: String
        let bytes: Int64
        let size: String
        /// 파일의 최종 수정 시각(ISO 8601). 폴더는 생략한다: 폴더의 수정 시각은 직속 항목이
        /// 추가·삭제될 때만 바뀌어서, 안쪽 파일을 계속 쓰고 있어도 오래된 것처럼 보인다.
        let modified: String?
        /// 접근 권한 문제로 일부를 스캔하지 못한 폴더.
        let incomplete: Bool?
        /// 임계값보다 작아 따로 나열하지 않은 직속 자식 수와 그 합계.
        let smallerItemCount: Int?
        let smallerItemBytes: Int64?
        let children: [Item]?
    }

    struct Volume: Encodable {
        let capacityBytes: Int64?
        let freeBytes: Int64?
    }

    let app = "Who Ate My Space"
    let formatVersion = 1
    let generatedAt: String
    let root: String
    let totalBytes: Int64
    let totalSize: String
    let volume: Volume?
    /// 이 값보다 작은 항목은 `smallerItem*`으로 합쳐졌다.
    let thresholdBytes: Int64
    let note = "Sizes are allocated size on disk. Items below thresholdBytes are aggregated per folder."
    let tree: Item

    // MARK: - 생성

    /// 리포트에 담을 최대 항목 수. 넘으면 임계값을 올려 다시 줄인다.
    static let defaultMaxItems = 1500

    static func make(
        root: FileNode,
        volumeCapacity: Int64? = nil,
        volumeFree: Int64? = nil,
        maxItems: Int = defaultMaxItems,
        now: Date = Date()
    ) -> AnalysisReport {
        // 루트의 0.05%에서 시작해, 항목 수가 한도 안에 들어올 때까지 임계값을 두 배씩 올린다.
        let maxItems = max(1, maxItems)
        var threshold = max(root.size / 2000, 1_000_000)
        while countItems(root, threshold: threshold, limit: maxItems) > maxItems {
            threshold *= 2
        }

        let dates = ISO8601DateFormatter()
        return AnalysisReport(
            generatedAt: dates.string(from: now),
            root: root.url.path,
            totalBytes: root.size,
            totalSize: ByteFormat.string(root.size),
            volume: (volumeCapacity != nil || volumeFree != nil)
                ? Volume(capacityBytes: volumeCapacity, freeBytes: volumeFree) : nil,
            thresholdBytes: threshold,
            tree: makeItem(root, threshold: threshold, dates: dates)
        )
    }

    /// 임계값 이상인 항목 수(루트 포함). `limit`을 넘으면 더 세지 않고 돌아온다.
    private static func countItems(_ node: FileNode, threshold: Int64, limit: Int) -> Int {
        var count = 1
        for child in node.children where child.size >= threshold {
            count += countItems(child, threshold: threshold, limit: limit)
            if count > limit { break }
        }
        return count
    }

    private static func makeItem(_ node: FileNode, threshold: Int64, dates: ISO8601DateFormatter) -> Item {
        var listed: [Item] = []
        var smallerCount = 0
        var smallerBytes: Int64 = 0
        for child in node.children {
            if child.size >= threshold {
                listed.append(makeItem(child, threshold: threshold, dates: dates))
            } else {
                smallerCount += 1
                smallerBytes += child.size
            }
        }
        let modified = node.isDirectory ? nil
            : (try? node.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return Item(
            name: node.name,
            path: node.url.path,
            type: node.isDirectory ? "folder" : "file",
            bytes: node.size,
            size: ByteFormat.string(node.size),
            modified: modified.map(dates.string(from:)),
            incomplete: node.hadAccessError ? true : nil,
            smallerItemCount: smallerCount > 0 ? smallerCount : nil,
            smallerItemBytes: smallerCount > 0 ? smallerBytes : nil,
            children: listed.isEmpty ? nil : listed
        )
    }

    // MARK: - 출력 형식

    /// 프로그램에서 다루기 좋은 JSON.
    func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// 사람과 AI가 읽기 좋은 Markdown. 트리는 들여쓰기로 표현하고 폴더 이름은 `/`로 끝난다.
    func markdown() -> String {
        var lines: [String] = []
        lines.append("# Disk usage report")
        lines.append("")
        lines.append("- Scanned folder: `\(root)`")
        lines.append("- Total: \(totalSize) (\(totalBytes) bytes, allocated size on disk)")
        if let capacity = volume?.capacityBytes {
            lines.append("- Volume capacity: \(ByteFormat.string(capacity))")
        }
        if let free = volume?.freeBytes {
            lines.append("- Volume free space: \(ByteFormat.string(free))")
        }
        lines.append("- Generated: \(generatedAt) by \(app)")
        lines.append("- Items smaller than \(ByteFormat.string(thresholdBytes)) are grouped per folder as \"(N smaller items)\".")
        lines.append("- Columns: size, last modified (files only), name. Indentation shows nesting; folders end with `/`.")
        lines.append("")
        lines.append("```")
        appendLines(for: tree, depth: 0, isRoot: true, into: &lines)
        lines.append("```")
        return lines.joined(separator: "\n") + "\n"
    }

    private func appendLines(for item: Item, depth: Int, isRoot: Bool, into lines: inout [String]) {
        let indent = String(repeating: "  ", count: depth)
        let isFolder = item.type == "folder"
        var name = Self.sanitized(isRoot ? item.path : item.name)
        if isFolder, !name.hasSuffix("/") { name += "/" }
        if item.incomplete == true { name += "  [partially scanned: permission denied]" }
        lines.append("\(Self.pad(item.size))  \(item.modified?.prefix(10) ?? "          ")  \(indent)\(name)")

        for child in item.children ?? [] {
            appendLines(for: child, depth: depth + 1, isRoot: false, into: &lines)
        }
        if let count = item.smallerItemCount, let bytes = item.smallerItemBytes, item.children != nil {
            lines.append("\(Self.pad(ByteFormat.string(bytes)))              \(indent)  (\(count) smaller items)")
        }
    }

    /// 코드 블록 안에 넣을 이름. 파일 이름에는 줄바꿈이나 백틱이 들어갈 수 있는데, 그대로 쓰면
    /// 코드 블록이 닫히거나 이름의 일부가 별도 줄(AI에게는 지시문)처럼 읽힐 수 있다.
    private static func sanitized(_ name: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in name.unicodeScalars {
            if scalar == "`" {
                result.append("'")
            } else if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) {
                result.append(" ")
            } else {
                result.append(scalar)
            }
        }
        return String(result)
    }

    private static func pad(_ size: String) -> String {
        String(repeating: " ", count: max(0, 10 - size.count)) + size
    }

    /// AI 채팅에 그대로 붙여 넣을 수 있는 질문 + 리포트.
    func aiPrompt() -> String {
        let question = String(localized: "export.aiPrompt")
        return question + "\n\n" + markdown()
    }
}
