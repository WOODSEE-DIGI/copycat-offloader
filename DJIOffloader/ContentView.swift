//
//  ContentView.swift
//  DJIOffloader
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

                    offloadButton

                    if viewModel.isProcessing || viewModel.currentPhase == "Complete" || viewModel.currentPhase == "Cancelled" {
                        progressView
                    }

                    if !viewModel.results.isEmpty {
                        resultsView
                    }
                }
                .padding()
            }
            .navigationTitle("DJI Camera Offloader")
            .frame(minWidth: 650, minHeight: 750)
            .onAppear {
                viewModel.loadRecentDestinations()
            }
        }
    }

    private var headerView: some View {
        VStack(spacing: 8) {
            Image(systemName: "camera.fill")
                .font(.system(size: 48))
                .foregroundColor(.blue)

            Text("DJI Camera Offloader")
                .font(.title2)
                .fontWeight(.semibold)

            Text("Securely offload and verify your DJI footage with MD5 checksums")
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
        .disabled(viewModel.sourceFiles.isEmpty || viewModel.destinationPath.isEmpty || viewModel.isProcessing)
        .frame(maxWidth: 400)
    }

    private var progressView: some View {
        VStack(spacing: 16) {
            HStack {
                Text(viewModel.isPaused ? "Paused" : viewModel.currentPhase == "Complete" ? "Complete" : viewModel.currentPhase == "Cancelled" ? "Cancelled" : "Processing Files...")
                    .font(.headline)
                    .foregroundColor(viewModel.isPaused ? .orange : viewModel.currentPhase == "Cancelled" ? .red : .primary)

                Spacer()

                if viewModel.isProcessing {
                    controlButtons
                }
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

                let successCount = viewModel.results.filter(\.success).count
                let failCount = viewModel.results.filter { !$0.success }.count
                HStack(spacing: 12) {
                    Label("\(successCount)", systemImage: "checkmark.circle.fill")
                        .foregroundColor(.green)
                        .font(.caption)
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
                            Image(systemName: result.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundColor(result.success ? .green : .red)
                                .font(.title3)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(result.fileName)
                                    .font(.caption)
                                    .lineLimit(1)

                                if !result.success {
                                    Text(result.error ?? "Unknown error")
                                        .font(.caption2)
                                        .foregroundColor(.red)
                                } else {
                                    HStack(spacing: 12) {
                                        Text("Size: \(formatFileSize(result.fileSize))")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)

                                        Text("MD5: \(result.md5Hash.prefix(16))...")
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
