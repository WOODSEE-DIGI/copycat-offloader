//
//  OffloadViewModel.swift
//  CopyCatOffloader
//

import SwiftUI
import UniformTypeIdentifiers
import CryptoKit

struct OffloadResult: Identifiable, Sendable {
    let id = UUID()
    let fileName: String
    let success: Bool
    let fileSize: Int64
    let hash: String
    let algorithm: HashAlgorithm
    let error: String?
    var wasSkipped: Bool = false
    var needsOffload: Bool = false
    var statusDetail: String? = nil
}

enum HashAlgorithm: String, CaseIterable, Identifiable, Sendable {
    case md5 = "MD5"
    case xxh64 = "xxHash64"
    case sha256 = "SHA-256"

    var id: String { rawValue }

    /// Sidecar extension used to store a verified hash next to each copy.
    var sidecarExtension: String {
        switch self {
        case .md5: return "md5"
        case .xxh64: return "xxh64"
        case .sha256: return "sha256"
        }
    }

    /// Length of a lowercase hexadecimal digest for this algorithm.
    var hexLength: Int {
        switch self {
        case .md5: return 32
        case .xxh64: return 16
        case .sha256: return 64
        }
    }
}

enum DuplicateCheckMode: String, CaseIterable, Identifiable {
    case nameAndSize = "Name + size"
    case storedHash = "Stored hash"

    var id: String { rawValue }
}

enum StoredHashVerifyDepth: String, CaseIterable, Identifiable {
    case sourceVsStored = "Source vs stored"
    case full = "Full re-verify"

    var id: String { rawValue }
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

private struct DestinationEntry: Sendable {
    let url: URL
    let size: Int64
    let storedHash: String?
    let storedHashAlgorithm: HashAlgorithm?
}

/// A fast, name + size lookup of files that already exist in the destination.
/// When `storedHash` is requested, each entry also carries the hash recorded
/// next to the file at its original offload, if there is one.
private struct DestinationIndex {
    private var entriesByFileName: [String: [DestinationEntry]] = [:]

    static var empty: DestinationIndex { DestinationIndex(entries: []) }

    init(entries: [DestinationEntry]) {
        for entry in entries {
            entriesByFileName[entry.url.lastPathComponent, default: []].append(entry)
        }
    }

    /// Built off the main thread so scanning a large archive never beachballs.
    static func build(at path: String, readHashes: Bool, algorithm: HashAlgorithm) -> DestinationIndex {
        let root = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: root.path),
              let enumerator = FileManager.default.enumerator(
                  at: root,
                  includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey]
              ) else {
            return .empty
        }
        var entries: [DestinationEntry] = []
        for case let fileURL as URL in enumerator {
            guard isOffloadableFile(fileURL), !isInExcludedDirectory(fileURL, relativeTo: root) else { continue }
            let extensionLower = fileURL.pathExtension.lowercased()
            guard !HashAlgorithm.allCases.contains(where: { $0.sidecarExtension == extensionLower }) else { continue }
            let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) ?? 0
            let proof = readHashes ? readAnyStoredHash(for: fileURL, preferring: algorithm) : nil
            entries.append(DestinationEntry(
                url: fileURL,
                size: size,
                storedHash: proof?.hash,
                storedHashAlgorithm: proof?.algorithm
            ))
        }
        return DestinationIndex(entries: entries)
    }

    func entry(for fileName: String, size: Int64) -> DestinationEntry? {
        entriesByFileName[fileName]?.first { $0.size == size }
    }

    func contains(fileName: String, size: Int64) -> Bool {
        entry(for: fileName, size: size) != nil
    }
}

/// Hash sidecars are plain text, one per offloaded file and algorithm:
/// `<filename>.md5` or `<filename>.xxh64`.
private func storedHashURL(for file: URL, algorithm: HashAlgorithm) -> URL {
    URL(fileURLWithPath: file.path + "." + algorithm.sidecarExtension)
}

private func readStoredHash(for file: URL, algorithm: HashAlgorithm) -> String? {
    guard let text = try? String(contentsOf: storedHashURL(for: file, algorithm: algorithm), encoding: .utf8) else { return nil }
    let hash = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return hash.count == algorithm.hexLength && hash.allSatisfy(\.isHexDigit) ? hash : nil
}

