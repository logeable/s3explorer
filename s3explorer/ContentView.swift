//
//  ContentView.swift
//  s3explorer
//
//  Created by 李小龙 on 2026/5/18.
//

import AVKit
import QuickLook
import QuickLookUI
import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = S3BrowserViewModel()
    @State private var previewURL: URL?
    @State private var showingProfileEditor = false
    @State private var draftProfile = S3Profile()
    @State private var profileEditorTitle = "Connection Profile"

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
            ConnectionProfileEditor(title: profileEditorTitle, profile: $draftProfile) {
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
            if !viewModel.hasProfiles {
                createProfile()
            }
        }
        .task(id: viewModel.selectedEntryID) {
            guard let entry = viewModel.selectedEntry else {
                viewModel.inlinePreviewState = .empty
                return
            }
            await viewModel.loadInlinePreview(for: entry)
        }
    }

    private var sidebar: some View {
        List {
            Section("Profiles") {
                if viewModel.profiles.isEmpty {
                    Button {
                        createProfile()
                    } label: {
                        Label("New Profile", systemImage: "plus")
                    }
                } else {
                    ForEach(viewModel.profiles) { profile in
                        Button {
                            Task { await viewModel.selectProfile(profile) }
                        } label: {
                            Label {
                                Text(profile.displayName)
                            } icon: {
                                Image(systemName: profile.id == viewModel.profile.id ? "checkmark.circle.fill" : "externaldrive")
                            }
                        }
                        .contextMenu {
                            Button("Edit Profile") {
                                editProfile(profile)
                            }
                            Button("Delete Profile", role: .destructive) {
                                guard ProfileDeletionConfirmation.shouldDelete(profile) else {
                                    return
                                }
                                Task { await viewModel.deleteProfile(profile) }
                            }
                        }
                    }
                }

                Button {
                    createProfile()
                } label: {
                    Label("Add Profile", systemImage: "plus")
                }

                if viewModel.hasProfiles {
                    Button {
                        editProfile(viewModel.profile)
                    } label: {
                        Label("Edit Selected", systemImage: "slider.horizontal.3")
                    }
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
                Section("Transfers") {
                    ForEach(viewModel.downloadJobs) { job in
                        DownloadJobRow(job: job)
                            .contextMenu {
                                Button("Show in Finder") {
                                    viewModel.revealDownload(job)
                                }
                                .disabled(job.direction != .download || job.destinationPath == nil)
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
                    Text(viewModel.hasProfiles ? "Complete the selected profile before browsing objects." : "Create a profile before browsing objects.")
                } actions: {
                    Button(viewModel.hasProfiles ? "Edit Profile" : "Create Profile") {
                        if viewModel.hasProfiles {
                            editProfile(viewModel.profile)
                        } else {
                            createProfile()
                        }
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
                .overlay(alignment: .bottom) {
                    if viewModel.searchText.isEmpty && viewModel.hasUsableConnection {
                        Button {
                            Task { await viewModel.uploadFiles() }
                        } label: {
                            Label("Upload Files", systemImage: "doc.badge.plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(viewModel.isLoading)
                        .padding(.bottom, 42)
                    }
                }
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

            Menu {
                Button {
                    Task { await viewModel.uploadFiles() }
                } label: {
                    Label("Upload Files", systemImage: "doc.badge.plus")
                }

                Button {
                    Task { await viewModel.uploadFolder() }
                } label: {
                    Label("Upload Folder", systemImage: "folder.badge.plus")
                }
            } label: {
                Label("Upload", systemImage: "square.and.arrow.up")
            }
            .help("Upload to current path")
            .disabled(!viewModel.hasUsableConnection || viewModel.isLoading)

            if let selectedEntry = viewModel.selectedEntry {
                Divider()
                    .frame(height: 22)

                SelectedObjectActionsMenu(
                    entry: selectedEntry,
                    open: { Task { await viewModel.open(selectedEntry) } },
                    preview: { Task { previewURL = await preview(selectedEntry) } },
                    download: { Task { await download(selectedEntry) } },
                    share: { Task { await share(selectedEntry) } },
                    copyKey: { viewModel.copySelectedKey() },
                    delete: { Task { await delete(selectedEntry) } }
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
        ObjectTableView(
            entries: viewModel.filteredEntries,
            selection: $viewModel.selectedEntryID,
            onActivate: { entry in
                Task { await activate(entry) }
            },
            onPreview: { entry in
                Task { previewURL = await preview(entry) }
            },
            onDownload: { entry in
                Task { await download(entry) }
            },
            onShare: { entry in
                Task { await share(entry) }
            },
            onCopyKey: { entry in
                viewModel.selectedEntryID = entry.id
                viewModel.copySelectedKey()
            },
            onDelete: { entry in
                Task { await delete(entry) }
            }
        )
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
                        share: { Task { await share(entry) } },
                        delete: { Task { await delete(entry) } }
                    )

                    Divider()

                    InlinePreviewPanel(
                        entry: entry,
                        state: viewModel.inlinePreviewState,
                        copyPreview: { viewModel.copyInlinePreview() },
                        openExternalPreview: { Task { previewURL = await preview(entry) } }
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

    private func createProfile() {
        profileEditorTitle = "New Profile"
        draftProfile = viewModel.newProfileDraft()
        showingProfileEditor = true
    }

    private func editProfile(_ profile: S3Profile) {
        profileEditorTitle = "Edit Profile"
        draftProfile = profile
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

    private func delete(_ entry: S3Entry) async {
        viewModel.selectedEntryID = entry.id
        await viewModel.deleteSelected()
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
    let delete: () -> Void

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
            Button("Delete", role: .destructive, action: delete)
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
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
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

            Button(role: .destructive, action: delete) {
                Label("Delete", systemImage: "trash")
            }
            .buttonStyle(.bordered)
        }
        .disabled(isLoading)
    }
}

struct InlinePreviewPanel: View {
    let entry: S3Entry
    let state: InlinePreviewState
    let copyPreview: () -> Void
    let openExternalPreview: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Preview")
                    .font(.headline)
                Spacer()
                if !entry.isFolder {
                    Button(action: copyPreview) {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canCopy)

                    Button(action: openExternalPreview) {
                        Label("Open Preview", systemImage: "eye")
                    }
                    .buttonStyle(.bordered)
                }
            }

            previewBody
                .frame(maxWidth: .infinity, minHeight: 220)
                .background(.background)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(.quaternary)
                        .allowsHitTesting(false)
                }
        }
    }

    private var canCopy: Bool {
        if case .ready(let entryID, _) = state {
            return entryID == entry.id
        }
        return false
    }

    @ViewBuilder
    private var previewBody: some View {
        switch state {
        case .empty:
            placeholder("Select an object to preview.", systemImage: "doc")
        case .folder:
            placeholder("Folders are represented by prefixes in S3.", systemImage: "folder")
        case .loading(let entryID):
            if entryID == entry.id {
                ProgressView("Loading preview")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                placeholder("Preparing preview.", systemImage: "hourglass")
            }
        case .ready(let entryID, let url):
            if entryID == entry.id {
                if entry.isInlineMediaPreview {
                    InlineMediaPreview(url: url)
                } else {
                    InlineQuickLookPreview(url: url)
                }
            } else {
                placeholder("Preparing preview.", systemImage: "hourglass")
            }
        case .unsupported(let message):
            placeholder(message, systemImage: "eye.slash")
        case .failed(let message):
            placeholder(message, systemImage: "exclamationmark.triangle")
        }
    }

    private func placeholder(_ message: String, systemImage: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct InlineMediaPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let playerView = AVPlayerView()
        playerView.controlsStyle = .inline
        playerView.showsFullScreenToggleButton = true
        playerView.player = AVPlayer(url: url)
        return playerView
    }

    func updateNSView(_ playerView: AVPlayerView, context: Context) {
        guard context.coordinator.url != url else {
            playerView.controlsStyle = .inline
            return
        }

        context.coordinator.url = url
        playerView.player = AVPlayer(url: url)
        playerView.controlsStyle = .inline
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }

    final class Coordinator {
        var url: URL

        init(url: URL) {
            self.url = url
        }
    }
}

struct InlineQuickLookPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let previewView = QLPreviewView(frame: .zero, style: .normal)
        previewView?.autostarts = false
        previewView?.previewItem = url as NSURL
        return previewView ?? QLPreviewView()
    }

    func updateNSView(_ previewView: QLPreviewView, context: Context) {
        previewView.autostarts = false
        previewView.previewItem = url as NSURL
        previewView.refreshPreviewItem()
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
            return job.direction == .upload ? "arrow.up.circle" : "arrow.down.circle"
        case .completed:
            return "checkmark.circle"
        case .failed:
            return "exclamationmark.triangle"
        }
    }
}

struct ConnectionProfileEditor: View {
    let title: String
    @Binding var profile: S3Profile
    let onConnect: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title)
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
                Button("Save") {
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

enum ProfileDeletionConfirmation {
    @MainActor
    static func shouldDelete(_ profile: S3Profile) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Delete \(profile.displayName)?"
        alert.informativeText = "This removes the connection profile from this Mac. It does not delete any S3 objects."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete Profile")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}

#Preview {
    ContentView()
}
