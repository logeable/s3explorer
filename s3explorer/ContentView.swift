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
    @State private var showingProfileEditor = false
    @State private var draftProfile = S3Profile()

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 320)
        } content: {
            browser
                .navigationSplitViewColumnWidth(min: 520, ideal: 720)
        } detail: {
            inspector
                .navigationSplitViewColumnWidth(min: 280, ideal: 340, max: 440)
        }
        .quickLookPreview($previewURL)
        .sheet(isPresented: $showingProfileEditor) {
            ConnectionProfileEditor(profile: $draftProfile) {
                showingProfileEditor = false
                Task { await viewModel.saveProfileAndLoad(draftProfile) }
            }
        }
        .alert("S3 Explorer", isPresented: errorBinding) {
            Button("OK", role: .cancel) {
                viewModel.errorMessage = nil
            }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .task {
            if !viewModel.hasUsableConnection {
                editProfile()
            }
        }
    }

    private var sidebar: some View {
        List {
            Section("Connection") {
                Button {
                    if viewModel.hasUsableConnection {
                        Task { await viewModel.loadCurrentPrefix() }
                    } else {
                        editProfile()
                    }
                } label: {
                    Label(viewModel.profile.displayName, systemImage: viewModel.hasUsableConnection ? "externaldrive.connected.to.line.below" : "externaldrive.badge.questionmark")
                }

                Button {
                    editProfile()
                } label: {
                    Label("Edit Profile", systemImage: "slider.horizontal.3")
                }
            }

            if viewModel.hasUsableConnection {
                Section("Locations") {
                    Button {
                        Task { await viewModel.goTo(prefix: "") }
                    } label: {
                        Label(viewModel.bucketName.isEmpty ? "Bucket Root" : viewModel.bucketName, systemImage: "shippingbox")
                    }

                    Button {
                        viewModel.addCurrentPathToFavorites()
                    } label: {
                        Label("Add Current Path", systemImage: "star")
                    }
                    .disabled(viewModel.favorites.contains { $0.prefix == viewModel.currentPrefix })
                }
            }

            if !viewModel.favorites.isEmpty {
                Section("Favorites") {
                    ForEach(viewModel.favorites) { favorite in
                        Button {
                            Task { await viewModel.goTo(prefix: favorite.prefix) }
                        } label: {
                            Label(favorite.name, systemImage: "folder")
                        }
                        .contextMenu {
                            Button("Remove from Favorites", role: .destructive) {
                                viewModel.removeFavorite(favorite)
                            }
                        }
                    }
                }
            }

            if !viewModel.downloadJobs.isEmpty {
                Section("Downloads") {
                    ForEach(viewModel.downloadJobs) { job in
                        DownloadJobRow(job: job)
                            .contextMenu {
                                Button("Show in Finder") {
                                    viewModel.revealDownload(job)
                                }
                                .disabled(job.destinationPath == nil)
                            }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("S3 Explorer")
    }

    private var browser: some View {
        VStack(spacing: 0) {
            browserToolbar
            Divider()

            if !viewModel.hasUsableConnection {
                ContentUnavailableView {
                    Label("No Connection", systemImage: "externaldrive.badge.questionmark")
                } description: {
                    Text("Create a profile before browsing objects.")
                } actions: {
                    Button("Create Profile") {
                        editProfile()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.isLoading && viewModel.entries.isEmpty {
                ProgressView(viewModel.statusText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.filteredEntries.isEmpty {
                ContentUnavailableView(
                    viewModel.searchText.isEmpty ? "No Objects" : "No Matches",
                    systemImage: viewModel.searchText.isEmpty ? "tray" : "magnifyingglass",
                    description: Text(viewModel.searchText.isEmpty ? "This path is empty." : "Try a different search.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                objectTable
            }

            Divider()
            statusBar
        }
        .navigationTitle(viewModel.breadcrumbText)
        .searchable(text: $viewModel.searchText, placement: .toolbar, prompt: "Search current path")
    }

    private var browserToolbar: some View {
        HStack(spacing: 8) {
            Button {
                Task { await viewModel.goUp() }
            } label: {
                Label("Up", systemImage: "chevron.up")
            }
            .help("Go to parent folder")
            .disabled(!viewModel.canGoUp || viewModel.isLoading)

            Button {
                Task { await viewModel.loadCurrentPrefix() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .help("Refresh")
            .keyboardShortcut("r", modifiers: .command)
            .disabled(!viewModel.hasUsableConnection || viewModel.isLoading)

            Divider()
                .frame(height: 22)

            BreadcrumbBar(items: viewModel.breadcrumbItems) { prefix in
                Task { await viewModel.goTo(prefix: prefix) }
            }

            Spacer()

            SortMenu(
                sortKey: viewModel.sortKey,
                sortDirection: viewModel.sortDirection,
                toggle: viewModel.toggleSort
            )

            if let selectedEntry = viewModel.selectedEntry {
                Divider()
                    .frame(height: 22)

                SelectedObjectActionsMenu(
                    entry: selectedEntry,
                    open: { Task { await viewModel.open(selectedEntry) } },
                    preview: { Task { previewURL = await preview(selectedEntry) } },
                    download: { Task { await download(selectedEntry) } },
                    share: { Task { await share(selectedEntry) } },
                    copyKey: { viewModel.copySelectedKey() }
                )
            }

            Button {
                Task { await viewModel.downloadCurrentFolder() }
            } label: {
                Label("Download ZIP", systemImage: "archivebox")
            }
            .help("Download current path as ZIP")
            .disabled(!viewModel.hasUsableConnection || viewModel.isLoading)
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var objectTable: some View {
        Table(viewModel.filteredEntries, selection: $viewModel.selectedEntryID) {
            TableColumn("Name") { entry in
                objectCell(entry: entry) {
                    HStack(spacing: 8) {
                        Image(systemName: entry.systemImage)
                            .foregroundStyle(entry.isFolder ? .blue : .secondary)
                            .frame(width: 18)
                        Text(entry.displayName)
                            .lineLimit(1)
                    }
                }
            }
            .width(min: 220, ideal: 320)

            TableColumn("Size") { entry in
                objectCell(entry: entry, alignment: .trailing) {
                    Text(entry.isFolder ? "--" : entry.size.byteCountText)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .width(min: 90, ideal: 110, max: 140)

            TableColumn("Modified") { entry in
                objectCell(entry: entry) {
                    Text(entry.lastModified?.listText ?? "--")
                        .foregroundStyle(.secondary)
                }
            }
            .width(min: 140, ideal: 160, max: 190)

            TableColumn("Type") { entry in
                objectCell(entry: entry) {
                    Text(entry.isFolder ? "Folder" : (entry.fileExtension.isEmpty ? "Object" : entry.fileExtension.uppercased()))
                        .foregroundStyle(.secondary)
                }
            }
            .width(min: 80, ideal: 100, max: 130)
        }
    }

    private func objectCell<Content: View>(
        entry: S3Entry,
        alignment: Alignment = .leading,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(maxWidth: .infinity, minHeight: 22, alignment: alignment)
            .contentShape(Rectangle())
            .onTapGesture {
                viewModel.selectedEntryID = entry.id
            }
            .onTapGesture(count: 2) {
                Task { await activate(entry) }
            }
            .contextMenu {
                ObjectContextMenu(
                    entry: entry,
                    preview: { Task { previewURL = await preview(entry) } },
                    open: { Task { await viewModel.open(entry) } },
                    download: { Task { await download(entry) } },
                    share: { Task { await share(entry) } },
                    copyKey: {
                        viewModel.selectedEntryID = entry.id
                        viewModel.copySelectedKey()
                    }
                )
            }
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            if viewModel.isLoading {
                ProgressView()
                    .controlSize(.small)
            }

            Text(viewModel.statusText)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)

            Spacer()

            if !viewModel.searchText.isEmpty {
                Text("\(viewModel.filteredEntries.count) matches")
                    .foregroundStyle(.secondary)
            } else if viewModel.hasUsableConnection {
                Text("\(viewModel.entries.count) items")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    @ViewBuilder
    private var inspector: some View {
        if let entry = viewModel.selectedEntry {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: entry.systemImage)
                            .font(.system(size: 42))
                            .foregroundStyle(entry.isFolder ? .blue : .secondary)
                            .frame(width: 56, height: 56)

                        VStack(alignment: .leading, spacing: 5) {
                            Text(entry.displayName)
                                .font(.title3)
                                .fontWeight(.semibold)
                                .lineLimit(3)
                            Text(entry.key)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }

                    InspectorActions(
                        entry: entry,
                        isLoading: viewModel.isLoading,
                        open: { Task { await viewModel.open(entry) } },
                        preview: { Task { previewURL = await preview(entry) } },
                        download: { Task { await download(entry) } },
                        share: { Task { await share(entry) } }
                    )

                    Divider()

                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                        GridRow {
                            Text("Kind").foregroundStyle(.secondary)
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

                    Button {
                        viewModel.copySelectedKey()
                    } label: {
                        Label("Copy Key", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)

                    Spacer(minLength: 0)
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        } else {
            ContentUnavailableView(
                "Select an Object",
                systemImage: "sidebar.right",
                description: Text("Metadata, preview actions, and sharing appear here.")
            )
        }
    }

    private func editProfile() {
        draftProfile = viewModel.profile
        showingProfileEditor = true
    }

    private func download(_ entry: S3Entry) async {
        viewModel.selectedEntryID = entry.id
        await viewModel.downloadSelected()
    }

    private func activate(_ entry: S3Entry) async {
        viewModel.selectedEntryID = entry.id
        if entry.isFolder {
            await viewModel.open(entry)
        } else {
            previewURL = await viewModel.previewSelected()
        }
    }

    private func preview(_ entry: S3Entry) async -> URL? {
        viewModel.selectedEntryID = entry.id
        return await viewModel.previewSelected()
    }

    private func share(_ entry: S3Entry) async {
        viewModel.selectedEntryID = entry.id
        guard let url = await viewModel.prepareShareURL(for: entry) else {
            return
        }
        SharePresenter.share(url: url)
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

struct BreadcrumbBar: View {
    let items: [(title: String, prefix: String)]
    let action: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    Button(item.title) {
                        action(item.prefix)
                    }
                    .buttonStyle(.plain)
                    .lineLimit(1)
                }
            }
        }
    }
}

struct SortMenu: View {
    let sortKey: S3EntrySort
    let sortDirection: SortDirection
    let toggle: (S3EntrySort) -> Void

    var body: some View {
        Menu {
            ForEach(S3EntrySort.allCases, id: \.self) { key in
                Button {
                    toggle(key)
                } label: {
                    Label(title(for: key), systemImage: image(for: key))
                }
            }
        } label: {
            Label("Sort", systemImage: sortDirection == .ascending ? "arrow.up.arrow.down" : "arrow.down.arrow.up")
        }
        .help("Sort objects")
    }

    private func title(for key: S3EntrySort) -> String {
        let title: String
        switch key {
        case .name:
            title = "Name"
        case .size:
            title = "Size"
        case .modified:
            title = "Modified"
        case .type:
            title = "Type"
        }

        guard key == sortKey else {
            return title
        }

        return title + (sortDirection == .ascending ? " Ascending" : " Descending")
    }

    private func image(for key: S3EntrySort) -> String {
        key == sortKey ? "checkmark" : "circle"
    }
}

struct SelectedObjectActionsMenu: View {
    let entry: S3Entry
    let open: () -> Void
    let preview: () -> Void
    let download: () -> Void
    let share: () -> Void
    let copyKey: () -> Void

    var body: some View {
        Menu {
            if entry.isFolder {
                Button("Open", action: open)
                Button("Download as ZIP", action: download)
            } else {
                Button("Preview", action: preview)
                Button("Download", action: download)
                Button("Share", action: share)
            }

            Divider()
            Button("Copy Key", action: copyKey)
        } label: {
            Label("Actions", systemImage: "ellipsis.circle")
        }
        .help("Actions for selected object")
    }
}

struct InspectorActions: View {
    let entry: S3Entry
    let isLoading: Bool
    let open: () -> Void
    let preview: () -> Void
    let download: () -> Void
    let share: () -> Void

    var body: some View {
        HStack {
            if entry.isFolder {
                Button(action: open) {
                    Label("Open", systemImage: "folder")
                }
            } else {
                Button(action: preview) {
                    Label("Preview", systemImage: "eye")
                }
            }

            Button(action: download) {
                Label(entry.isFolder ? "Download ZIP" : "Download", systemImage: "square.and.arrow.down")
            }

            if !entry.isFolder {
                Button(action: share) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
        }
        .buttonStyle(.borderedProminent)
        .disabled(isLoading)
    }
}

struct ObjectContextMenu: View {
    let entry: S3Entry
    let preview: () -> Void
    let open: () -> Void
    let download: () -> Void
    let share: () -> Void
    let copyKey: () -> Void

    var body: some View {
        if entry.isFolder {
            Button("Open", action: open)
            Button("Download as ZIP", action: download)
        } else {
            Button("Preview", action: preview)
            Button("Download", action: download)
            Button("Share", action: share)
        }

        Divider()
        Button("Copy Key", action: copyKey)
    }
}

struct DownloadJobRow: View {
    let job: DownloadJob

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(job.title, systemImage: systemImage)
                .lineLimit(1)
            Text(job.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var systemImage: String {
        switch job.status {
        case .running:
            return "arrow.down.circle"
        case .completed:
            return "checkmark.circle"
        case .failed:
            return "exclamationmark.triangle"
        }
    }
}

struct ConnectionProfileEditor: View {
    @Binding var profile: S3Profile
    let onConnect: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Connection Profile")
                .font(.title2)
                .fontWeight(.semibold)

            Form {
                Section {
                    TextField("Profile Name", text: $profile.name)
                    TextField("Endpoint", text: $profile.connection.endpoint)
                        .textContentType(.URL)
                    TextField("Region", text: $profile.connection.region)
                    TextField("Bucket", text: $profile.connection.bucket)
                }

                Section {
                    TextField("Access Key ID", text: $profile.connection.accessKeyID)
                    SecureField("Secret Access Key", text: $profile.connection.secretAccessKey)
                    TextField("Session Token", text: $profile.connection.sessionToken, axis: .vertical)
                        .lineLimit(2...4)
                    Toggle("Use path-style endpoint", isOn: $profile.connection.usePathStyle)
                }
            }
            .formStyle(.grouped)

            HStack {
                Text("Secrets are currently stored with the profile on this Mac.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                Button("Connect") {
                    onConnect()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!profile.connection.isUsable)
            }
        }
        .padding(24)
        .frame(width: 520, height: 560)
    }
}

#Preview {
    ContentView()
}