/// A hash recorded by *any* algorithm is proof that the file was verified at
/// its original offload, so switching algorithms never loses the dedupe fast
/// path. Prefer the currently selected algorithm when more than one exists.
private func readAnyStoredHash(for file: URL, preferring algorithm: HashAlgorithm) -> (hash: String, algorithm: HashAlgorithm)? {
    let ordered = [algorithm] + HashAlgorithm.allCases.filter { $0 != algorithm }
    for candidate in ordered {
        if let hash = readStoredHash(for: file, algorithm: candidate) {
            return (hash, candidate)
        }
    }
    return nil
}

private func writeStoredHash(_ hash: String, for file: URL, algorithm: HashAlgorithm) {
    try? hash.write(to: storedHashURL(for: file, algorithm: algorithm), atomically: true, encoding: .utf8)
}

private func hexDigest(_ value: UInt64) -> String {
    let text = String(value, radix: 16)
    return String(repeating: "0", count: max(0, 16 - text.count)) + text
}

/// Directories and hidden files are not footage. Volume metadata such as
/// `.fseventsd`, `.Spotlight-V100`, `.Trashes` and `__MACOSX` is excluded too.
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

/// Snapshot an enumerator into an array. DirectoryEnumerator's iterator is not
/// safe to use directly from an async context, so it is consumed synchronously.
private func collectFiles(in folder: URL) -> [URL] {
    guard let enumerator = FileManager.default.enumerator(
        at: folder,
        includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey]
    ) else { return [] }
    var result: [URL] = []
    for case let url as URL in enumerator { result.append(url) }
    return result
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

@MainActor
class OffloadViewModel: ObservableObject {
    @Published var sourceFiles: [String] = []
    @Published var destinationPath: String = ""
    @Published var recentDestinations: [String] = []
    @Published var isProcessing: Bool = false
    @Published var isPaused: Bool = false
    @Published var isPreparing: Bool = false
    @Published var preparationMessage: String = ""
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
    @Published var hashAlgorithm: HashAlgorithm = .md5
    @Published var duplicateMode: DuplicateCheckMode = .nameAndSize
    @Published var verifyDepth: StoredHashVerifyDepth = .sourceVsStored
    @Published var alreadyOffloadedCount: Int = 0

    private let fileManager = FileManager.default
    private let recentDestinationsKey = "recentDestinations"
    private var isCancelled = false
    private let chunkSize = 4 * 1024 * 1024
    private var sources: [OffloadSource] = []
    private var indexTask: Task<Void, Never>?

    var selectedFileCount: Int { sources.count }
    var filesToCopyCount: Int { max(0, sources.count - alreadyOffloadedCount) }

    // MARK: - Selection

    func selectSourceFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Select a folder containing media files (all files inside are included)"

        guard panel.runModal() == .OK, let folder = panel.url else { return }

