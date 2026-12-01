//
//  OffloadViewModel.swift
//  DJIOffloader
//

import SwiftUI
import UniformTypeIdentifiers
import CryptoKit

struct OffloadResult: Identifiable, Sendable {
    let id = UUID()
    let fileName: String
    let success: Bool
    let fileSize: Int64
    let md5Hash: String
    let error: String?
    var wasSkipped: Bool = false
}

/// A file selected for offload. `relativePath` keeps files from subfolders distinct
/// and is also used as the path written into the dated destination folder.
struct OffloadSource: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    let relativePath: String
    let fileName: String
    let size: Int64
}

/// A fast, name + size lookup of files that already exist in the destination.
private struct DestinationIndex {
    private var sizesByFileName: [String: Set<Int64>] = [:]

    init(files: [(name: String, size: Int64)]) {
        for file in files {
            sizesByFileName[file.name, default: []].insert(file.size)
        }
    }

    func contains(fileName: String, size: Int64) -> Bool {
        sizesByFileName[fileName]?.contains(size) == true
    }
}

@MainActor
class OffloadViewModel: ObservableObject {
    @Published var sourceFiles: [String] = []
    @Published var destinationPath: String = ""
    @Published var recentDestinations: [String] = []
    @Published var isProcessing: Bool = false
    @Published var isPaused: Bool = false
    @Published var currentFile: Int = 0
    @Published var totalFiles: Int = 0
    @Published var currentFileName: String? = nil
    @Published var currentPhase: String = ""
    @Published var fileProgress: Double = 0
    @Published var transferSpeed: Double = 0
    @Published var averageSpeed: Double = 0
    @Published var totalBytesTransferred: Int64 = 0
    @Published var totalBytesExpected: Int64 = 0
    @Published var results: [OffloadResult] = []
    @Published var skipExistingFiles: Bool = true
    @Published var alreadyOffloadedCount: Int = 0

    private let fileManager = FileManager.default
    private let recentDestinationsKey = "recentDestinations"
    private var isCancelled = false
    private let chunkSize = 4 * 1024 * 1024
    private var sources: [OffloadSource] = []

    var selectedFileCount: Int { sources.count }
    var filesToCopyCount: Int { max(0, sources.count - alreadyOffloadedCount) }

    // MARK: - Selection

    func selectSourceFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Select a folder containing DJI footage (all files inside are included)"

