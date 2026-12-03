//
//  ContentView.swift
//  CopyCatOffloader
//

import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = OffloadViewModel()

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 20) {
                    headerView

                    sourceSelectionView

                    Divider()

                    destinationSelectionView

                    Divider()

                    if !viewModel.sourceFiles.isEmpty && !viewModel.isPreparing {
                        resumeStatusView
                    }

                    if viewModel.isPreparing {
                        preparingView
                    } else {
                        actionButtons
                    }

                    if viewModel.isProcessing || viewModel.currentPhase == "Complete" || viewModel.currentPhase == "Cancelled" || viewModel.currentPhase == "Check complete" {
                        progressView
                    }

                    if !viewModel.results.isEmpty {
                        resultsView
                    }
                }
                .padding()
            }
            .navigationTitle("CopyCat Offloader")
            .frame(minWidth: 650, minHeight: 750)
            .onAppear {
                viewModel.loadRecentDestinations()
                viewModel.destinationPathChanged()
            }
            .onChange(of: viewModel.destinationPath) { _, _ in
                viewModel.destinationPathChanged()
            }
        }
    }

    private var headerCatImage: NSImage? {
        guard let url = Bundle.main.url(forResource: "HeaderCat", withExtension: "png") else { return nil }
        return NSImage(contentsOf: url)
    }

    private var headerView: some View {
        VStack(spacing: 8) {
            if let cat = headerCatImage {
                Image(nsImage: cat)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 60)
                    .shadow(radius: 2)
            } else {
                Image(systemName: "camera.fill")
                    .font(.system(size: 48))
                    .foregroundColor(.blue)
            }

            Text("CopyCat Offloader")
                .font(.title2)
                .fontWeight(.semibold)

            Text("Offload any camera files and their sidecars, verifying every copy with a checksum")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 16)
    }

    private var sourceSelectionView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Source Files")
                .font(.headline)

            HStack(spacing: 12) {
                Button("Select Folder") {
                    viewModel.selectSourceFolder()
                }
                .buttonStyle(.bordered)
                .tint(.blue)

                Button("Select Videos") {
                    viewModel.selectVideos()
                }
                .buttonStyle(.bordered)
            }

            if !viewModel.sourceFiles.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        Text("Selected Files (\(viewModel.sourceFiles.count)):")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        ForEach(viewModel.sourceFiles.prefix(10), id: \.self) { file in
                            Text(file)
                                .font(.caption)
                                .lineLimit(1)
                        }

                        if viewModel.sourceFiles.count > 10 {
                            Text("+ \(viewModel.sourceFiles.count - 10) more files")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding()
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(8)
                }
                .frame(maxHeight: 150)
            }
        }
        .padding()
        .background(Color(NSColor.textBackgroundColor))
        .cornerRadius(12)
    }

    private var destinationSelectionView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Destination Folder")
                .font(.headline)

            HStack {
                TextField("Select destination folder...", text: $viewModel.destinationPath)
                    .textFieldStyle(.roundedBorder)
                    .disabled(viewModel.isProcessing)

                Button("Browse...") {
                    viewModel.selectDestinationFolder()
                }
                .buttonStyle(.bordered)
                .tint(.green)
                .disabled(viewModel.isProcessing)
            }

            if !viewModel.recentDestinations.isEmpty {
                Text("Recent Destinations:")
                    .font(.caption)
                    .foregroundColor(.secondary)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(viewModel.recentDestinations.prefix(5), id: \.self) { path in
                            Button(action: {
                                viewModel.destinationPath = path
                            }) {
                                Text(path)
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                            .foregroundColor(.blue)
                        }
                    }
                }
                .frame(maxHeight: 80)
            }
        }
        .padding()
        .background(Color(NSColor.textBackgroundColor))
        .cornerRadius(12)
    }

    private var resumeStatusView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Skip files already offloaded", isOn: $viewModel.skipExistingFiles)
                .toggleStyle(.checkbox)
                .disabled(viewModel.isProcessing)
                .onChange(of: viewModel.skipExistingFiles) { _, _ in
                    viewModel.destinationPathChanged()
                }

            Picker("Hash algorithm", selection: $viewModel.hashAlgorithm) {
                ForEach(HashAlgorithm.allCases) { algorithm in
                    Text(algorithm.rawValue).tag(algorithm)
                }
            }
            .pickerStyle(.segmented)
            .disabled(viewModel.isProcessing)
            .onChange(of: viewModel.hashAlgorithm) { _, _ in
                viewModel.destinationPathChanged()
            }

            Picker("Duplicate check", selection: $viewModel.duplicateMode) {
                ForEach(DuplicateCheckMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!viewModel.skipExistingFiles || viewModel.isProcessing)
            .onChange(of: viewModel.duplicateMode) { _, _ in
                viewModel.destinationPathChanged()
            }

            if viewModel.skipExistingFiles && viewModel.alreadyOffloadedCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .foregroundColor(.blue)
                    Text("\(viewModel.alreadyOffloadedCount) of \(viewModel.selectedFileCount) files are already at the destination and will be skipped")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            if viewModel.skipExistingFiles && viewModel.duplicateMode == .storedHash {
                Picker("Verification", selection: $viewModel.verifyDepth) {
                    ForEach(StoredHashVerifyDepth.allCases) { depth in
                        Text(depth.rawValue).tag(depth)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(viewModel.isProcessing)

                Text(viewModel.verifyDepth == .full
                     ? "Hashes the card file and the existing copy, then compares both with the stored hash. Slowest, but catches changes on either side."
                     : "Hashes the card file and compares it with the stored hash before skipping. The destination archive is not re-read.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding()
        .background(Color(NSColor.textBackgroundColor))
        .cornerRadius(12)
    }

    private var preparingView: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(Color.blue.opacity(0.25), lineWidth: 6)
                    .frame(width: 62, height: 62)
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .accentColor))
                    .scaleEffect(1.7)
            }

            Text("Getting everything ready")
                .font(.headline)

            Text(viewModel.preparationMessage)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            Text("This runs in the background, so the app stays responsive.")
                .font(.caption2)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 20)
        .padding(.horizontal)
        .frame(maxWidth: .infinity)
        .background(Color(NSColor.textBackgroundColor))
        .cornerRadius(12)
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            Button(action: {
                viewModel.checkDuplicates()
            }) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle")
                    Text("Check Files (no copying)")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .buttonStyle(.bordered)
            .tint(.blue)
            .disabled(viewModel.sourceFiles.isEmpty || viewModel.destinationPath.isEmpty || viewModel.isProcessing || viewModel.isPreparing)
            .frame(maxWidth: 400)

            offloadButton
        }
    }

    private var offloadButton: some View {
        Button(action: {
            viewModel.startOffloading()
        }) {
            HStack {
                if viewModel.isProcessing {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle())
                }

                Text(viewModel.isProcessing ? "Offloading..." : "Start Offload")
                    .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding()
        }
        .buttonStyle(.borderedProminent)
        .tint(.green)
        .disabled(viewModel.sourceFiles.isEmpty || viewModel.destinationPath.isEmpty || viewModel.isProcessing || viewModel.isPreparing)
        .frame(maxWidth: 400)
    }

    private var phaseExplanation: String {
        switch viewModel.currentPhase {
        case "Hashing source...":
            return "Reading the whole file to build its checksum before copying — this is disk-intensive and happens before each transfer."
        case "Copying...":
            return "Writing the file in small chunks and measuring transfer speed."
        case "Verifying...":
            return "Hashing the copy and comparing it with the source checksum to confirm the file arrived intact."
        case "Check complete":
            return "Read-only check — nothing was copied. Blue files are already offloaded; orange files would still be copied."
        default:
            return "Working in the background — the app stays responsive while this runs."
        }
    }

    private var progressView: some View {
        VStack(spacing: 16) {
            HStack {
                Text(viewModel.isPaused ? "Paused" : viewModel.currentPhase == "Complete" ? "Complete" : viewModel.currentPhase == "Check complete" ? "Check complete" : viewModel.currentPhase == "Cancelled" ? "Cancelled" : "Processing Files...")
                    .font(.headline)
                    .foregroundColor(viewModel.isPaused ? .orange : viewModel.currentPhase == "Cancelled" ? .red : .primary)

                Spacer()

                if viewModel.isProcessing {
                    controlButtons
                }
            }

            if viewModel.isProcessing {
                Text(phaseExplanation)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(spacing: 8) {
                ProgressView(value: Double(viewModel.currentFile) / Double(max(1, viewModel.totalFiles)))
                    .progressViewStyle(LinearProgressViewStyle())

                HStack {
                    Text("File \(viewModel.currentFile) of \(viewModel.totalFiles)")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Spacer()

                    Text(formatBytes(viewModel.totalBytesTransferred))
                        .font(.caption)
                        .foregroundColor(.secondary)

                    if viewModel.totalBytesExpected > 0 {
                        Text("/ \(formatBytes(viewModel.totalBytesExpected))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }

            if viewModel.isProcessing, let currentFile = viewModel.currentFileName {
                VStack(spacing: 6) {
                    HStack {
                        if !viewModel.currentPhase.isEmpty {
                            Text(viewModel.currentPhase)
                                .font(.caption)
                                .fontWeight(.medium)
                                .foregroundColor(.blue)
                        }

                        Spacer()

                        if viewModel.transferSpeed > 0 {
                            Text(formatSpeed(viewModel.transferSpeed))
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundColor(.green)
                        }
                    }

                    ProgressView(value: viewModel.fileProgress)
                        .progressViewStyle(LinearProgressViewStyle())
                        .tint(viewModel.currentPhase == "Verifying..." ? .orange : .blue)

                    HStack {
                        Text(currentFile)
                            .font(.caption2)
                            .lineLimit(1)
                            .foregroundColor(.secondary)

                        Spacer()

                        Text("\(Int(viewModel.fileProgress * 100))%")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.top, 4)
            }

            if viewModel.averageSpeed > 0 && !viewModel.isProcessing {
                HStack {
                    Text("Average speed:")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(formatSpeed(viewModel.averageSpeed))
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundColor(.green)
                }
            }
        }
        .padding()
        .background(Color(NSColor.textBackgroundColor))
        .cornerRadius(12)
    }

    private var controlButtons: some View {
        HStack(spacing: 8) {
            Button(action: {
                if viewModel.isPaused {
                    viewModel.resume()
                } else {
                    viewModel.pause()
                }
            }) {
                HStack(spacing: 4) {
                    Image(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
                    Text(viewModel.isPaused ? "Resume" : "Pause")
                        .font(.caption)
                }
            }
            .buttonStyle(.bordered)
            .tint(viewModel.isPaused ? .green : .orange)
            .controlSize(.small)

            Button(action: {
                viewModel.cancel()
            }) {
                HStack(spacing: 4) {
                    Image(systemName: "xmark.circle.fill")
                    Text("Cancel")
                        .font(.caption)
                }
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .controlSize(.small)
        }
    }

    private var resultsView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Results")
                    .font(.headline)

                Spacer()

                let skippedCount = viewModel.results.filter(\.wasSkipped).count
                let copiedCount = viewModel.results.filter { $0.success && !$0.wasSkipped }.count
                let pendingCount = viewModel.results.filter(\.needsOffload).count
                let failCount = viewModel.results.filter { !$0.success && !$0.needsOffload }.count
                HStack(spacing: 12) {
                    Label("\(copiedCount)", systemImage: "checkmark.circle.fill")
                        .foregroundColor(.green)
                        .font(.caption)
                    if skippedCount > 0 {
                        Label("\(skippedCount)", systemImage: "arrow.clockwise.circle.fill")
                            .foregroundColor(.blue)
                            .font(.caption)
                    }
                    if pendingCount > 0 {
                        Label("\(pendingCount)", systemImage: "arrow.up.circle")
                            .foregroundColor(.orange)
                            .font(.caption)
                    }
                    if failCount > 0 {
                        Label("\(failCount)", systemImage: "xmark.circle.fill")
                            .foregroundColor(.red)
                            .font(.caption)
                    }
                }
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(viewModel.results, id: \.fileName) { result in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: result.needsOffload ? "arrow.up.circle" : result.wasSkipped ? "arrow.clockwise.circle.fill" : result.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundColor(result.needsOffload ? .orange : result.wasSkipped ? .blue : result.success ? .green : .red)
                                .font(.title3)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(result.fileName)
                                    .font(.caption)
                                    .lineLimit(1)

                                if result.needsOffload || result.wasSkipped {
                                    Text(result.statusDetail ?? (result.wasSkipped ? "Already offloaded — skipped" : "Not offloaded — would be copied"))
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                } else if !result.success {
                                    Text(result.error ?? "Unknown error")
                                        .font(.caption2)
                                        .foregroundColor(.red)
                                } else {
                                    HStack(spacing: 12) {
                                        Text("Size: \(formatFileSize(result.fileSize))")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)

                                        Text("\(result.algorithm.rawValue): \(result.hash.prefix(16))...")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 200)
        }
        .padding()
        .background(Color(NSColor.textBackgroundColor))
        .cornerRadius(12)
    }

    private func formatFileSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB, .useGB, .useTB]
        return formatter.string(fromByteCount: bytes)
    }

    private func formatSpeed(_ bytesPerSecond: Double) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB, .useGB]
        let str = formatter.string(fromByteCount: Int64(bytesPerSecond))
        return "\(str)/s"
    }
}

#Preview {
    ContentView()
}
