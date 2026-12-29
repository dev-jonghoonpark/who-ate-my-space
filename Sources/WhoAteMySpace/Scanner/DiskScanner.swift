import Foundation

/// 디렉토리 트리를 병렬로 재귀 스캔해 `FileNode` 트리를 만든다.
///
/// - 최상위 하위 디렉토리들을 `TaskGroup`으로 분산 스캔(병렬), 각 서브트리는 동기 재귀로 처리.
/// - 용량은 "디스크 할당 용량"(allocated size on disk)을 사용해 `du`와 유사하게 집계.
/// - 심볼릭 링크는 따라가지 않는다(루프/중복 집계 방지).
/// - 같은 저장 공간이 여러 경로로 보이는 경우는 한 번만 집계한다(`ScanPlan` 참고):
///   firmlink(`/Users` ↔ `/System/Volumes/Data/Users`), 같은 볼륨의 이중 마운트,
///   그래프트된 디스크 이미지(Cryptex), APFS 클론 파일, 하드링크.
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
        .mayShareFileContentKey,
        .fileContentIdentifierKey,
        .linkCountKey,
    ]

    // MARK: - 중복 집계 방지 계획

    /// 특정 디렉토리 경로에 도달했을 때의 처리.
    enum PathRule: Sendable, Equatable {
        /// 다른 경로로 이미 집계되는 내용이므로 건너뛴다.
        case skip
        /// 여기서부터 다른 볼륨이다(클론 식별자는 볼륨 단위로만 유일하다).
        case volume(Int)
    }

    /// 스캔 루트 기준으로 미리 계산해 두는 경로 규칙.
    struct ScanPlan: Sendable {
        var rules: [String: PathRule] = [:]
        var rootVolume = 0
    }

    /// 클론·하드링크(같은 데이터 블록을 가리키는 파일)를 한 번만 집계하기 위한 레지스트리.
    final class CloneRegistry: @unchecked Sendable {
        private struct Key: Hashable { let volume: Int; let contentID: Int64 }
        private let lock = NSLock()
        private var seen = Set<Key>()

        /// 이 볼륨에서 해당 콘텐츠를 처음 보면 true.
        func isFirst(volume: Int, contentID: Int64) -> Bool {
            lock.lock(); defer { lock.unlock() }
            return seen.insert(Key(volume: volume, contentID: contentID)).inserted
        }
    }

    /// Data 볼륨 마운트 지점. firmlink의 실제 대상이 이 아래에 있다.
    private static let dataVolumePath = "/System/Volumes/Data"

    /// 루트에 있는 경로 해석용 특수 디렉토리. 실제 저장 공간이 아니라 다른 경로로 들어가는 입구다.
    /// - `/.nofollow`: 최신 macOS에서 목록을 읽으면 `/` 전체가 나와, 스캔하면 디스크가 두 번 집계된다.
    /// - `/.resolve`, `/.vol`(volfs): 지금은 목록이 비어 있지만 같은 성격이라 함께 건너뛴다.
    static let virtualRootDirectories = ["/.nofollow", "/.resolve", "/.vol"]

    /// `/usr/share/firmlinks`를 읽을 수 없을 때 쓰는 기본 firmlink 목록(Data 볼륨 기준 상대 경로).
    private static let fallbackFirmlinks = [
        "AppleInternal", "Applications", "Library", "Users", "Volumes", "cores", "opt", "private",
        "usr/local", "usr/libexec/cups", "usr/share/snmp",
        "System/Library/Caches", "System/Library/Assets", "System/Library/PreinstalledAssets",
        "System/Library/AssetsV2", "System/Library/PreinstalledAssetsV2",
        "System/Library/CoreServices/CoreTypes.bundle/Contents/Library", "System/Library/Speech",
    ]

    private static func firmlinkRelativePaths() -> [String] {
        guard let text = try? String(contentsOfFile: "/usr/share/firmlinks", encoding: .utf8) else {
            return fallbackFirmlinks
        }
        // 형식: "<firmlink 절대 경로>\t<Data 볼륨 기준 상대 경로>"
        let parsed = text.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let cols = line.split(separator: "\t")
            return cols.count == 2 ? String(cols[1]) : nil
        }
        return parsed.isEmpty ? fallbackFirmlinks : parsed
    }

    /// 현재 마운트 목록 (마운트 지점, 장치 이름).
    private static func currentMounts() -> [(path: String, device: String)] {
        var buffer: UnsafeMutablePointer<statfs>?
        let count = getmntinfo(&buffer, MNT_NOWAIT)
        guard count > 0, let buffer else { return [] }
        func string<T>(_ tuple: T) -> String {
            withUnsafeBytes(of: tuple) { raw in
                String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
            }
        }
        return (0..<Int(count)).map { i in
            (string(buffer[i].f_mntonname), string(buffer[i].f_mntfromname))
        }
    }

    /// 마운트를 "어느 볼륨인가"로 묶는 키. APFS 스냅샷 마운트(`/dev/disk3s1s1`)는
    /// 원본 볼륨(`/dev/disk3s1`)과 같은 키를 갖는다.
    private static func volumeKey(device: String, mountPath: String) -> String {
        guard device.hasPrefix("/dev/") else { return device + "@" + mountPath }
        if let range = device.range(of: #"^/dev/disk\d+s\d+(?=s\d+$)"#, options: .regularExpression) {
            return String(device[range])
        }
        return device
    }

    private static func path(_ path: String, isWithin ancestor: String) -> Bool {
        ancestor == "/" || path == ancestor || path.hasPrefix(ancestor + "/")
    }

    /// 스캔 루트 기준으로 경로 규칙을 만든다.
    ///
    /// - firmlink: macOS는 `/Users`, `/Applications` 등을 Data 볼륨
    ///   (`/System/Volumes/Data/Users` …)에 firmlink로 연결한다. firmlink 쪽 경로가 스캔
    ///   범위에 있으면 Data 볼륨 쪽 사본을 건너뛴다. `/System/Volumes/Data`를 직접 스캔하면
    ///   아무것도 빠지지 않는다.
    /// - 이중 마운트: 같은 볼륨이 두 곳에 마운트돼 있으면(예: 시스템 볼륨이 `/`의 스냅샷과
    ///   `/System/Volumes/Update/mnt1`에 동시에) 경로가 짧은 쪽만 스캔한다.
    static func makePlan(
        rootPath: String,
        mounts: [(path: String, device: String)] = currentMounts(),
        firmlinks: [String] = firmlinkRelativePaths()
    ) -> ScanPlan {
        let root = rootPath.count > 1 && rootPath.hasSuffix("/") ? String(rootPath.dropLast()) : rootPath
        var plan = ScanPlan()

        var volumeIDs: [String: Int] = [:]
        func volumeID(_ key: String) -> Int {
            if let id = volumeIDs[key] { return id }
            let id = volumeIDs.count + 1
            volumeIDs[key] = id
            return id
        }

        // 루트가 속한 볼륨: 루트를 포함하는 가장 깊은 마운트.
        var keptMount: [String: String] = [:] // 볼륨 키 → 스캔하기로 한 마운트 지점
        let containing = mounts
            .filter { path(root, isWithin: $0.path) }
            .max { $0.path.count < $1.path.count }
        if let containing {
            let key = volumeKey(device: containing.device, mountPath: containing.path)
            keptMount[key] = containing.path
            plan.rootVolume = volumeID(key)
        }

        // 가상 경로 디렉토리: 다른 경로의 내용을 비추므로 항상 건너뛴다.
        for virtual in virtualRootDirectories where virtual != root && path(virtual, isWithin: root) {
            plan.rules[virtual] = .skip
        }

        // 스캔 범위 안의 마운트 지점: 이미 스캔하는 볼륨이면 건너뛰고, 아니면 볼륨 전환.
        let inScope = mounts
            .filter { $0.path != root && path($0.path, isWithin: root) }
            .sorted { ($0.path.count, $0.path) < ($1.path.count, $1.path) }
        for mount in inScope {
            let key = volumeKey(device: mount.device, mountPath: mount.path)
            if let kept = keptMount[key], kept != mount.path {
                plan.rules[mount.path] = .skip
            } else {
                keptMount[key] = mount.path
                plan.rules[mount.path] = .volume(volumeID(key))
            }
        }

        // firmlink: 실제 내용은 Data 볼륨에 있다.
        let dataVolume = mounts.first { $0.path == dataVolumePath }
            .map { volumeID(volumeKey(device: $0.device, mountPath: $0.path)) }
        for rel in firmlinks {
            let source = "/" + rel
            if path(source, isWithin: root) {
                plan.rules[dataVolumePath + "/" + rel] = .skip
                if let dataVolume, source != root { plan.rules[source] = .volume(dataVolume) }
            }
            if let dataVolume, path(root, isWithin: source) { plan.rootVolume = dataVolume }
        }
        return plan
    }

    /// 스캔 한 번 동안 공유되는 상태.
    private struct Context: Sendable {
        let plan: ScanPlan
        let stats: Stats
        let clones = CloneRegistry()
    }

    /// 루트 URL을 스캔한다. `onProgress`는 약 0.1초마다 백그라운드에서 호출되므로
    /// 호출 측에서 메인 스레드로 전환해야 한다. 취소되면 부분 트리를 반환한다.
    func scan(
        rootURL requestedURL: URL,
        onProgress: @escaping @Sendable (_ files: Int, _ bytes: Int64) -> Void
    ) async -> FileNode {
        // 심볼릭 링크를 거친 경로(`/Volumes/Macintosh HD` → `/`)로 들어오면 하위 경로가
        // 중복 방지 규칙(실제 경로 기준)과 맞지 않으므로, 먼저 실제 경로로 바꾼다.
        let rootURL = Self.resolvedURL(requestedURL)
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

        let plan = Self.makePlan(rootPath: rootURL.path)
        let context = Context(plan: plan, stats: stats)
        let rootVolume = plan.rootVolume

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
                    guard let volume = Self.volumeForDirectory(entry, parentVolume: rootVolume, plan: plan) else {
                        continue // 다른 경로로 이미 집계되는 디렉토리
                    }
                    let ownSize = Self.allocatedSize(erv)
                    group.addTask { Self.walk(entry, ownSize: ownSize, volume: volume, context: context) }
                } else {
                    let size = Self.fileSize(entry, erv, volume: rootVolume, context: context)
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

    /// 심볼릭 링크를 모두 푼 실제 경로의 URL. 풀 수 없으면 원래 URL.
    /// `/.nofollow` 아래 경로는 `/` 아래 실제 경로로 바꾼다.
    static func resolvedURL(_ url: URL) -> URL {
        guard let resolved = realpath(url.path, nil) else {
            return URL(fileURLWithPath: strippingNofollowPrefix(url.path))
        }
        defer { free(resolved) }
        return URL(fileURLWithPath: strippingNofollowPrefix(String(cString: resolved)))
    }

    /// `/.nofollow/X` → `/X`. 같은 저장 공간인데, 중복 방지 규칙은 실제 경로 기준이라
    /// 접두사가 남아 있으면 firmlink·마운트 규칙이 하나도 맞지 않는다(`realpath`도 접두사를 남김).
    /// `/.resolve`, `/.vol`은 경로 구조가 달라 단순히 떼어낼 수 없으므로 대상이 아니다.
    static func strippingNofollowPrefix(_ path: String) -> String {
        let prefix = "/.nofollow"
        guard path == prefix || path.hasPrefix(prefix + "/") else { return path }
        let rest = String(path.dropFirst(prefix.count))
        return rest.isEmpty || rest == "/" ? "/" : rest
    }

    /// 디렉토리 한 그루를 동기 재귀로 스캔. 호출 측 Task의 취소를 존중한다.
    private static func walk(_ url: URL, ownSize: Int64, volume: Int, context: Context) -> FileNode {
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
                guard let childVolume = volumeForDirectory(entry, parentVolume: volume, plan: context.plan) else {
                    continue // 다른 경로로 이미 집계되는 디렉토리
                }
                child = walk(entry, ownSize: allocatedSize(erv), volume: childVolume, context: context)
            } else {
                let size = fileSize(entry, erv, volume: volume, context: context)
                context.stats.add(files: 1, bytes: size)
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

    /// 하위 디렉토리가 속한 볼륨 ID를 돌려준다. 건너뛰어야 하는 디렉토리면 nil.
    static func volumeForDirectory(_ url: URL, parentVolume: Int, plan: ScanPlan) -> Int? {
        let path = ruleKey(url)
        switch plan.rules[path] {
        case .skip: return nil
        case .volume(let id): return id
        case nil: break
        }
        if isGraftRoot(path) { return nil }
        return parentVolume
    }

    /// 경로 규칙 조회용 키. 끝의 `/`를 뗀다.
    /// 디렉토리 나열로 얻은 URL 중 일부(`/.nofollow`)는 `path`에 끝 `/`가 남아 규칙과 어긋난다.
    static func ruleKey(_ url: URL) -> String {
        ruleKey(path: url.path)
    }

    /// `ruleKey(_:)`의 문자열판. URL 생성자는 끝 `/`를 스스로 떼므로 이쪽으로 검증한다.
    static func ruleKey(path: String) -> String {
        var path = path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// 디스크 이미지가 그래프트된 디렉토리인지(예: `/System/Volumes/Preboot/Cryptexes/OS`).
    ///
    /// 그래프트는 마운트 목록에 나오지 않고 장치 번호도 부모와 같지만, 내용은 같은 볼륨에 있는
    /// 이미지 파일(`os.dmg`)의 것이라 그대로 스캔하면 이미지 파일과 이중으로 집계된다.
    /// 그래프트 루트는 삭제 금지 플래그(`SF_NOUNLINK`)가 붙어 있고, 경로로 직접 조회한
    /// 콘텐츠 식별자가 이미지 내부 루트 inode(2)인데 디렉토리 자체의 inode는 2가 아니다.
    /// (디렉토리 나열로 얻은 식별자는 그래프트 이전 값이라 쓸 수 없어 새로 조회한다.)
    private static func isGraftRoot(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0, st.st_flags & UInt32(SF_NOUNLINK) != 0, st.st_ino != 2 else {
            return false
        }
        let fresh = try? URL(fileURLWithPath: path, isDirectory: true)
            .resourceValues(forKeys: [.fileContentIdentifierKey])
        return fresh?.fileContentIdentifier == 2
    }

    /// 파일 한 개의 집계 용량. 같은 데이터를 가리키는 파일은 처음 만난 것만 전체 용량으로 집계한다.
    /// - 하드링크: 이후에 만난 링크는 0.
    /// - APFS 클론: 이후에 만난 클론은 다른 파일과 공유하지 않는 블록(private size)만.
    private static func fileSize(_ url: URL, _ rv: URLResourceValues?, volume: Int, context: Context) -> Int64 {
        let size = allocatedSize(rv)
        let isHardLinked = (rv?.linkCount ?? 1) > 1
        let mayBeClone = rv?.mayShareFileContent == true
        guard size > 0, isHardLinked || mayBeClone, let contentID = rv?.fileContentIdentifier else {
            return size
        }
        if context.clones.isFirst(volume: volume, contentID: contentID) { return size }
        if isHardLinked { return 0 }
        return min(size, privateSize(atPath: url.path) ?? 0)
    }

    /// 다른 파일과 공유하지 않는 블록의 크기(`ATTR_CMNEXT_PRIVATESIZE`).
    private static func privateSize(atPath path: String) -> Int64? {
        var attrs = attrlist()
        attrs.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrs.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        // 결과: UInt32 길이 + off_t 값.
        var buffer = [UInt8](repeating: 0, count: MemoryLayout<UInt32>.size + MemoryLayout<off_t>.size)
        let options = UInt32(FSOPT_NOFOLLOW) | UInt32(FSOPT_ATTR_CMN_EXTENDED)
        guard getattrlist(path, &attrs, &buffer, buffer.count, options) == 0 else { return nil }
        return buffer.withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: MemoryLayout<UInt32>.size, as: off_t.self)
        }
    }

    private static func allocatedSize(_ rv: URLResourceValues?) -> Int64 {
        guard let rv else { return 0 }
        if let total = rv.totalFileAllocatedSize { return Int64(total) }
        if let file = rv.fileAllocatedSize { return Int64(file) }
        return 0
    }
}