        isPreparing = true
        preparationMessage = "Reading folder contents and file sizes…"

        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            var found: [OffloadSource] = []
            for fileURL in collectFiles(in: folder) {
                guard isOffloadableFile(fileURL), !isInExcludedDirectory(fileURL, relativeTo: folder) else { continue }
                found.append(makeSource(for: fileURL, from: folder))
            }
            found.sort { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
            let scanned = found

            await MainActor.run {
                self.sources = scanned
                self.sourceFiles = scanned.map(\.relativePath)
                self.isPreparing = false
                self.refreshAlreadyOffloadedCount()
            }
        }
    }

    func selectVideos() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie]
        panel.message = "Select video files"

        guard panel.runModal() == .OK else { return }

        let selected = panel.urls
        let withSidecars = selected + sidecars(for: selected)
        let unique = deduplicate(withSidecars)
        sources = unique.map { makeSource(for: $0, from: $0.deletingLastPathComponent()) }
        sourceFiles = sources.map(\.relativePath)
        refreshAlreadyOffloadedCount()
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
    /// skip toggle changes. The scan runs in the background.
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

    private func refreshAlreadyOffloadedCount() {
        indexTask?.cancel()
        guard skipExistingFiles, !sources.isEmpty, !destinationPath.isEmpty else {
            alreadyOffloadedCount = 0
            return
        }
        let snapshot = sources
        let path = destinationPath
        let algorithm = hashAlgorithm
        indexTask = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            let index = DestinationIndex.build(at: path, readHashes: false, algorithm: algorithm)
            let count = snapshot.filter { index.contains(fileName: $0.fileName, size: $0.size) }.count
            await MainActor.run {
                if !Task.isCancelled { self.alreadyOffloadedCount = count }
            }
        }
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

    /// Runs the full duplicate/verification pass and then copies what's missing.
    func startOffloading() {
        beginPreflight(checkOnly: false)
    }

    /// Runs the same pass but only reports which files are already offloaded
    /// and which would still need copying — nothing is written to disk.
    func checkDuplicates() {
        beginPreflight(checkOnly: true)
    }

    private func beginPreflight(checkOnly: Bool) {
        guard !sources.isEmpty, !destinationPath.isEmpty, !isProcessing, !isPreparing else { return }

        let snapshot = sources
        let path = destinationPath
        let shouldSkip = skipExistingFiles
        let mode = duplicateMode
        let algorithm = hashAlgorithm
        let depth = verifyDepth

        isPreparing = true
        if checkOnly {
            preparationMessage = mode == .storedHash
                ? "Checking files against the destination with \(algorithm.rawValue)…"
                : "Checking which files are already at the destination…"
        } else {
            preparationMessage = mode == .storedHash
                ? "Scanning destination and verifying \(algorithm.rawValue) hashes…"
                : "Scanning destination for files already offloaded…"
        }

        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            let index = shouldSkip
                ? DestinationIndex.build(at: path, readHashes: mode == .storedHash, algorithm: algorithm)
                : .empty
            var skippedResults: [OffloadResult] = []
            var pendingSources: [OffloadSource] = []

            for source in snapshot {
                if await MainActor.run(body: { self.isCancelled }) { break }
                guard shouldSkip, let existing = index.entry(for: source.fileName, size: source.size) else {
                    pendingSources.append(source)
                    continue
                }

                if mode == .nameAndSize {
                    skippedResults.append(OffloadResult(
                        fileName: source.relativePath,
                        success: true,
                        fileSize: source.size,
                        hash: "",
                        algorithm: algorithm,
                        error: nil,
                        wasSkipped: true,
                        statusDetail: "Already offloaded — skipped (name + size)"
                    ))
                    continue
                }

                // Hash the card file and compare it with the hash recorded at
                // the original offload. In full mode, hash the destination copy
                // too and require all three values to agree.
                if let stored = existing.storedHash {
                    let storedAlgorithm = existing.storedHashAlgorithm ?? algorithm
                    do {
                        let sourceHash = try await self.hashFile(at: source.url, algorithm: storedAlgorithm)
                        var matches = sourceHash == stored
                        if matches, depth == .full {
                            let destHash = try await self.hashFile(at: existing.url, algorithm: storedAlgorithm)
                            matches = destHash == sourceHash
                        }
                        if matches {
                            skippedResults.append(OffloadResult(
                                fileName: source.relativePath,
                                success: true,
                                fileSize: source.size,
                                hash: sourceHash,
                                algorithm: storedAlgorithm,
                                error: nil,
                                wasSkipped: true,
                                statusDetail: depth == .full
                                    ? "Already offloaded — source and copy matched stored \(storedAlgorithm.rawValue)"
                                    : "Already offloaded — source matched stored \(storedAlgorithm.rawValue)"
                            ))
                        } else {
                            pendingSources.append(source)
                        }
                    } catch {
                        pendingSources.append(source)
                    }
                    continue
                }

                // Legacy file with no stored hash: hash both sides once, then
                // record the hash so future runs skip instantly.
                do {
                    let sourceHash = try await self.hashFile(at: source.url, algorithm: algorithm)
                    let destHash = try await self.hashFile(at: existing.url, algorithm: algorithm)
                    if sourceHash == destHash {
                        if !checkOnly {
                            writeStoredHash(sourceHash, for: existing.url, algorithm: algorithm)
                        }
                        skippedResults.append(OffloadResult(
                            fileName: source.relativePath,
                            success: true,
                            fileSize: source.size,
                            hash: sourceHash,
                            algorithm: algorithm,
                            error: nil,
                            wasSkipped: true,
                            statusDetail: checkOnly
                                ? "Already offloaded — source and copy hashes matched"
                                : "Already offloaded — verified now, hash saved"
                        ))
                    } else {
                        pendingSources.append(source)
                    }
                } catch {
                    pendingSources.append(source)
                }
            }
            let skipped = skippedResults
            let pending = pendingSources

            await MainActor.run {
                self.isPreparing = false
                if checkOnly {
                    self.presentCheckResults(skipped: skipped, pending: pending, algorithm: algorithm)
                } else {
                    self.beginCopy(skipped: skipped, pending: pending, destinationPath: path, algorithm: algorithm)
                }
            }
        }
    }

    /// Read-only result of the duplicate pass: already-offloaded files plus a
    /// clear list of what would still be copied. Nothing is written to disk.
    private func presentCheckResults(skipped: [OffloadResult], pending: [OffloadSource], algorithm: HashAlgorithm) {
        let pendingResults = pending.map { source in
            OffloadResult(
                fileName: source.relativePath,
                success: false,
                fileSize: source.size,
                hash: "",
                algorithm: algorithm,
                error: nil,
                needsOffload: true,
                statusDetail: "Not offloaded — would be copied"
            )
        }
        results = skipped + pendingResults
        totalFiles = skipped.count + pending.count
        currentFile = totalFiles
        alreadyOffloadedCount = skipped.count
        currentPhase = "Check complete"
        isProcessing = false
        isPaused = false
        currentFileName = nil
        fileProgress = 1.0
        transferSpeed = 0
        averageSpeed = 0
        totalBytesTransferred = 0
        totalBytesExpected = 0
    }

    private func beginCopy(skipped: [OffloadResult], pending: [OffloadSource], destinationPath path: String, algorithm: HashAlgorithm) {
        let destURL = URL(fileURLWithPath: path)
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let dateFolder = destURL.appendingPathComponent(dateFormatter.string(from: Date()))

        do {
            try fileManager.createDirectory(at: dateFolder, withIntermediateDirectories: true)
        } catch {
            results = [OffloadResult(fileName: "Error", success: false, fileSize: 0, hash: "", algorithm: algorithm, error: error.localizedDescription)]
            return
        }

        saveRecentDestination(path)

        isProcessing = true
        isPaused = false
        isCancelled = false
        results = skipped
        totalFiles = skipped.count + pending.count
        currentFile = skipped.count
        alreadyOffloadedCount = skipped.count
        fileProgress = 0
        transferSpeed = 0
        averageSpeed = 0
        totalBytesTransferred = 0
        totalBytesExpected = pending.reduce(Int64(0)) { $0 + $1.size }

        guard !pending.isEmpty else {
            currentPhase = "Complete"
            isProcessing = false
            return
        }

        let chunkSz = chunkSize

        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            let startTime = Date()

            for source in pending {
                if await MainActor.run(body: { self.isCancelled }) { break }
                await self.waitForResume()
                if await MainActor.run(body: { self.isCancelled }) { break }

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

                    let sourceHash = try await self.hashAsync(for: sourceURL, chunkSize: chunkSz, algorithm: algorithm)

                    if await MainActor.run(body: { self.isCancelled }) { break }
                    await self.waitForResume()
                    if await MainActor.run(body: { self.isCancelled }) { break }

                    await MainActor.run {
                        self.currentPhase = "Copying..."
                        self.fileProgress = 0
                    }

                    try await self.chunkedCopy(from: sourceURL, to: destFileURL, fileSize: fileSize, chunkSize: chunkSz)

                    if await MainActor.run(body: { self.isCancelled }) { break }
                    await self.waitForResume()
                    if await MainActor.run(body: { self.isCancelled }) { break }

                    await MainActor.run {
                        self.currentPhase = "Verifying..."
                        self.fileProgress = 0
                    }

                    let destHash = try await self.hashAsync(for: destFileURL, chunkSize: chunkSz, algorithm: algorithm)

                    let elapsed = Date().timeIntervalSince(startTime)
                    let transferred = await MainActor.run { self.totalBytesTransferred }
                    let avg = elapsed > 0 ? Double(transferred) / elapsed : 0

                    await MainActor.run {
                        self.averageSpeed = avg
                        if sourceHash == destHash {
                            // Record the verified hash beside the copy so a
                            // future offload can skip it without re-hashing.
                            writeStoredHash(sourceHash, for: destFileURL, algorithm: algorithm)
                            self.results.append(OffloadResult(
                                fileName: source.relativePath,
                                success: true,
                                fileSize: fileSize,
                                hash: sourceHash,
                                algorithm: algorithm,
                                error: nil
                            ))
                        } else {
                            self.results.append(OffloadResult(
                                fileName: source.relativePath,
                                success: false,
                                fileSize: fileSize,
                                hash: sourceHash,
                                algorithm: algorithm,
                                error: "\(algorithm.rawValue) mismatch"
                            ))
                            try? FileManager.default.removeItem(at: destFileURL)
                        }
                    }
                } catch {
                    // A failed copy can leave a partial file behind; remove it so
                    // the next run doesn't mistake it for a completed offload.
                    try? FileManager.default.removeItem(at: destFileURL)
                    if await MainActor.run(body: { self.isCancelled }) { break }
                    await MainActor.run {
                        self.results.append(OffloadResult(
                            fileName: source.relativePath,
                            success: false,
                            fileSize: 0,
                            hash: "",
                            algorithm: algorithm,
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

    /// Pure hash used during duplicate preflight — no UI updates or progress.
    nonisolated private func hashFile(at url: URL, algorithm: HashAlgorithm) async throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var md5 = Insecure.MD5()
        var sha = SHA256()
        var xxh = XXHash64()
        while true {
            let chunk = try autoreleasepool { try handle.read(upToCount: chunkSize) }
            guard let chunk, !chunk.isEmpty else { break }
            switch algorithm {
            case .md5: md5.update(data: chunk)
            case .xxh64: xxh.update(chunk)
            case .sha256: sha.update(data: chunk)
            }
        }
        return digestString(for: algorithm, md5: &md5, sha: &sha, xxh: &xxh)
    }

    /// Explicitly nonisolated: hashing reads the whole file off the main thread.
    nonisolated private func hashAsync(for url: URL, chunkSize: Int, algorithm: HashAlgorithm) async throws -> String {
        let fileHandle = try FileHandle(forReadingFrom: url)
        defer { try? fileHandle.close() }

        var md5 = Insecure.MD5()
        var sha = SHA256()
        var xxh = XXHash64()
        var bytesRead: Int64 = 0
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 1

        while true {
            if await MainActor.run(body: { self.isCancelled }) { throw CancellationError() }
            let chunk = try autoreleasepool { try fileHandle.read(upToCount: chunkSize) }
            guard let chunk, !chunk.isEmpty else { break }
            switch algorithm {
            case .md5: md5.update(data: chunk)
            case .xxh64: xxh.update(chunk)
            case .sha256: sha.update(data: chunk)
            }
            bytesRead += Int64(chunk.count)
            let progress = Double(bytesRead) / Double(max(1, fileSize))
            await MainActor.run { self.fileProgress = progress }
        }

        if await MainActor.run(body: { self.isCancelled }) { throw CancellationError() }
        return digestString(for: algorithm, md5: &md5, sha: &sha, xxh: &xxh)
    }

    nonisolated private func digestString(
        for algorithm: HashAlgorithm,
        md5: inout Insecure.MD5,
        sha: inout SHA256,
        xxh: inout XXHash64
    ) -> String {
        switch algorithm {
        case .md5: return md5.finalize().map { String(format: "%02x", $0) }.joined()
        case .xxh64: return hexDigest(xxh.finalize())
        case .sha256: return sha.finalize().map { String(format: "%02x", $0) }.joined()
        }
    }

    /// Explicitly nonisolated: chunk reads and writes stay off the main thread.
    nonisolated private func chunkedCopy(from source: URL, to dest: URL, fileSize: Int64, chunkSize: Int) async throws {
        let sourceHandle = try FileHandle(forReadingFrom: source)
        defer { try? sourceHandle.close() }

        FileManager.default.createFile(atPath: dest.path, contents: nil)
        let destHandle = try FileHandle(forWritingTo: dest)
        defer { try? destHandle.close() }

        var bytesCopied: Int64 = 0
        var lastSpeedCheck = Date()
        var lastBytesForSpeed: Int64 = 0

        while true {
            if await MainActor.run(body: { self.isCancelled }) {
                try? FileManager.default.removeItem(at: dest)
                throw CancellationError()
            }

            while await MainActor.run(body: { self.isPaused && !self.isCancelled }) {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if await MainActor.run(body: { self.isCancelled }) {
                try? FileManager.default.removeItem(at: dest)
                throw CancellationError()
            }

            let chunk = try autoreleasepool { try sourceHandle.read(upToCount: chunkSize) }
            guard let chunk, !chunk.isEmpty else { break }

            do {
                try autoreleasepool { try destHandle.write(contentsOf: chunk) }
            } catch {
                try? FileManager.default.removeItem(at: dest)
                throw error
            }

            bytesCopied += Int64(chunk.count)
            let progress = Double(bytesCopied) / Double(max(1, fileSize))

            let now = Date()
            let interval = now.timeIntervalSince(lastSpeedCheck)
            let currentBytesTotal = await MainActor.run { self.totalBytesTransferred }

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

        await MainActor.run { self.fileProgress = 1.0 }
    }

    nonisolated private func waitForResume() async {
        while await MainActor.run(body: { self.isPaused && !self.isCancelled }) {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}
