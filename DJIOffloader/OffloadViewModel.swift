//
//  OffloadViewModel.swift
//  DJIOffloader
//

import SwiftUI
import UniformTypeIdentifiers
import CryptoKit

struct OffloadResult: Identifiable {
    let id = UUID()
    let fileName: String
    let success: Bool
    let fileSize: Int64
    let md5Hash: String
    let error: String?
}

@MainActor
class OffloadViewModel: ObservableObject {
    @Published var sourceFiles: [String] = []
    @Published var sourceURLs: [URL] = []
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

    private let fileManager = FileManager.default
    private let recentDestinationsKey = "recentDestinations"
    private var isCancelled = false
    private let chunkSize = 4 * 1024 * 1024

    func selectSourceFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Select a folder containing DJI footage"

        if panel.runModal() == .OK, let url = panel.url {
            let videoExtensions = ["mp4", "mov", "m4v", "avi", "mkv", "dvh"]
            if let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: nil) {
                var files: [URL] = []
                for case let fileURL as URL in enumerator {
                    if videoExtensions.contains(fileURL.pathExtension.lowercased()) {
                        files.append(fileURL)
                    }
                }
                sourceURLs = files
                sourceFiles = files.map { $0.lastPathComponent }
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

        if panel.runModal() == .OK {
            sourceURLs = panel.urls
            sourceFiles = panel.urls.map { $0.lastPathComponent }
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
        }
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

    func startOffloading() {
        guard !sourceURLs.isEmpty, !destinationPath.isEmpty else { return }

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

        isProcessing = true
        isPaused = false
        isCancelled = false
        results = []
        totalFiles = sourceURLs.count
        currentFile = 0
        fileProgress = 0
        transferSpeed = 0
        averageSpeed = 0
        totalBytesTransferred = 0
        totalBytesExpected = sourceURLs.reduce(0) { total, url in
            total + ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0)
        }

        let urls = sourceURLs
        let chunkSz = chunkSize

        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            let startTime = Date()

            for (index, sourceURL) in urls.enumerated() {
                if await self.isCancelled { break }
                await self.waitForResume()
                if await self.isCancelled { break }

                let fileSize = (try? FileManager.default.attributesOfItem(atPath: sourceURL.path)[.size] as? Int64) ?? 0

                await MainActor.run {
                    self.currentFile = index + 1
                    self.currentFileName = sourceURL.lastPathComponent
                    self.currentPhase = "Hashing source..."
                    self.fileProgress = 0
                }

                let destFileURL = dateFolder.appendingPathComponent(sourceURL.lastPathComponent)
                do {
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
                            self.results.append(OffloadResult(fileName: sourceURL.lastPathComponent, success: true, fileSize: fileSize, md5Hash: sourceMD5, error: nil))
                        } else {
                            self.results.append(OffloadResult(fileName: sourceURL.lastPathComponent, success: false, fileSize: fileSize, md5Hash: sourceMD5, error: "MD5 mismatch"))
                        }
                    }
                } catch {
                    if await self.isCancelled { break }
                    await MainActor.run {
                        self.results.append(OffloadResult(fileName: sourceURL.lastPathComponent, success: false, fileSize: 0, md5Hash: "", error: error.localizedDescription))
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

            try autoreleasepool {
                try destHandle.write(contentsOf: chunk)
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
