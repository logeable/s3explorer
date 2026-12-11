//
//  ContentView.swift
//  s3explorer
//
//  Created by 李小龙 on 2026/5/18.
//

import AVKit
import AppKit
import QuickLook
import QuickLookUI
import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = S3BrowserViewModel()
    @State private var previewURL: URL?
    @State private var showingProfileEditor = false
    @State private var draftProfile = S3Profile()
    @State private var profileEditorTitle = "Connection Profile"
    @State private var isTransferTrayExpanded = true
    @State private var downloadLinkEntry: S3Entry?
    @State private var showingPathJump = false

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
        .sheet(item: $downloadLinkEntry) { entry in
            DownloadLinkEditor(entry: entry) { expiresIn in
                viewModel.createDownloadLink(for: entry, expiresIn: expiresIn)
            }
        }
        .sheet(isPresented: $showingPathJump) {
            PathJumpSheet(isLoading: viewModel.isLoading) { path in
                showingPathJump = false
                Task { await viewModel.openPath(path) }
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
            } else {
                await viewModel.connectSelectedProfileIfNeeded()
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
            Section {
                ProfileSelectorCard(
                    profile: viewModel.profile,
                    profiles: viewModel.profiles,
                    isConnected: viewModel.hasLoadedCurrentPrefix && !viewModel.currentLoadFailed,
                    select: { profile in Task { await viewModel.selectProfile(profile) } },
                    edit: { editProfile(viewModel.profile) },
                    clone: { cloneProfile(viewModel.profile) },
                    delete: {
                        let profile = viewModel.profile
                        guard ProfileDeletionConfirmation.shouldDelete(profile) else {
                            return
                        }
                        Task { await viewModel.deleteProfile(profile) }
                    },
                    add: createProfile
                )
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

            if !viewModel.recentEntries.isEmpty {
                Section("Recent") {
                    ForEach(viewModel.recentEntries) { entry in
                        Button {
                            Task { await viewModel.openRecent(entry) }
                        } label: {
                            LocationSidebarRow(
                                title: entry.displayName,
                                subtitle: entry.parentPrefix.isEmpty ? "/" : "/" + entry.parentPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
                                systemImage: entry.systemImage,
                                tint: .secondary
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("")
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
            } else if viewModel.currentLoadFailed && viewModel.entries.isEmpty {
                ContentUnavailableView {
                    Label("Couldn’t Load Bucket", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text("Check the selected profile or try connecting again.")
                } actions: {
                    Button {
                        Task { await viewModel.loadCurrentPrefix() }
                    } label: {
                        Label("Retry", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.isLoading)

                    Button("Edit Profile") {
                        editProfile(viewModel.profile)
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !viewModel.hasLoadedCurrentPrefix || (viewModel.isLoading && viewModel.entries.isEmpty) {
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
                    } else {
                        Button {
                            Task { await viewModel.clearSearch() }
                        } label: {
                            Label("Clear Search", systemImage: "xmark.circle")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                objectTable
            }

            if !viewModel.downloadJobs.isEmpty {
                Divider()
                TransferTray(
                    jobs: viewModel.downloadJobs,
                    isExpanded: $isTransferTrayExpanded,
                    runningCount: viewModel.runningTransferCount,
                    failedCount: viewModel.failedTransferCount,
                    canClear: viewModel.hasFinishedTransfers,
                    canReveal: { viewModel.canRevealDownload($0) },
                    reveal: { viewModel.revealDownload($0) },
                    copyDetail: { viewModel.copyTransferDetail($0) },
                    remove: { viewModel.removeTransfer($0) },
                    clearFinished: viewModel.clearFinishedTransfers
                )
            }

            Divider()
            statusBar
        }
        .navigationTitle("")
        .onExitCommand {
            if !viewModel.searchText.isEmpty {
                Task { await viewModel.clearSearch() }
            }
        }
    }

    private var browserToolbar: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                expandedToolbarControls
                compactToolbarControls
                minimalToolbarControls
            }
            .buttonStyle(.bordered)
            .padding(.horizontal, 12)
            .padding(.top, 7)
            .padding(.bottom, 6)

            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(width: 18)

                BreadcrumbBar(items: viewModel.breadcrumbItems) { prefix in
                    Task { await viewModel.goTo(prefix: prefix) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    showingPathJump = true
                } label: {
                    Image(systemName: "arrow.turn.down.right")
                }
                .buttonStyle(.plain)
                .help("Go to Path…")
                .disabled(!viewModel.hasUsableConnection || viewModel.isLoading)
            }
            .padding(.horizontal, 12)
            .padding(.top, 2)
            .padding(.bottom, 7)
        }
        .background(.bar)
    }

    private var expandedToolbarControls: some View {
        HStack(spacing: 8) {
            toolbarNavigationControls
            toolbarLocationControls

            Spacer(minLength: 16)

            toolbarSearchField(width: 220)
            toolbarScopePicker
            batchActions
            toolbarUploadMenu(prominent: true)
            toolbarOptionsMenu
        }
    }

    private var compactToolbarControls: some View {
        HStack(spacing: 8) {
            toolbarNavigationControls
            toolbarLocationControls

            Spacer(minLength: 10)

            toolbarSearchField(width: 180)
            toolbarScopeMenu
            batchActions
            toolbarUploadMenu(prominent: false)
            toolbarOptionsMenu
        }
    }

    private var minimalToolbarControls: some View {
        HStack(spacing: 8) {
            toolbarNavigationControls

            Spacer(minLength: 8)

            toolbarSearchField(width: 150)
            batchActions
            toolbarCompactActionsMenu
        }
    }

    private var toolbarNavigationControls: some View {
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
        .fixedSize()
    }

    @ViewBuilder
    private var batchActions: some View {
        if viewModel.selectedEntries.count > 1 {
            Menu {
                Button {
                    Task { await viewModel.downloadSelectedEntries() }
                } label: {
                    Label("Download Selected Items…", systemImage: "arrow.down.circle")
                }

                Button(role: .destructive) {
                    Task { await viewModel.deleteSelectedEntries() }
                } label: {
                    Label("Delete Selected Items…", systemImage: "trash")
                }
            } label: {
                Label("\(viewModel.selectedEntries.count) Selected", systemImage: "checkmark.circle")
            }
            .help("Batch actions for selected items")
            .disabled(viewModel.isLoading)
            .fixedSize()
        }
    }

    private var toolbarLocationControls: some View {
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
        .fixedSize()
    }

    private func toolbarSearchField(width: CGFloat) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search objects", text: $viewModel.searchText)
                .textFieldStyle(.plain)

            if !viewModel.searchText.isEmpty {
                Button {
                    Task { await viewModel.clearSearch() }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.hierarchical)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Clear search")
                .keyboardShortcut(.escape, modifiers: [])
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(width: width)
        .background(.background, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(.quaternary)
        }
        .layoutPriority(1)
    }

    private var toolbarScopePicker: some View {
        Picker("", selection: Binding(
            get: { viewModel.listScope },
            set: { scope in Task { await viewModel.setListScope(scope) } }
        )) {
            Text("Path").tag(S3ListScope.currentPath)
            Text("Recursive").tag(S3ListScope.recursive)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .frame(width: 132)
        .controlSize(.small)
        .disabled(!viewModel.hasUsableConnection || viewModel.isLoading)
        .fixedSize()
    }

    private var toolbarScopeMenu: some View {
        Menu {
            Button {
                Task { await viewModel.setListScope(.currentPath) }
            } label: {
                Label("Current Path", systemImage: viewModel.listScope == .currentPath ? "checkmark" : "folder")
            }

            Button {
                Task { await viewModel.setListScope(.recursive) }
            } label: {
                Label("Recursive", systemImage: viewModel.listScope == .recursive ? "checkmark" : "point.3.connected.trianglepath.dotted")
            }
        } label: {
            Label(viewModel.listScope == .recursive ? "Recursive" : "Path", systemImage: "list.bullet")
                .labelStyle(.iconOnly)
        }
        .help(viewModel.listScope == .recursive ? "Recursive listing" : "Current path listing")
        .disabled(!viewModel.hasUsableConnection || viewModel.isLoading)
        .fixedSize()
    }

    @ViewBuilder
    private func toolbarUploadMenu(prominent: Bool) -> some View {
        if prominent {
            Menu {
                uploadMenuItems
            } label: {
                Label("Upload", systemImage: "square.and.arrow.up")
            }
            .help("Upload to current path")
            .disabled(!viewModel.hasUsableConnection || viewModel.isLoading)
            .buttonStyle(.borderedProminent)
            .fixedSize()
        } else {
            Menu {
                uploadMenuItems
            } label: {
                Label("Upload", systemImage: "square.and.arrow.up")
                    .labelStyle(.iconOnly)
            }
            .help("Upload to current path")
            .disabled(!viewModel.hasUsableConnection || viewModel.isLoading)
            .buttonStyle(.bordered)
            .fixedSize()
        }
    }

    @ViewBuilder
    private var uploadMenuItems: some View {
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
    }

    private var toolbarOptionsMenu: some View {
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
        .fixedSize()
    }

    private var toolbarCompactActionsMenu: some View {
        Menu {
            Button {
                Task { await viewModel.goUp() }
            } label: {
                Label("Go to Parent Folder", systemImage: "chevron.up")
            }
            .disabled(!viewModel.canGoUp || viewModel.isLoading)

            Button {
                Task { await viewModel.loadCurrentPrefix() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(!viewModel.hasUsableConnection || viewModel.isLoading)

            Divider()

            Menu {
                Button {
                    Task { await viewModel.setListScope(.currentPath) }
                } label: {
                    Label("Current Path", systemImage: viewModel.listScope == .currentPath ? "checkmark" : "folder")
                }

                Button {
                    Task { await viewModel.setListScope(.recursive) }
                } label: {
                    Label("Recursive", systemImage: viewModel.listScope == .recursive ? "checkmark" : "point.3.connected.trianglepath.dotted")
                }
            } label: {
                Label("Listing Scope", systemImage: "list.bullet")
            }

            uploadMenuItems

            Divider()

            BrowserOptionsMenuItems(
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
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .help("More actions")
        .fixedSize()
    }

    private var objectTable: some View {
        ObjectTableView(
            entries: viewModel.filteredEntries,
            selection: Binding(
                get: { viewModel.selectedEntryIDs },
                set: { ids in
                    viewModel.selectedEntryID = ids.last
                    viewModel.selectedEntryIDs = ids
                }
            ),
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
            onCreateDownloadLink: { entry in
                configureDownloadLink(for: entry)
            },
            onCopyKey: { entry in
                viewModel.selectedEntryID = entry.id
                viewModel.copySelectedKey()
            },
            onDelete: { entry in
                Task { await delete(entry) }
            },
            onDownloadSelected: { Task { await viewModel.downloadSelectedEntries() } },
            onDeleteSelected: { Task { await viewModel.deleteSelectedEntries() } },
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
                VStack(alignment: .leading, spacing: 16) {
                    InspectorHeader(entry: entry)

                    InspectorActions(
                        entry: entry,
                        isLoading: viewModel.isLoading,
                        open: { Task { await viewModel.open(entry) } },
                        preview: { Task { previewURL = await preview(entry) } },
                        download: { Task { await download(entry) } },
                        share: { Task { await share(entry) } },
                        createDownloadLink: { configureDownloadLink(for: entry) },
                        delete: { Task { await delete(entry) } }
                    )

                    if !entry.isFolder {
                        InlinePreviewPanel(
                            entry: entry,
                            state: viewModel.inlinePreviewState,
                            copyPreview: { viewModel.copyInlinePreview() }
                        )
                    }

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

    private func cloneProfile(_ profile: S3Profile) {
        profileEditorTitle = "Clone Profile"
        draftProfile = viewModel.clonedProfileDraft(from: profile)
        showingProfileEditor = true
    }

    private func configureDownloadLink(for entry: S3Entry) {
        downloadLinkEntry = entry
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

private struct PathJumpSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var path = ""
    let isLoading: Bool
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Go to Path")
                .font(.title2.weight(.semibold))

            Text("Paste an object key or directory path in the selected bucket. For an object key, its containing directory will open.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("isolation_…/inspection-screenshots/11015.jpg", text: $path)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Open Directory", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading)
            }
        }
        .padding(24)
        .frame(width: 500)
    }

    private func submit() {
        let value = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        open(value)
    }
}

struct ProfileSelectorCard: View {
    let profile: S3Profile
    let profiles: [S3Profile]
    let isConnected: Bool
    let select: (S3Profile) -> Void
    let edit: () -> Void
    let clone: () -> Void
    let delete: () -> Void
    let add: () -> Void

    var body: some View {
        Menu {
            ForEach(profiles) { profile in
                Button {
                    select(profile)
                } label: {
                    Label(profile.displayName, systemImage: profile.id == self.profile.id ? "checkmark" : "externaldrive")
                }
            }

            Divider()

            Button(action: edit) {
                Label("Edit Current Profile", systemImage: "slider.horizontal.3")
            }

            Button(action: clone) {
                Label("Clone Current Profile", systemImage: "square.on.square")
            }

            if profiles.count > 1 {
                Button(role: .destructive, action: delete) {
                    Label("Delete Current Profile", systemImage: "trash")
                }
            }

            Button(action: add) {
                Label("Add Profile", systemImage: "plus")
            }
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(isConnected ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.displayName)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(profile.connection.bucket.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Not configured" : profile.connection.bucket)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(.background, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(.quaternary)
            }
        }
        .buttonStyle(.plain)
    }
}

struct LocationSidebarRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    var tint: Color = .blue

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(tint)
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
            BrowserOptionsMenuItems(
                canAddFavorite: canAddFavorite,
                canUseConnection: canUseConnection,
                isLoading: isLoading,
                sortKey: sortKey,
                sortDirection: sortDirection,
                addFavorite: addFavorite,
                editProfile: editProfile,
                downloadCurrentFolder: downloadCurrentFolder,
                toggleSort: toggleSort
            )
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .help("More actions")
    }
}

struct BrowserOptionsMenuItems: View {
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
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: entry.systemImage)
                .font(.system(size: 42, weight: .regular))
                .foregroundStyle(entry.isFolder ? .blue : .secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 54)

            Text(entry.displayName)
                .font(.headline)
                .lineLimit(2)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .center)

            VStack(spacing: 3) {
                Text(entry.parentPrefix.isEmpty ? "/" : "/" + entry.parentPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
                    .lineLimit(1)
                    .truncationMode(.middle)

                if !entry.isFolder {
                    Text("\(entry.size.byteCountText)  ·  \(entry.lastModified?.listText ?? "No modified date")")
                        .lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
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
    let createDownloadLink: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                InspectorActionButton(
                    title: entry.isFolder ? "Open" : "Quick Look",
                    systemImage: entry.isFolder ? "folder" : "eye",
                    action: entry.isFolder ? open : preview
                )

                InspectorActionButton(
                    title: entry.isFolder ? "Download ZIP" : "Download",
                    systemImage: "square.and.arrow.down",
                    action: download
                )

                if !entry.isFolder {
                    InspectorActionButton(title: "Share", systemImage: "square.and.arrow.up", action: share)
                }
            }

            if !entry.isFolder {
                Button(action: createDownloadLink) {
                    Label("Create Download Link", systemImage: "link.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Set an expiration time, create a download link, and copy it")
            }

            Button(role: .destructive, action: delete) {
                Label("Delete", systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .controlSize(.small)
        }
        .disabled(isLoading)
    }
}

private enum DownloadLinkExpirationUnit: String, CaseIterable, Identifiable {
    case minutes
    case hours
    case days

    var id: Self { self }

    var seconds: Int {
        switch self {
        case .minutes: 60
        case .hours: 3_600
        case .days: 86_400
        }
    }

    var maximumAmount: Int {
        switch self {
        case .minutes: 10_080
        case .hours: 168
        case .days: 7
        }
    }

    var title: String { rawValue.capitalized }
}

private struct DownloadLinkEditor: View {
    let entry: S3Entry
    let create: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var amount = 7
    @State private var unit = DownloadLinkExpirationUnit.days

    private var isValid: Bool {
        (1...unit.maximumAmount).contains(amount)
    }

    private var expirationSeconds: Int {
        amount * unit.seconds
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Create Download Link")
                    .font(.title2.weight(.semibold))
                Text(entry.displayName)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Form {
                Section("Validity") {
                    HStack {
                        TextField("Duration", value: $amount, format: .number)
                            .frame(width: 90)

                        Stepper("", value: $amount, in: 1...unit.maximumAmount)
                            .labelsHidden()

                        Picker("Unit", selection: $unit) {
                            ForEach(DownloadLinkExpirationUnit.allCases) { unit in
                                Text(unit.title).tag(unit)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                    }

                    if !isValid {
                        Text("Enter a value from 1 to \(unit.maximumAmount) \(unit.rawValue).")
                            .foregroundStyle(.red)
                    }

                    Text("S3 download links can remain valid for up to 7 days.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Create and Copy") {
                    create(expirationSeconds)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
        }
        .padding(22)
        .frame(width: 440, height: 330)
        .onChange(of: unit) { oldUnit, newUnit in
            let seconds = amount * oldUnit.seconds
            let convertedAmount = Int(ceil(Double(seconds) / Double(newUnit.seconds)))
            amount = min(newUnit.maximumAmount, max(1, convertedAmount))
        }
    }
}

struct InspectorActionButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .medium))
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 48)
        }
        .buttonStyle(.bordered)
    }
}

struct InspectorSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.headline)

            VStack(spacing: 0) {
                content
            }
            .background(.quaternary.opacity(0.38), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

struct MetadataSection: View {
    let entry: S3Entry
    let copyKey: () -> Void

    var body: some View {
        InspectorSection(title: "Details") {
            MetadataRow(title: "Key", value: entry.key, selectable: true) {
                Button(action: copyKey) {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help("Copy key")
            }

            Divider()
            MetadataRow(title: "Kind", value: entry.isFolder ? "Folder Prefix" : "Object")

            if !entry.isFolder {
                Divider()
                MetadataRow(title: "Content Type", value: entry.contentTypeText)
                Divider()
                MetadataRow(title: "Size", value: entry.size.byteCountText)
                Divider()
                MetadataRow(title: "Storage Tier", value: entry.storageClassText)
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
    }
}

struct MetadataRow<Accessory: View>: View {
    let title: String
    let value: String
    var selectable = false
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 66, alignment: .leading)

            if selectable {
                Text(value)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(value)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            accessory
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}

extension MetadataRow where Accessory == EmptyView {
    init(title: String, value: String, selectable: Bool = false) {
        self.title = title
        self.value = value
        self.selectable = selectable
        self.accessory = EmptyView()
    }
}

struct InlinePreviewPanel: View {
    let entry: S3Entry
    let state: InlinePreviewState
    let copyPreview: () -> Void

    var body: some View {
        InspectorSection(title: "Preview") {
            VStack(spacing: 0) {
                HStack {
                    Text(previewSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button(action: copyPreview) {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!canCopy)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                Divider()

                previewBody
                    .frame(maxWidth: .infinity, minHeight: 220)
                    .background(.background)
            }
        }
    }

    private var previewSubtitle: String {
        if entry.isInlineMediaPreview {
            return "Inline media preview"
        }

        if entry.isInlineTextPreview {
            return "Text preview"
        }

        if entry.isInlineImagePreview {
            return "Image preview"
        }

        return "Inline preview"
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
                } else if entry.isInlineTextPreview {
                    InlineTextPreview(url: url)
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

struct InlineTextPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.usesFindBar = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 12, height: 10)
        textView.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        textView.textColor = .labelColor
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: scrollView.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true

        scrollView.documentView = textView
        context.coordinator.textView = textView
        loadText(into: textView)

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard context.coordinator.url != url,
              let textView = scrollView.documentView as? NSTextView else {
            return
        }

        context.coordinator.url = url
        loadText(into: textView)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }

    private func loadText(into textView: NSTextView) {
        do {
            textView.string = try String(contentsOf: url, encoding: .utf8)
        } catch {
            textView.string = "Unable to display text preview.\n\n\(error.localizedDescription)"
        }
    }

    final class Coordinator {
        var url: URL
        weak var textView: NSTextView?

        init(url: URL) {
            self.url = url
        }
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

struct TransferTray: View {
    let jobs: [DownloadJob]
    @Binding var isExpanded: Bool
    let runningCount: Int
    let failedCount: Int
    let canClear: Bool
    let canReveal: (DownloadJob) -> Bool
    let reveal: (DownloadJob) -> Void
    let copyDetail: (DownloadJob) -> Void
    let remove: (DownloadJob) -> Void
    let clearFinished: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    isExpanded.toggle()
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .frame(width: 14)
                }
                .buttonStyle(.plain)
                .help(isExpanded ? "Hide transfers" : "Show transfers")

                Label("Transfers", systemImage: "arrow.up.arrow.down")
                    .font(.callout.weight(.semibold))

                Text(summaryText)
                    .font(.footnote)
                    .foregroundStyle(summaryColor)
                    .lineLimit(1)

                Spacer()

                Button("Clear Finished", action: clearFinished)
                    .buttonStyle(.borderless)
                    .disabled(!canClear)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            if isExpanded {
                Divider()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(jobs) { job in
                            TransferTrayRow(
                                job: job,
                                canReveal: canReveal(job),
                                reveal: { reveal(job) },
                                copyDetail: { copyDetail(job) },
                                remove: { remove(job) }
                            )

                            if job.id != jobs.last?.id {
                                Divider()
                                    .padding(.leading, 46)
                            }
                        }
                    }
                }
                .frame(maxHeight: 176)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var summaryText: String {
        if runningCount > 0 && failedCount > 0 {
            return "\(runningCount) active · \(failedCount) failed"
        }

        if runningCount > 0 {
            return "\(runningCount) active"
        }

        if failedCount > 0 {
            return "\(failedCount) failed"
        }

        return "\(jobs.count) recent"
    }

    private var summaryColor: Color {
        failedCount > 0 ? .red : .secondary
    }
}

struct TransferTrayRow: View {
    let job: DownloadJob
    let canReveal: Bool
    let reveal: () -> Void
    let copyDetail: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            statusIndicator

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(job.title)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(directionText)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                }

                Text(job.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if job.status == .running, let fraction = job.fractionCompleted {
                    HStack(spacing: 8) {
                        ProgressView(value: fraction)
                            .frame(width: 150)

                        Text(progressText)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            Text(statusText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(statusColor)
                .frame(minWidth: 74, alignment: .trailing)

            HStack(spacing: 8) {
                if canReveal {
                    Button {
                        reveal()
                    } label: {
                        Image(systemName: "folder")
                    }
                        .buttonStyle(.borderless)
                        .help("Show in Finder")
                }

                if job.status == .failed {
                    Button {
                        copyDetail()
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                        .buttonStyle(.borderless)
                        .help("Copy error")
                }

                if job.status != .running {
                    Button {
                        remove()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove from history")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contextMenu {
            Button("Show in Finder", action: reveal)
                .disabled(!canReveal)

            Button("Copy Detail", action: copyDetail)

            if job.status != .running {
                Divider()

                Button("Remove from History", role: .destructive, action: remove)
            }
        }
    }

    @ViewBuilder
    private var statusIndicator: some View {
        ZStack {
            if job.status == .running {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(statusColor)
            }
        }
        .frame(width: 24)
    }

    private var directionText: String {
        job.direction == .upload ? "Upload" : "Download"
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
            if let fraction = job.fractionCompleted {
                return fraction.formatted(.percent.precision(.fractionLength(0)))
            }
            return job.direction == .upload ? "Uploading" : "Downloading"
        case .completed:
            return "Done"
        case .failed:
            return "Failed"
        }
    }

    private var statusColor: Color {
        switch job.status {
        case .running:
            return .accentColor
        case .completed:
            return .green
        case .failed:
            return .red
        }
    }

    private var progressText: String {
        guard job.totalUnitCount > 0 else {
            return ""
        }
        return "\(job.completedUnitCount)/\(job.totalUnitCount)"
    }
}

struct ConnectionProfileEditor: View {
    let title: String
    @Binding var profile: S3Profile
    let onConnect: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var testState: ProfileConnectionTestState = .idle

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.title2.weight(.semibold))

                    Text(profile.connection.bucket.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Configure a bucket connection." : profile.connection.bucket)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                Label(testState.title, systemImage: testState.systemImage)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(testState.tint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(testState.tint.opacity(0.12)))
            }

            Form {
                Section("Profile") {
                    TextField("Profile Name", text: $profile.name)
                }

                Section("Storage") {
                    TextField("Endpoint", text: $profile.connection.endpoint)
                        .textContentType(.URL)
                    TextField("Region", text: $profile.connection.region)
                    TextField("Bucket", text: $profile.connection.bucket)
                }

                Section("Credentials") {
                    TextField("Access Key ID", text: $profile.connection.accessKeyID)
                    SecureField("Secret Access Key", text: $profile.connection.secretAccessKey)
                    TextField("Session Token", text: $profile.connection.sessionToken, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section("Options") {
                    Toggle("Use path-style endpoint", isOn: $profile.connection.usePathStyle)
                }
            }
            .formStyle(.grouped)

            VStack(alignment: .leading, spacing: 10) {
                if let message = testState.message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(testState.tint)
                        .lineLimit(2)
                }

                HStack {
                    Label("Secrets are stored with this profile on this Mac.", systemImage: "lock")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .labelStyle(.titleAndIcon)

                    Spacer()

                    Button("Test Connection...") {
                        Task { await testConnection() }
                    }
                    .disabled(!profile.connection.isUsable || testState.isTesting)

                    Button("Cancel") {
                        dismiss()
                    }

                    Button("Save") {
                        onConnect()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!profile.connection.isUsable || testState.isTesting)
                }
            }
        }
        .padding(24)
        .frame(width: 560, height: 650)
    }

    private func testConnection() async {
        testState = .testing
        do {
            _ = try await S3Client(connection: profile.connection).list(prefix: "")
            testState = .success("Connected to \(profile.connection.bucket).")
        } catch {
            testState = .failed(error.localizedDescription)
        }
    }
}

private enum ProfileConnectionTestState: Equatable {
    case idle
    case testing
    case success(String)
    case failed(String)

    var title: String {
        switch self {
        case .idle:
            return "Not Tested"
        case .testing:
            return "Testing"
        case .success:
            return "Connected"
        case .failed:
            return "Failed"
        }
    }

    var message: String? {
        switch self {
        case .idle, .testing:
            return nil
        case .success(let message), .failed(let message):
            return message
        }
    }

    var systemImage: String {
        switch self {
        case .idle:
            return "circle"
        case .testing:
            return "arrow.triangle.2.circlepath"
        case .success:
            return "checkmark.circle.fill"
        case .failed:
            return "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .idle:
            return .secondary
        case .testing:
            return .accentColor
        case .success:
            return .green
        case .failed:
            return .red
        }
    }

    var isTesting: Bool {
        self == .testing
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
