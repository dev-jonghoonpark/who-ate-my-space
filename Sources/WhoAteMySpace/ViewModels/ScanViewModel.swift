import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor
final class ScanViewModel: ObservableObject {

    enum State: Equatable {
        case idle
        case scanning
        case loaded
    }

    @Published var state: State = .idle

    /// 스캔의 최상위 노드.
    @Published private(set) var scanRoot: FileNode?
    /// 현재 트리맵에 보여주는(줌된) 루트.
    @Published var currentRoot: FileNode?
    /// 트리 변경(삭제 등) 시 증가 → 트리맵 레이아웃 강제 재계산용.
    @Published private(set) var layoutVersion: Int = 0

    @Published var progressFiles: Int = 0
    @Published var progressBytes: Int64 = 0
    @Published var errorMessage: String?
    /// 작업 완료 안내(오류 아님).
    @Published var infoMessage: String?

    @Published var volumeFreeBytes: Int64?
    @Published var volumeTotalBytes: Int64?

    private var scanTask: Task<Void, Never>?
    /// 스캔을 시작하거나 취소할 때마다 증가. 취소된 이전 스캔이 뒤늦게 끝나면서
    /// 새 스캔의 화면 상태나 진행률을 덮어쓰지 못하게 한다.
    private var scanGeneration = 0

    var canZoomOut: Bool {
        guard let current = currentRoot, let root = scanRoot else { return false }
        return current !== root
    }

    // MARK: - Scanning

    func chooseFolderAndScan() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Scan")
        panel.message = String(localized: "Choose a folder or volume to analyze.")
        if panel.runModal() == .OK, let url = panel.url {
            scan(url: url)
        }
    }

    func scan(url: URL) {
        scanTask?.cancel()
        scanGeneration &+= 1
        let generation = scanGeneration
        state = .scanning
        progressFiles = 0
        progressBytes = 0
        errorMessage = nil
        scanRoot = nil
        currentRoot = nil
        loadVolumeInfo(for: url)

        let scanner = DiskScanner()
        scanTask = Task { [weak self] in
            guard let self else { return }
            let root = await scanner.scan(rootURL: url) { files, bytes in
                Task { @MainActor in
                    guard generation == self.scanGeneration else { return }
                    self.progressFiles = files
                    self.progressBytes = bytes
                }
            }
            // 취소됐거나 더 새로운 스캔이 시작됐으면 결과를 버린다(상태는 취소·시작한 쪽이 이미 정했다).
            guard !Task.isCancelled, generation == self.scanGeneration else { return }
            self.scanRoot = root
            self.currentRoot = root
            self.state = .loaded
        }
    }

    func rescan() {
        guard let url = scanRoot?.url else { return }
        scan(url: url)
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        scanGeneration &+= 1
        state = .idle
    }

    // MARK: - Navigation

    func zoom(into node: FileNode) {
        guard node.isDirectory, !node.children.isEmpty else { return }
        currentRoot = node
    }

    func navigate(to node: FileNode) {
        currentRoot = node
    }

    func zoomOut() {
        if let parent = currentRoot?.parent {
            currentRoot = parent
        }
    }

    // MARK: - File operations

    func trash(_ node: FileNode) {
        guard node !== scanRoot else {
            errorMessage = String(localized: "The scan root cannot be deleted.")
            return
        }
        guard FileActions.confirmTrash(node) else { return }
        do {
            try FileActions.moveToTrash(node.url)
            let parent = node.parent
            parent?.removeChild(node)
            parent?.propagateSizeDelta(node.size)
            if currentRoot === node {
                currentRoot = parent ?? scanRoot
            }
            layoutVersion &+= 1
        } catch {
            errorMessage = String(localized: "Couldn't move to Trash: \(error.localizedDescription)")
        }
    }

    // MARK: - Export

    enum ExportFormat {
        case json
        case markdown
    }

    /// 현재 보고 있는(줌된) 폴더 기준 리포트. 스캔 결과가 없으면 nil.
    private func makeReport() -> AnalysisReport? {
        guard let root = currentRoot ?? scanRoot else { return nil }
        return AnalysisReport.make(root: root, volumeCapacity: volumeTotalBytes, volumeFree: volumeFreeBytes)
    }

    /// 분석 결과를 파일로 저장한다.
    func exportReport(as format: ExportFormat) {
        guard let report = makeReport() else { return }
        let day = String(report.generatedAt.prefix(10))
        do {
            switch format {
            case .json:
                try FileActions.save(try report.jsonData(), suggestedName: "disk-usage-\(day).json", contentType: .json)
            case .markdown:
                try FileActions.save(
                    Data(report.markdown().utf8),
                    suggestedName: "disk-usage-\(day).md",
                    contentType: UTType(filenameExtension: "md") ?? .plainText
                )
            }
        } catch {
            errorMessage = String(localized: "Couldn't save the report: \(error.localizedDescription)")
        }
    }

    /// "무엇을 지워도 되는지" 묻는 질문과 리포트를 클립보드에 복사한다(AI 채팅에 붙여 넣는 용도).
    func copyAIPrompt() {
        guard let report = makeReport() else { return }
        FileActions.copyText(report.aiPrompt())
        infoMessage = String(localized: "Copied. Paste it into an AI chat to ask what is safe to delete.\nThe report includes file and folder names and paths.")
    }

    // MARK: - Volume info

    private func loadVolumeInfo(for url: URL) {
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ]
        guard let rv = try? url.resourceValues(forKeys: keys) else {
            volumeTotalBytes = nil
            volumeFreeBytes = nil
            return
        }
        volumeTotalBytes = rv.volumeTotalCapacity.map(Int64.init)
        if let important = rv.volumeAvailableCapacityForImportantUsage {
            volumeFreeBytes = important
        } else if let avail = rv.volumeAvailableCapacity {
            volumeFreeBytes = Int64(avail)
        } else {
            volumeFreeBytes = nil
        }
    }
}
