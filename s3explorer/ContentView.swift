//
//  ContentView.swift
//  s3explorer
//
//  Created by 李小龙 on 2026/5/18.
//

import QuickLook
import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = S3BrowserViewModel()
    @State private var previewURL: URL?

    var body: some View {
        NavigationSplitView {
            connectionSidebar
                .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 380)
        } content: {
            objectList
                .navigationSplitViewColumnWidth(min: 420, ideal: 560)
        } detail: {
            detailPanel
        }
        .quickLookPreview($previewURL)
        .alert("S3 Explorer", isPresented: errorBinding) {
            Button("OK", role: .cancel) {
                viewModel.errorMessage = nil
            }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    private var connectionSidebar: some View {
        Form {
            Section("Connection") {
                TextField("Endpoint", text: $viewModel.connection.endpoint)
                    .textContentType(.URL)
                TextField("Region", text: $viewModel.connection.region)
                TextField("Bucket", text: $viewModel.connection.bucket)
                TextField("Access Key ID", text: $viewModel.connection.accessKeyID)
                SecureField("Secret Access Key", text: $viewModel.connection.secretAccessKey)
                TextField("Session Token", text: $viewModel.connection.sessionToken, axis: .vertical)
                    .lineLimit(2...4)
                Toggle("Path-style endpoint", isOn: $viewModel.connection.usePathStyle)
            }

            Section {
                Button {
                    Task { await viewModel.connectAndLoad() }
                } label: {
                    Label("Connect", systemImage: "bolt.horizontal")
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isLoading)
            }

            Section("Current Location") {
                LabeledContent("Bucket", value: viewModel.connection.bucket.isEmpty ? "-" : viewModel.connection.bucket)
                LabeledContent("Path", value: viewModel.breadcrumbText)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("S3 Explorer")
    }

    private var objectList: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()

            if viewModel.isLoading && viewModel.entries.isEmpty {
                ProgressView(viewModel.statusText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.entries.isEmpty {
                ContentUnavailableView(
                    "No Objects",
                    systemImage: "tray",
                    description: Text("Connect to a bucket or refresh the current folder.")
                )
            } else {
                List(viewModel.entries, selection: $viewModel.selectedEntryID) { entry in
                    ObjectRow(entry: entry)
                        .tag(entry.id)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            viewModel.selectedEntryID = entry.id
                            Task { await viewModel.openSelected() }
                        }
                }
            }

            Divider()
            HStack {
                if viewModel.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(viewModel.statusText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .font(.footnote)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .navigationTitle(viewModel.breadcrumbText)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button {
                Task { await viewModel.goUp() }
            } label: {
                Label("Up", systemImage: "arrow.up")
            }
            .disabled(!viewModel.canGoUp || viewModel.isLoading)

            Button {
                Task { await viewModel.loadCurrentPrefix() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(viewModel.isLoading)

            Spacer()

            Button {
                Task { await viewModel.downloadCurrentFolder() }
            } label: {
                Label("Download Folder", systemImage: "archivebox")
            }
            .disabled(viewModel.isLoading)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
        .padding(10)
    }

    @ViewBuilder
    private var detailPanel: some View {
        if let entry = viewModel.selectedEntry {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: entry.systemImage)
                        .font(.system(size: 34))
                        .foregroundStyle(entry.isFolder ? .blue : .secondary)
                        .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.displayName)
                            .font(.title3)
                            .fontWeight(.semibold)
                            .lineLimit(2)
                        Text(entry.key)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                }

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                    GridRow {
                        Text("Type").foregroundStyle(.secondary)
                        Text(entry.isFolder ? "Folder" : "Object")
                    }
                    if !entry.isFolder {
                        GridRow {
                            Text("Size").foregroundStyle(.secondary)
                            Text(entry.size.byteCountText)
                        }
                    }
                    if let lastModified = entry.lastModified {
                        GridRow {
                            Text("Modified").foregroundStyle(.secondary)
                            Text(lastModified.listText)
                        }
                    }
                    if let eTag = entry.eTag {
                        GridRow {
                            Text("ETag").foregroundStyle(.secondary)
                            Text(eTag)
                                .textSelection(.enabled)
                        }
                    }
                }
                .font(.callout)

                HStack {
                    if entry.isFolder {
                        Button {
                            Task { await viewModel.openSelected() }
                        } label: {
                            Label("Open", systemImage: "folder")
                        }
                    } else {
                        Button {
                            Task {
                                previewURL = await viewModel.previewSelected()
                            }
                        } label: {
                            Label("Preview", systemImage: "eye")
                        }
                    }

                    Button {
                        Task { await viewModel.downloadSelected() }
                    } label: {
                        Label(entry.isFolder ? "Download ZIP" : "Download", systemImage: "square.and.arrow.down")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isLoading)

                if !entry.isFolder {
                    HStack {
                        Button {
                            Task { await viewModel.prepareShare() }
                        } label: {
                            Label("Prepare Share", systemImage: "square.and.arrow.up")
                        }
                        .disabled(viewModel.isLoading)

                        if let shareURL = viewModel.shareURL {
                            ShareLink(item: shareURL) {
                                Label("Share", systemImage: "person.crop.circle.badge.plus")
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ContentUnavailableView(
                "Select an Object",
                systemImage: "doc.text.magnifyingglass",
                description: Text("Choose a file or folder from the current bucket path.")
            )
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.errorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    viewModel.errorMessage = nil
                }
            }
        )
    }
}

struct ObjectRow: View {
    let entry: S3Entry

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: entry.systemImage)
                .foregroundStyle(entry.isFolder ? .blue : .secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.displayName)
                    .lineLimit(1)
                Text(entry.key)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            if entry.isFolder {
                Text("Folder")
                    .foregroundStyle(.secondary)
            } else {
                Text(entry.size.byteCountText)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if let lastModified = entry.lastModified {
                Text(lastModified.listText)
                    .foregroundStyle(.secondary)
                    .frame(width: 132, alignment: .trailing)
            }
        }
        .font(.callout)
        .padding(.vertical, 4)
    }
}

#Preview {
    ContentView()
}
