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
                        SidebarActionRow(title: "New Profile", systemImage: "plus.circle")
                    }
                } else {
                    ForEach(viewModel.profiles) { profile in
                        Button {
                            Task { await viewModel.selectProfile(profile) }
                        } label: {
                            ProfileSidebarRow(profile: profile, isSelected: profile.id == viewModel.profile.id)
                        }
                        .buttonStyle(.plain)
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
                    SidebarActionRow(title: "Add Profile", systemImage: "plus.circle")
                }
            }

            if viewModel.hasUsableConnection {
                Section("Locations") {
                    Button {
                        Task { await viewModel.goTo(prefix: "") }
                    } label: {
                        LocationSidebarRow(
                            title: viewModel.bucketName.isEmpty ? "Bucket Root" : viewModel.bucketName,
                            subtitle: "Root",
                            systemImage: "shippingbox"
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            if !viewModel.favorites.isEmpty {
                Section("Favorites") {
                    ForEach(viewModel.favorites) { favorite in
                        Button {
                            Task { await viewModel.goTo(prefix: favorite.prefix) }
                        } label: {
                            LocationSidebarRow(
                                title: favorite.name,
                                subtitle: favorite.prefix.isEmpty ? "/" : "/" + favorite.prefix.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
                                systemImage: "folder"
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Remove from Favorites", role: .destructive) {
                                viewModel.removeFavorite(favorite)
                            }
                        }
                    }
                }
            }

            if !viewModel.downloadJobs.isEmpty {
                Section {
                    ForEach(viewModel.downloadJobs) { job in
                        TransferSidebarRow(job: job)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if viewModel.canRevealDownload(job) {
                                    viewModel.revealDownload(job)
                                }
                            }
                            .contextMenu {
                                Button("Show in Finder") {
                                    viewModel.revealDownload(job)
                                }
                                .disabled(!viewModel.canRevealDownload(job))

                                Button("Copy Detail") {
                                    viewModel.copyTransferDetail(job)
                                }

                                Divider()

                                Button("Remove from History", role: .destructive) {
                                    viewModel.removeTransfer(job)
                                }
                            }
                    }
                } header: {
                    TransferSectionHeader(
                        canClear: viewModel.hasFinishedTransfers,
                        clearFinished: viewModel.clearFinishedTransfers
                    )
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Buckets")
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
                ContentUnavailableView {
                    Label(
                        viewModel.searchText.isEmpty ? "No Objects" : "No Matches",
                        systemImage: viewModel.searchText.isEmpty ? "tray" : "magnifyingglass"
                    )
                } description: {
                    Text(viewModel.searchText.isEmpty ? "Upload files to this path to get started." : "Try a different search.")
                } actions: {
                    if viewModel.searchText.isEmpty {
                        Button {
                            Task { await viewModel.uploadFiles() }
                        } label: {
                            Label("Upload Files", systemImage: "doc.badge.plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(viewModel.isLoading)

                        Button {
                            Task { await viewModel.uploadFolder() }
                        } label: {
                            Label("Upload Folder", systemImage: "folder.badge.plus")
                        }
                        .buttonStyle(.bordered)
                        .disabled(viewModel.isLoading)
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
        HStack(spacing: 10) {
            ControlGroup {
                Button {
                    Task { await viewModel.goBack() }
                } label: {
                    Image(systemName: "chevron.left")
                }
                .help("Back")
                .disabled(!viewModel.canGoBack || viewModel.isLoading)

                Button {
                    Task { await viewModel.goForward() }
                } label: {
                    Image(systemName: "chevron.right")
                }
                .help("Forward")
                .disabled(!viewModel.canGoForward || viewModel.isLoading)
            }

            ControlGroup {
                Button {
                    Task { await viewModel.goUp() }
                } label: {
                    Image(systemName: "chevron.up")
                }
                .help("Go to parent folder")
                .disabled(!viewModel.canGoUp || viewModel.isLoading)

                Button {
                    Task { await viewModel.loadCurrentPrefix() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Refresh")
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!viewModel.hasUsableConnection || viewModel.isLoading)
            }

            BreadcrumbBar(items: viewModel.breadcrumbItems) { prefix in
                Task { await viewModel.goTo(prefix: prefix) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer()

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

            BrowserOptionsMenu(
                canAddFavorite: !viewModel.favorites.contains { $0.prefix == viewModel.currentPrefix },
                canUseConnection: viewModel.hasUsableConnection,
                isLoading: viewModel.isLoading,
                sortKey: viewModel.sortKey,
                sortDirection: viewModel.sortDirection,
                addFavorite: viewModel.addCurrentPathToFavorites,
                editProfile: { editProfile(viewModel.profile) },
                downloadCurrentFolder: { Task { await viewModel.downloadCurrentFolder() } },
                toggleSort: viewModel.toggleSort
            )
            .disabled(!viewModel.hasUsableConnection || viewModel.isLoading)
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private var objectTable: some View {
        ObjectTableView(
            entries: viewModel.filteredEntries,
            selection: $viewModel.selectedEntryID,
            sortKey: viewModel.sortKey,
            sortDirection: viewModel.sortDirection,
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
            },
            onSort: viewModel.toggleSort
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

            if viewModel.runningTransferCount > 0 {
                Label("\(viewModel.runningTransferCount) active", systemImage: "arrow.up.arrow.down.circle")
                    .foregroundStyle(.secondary)

                Divider()
                    .frame(height: 14)
            } else if viewModel.failedTransferCount > 0 {
                Label("\(viewModel.failedTransferCount) failed", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)

                Divider()
                    .frame(height: 14)
            }

            if let selectedEntry = viewModel.selectedEntry {
                HStack(spacing: 4) {
                    Image(systemName: selectedEntry.systemImage)
                    Text(selectedEntry.displayName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: 220, alignment: .trailing)

                Divider()
                    .frame(height: 14)
            }

            if !viewModel.searchText.isEmpty {
                Text("\(viewModel.filteredEntries.count) of \(viewModel.entries.count) matches")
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
                VStack(alignment: .leading, spacing: 20) {
                    InspectorHeader(entry: entry)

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

                    MetadataSection(entry: entry) {
                        viewModel.copySelectedKey()
                    }

                    Spacer(minLength: 0)
                }
                .padding(22)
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

struct ProfileSidebarRow: View {
    let profile: S3Profile
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isSelected ? "externaldrive.fill" : "externaldrive")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(profile.displayName)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(profile.connection.bucket.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Not configured" : profile.connection.bucket)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.accentColor)
                    .imageScale(.small)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

struct LocationSidebarRow: View {
    let title: String
    let subtitle: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.blue)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

struct SidebarActionRow: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.vertical, 2)
    }
}

struct BreadcrumbBar: View {
    let items: [(title: String, prefix: String)]
    let action: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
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
                    .font(.callout.weight(index == items.count - 1 ? .semibold : .regular))
                    .foregroundStyle(index == items.count - 1 ? .primary : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background {
                        if index == items.count - 1 {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(.quaternary)
                        }
                    }
                    .lineLimit(1)
                }
            }
            .padding(.vertical, 1)
        }
    }
}

struct BrowserOptionsMenu: View {
    let canAddFavorite: Bool
    let canUseConnection: Bool
    let isLoading: Bool
    let sortKey: S3EntrySort
    let sortDirection: SortDirection
    let addFavorite: () -> Void
    let editProfile: () -> Void
    let downloadCurrentFolder: () -> Void
    let toggleSort: (S3EntrySort) -> Void

    var body: some View {
        Menu {
            Menu {
                ForEach(S3EntrySort.allCases, id: \.self) { key in
                    Button {
                        toggleSort(key)
                    } label: {
                        Label(title(for: key), systemImage: image(for: key))
                    }
                }
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }

            Button(action: addFavorite) {
                Label("Add Current Path to Favorites", systemImage: "star")
            }
            .disabled(!canAddFavorite || !canUseConnection || isLoading)

            Button(action: downloadCurrentFolder) {
                Label("Download Current Path as ZIP", systemImage: "archivebox")
            }
            .disabled(!canUseConnection || isLoading)

            Divider()

            Button(action: editProfile) {
                Label("Edit Profile", systemImage: "slider.horizontal.3")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .help("More actions")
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

struct InspectorHeader: View {
    let entry: S3Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: entry.systemImage)
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(entry.isFolder ? .blue : .secondary)
                    .frame(width: 44, height: 44)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.displayName)
                        .font(.title3.weight(.semibold))
                        .lineLimit(3)
                    Text(entry.isFolder ? "Prefix" : entry.size.byteCountText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text(entry.key)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .lineLimit(3)
                .truncationMode(.middle)
        }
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
        VStack(alignment: .leading, spacing: 9) {
            ViewThatFits(in: .horizontal) {
                primaryActionsHorizontal
                primaryActionsVertical
            }
            .buttonStyle(.bordered)

            Button(role: .destructive, action: delete) {
                Label("Delete", systemImage: "trash")
            }
            .buttonStyle(.bordered)
        }
        .disabled(isLoading)
    }

    private var primaryActionsHorizontal: some View {
        HStack(spacing: 8) {
            primaryActionButtons
        }
    }

    private var primaryActionsVertical: some View {
        VStack(alignment: .leading, spacing: 8) {
            primaryActionButtons
        }
    }

    @ViewBuilder
    private var primaryActionButtons: some View {
            if entry.isFolder {
                Button(action: open) {
                    Label("Open", systemImage: "folder")
                }
            } else {
                Button(action: preview) {
                    Label("Quick Look", systemImage: "eye")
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
}

struct MetadataSection: View {
    let entry: S3Entry
    let copyKey: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Details")
                .font(.headline)

            VStack(spacing: 0) {
                MetadataRow(title: "Kind", value: entry.isFolder ? "Folder Prefix" : "Object")
                if !entry.isFolder {
                    Divider()
                    MetadataRow(title: "Size", value: entry.size.byteCountText)
                }
                if let lastModified = entry.lastModified {
                    Divider()
                    MetadataRow(title: "Modified", value: lastModified.listText)
                }
                if let eTag = entry.eTag {
                    Divider()
                    MetadataRow(title: "ETag", value: eTag, selectable: true)
                }
            }
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Button(action: copyKey) {
                Label("Copy Key", systemImage: "doc.on.doc")
            }
            .buttonStyle(.bordered)
        }
    }
}

struct MetadataRow: View {
    let title: String
    let value: String
    var selectable = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)

            if selectable {
                Text(value)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(value)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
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
            placeholder(message, systemImage: "eye.slash") {
                Button(action: openExternalPreview) {
                    Label("Quick Look", systemImage: "eye")
                }
                .buttonStyle(.bordered)
            }
        case .failed(let message):
            placeholder(message, systemImage: "exclamationmark.triangle")
        }
    }

    private func placeholder(_ message: String, systemImage: String) -> some View {
        placeholder(message, systemImage: systemImage, action: EmptyView.init)
    }

    private func placeholder<Action: View>(
        _ message: String,
        systemImage: String,
        @ViewBuilder action: () -> Action
    ) -> some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            action()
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

struct TransferSectionHeader: View {
    let canClear: Bool
    let clearFinished: () -> Void

    var body: some View {
        HStack {
            Text("Transfers")
            Spacer()
            Button(action: clearFinished) {
                Image(systemName: "checkmark.circle")
                    .imageScale(.small)
            }
            .buttonStyle(.plain)
            .help("Clear finished transfers")
            .disabled(!canClear)
        }
    }
}

struct TransferSidebarRow: View {
    let job: DownloadJob

    var body: some View {
        HStack(spacing: 10) {
            if job.status == .running {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 22)
            } else {
                Image(systemName: systemImage)
                    .foregroundStyle(color)
                    .frame(width: 22)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(job.title)
                    .font(.callout)
                    .lineLimit(1)
                Text(job.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            Text(statusText)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(color)
        }
        .padding(.vertical, 3)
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

    private var statusText: String {
        switch job.status {
        case .running:
            return job.direction == .upload ? "Uploading" : "Downloading"
        case .completed:
            return "Done"
        case .failed:
            return "Failed"
        }
    }

    private var color: Color {
        switch job.status {
        case .running:
            return .accentColor
        case .completed:
            return .green
        case .failed:
            return .red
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
