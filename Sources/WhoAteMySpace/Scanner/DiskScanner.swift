import Foundation

/// 디렉토리 트리를 병렬로 재귀 스캔해 `FileNode` 트리를 만든다.
///
/// - 최상위 하위 디렉토리들을 `TaskGroup`으로 분산 스캔(병렬), 각 서브트리는 동기 재귀로 처리.
/// - 용량은 "디스크 할당 용량"(allocated size on disk)을 사용해 `du`와 유사하게 집계.
/// - 심볼릭 링크는 따라가지 않는다(루프/중복 집계 방지).
/// - 클라우드 플레이스홀더(dataless, 예: Google Drive/iCloud 미다운로드 폴더)는 열거하지 않는다.
///   열거 시 File Provider가 다운로드를 시도하며 `getattrlistbulk`에서 무기한 블록될 수 있고,
///   어차피 로컬 디스크를 차지하지 않는다.
/// - 같은 이유로 `~/Library/CloudStorage`(File Provider 마운트 지점)는 하위 탐색 중 만나면 건너뛴다.
///   사용자가 그 안을 직접 루트로 고른 경우엔 스캔한다.
/// - 취소는 호출한 `Task`의 취소 상태(`Task.isCancelled`)를 따른다.
struct DiskScanner {

    /// 진행률 집계용 스레드 안전 카운터.
    final class Stats: @unchecked Sendable {
        private let lock = NSLock()
        private var files = 0
        private var bytes: Int64 = 0

        func add(files f: Int, bytes b: Int64) {
            lock.lock()
            files += f
            bytes += b
            lock.unlock()
        }

        var snapshot: (files: Int, bytes: Int64) {
            lock.lock(); defer { lock.unlock() }
            return (files, bytes)
        }
    }

    private static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey,
        .isSymbolicLinkKey,
        .totalFileAllocatedSizeKey,
        .fileAllocatedSizeKey,
        .nameKey,
    ]

    /// 루트 URL을 스캔한다. `onProgress`는 약 0.1초마다 백그라운드에서 호출되므로
    /// 호출 측에서 메인 스레드로 전환해야 한다. 취소되면 부분 트리를 반환한다.
    func scan(
        rootURL: URL,
        onProgress: @escaping @Sendable (_ files: Int, _ bytes: Int64) -> Void
    ) async -> FileNode {
        let stats = Stats()

        // 주기적 진행률 보고 루프.
        let progressTask = Task {
            while !Task.isCancelled {
                let s = stats.snapshot
                onProgress(s.files, s.bytes)
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        defer {
            progressTask.cancel()
            let s = stats.snapshot
            onProgress(s.files, s.bytes) // 최종값 1회 보고
        }

        let rv = try? rootURL.resourceValues(forKeys: Self.resourceKeys)
        let isDir = (rv?.isDirectory ?? true) && !(rv?.isSymbolicLink ?? false)
        let root = FileNode(
            url: rootURL,
            name: rootURL.lastPathComponent.isEmpty ? rootURL.path : rootURL.lastPathComponent,
            isDirectory: isDir
        )

        guard isDir else {
            let size = Self.allocatedSize(rv)
            root.size = size
            stats.add(files: 1, bytes: size)
            return root
        }

        root.size = Self.allocatedSize(rv) // 디렉토리 자체 블록

        // 목록을 읽기 전에 검사해야 한다(읽는 순간 블록될 수 있음).
        if Self.isDataless(rootURL) {
            root.skippedCloudContents = true
            return root
        }

        let entries = (try? FileManager.default.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: Array(Self.resourceKeys),
            options: []
        )) ?? []
        if entries.isEmpty, (try? FileManager.default.contentsOfDirectory(atPath: rootURL.path)) == nil {
            root.hadAccessError = true
        }

        // 최상위 항목: 디렉토리는 병렬, 파일은 인라인 처리.
        await withTaskGroup(of: FileNode?.self) { group in
            for entry in entries {
                let erv = try? entry.resourceValues(forKeys: Self.resourceKeys)
                let entryIsLink = erv?.isSymbolicLink ?? false
                let entryIsDir = (erv?.isDirectory ?? false) && !entryIsLink

                if entryIsDir {
                    let ownSize = Self.allocatedSize(erv)
                    group.addTask { Self.walk(entry, ownSize: ownSize, stats: stats) }
                } else {
                    let size = Self.allocatedSize(erv)
                    stats.add(files: 1, bytes: size)
                    let child = FileNode(url: entry, name: entry.lastPathComponent, isDirectory: false, size: size)
                    child.parent = root
                    root.children.append(child)
                    root.size += size
                }
            }
            for await child in group {
                guard let child else { continue }
                child.parent = root
                root.children.append(child)
                root.size += child.size
            }
        }

        root.finalizeSorting()
        return root
    }

    /// 디렉토리 한 그루를 동기 재귀로 스캔. 호출 측 Task의 취소를 존중한다.
    private static func walk(_ url: URL, ownSize: Int64, stats: Stats) -> FileNode {
        let node = FileNode(url: url, name: url.lastPathComponent, isDirectory: true)
        node.size = ownSize

        if Task.isCancelled { return node }
        // 클라우드 콘텐츠는 열지 않는다(File Provider 응답 대기로 무기한 블록 방지).
        if isDataless(url) || isCloudStorageMount(url) {
            node.skippedCloudContents = true
            return node
        }

        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: Array(resourceKeys),
            options: []
        ) else {
            node.hadAccessError = true
            return node
        }

        for entry in entries {
            if Task.isCancelled { break }
            let erv = try? entry.resourceValues(forKeys: resourceKeys)
            let isLink = erv?.isSymbolicLink ?? false
            let isDir = (erv?.isDirectory ?? false) && !isLink

            let child: FileNode
            if isDir {
                child = walk(entry, ownSize: allocatedSize(erv), stats: stats)
            } else {
                let size = allocatedSize(erv)
                stats.add(files: 1, bytes: size)
                child = FileNode(url: entry, name: entry.lastPathComponent, isDirectory: false, size: size)
            }
            child.parent = node
            node.children.append(child)
            node.size += child.size
        }
        return node
    }

    /// `SF_DATALESS` 플래그(내용이 로컬에 없는 File Provider 플레이스홀더)를 검사한다.
    /// lstat은 플레이스홀더를 물질화(materialize)하지 않으므로 안전하게 검사할 수 있다.
    static func isDataless(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        return st.st_flags & UInt32(SF_DATALESS) != 0
    }

    /// `<home>/Library/CloudStorage` 디렉토리 자체인지. 경로 접미사로 비교해
    /// 다른 사용자 홈이나 `/System/Volumes/Data/...` 경유 경로도 잡는다.
    static func isCloudStorageMount(_ url: URL) -> Bool {
        let components = url.standardizedFileURL.pathComponents
        return components.count >= 2 && components.suffix(2) == ["Library", "CloudStorage"]
    }

    private static func allocatedSize(_ rv: URLResourceValues?) -> Int64 {
        guard let rv else { return 0 }
        if let total = rv.totalFileAllocatedSize { return Int64(total) }
        if let file = rv.fileAllocatedSize { return Int64(file) }
        return 0
    }
}