        if panel.runModal() == .OK, let url = panel.url {
            var found: [OffloadSource] = []
            if let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
                for case let fileURL as URL in enumerator {
                    guard isOffloadableFile(fileURL), !isInExcludedDirectory(fileURL, relativeTo: url) else { continue }
                    found.append(makeSource(for: fileURL, from: url))
                }
            }
            found.sort { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
            sources = found
            sourceFiles = found.map(\.relativePath)
            refreshAlreadyOffloadedCount()
        }
    }

    func selectVideos() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie]
        panel.message = "Select video files"

        if panel.runModal() == .OK {
            let selected = panel.urls
            let withSidecars = selected + sidecars(for: selected)
            let unique = deduplicate(withSidecars)
            sources = unique.map { makeSource(for: $0, from: $0.deletingLastPathComponent()) }
            sourceFiles = sources.map(\.relativePath)
            refreshAlreadyOffloadedCount()
        }
    }

    func selectDestinationFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "Select destination folder"

        if panel.runModal() == .OK, let url = panel.url {
            destinationPath = url.path
            refreshAlreadyOffloadedCount()
        }
    }

    /// Rebuild the "already offloaded" preview after the destination or the
    /// skip toggle changes. Safe to call repeatedly.
    func destinationPathChanged() {
        refreshAlreadyOffloadedCount()
    }

    func loadRecentDestinations() {
        if let saved = UserDefaults.standard.stringArray(forKey: recentDestinationsKey) {
            recentDestinations = saved
        }
    }

    private func saveRecentDestination(_ path: String) {
        var list = recentDestinations.filter { $0 != path }
        list.insert(path, at: 0)
        if list.count > 5 { list = Array(list.prefix(5)) }
        recentDestinations = list
        UserDefaults.standard.set(list, forKey: recentDestinationsKey)
    }

    // MARK: - Duplicate detection

    /// Directories and hidden files are not footage. The volume's `.fseventsd`,
    /// `.Spotlight-V100`, `.Trashes` and macOS `.__MACOSX` metadata are excluded
    /// by the path-component check below.
    private func isOffloadableFile(_ url: URL) -> Bool {
        guard !url.lastPathComponent.hasPrefix(".") else { return false }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true
    }

    private func isInExcludedDirectory(_ url: URL, relativeTo root: URL) -> Bool {
        let rootPath = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(rootPath + "/") else { return false }
        let relative = String(path.dropFirst(rootPath.count + 1))
        return relative.split(separator: "/").dropLast().contains { component in
            component.hasPrefix(".") || component == "__MACOSX"
        }
    }

    private func makeSource(for url: URL, from root: URL) -> OffloadSource {
        let standardized = url.standardizedFileURL
        let rootPath = root.standardizedFileURL.path
        let path = standardized.path
        let relative: String
        if path.hasPrefix(rootPath + "/") {
            relative = String(path.dropFirst(rootPath.count + 1))
        } else {
            relative = standardized.lastPathComponent
        }
        let values = try? standardized.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        let size = values?.fileSize.map(Int64.init) ?? 0
        return OffloadSource(
            url: standardized,
            relativePath: relative,
            fileName: standardized.lastPathComponent,
            size: size
        )
    }

    /// Companion files (subtitles, audio, thumbnails, flight logs) share the
    /// video's basename. Pick them up so an individual-file offload keeps the
    /// camera's metadata too.
    private func sidecars(for urls: [URL]) -> [URL] {
        var result: Set<URL> = []
        for url in urls {
            let base = url.deletingPathExtension().lastPathComponent
            let directory = url.deletingLastPathComponent()
            guard let contents = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { continue }
            for candidate in contents where candidate.lastPathComponent != url.lastPathComponent {
                guard isOffloadableFile(candidate) else { continue }
                if candidate.deletingPathExtension().lastPathComponent == base {
                    result.insert(candidate.standardizedFileURL)
                }
            }
        }
        return Array(result)
    }

    private func deduplicate(_ urls: [URL]) -> [URL] {
        var seen: Set<String> = []
        return urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    private func destinationIndex() -> DestinationIndex {
        guard !destinationPath.isEmpty else { return DestinationIndex(files: []) }
        let root = URL(fileURLWithPath: destinationPath)
        guard fileManager.fileExists(atPath: root.path),
              let enumerator = fileManager.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else {
            return DestinationIndex(files: [])
        }
        var files: [(name: String, size: Int64)] = []
        for case let fileURL as URL in enumerator {
            guard isOffloadableFile(fileURL), !isInExcludedDirectory(fileURL, relativeTo: root) else { continue }
            let name = fileURL.lastPathComponent
            let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) ?? 0
            files.append((name, size))
        }
        return DestinationIndex(files: files)
    }

    private func refreshAlreadyOffloadedCount() {
        guard skipExistingFiles, !sources.isEmpty, !destinationPath.isEmpty else {
            alreadyOffloadedCount = 0
            return
        }
        let index = destinationIndex()
        alreadyOffloadedCount = sources.filter { index.contains(fileName: $0.fileName, size: $0.size) }.count
    }

    // MARK: - Controls

    func pause() {
        isPaused = true
    }

    func resume() {
        isPaused = false
    }

    func cancel() {
        isCancelled = true
        isPaused = false
    }

    // MARK: - Offload

    func startOffloading() {
        guard !sources.isEmpty, !destinationPath.isEmpty else { return }

        let destURL = URL(fileURLWithPath: destinationPath)
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let dateFolder = destURL.appendingPathComponent(dateFormatter.string(from: Date()))

        do {
            try fileManager.createDirectory(at: dateFolder, withIntermediateDirectories: true)
        } catch {
            results = [OffloadResult(fileName: "Error", success: false, fileSize: 0, md5Hash: "", error: error.localizedDescription)]
            return
        }

        saveRecentDestination(destinationPath)

        // Resolve duplicates before starting any work. Files already present
        // with the same name and byte size are reported as skipped, not copied.
        let index = skipExistingFiles ? destinationIndex() : DestinationIndex(files: [])
        var skipped: [OffloadResult] = []
        var pending: [OffloadSource] = []
        for source in sources {
            if skipExistingFiles, index.contains(fileName: source.fileName, size: source.size) {
                skipped.append(OffloadResult(
                    fileName: source.relativePath,
                    success: true,
                    fileSize: source.size,
                    md5Hash: "",
                    error: nil,
                    wasSkipped: true
                ))
            } else {
                pending.append(source)
            }
        }

        isProcessing = true
        isPaused = false
        isCancelled = false
        results = skipped
        totalFiles = sources.count
        currentFile = skipped.count
        alreadyOffloadedCount = skipped.count
        fileProgress = 0
        transferSpeed = 0
        averageSpeed = 0
        totalBytesTransferred = 0
        totalBytesExpected = pending.reduce(Int64(0)) { $0 + $1.size }

        guard !pending.isEmpty else {
            isProcessing = false
            currentPhase = "Complete"
            return
        }

        let chunkSz = chunkSize

        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            let startTime = Date()

            for source in pending {
                if await self.isCancelled { break }
                await self.waitForResume()
                if await self.isCancelled { break }

                let sourceURL = source.url
                let fileSize = source.size
                let destFileURL = dateFolder.appendingPathComponent(source.relativePath)

                await MainActor.run {
                    self.currentFile += 1
                    self.currentFileName = source.relativePath
                    self.currentPhase = "Hashing source..."
                    self.fileProgress = 0
                }

                do {
                    try FileManager.default.createDirectory(
                        at: destFileURL.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )

                    let sourceMD5 = try await self.md5Async(for: sourceURL, chunkSize: chunkSz)

                    if await self.isCancelled { break }
                    await self.waitForResume()
                    if await self.isCancelled { break }

                    await MainActor.run {
                        self.currentPhase = "Copying..."
                        self.fileProgress = 0
                    }

                    try await self.chunkedCopy(from: sourceURL, to: destFileURL, fileSize: fileSize, chunkSize: chunkSz)

                    if await self.isCancelled { break }
                    await self.waitForResume()
                    if await self.isCancelled { break }

                    await MainActor.run {
                        self.currentPhase = "Verifying..."
                        self.fileProgress = 0
                    }

                    let destMD5 = try await self.md5Async(for: destFileURL, chunkSize: chunkSz)

                    let elapsed = Date().timeIntervalSince(startTime)
                    let avg = elapsed > 0 ? Double(await self.totalBytesTransferred) / elapsed : 0

                    await MainActor.run {
                        self.averageSpeed = avg
                        if sourceMD5 == destMD5 {
                            self.results.append(OffloadResult(
                                fileName: source.relativePath,
                                success: true,
                                fileSize: fileSize,
                                md5Hash: sourceMD5,
                                error: nil
                            ))
                        } else {
                            self.results.append(OffloadResult(
                                fileName: source.relativePath,
                                success: false,
                                fileSize: fileSize,
                                md5Hash: sourceMD5,
                                error: "MD5 mismatch"
                            ))
                            try? FileManager.default.removeItem(at: destFileURL)
                        }
                    }
                } catch {
                    // A failed copy can leave a partial file behind; remove it so
                    // the next run doesn't mistake it for a completed offload.
                    try? FileManager.default.removeItem(at: destFileURL)
                    if await self.isCancelled { break }
                    await MainActor.run {
                        self.results.append(OffloadResult(
                            fileName: source.relativePath,
                            success: false,
                            fileSize: 0,
                            md5Hash: "",
                            error: error.localizedDescription
                        ))
                    }
                }
            }

            await MainActor.run {
                self.isProcessing = false
                self.isPaused = false
                self.currentFileName = nil
                self.currentPhase = self.isCancelled ? "Cancelled" : "Complete"
                self.transferSpeed = 0
            }
        }
    }

    private func waitForResume() async {
        while await MainActor.run(body: { isPaused }) && !isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    private func md5Async(for url: URL, chunkSize: Int) async throws -> String {
        let fileHandle = try FileHandle(forReadingFrom: url)
        defer { try? fileHandle.close() }

        var hasher = Insecure.MD5()
        var bytesRead: Int64 = 0
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 1

        while autoreleasepool(invoking: {
            if isCancelled { return false }
            let chunk = try? fileHandle.read(upToCount: chunkSize)
            if let chunk, !chunk.isEmpty {
                hasher.update(data: chunk)
                bytesRead += Int64(chunk.count)
                let progress = Double(bytesRead) / Double(max(1, fileSize))
                Task { @MainActor in
                    self.fileProgress = progress
                }
                return true
            }
            return false
        }) {}

        if isCancelled { throw CancellationError() }

        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func chunkedCopy(from source: URL, to dest: URL, fileSize: Int64, chunkSize: Int) async throws {
        let sourceHandle = try FileHandle(forReadingFrom: source)
        defer { try? sourceHandle.close() }

        FileManager.default.createFile(atPath: dest.path, contents: nil)
        let destHandle = try FileHandle(forWritingTo: dest)
        defer { try? destHandle.close() }

        var bytesCopied: Int64 = 0
        var lastSpeedCheck = Date()
        var lastBytesForSpeed: Int64 = 0

        while true {
            if isCancelled {
                try? FileManager.default.removeItem(at: dest)
                throw CancellationError()
            }

            while isPaused && !isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if isCancelled {
                try? FileManager.default.removeItem(at: dest)
                throw CancellationError()
            }

            let chunk = try autoreleasepool {
                try sourceHandle.read(upToCount: chunkSize)
            }

            guard let chunk, !chunk.isEmpty else { break }

            do {
                try autoreleasepool {
                    try destHandle.write(contentsOf: chunk)
                }
            } catch {
                try? FileManager.default.removeItem(at: dest)
                throw error
            }

            bytesCopied += Int64(chunk.count)
            let progress = Double(bytesCopied) / Double(max(1, fileSize))

            let now = Date()
            let interval = now.timeIntervalSince(lastSpeedCheck)
            let currentBytesTotal = await MainActor.run { totalBytesTransferred }

            if interval >= 0.5 {
                let bytesSinceLast = (currentBytesTotal + Int64(chunk.count)) - lastBytesForSpeed
                let speed = Double(bytesSinceLast) / interval
                lastSpeedCheck = now
                lastBytesForSpeed = currentBytesTotal + Int64(chunk.count)

                await MainActor.run {
                    self.fileProgress = progress
                    self.transferSpeed = speed
                    self.totalBytesTransferred = currentBytesTotal + Int64(chunk.count)
                }
            } else {
                await MainActor.run {
                    self.fileProgress = progress
                    self.totalBytesTransferred = currentBytesTotal + Int64(chunk.count)
                }
            }
        }

        await MainActor.run {
            self.fileProgress = 1.0
        }
    }
}
