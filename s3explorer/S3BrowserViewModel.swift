//
//  S3BrowserViewModel.swift
//  s3explorer
//
//  Created by Codex on 2026/5/18.
//

import AppKit
import Combine
import Foundation

enum InlinePreviewState: Equatable {
    case empty
    case folder
    case loading(entryID: S3Entry.ID)
    case ready(entryID: S3Entry.ID, url: URL)
    case unsupported(String)
    case failed(String)
}

@MainActor
final class S3BrowserViewModel: ObservableObject {
    @Published var profiles: [S3Profile] = []
    @Published var profile = S3Profile()
    @Published var currentPrefix = ""
    @Published var entries: [S3Entry] = []
    @Published var selectedEntryID: S3Entry.ID? {
        didSet {
            if oldValue != selectedEntryID {
                selectedEntryIDs = selectedEntryID.map { [$0] } ?? []
            }
        }
    }
    @Published var selectedEntryIDs: [S3Entry.ID] = []
    @Published var isLoading = false
    @Published var statusText = "Create a connection profile to start browsing."
    @Published var errorMessage: String?
    @Published var shareURL: URL?
    @Published var searchText = ""
    @Published var sortKey: S3EntrySort = .name
    @Published var sortDirection: SortDirection = .ascending
    @Published var listScope: S3ListScope = .currentPath
    @Published var favorites: [S3FavoritePath] = []
    @Published var recentEntries: [S3Entry] = []
    @Published var downloadJobs: [DownloadJob] = []
    @Published var inlinePreviewState: InlinePreviewState = .empty
    @Published var hasLoadedCurrentPrefix = false
    @Published var currentLoadFailed = false

    private var client: S3Client?
    private var backStack: [String] = []
    private var forwardStack: [String] = []
    private let profilesStorageKey = "s3explorer.profiles"
    private let selectedProfileStorageKey = "s3explorer.selectedProfileID"
    private let profileStorageKey = "s3explorer.profile"
    private let legacyConnectionStorageKey = "s3explorer.connection"
    private let favoritesStorageKey = "s3explorer.favorites"
    private let favoritesByProfileStorageKey = "s3explorer.favoritesByProfile"
    private let recentJobsLimit = 8

    var connection: S3Connection {
        get { profile.connection }
        set {
            profile.connection = newValue
            upsertCurrentProfile()
        }
    }

    var hasUsableConnection: Bool {
        profile.connection.isUsable
    }

    var bucketName: String {
        profile.connection.bucket.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var selectedEntry: S3Entry? {
        entries.first { $0.id == selectedEntryID }
    }

    var selectedEntries: [S3Entry] {
        let selectedIDs = Set(selectedEntryIDs)
        return filteredEntries.filter { selectedIDs.contains($0.id) }
    }

    var hasProfiles: Bool {
        !profiles.isEmpty
    }

    var canGoUp: Bool {
        !currentPrefix.isEmpty
    }

    var canGoBack: Bool {
        !backStack.isEmpty
    }

    var canGoForward: Bool {
        !forwardStack.isEmpty
    }

    var runningTransferCount: Int {
        downloadJobs.filter { $0.status == .running }.count
    }

    var failedTransferCount: Int {
        downloadJobs.filter { $0.status == .failed }.count
    }

    var hasFinishedTransfers: Bool {
        downloadJobs.contains { $0.status != .running }
    }

    var breadcrumbText: String {
        currentPrefix.isEmpty ? "/" : "/" + currentPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    var breadcrumbItems: [(title: String, prefix: String)] {
        var result: [(title: String, prefix: String)] = [(bucketName.isEmpty ? "Bucket" : bucketName, "")]
        let parts = currentPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/")).split(separator: "/").map(String.init)
        var prefix = ""
        for part in parts {
            prefix += part + "/"
            result.append((part, prefix))
        }
        return result
    }

    var filteredEntries: [S3Entry] {
        let trimmedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [S3Entry]
        if trimmedSearch.isEmpty {
            filtered = entries
        } else {
            filtered = entries.filter {
                $0.displayName.localizedCaseInsensitiveContains(trimmedSearch) ||
                $0.key.localizedCaseInsensitiveContains(trimmedSearch)
            }
        }

        return filtered.sorted { left, right in
            if left.kind != right.kind {
                return left.kind == .folder
            }

            let comparison: ComparisonResult
            switch sortKey {
            case .name:
                comparison = left.displayName.localizedStandardCompare(right.displayName)
            case .size:
                comparison = left.size == right.size ? .orderedSame : (left.size < right.size ? .orderedAscending : .orderedDescending)
            case .modified:
                let leftDate = left.lastModified ?? .distantPast
                let rightDate = right.lastModified ?? .distantPast
                comparison = leftDate == rightDate ? .orderedSame : (leftDate < rightDate ? .orderedAscending : .orderedDescending)
            case .type:
                comparison = left.fileExtension.localizedStandardCompare(right.fileExtension)
            }

            if comparison == .orderedSame {
                return left.displayName.localizedStandardCompare(right.displayName) == .orderedAscending
            }

            return sortDirection == .ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
    }

    init() {
        profiles = Self.loadProfiles(
            profilesStorageKey: profilesStorageKey,
            profileStorageKey: profileStorageKey,
            legacyConnectionStorageKey: legacyConnectionStorageKey
        )

        let selectedID = UserDefaults.standard.string(forKey: selectedProfileStorageKey).flatMap(UUID.init(uuidString:))
        if let selectedID,
           let selected = profiles.first(where: { $0.id == selectedID }) {
            profile = selected
        } else if let first = profiles.first {
            profile = first
        }

        favorites = loadFavorites(for: profile.id)

        if hasUsableConnection {
            client = S3Client(connection: profile.connection)
            statusText = "Connecting to \(bucketName)"
        } else if profiles.isEmpty {
            statusText = "Create a connection profile to start browsing."
        } else {
            statusText = "Complete the selected profile before browsing."
        }
    }

    func newProfileDraft() -> S3Profile {
        var draft = S3Profile()
        let nextNumber = profiles.count + 1
        draft.name = nextNumber == 1 ? "Default" : "Profile \(nextNumber)"
        return draft
    }

    func clonedProfileDraft(from source: S3Profile) -> S3Profile {
        let baseName = "\(source.displayName) Copy"
        var name = baseName
        var suffix = 2
        let existingNames = Set(profiles.map { $0.displayName.localizedLowercase })

        while existingNames.contains(name.localizedLowercase) {
            name = "\(baseName) \(suffix)"
            suffix += 1
        }

        return S3Profile(name: name, connection: source.connection)
    }

    func connectSelectedProfileIfNeeded() async {
        guard hasUsableConnection else {
            client = nil
            return
        }

        if client == nil {
            client = S3Client(connection: profile.connection)
        }

        guard !hasLoadedCurrentPrefix, entries.isEmpty else {
            return
        }

        await loadCurrentPrefix()
    }

    func saveProfileAndLoad(_ editedProfile: S3Profile) async {
        profile = editedProfile
        upsertCurrentProfile()
        saveProfiles()
        saveSelectedProfileID()
        resetBrowserState()

        guard hasUsableConnection else {
            client = nil
            statusText = "Complete the selected profile before browsing."
            return
        }

        client = S3Client(connection: profile.connection)
        await loadCurrentPrefix()
    }

    func selectProfile(_ nextProfile: S3Profile) async {
        guard profile.id != nextProfile.id else {
            return
        }

        saveFavorites()
        profile = nextProfile
        saveSelectedProfileID()
        favorites = loadFavorites(for: profile.id)
        resetBrowserState()

        guard hasUsableConnection else {
            client = nil
            statusText = "Complete the selected profile before browsing."
            return
        }

        client = S3Client(connection: profile.connection)
        await loadCurrentPrefix()
    }

    func deleteProfile(_ profileToDelete: S3Profile) async {
        profiles.removeAll { $0.id == profileToDelete.id }
        removeFavorites(for: profileToDelete.id)
        saveProfiles()

        if profile.id == profileToDelete.id {
            if let nextProfile = profiles.first {
                profile = nextProfile
                saveSelectedProfileID()
                favorites = loadFavorites(for: profile.id)
                resetBrowserState()
                if hasUsableConnection {
                    client = S3Client(connection: profile.connection)
                    await loadCurrentPrefix()
                } else {
                    client = nil
                    statusText = "Complete the selected profile before browsing."
                }
            } else {
                profile = S3Profile()
                client = nil
                favorites = []
                UserDefaults.standard.removeObject(forKey: selectedProfileStorageKey)
                resetBrowserState()
                statusText = "Create a connection profile to start browsing."
            }
        }
    }

    func loadCurrentPrefix() async {
        guard let client else {
            return
        }

        isLoading = true
        errorMessage = nil
        currentLoadFailed = false
        shareURL = nil
        inlinePreviewState = .empty
        statusText = "Loading \(breadcrumbText)"
        defer {
            isLoading = false
            hasLoadedCurrentPrefix = true
        }

        do {
            switch listScope {
            case .currentPath:
                entries = try await client.list(prefix: currentPrefix)
            case .recursive:
                entries = try await client.listRecursive(prefix: currentPrefix)
            }
            selectedEntryID = nil
            selectedEntryIDs = []
            statusText = "\(entries.count) item\(entries.count == 1 ? "" : "s") in \(breadcrumbText)"
        } catch {
            errorMessage = error.localizedDescription
            currentLoadFailed = true
            statusText = "Load failed."
        }
    }

    func open(_ entry: S3Entry) async {
        selectedEntryID = entry.id
        remember(entry)
        if entry.isFolder {
            await navigate(to: entry.key)
        }
    }

    func openSelected() async {
        guard let selectedEntry else {
            return
        }
        await open(selectedEntry)
    }

    func goTo(prefix: String) async {
        await navigate(to: prefix)
    }

    func openPath(_ input: String) async {
        guard let client else { return }

        var path = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.lowercased().hasPrefix("s3://") {
            let remainder = String(path.dropFirst("s3://".count))
            let components = remainder.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            guard let suppliedBucket = components.first.map(String.init), suppliedBucket == bucketName else {
                errorMessage = "This path does not belong to the selected bucket (\(bucketName))."
                return
            }
            path = components.count > 1 ? String(components[1]) : ""
        } else {
            path = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if path == bucketName {
                path = ""
            } else if path.hasPrefix(bucketName + "/") {
                path = String(path.dropFirst(bucketName.count + 1))
            }
        }

        path = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        searchText = ""
        guard !path.isEmpty else {
            await navigate(to: "")
            return
        }

        let directoryPrefix = path + "/"
        do {
            let directoryEntries = try await client.list(prefix: directoryPrefix)
            if !directoryEntries.isEmpty {
                await navigate(to: directoryPrefix)
                return
            }
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        let parentPrefix: String
        if let separator = path.lastIndex(of: "/") {
            parentPrefix = String(path[..<separator])
        } else {
            parentPrefix = ""
        }
        await navigate(to: parentPrefix.isEmpty ? "" : parentPrefix + "/")
    }

    func goUp() async {
        guard canGoUp else {
            return
        }

        let trimmed = currentPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parent = trimmed.split(separator: "/").dropLast().joined(separator: "/")
        await navigate(to: parent.isEmpty ? "" : parent + "/")
    }

    func goBack() async {
        guard let previousPrefix = backStack.popLast() else {
            return
        }

        forwardStack.append(currentPrefix)
        currentPrefix = previousPrefix
        await loadCurrentPrefix()
    }

    func goForward() async {
        guard let nextPrefix = forwardStack.popLast() else {
            return
        }

        backStack.append(currentPrefix)
        trimNavigationHistory()
        currentPrefix = nextPrefix
        await loadCurrentPrefix()
    }

    func previewSelected() async -> URL? {
        guard let selectedEntry, !selectedEntry.isFolder, let client else {
            return nil
        }
        remember(selectedEntry)

        isLoading = true
        errorMessage = nil
        statusText = "Preparing preview for \(selectedEntry.name)"
        defer { isLoading = false }

        do {
            let url = try await client.temporaryObjectURL(for: selectedEntry)
            shareURL = url
            statusText = "Preview ready."
            return url
        } catch {
            errorMessage = error.localizedDescription
            statusText = "Preview failed."
            return nil
        }
    }

    func loadInlinePreview(for entry: S3Entry) async {
        guard !entry.isFolder else {
            inlinePreviewState = .folder
            return
        }

        guard entry.supportsInlinePreview else {
            inlinePreviewState = .unsupported("Use Quick Look to preview this file.")
            return
        }

        guard entry.canAutoLoadInlinePreview else {
            inlinePreviewState = .unsupported("Use Quick Look for files over \(entry.inlinePreviewLimit.byteCountText).")
            return
        }

        guard let client else {
            inlinePreviewState = .empty
            return
        }

        let entryID = entry.id
        inlinePreviewState = .loading(entryID: entryID)

        do {
            let url = try await client.temporaryObjectURL(for: entry)
            guard selectedEntryID == entryID else {
                return
            }
            inlinePreviewState = .ready(entryID: entryID, url: url)
        } catch {
            guard selectedEntryID == entryID else {
                return
            }
            inlinePreviewState = .failed(error.localizedDescription)
        }
    }

    func copyInlinePreview() {
        guard let selectedEntry else {
            return
        }

        guard case .ready(let entryID, let url) = inlinePreviewState,
              entryID == selectedEntry.id else {
            statusText = "Inline preview is not ready."
            return
        }

        do {
            statusText = try InlinePreviewCopier.copy(url: url, entry: selectedEntry)
        } catch {
            errorMessage = error.localizedDescription
            statusText = "Copy failed."
        }
    }

    func prepareShareURL(for entry: S3Entry) async -> URL? {
        guard !entry.isFolder, let client else {
            return nil
        }
        remember(entry)

        isLoading = true
        errorMessage = nil
        statusText = "Preparing share for \(entry.name)"
        defer { isLoading = false }

        do {
            let url = try await client.temporaryObjectURL(for: entry)
            shareURL = url
            statusText = "Share file ready."
            return url
        } catch {
            errorMessage = error.localizedDescription
            statusText = "Share failed."
            return nil
        }
    }

    func createDownloadLink(for entry: S3Entry, expiresIn: Int) {
        guard !entry.isFolder, let client else {
            return
        }
        remember(entry)
        errorMessage = nil

        do {
            let url = try client.downloadURL(for: entry, expiresIn: expiresIn)
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            guard pasteboard.setString(url.absoluteString, forType: .string) else {
                throw S3Error.localFile("Could not copy the download link to the pasteboard.")
            }
            statusText = "Download link copied. It expires in \(downloadLinkDurationText(expiresIn))."
        } catch {
            errorMessage = error.localizedDescription
            statusText = "Could not create download link."
        }
    }

    private func downloadLinkDurationText(_ seconds: Int) -> String {
        let value: Int
        let unit: String

        if seconds.isMultiple(of: 86_400) {
            value = seconds / 86_400
            unit = "day"
        } else if seconds.isMultiple(of: 3_600) {
            value = seconds / 3_600
            unit = "hour"
        } else {
            value = seconds / 60
            unit = "minute"
        }

        return "\(value) \(unit)\(value == 1 ? "" : "s")"
    }

    func downloadSelected() async {
        guard let selectedEntry else {
            return
        }
        remember(selectedEntry)

        if selectedEntry.isFolder {
            await downloadFolder(prefix: selectedEntry.key, defaultName: selectedEntry.displayName + ".zip")
        } else {
            await downloadObject(entry: selectedEntry)
        }
    }

    func downloadSelectedEntries() async {
        let selected = selectedEntries
        guard !selected.isEmpty, let client else { return }

        let panel = NSOpenPanel()
        panel.title = "Choose a destination for the selected items"
        panel.message = "Each selected object will be downloaded here. Selected prefixes will be saved as ZIP files."
        panel.prompt = "Choose Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        var failures: [String] = []
        for (index, entry) in selected.enumerated() {
            do {
                statusText = "Downloading \(index + 1) of \(selected.count): \(entry.displayName)"
                let fileName = entry.isFolder ? entry.displayName + ".zip" : entry.displayName
                let target = uniqueDestination(in: destination, fileName: fileName)
                if entry.isFolder {
                    try await client.downloadFolderAsZip(prefix: entry.key, to: target) { _ in }
                } else {
                    try await client.downloadObject(key: entry.key, to: target)
                }
            } catch {
                failures.append("\(entry.displayName): \(error.localizedDescription)")
            }
        }

        if failures.isEmpty {
            statusText = "Downloaded \(selected.count) selected item\(selected.count == 1 ? "" : "s") to \(destination.path)"
        } else {
            statusText = "Downloaded \(selected.count - failures.count) of \(selected.count) selected items."
            errorMessage = failures.joined(separator: "\n")
        }
    }

    private func uniqueDestination(in directory: URL, fileName: String) -> URL {
        let fileManager = FileManager.default
        let candidate = directory.appendingPathComponent(fileName)
        guard fileManager.fileExists(atPath: candidate.path) else { return candidate }

        let source = URL(fileURLWithPath: fileName)
        let base = source.deletingPathExtension().lastPathComponent
        let suffix = source.pathExtension
        var index = 2
        while true {
            let name = suffix.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(suffix)"
            let next = directory.appendingPathComponent(name)
            if !fileManager.fileExists(atPath: next.path) { return next }
            index += 1
        }
    }

    func downloadCurrentFolder() async {
        let defaultName = currentPrefix.isEmpty
            ? (bucketName.isEmpty ? "bucket" : bucketName) + ".zip"
            : currentPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/")).split(separator: "/").last.map(String.init) ?? "folder.zip"

        await downloadFolder(prefix: currentPrefix, defaultName: defaultName.hasSuffix(".zip") ? defaultName : defaultName + ".zip")
    }

    func deleteSelected() async {
        guard let selectedEntry, let client else {
            return
        }

        if selectedEntry.isFolder {
            await deleteFolder(entry: selectedEntry, client: client)
        } else {
            await deleteObject(entry: selectedEntry, client: client)
        }
    }

    func deleteSelectedEntries() async {
        let selected = selectedEntries
        guard !selected.isEmpty, let client else { return }

        isLoading = true
        errorMessage = nil
        statusText = "Preparing to delete selected items"

        do {
            var keySet = Set(selected.filter { !$0.isFolder }.map(\.key))
            for folder in selected where folder.isFolder {
                let descendants = try await client.listRecursive(prefix: folder.key)
                keySet.formUnion(descendants.map(\.key))
                keySet.insert(folder.key)
            }
            let keys = keySet.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            isLoading = false
            guard DeleteConfirmation.shouldDeleteEntries(selected, keys: keys) else {
                statusText = "Delete cancelled."
                return
            }

            isLoading = true
            try await client.deleteObjects(keys: keys) { [weak self] key in
                await MainActor.run { self?.statusText = "Deleting \(key)" }
            }
            await loadCurrentPrefix()
            statusText = "Deleted \(selected.count) selected item\(selected.count == 1 ? "" : "s") and \(keys.count) object\(keys.count == 1 ? "" : "s")."
        } catch {
            errorMessage = error.localizedDescription
            statusText = "Could not delete selected items."
        }
        isLoading = false
    }

    func uploadFiles() async {
        guard let client else {
            return
        }

        let sourceURLs = OpenPanel.chooseFiles(destination: uploadDestinationText)
        guard !sourceURLs.isEmpty else {
            return
        }

        let candidates = sourceURLs.map {
            UploadCandidate(
                sourceURL: $0,
                accessScopeURL: $0,
                key: objectKey(for: $0.lastPathComponent),
                displayName: $0.lastPathComponent,
                size: fileSize(for: $0)
            )
        }

        let existingKeys = Set(entries.filter { !$0.isFolder }.map(\.key))
        let replacementKeys = Set(candidates.map(\.key).filter { existingKeys.contains($0) })
        guard UploadConfirmation.shouldContinue(candidates: candidates, replacementKeys: replacementKeys, destination: uploadDestinationText) else {
            statusText = "Upload cancelled."
            return
        }

        await upload(candidates, client: client, emptyFolderMessage: nil)
    }

    func uploadFolder() async {
        guard let client else {
            return
        }

        guard let folderURL = OpenPanel.chooseFolder(destination: uploadDestinationText) else {
            return
        }

        let candidates: [UploadCandidate]
        do {
            candidates = try uploadCandidates(forFolder: folderURL)
        } catch {
            errorMessage = error.localizedDescription
            statusText = "Folder upload failed."
            return
        }

        let emptyMessage = "This folder has no files. S3 does not store empty folders, so nothing was uploaded."
        guard !candidates.isEmpty else {
            statusText = emptyMessage
            errorMessage = emptyMessage
            return
        }

        let folderPrefix = objectKey(for: folderURL.lastPathComponent) + "/"
        let replacementKeys: Set<String>
        do {
            let existingKeys = Set(try await client.listRecursive(prefix: folderPrefix).map(\.key))
            replacementKeys = Set(candidates.map(\.key).filter { existingKeys.contains($0) })
        } catch {
            errorMessage = error.localizedDescription
            statusText = "Could not check existing objects."
            return
        }

        guard UploadConfirmation.shouldContinue(candidates: candidates, replacementKeys: replacementKeys, destination: uploadDestinationText) else {
            statusText = "Upload cancelled."
            return
        }

        await upload(candidates, client: client, emptyFolderMessage: emptyMessage)
    }

    func toggleSort(_ key: S3EntrySort) {
        if sortKey == key {
            sortDirection = sortDirection == .ascending ? .descending : .ascending
        } else {
            sortKey = key
            sortDirection = .ascending
        }
    }

    func setListScope(_ scope: S3ListScope) async {
        guard listScope != scope else {
            return
        }
        listScope = scope
        await loadCurrentPrefix()
    }

    func clearSearch() async {
        searchText = ""
        selectedEntryID = nil
        selectedEntryIDs = []

        guard listScope == .recursive else {
            return
        }

        listScope = .currentPath
        await loadCurrentPrefix()
    }

    func openRecent(_ entry: S3Entry) async {
        let prefix = entry.parentPrefix
        await navigate(to: prefix)
        if let match = entries.first(where: { $0.key == entry.key && $0.kind == entry.kind }) {
            selectedEntryID = match.id
        }
    }

    func addCurrentPathToFavorites() {
        let existing = favorites.contains { $0.prefix == currentPrefix }
        guard !existing else {
            return
        }

        let title = currentPrefix.isEmpty
            ? (bucketName.isEmpty ? "Root" : bucketName)
            : currentPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/")).split(separator: "/").last.map(String.init) ?? breadcrumbText

        favorites.append(S3FavoritePath(name: title, prefix: currentPrefix))
        saveFavorites()
    }

    func removeFavorite(_ favorite: S3FavoritePath) {
        favorites.removeAll { $0.id == favorite.id }
        saveFavorites()
    }

    func copySelectedKey() {
        guard let selectedEntry else {
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(selectedEntry.key, forType: .string)
        statusText = "Copied key."
    }

    func revealDownload(_ job: DownloadJob) {
        guard canRevealDownload(job) else {
            return
        }

        guard let destinationPath = job.destinationPath else {
            return
        }

        let url = URL(fileURLWithPath: destinationPath)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url.deletingLastPathComponent()])
        }
    }

    func canRevealDownload(_ job: DownloadJob) -> Bool {
        job.direction == .download && job.destinationPath != nil
    }

    func removeTransfer(_ job: DownloadJob) {
        downloadJobs.removeAll { $0.id == job.id }
    }

    func clearFinishedTransfers() {
        downloadJobs.removeAll { $0.status != .running }
    }

    func copyTransferDetail(_ job: DownloadJob) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("\(job.title)\n\(job.detail)", forType: .string)
        statusText = "Copied transfer detail."
    }

    private func downloadObject(entry: S3Entry) async {
        guard let client else {
            return
        }

        guard let destinationURL = SavePanel.chooseDestination(
            defaultName: entry.name,
            message: "Choose where to save \(entry.displayName)."
        ) else {
            return
        }

        let jobID = addDownloadJob(title: entry.name, detail: "Starting", destinationURL: destinationURL)
        isLoading = true
        errorMessage = nil
        statusText = "Downloading \(entry.name)"
        defer { isLoading = false }

        do {
            updateDownloadJob(jobID, detail: "Downloading object", status: .running)
            try await client.downloadObject(key: entry.key, to: destinationURL)
            updateDownloadJob(jobID, detail: destinationURL.path, status: .completed)
            statusText = "Downloaded to \(destinationURL.path)"
        } catch {
            updateDownloadJob(jobID, detail: error.localizedDescription, status: .failed)
            errorMessage = error.localizedDescription
            statusText = "Download failed."
        }
    }

    private func downloadFolder(prefix: String, defaultName: String) async {
        guard let client else {
            return
        }

        guard let destinationURL = SavePanel.chooseDestination(
            defaultName: defaultName,
            message: prefix.isEmpty ? "Choose where to save a ZIP of the bucket root." : "Choose where to save a ZIP of this path."
        ) else {
            return
        }

        let jobID = addDownloadJob(title: defaultName, detail: "Preparing ZIP", destinationURL: destinationURL)
        isLoading = true
        errorMessage = nil
        statusText = "Preparing folder download"
        defer { isLoading = false }

        do {
            try await client.downloadFolderAsZip(prefix: prefix, to: destinationURL) { [weak self] fileName in
                await MainActor.run {
                    self?.updateDownloadJob(jobID, detail: fileName, status: .running)
                    self?.statusText = "Downloading \(fileName)"
                }
            }
            updateDownloadJob(jobID, detail: destinationURL.path, status: .completed)
            statusText = "Downloaded ZIP to \(destinationURL.path)"
        } catch {
            updateDownloadJob(jobID, detail: error.localizedDescription, status: .failed)
            errorMessage = error.localizedDescription
            statusText = "Folder download failed."
        }
    }

    private func deleteObject(entry: S3Entry, client: S3Client) async {
        guard DeleteConfirmation.shouldDeleteObject(entry) else {
            statusText = "Delete cancelled."
            return
        }

        isLoading = true
        errorMessage = nil
        statusText = "Deleting \(entry.displayName)"
        defer { isLoading = false }

        do {
            try await client.deleteObject(key: entry.key)
            await loadCurrentPrefix()
            statusText = "Deleted \(entry.displayName)."
        } catch {
            errorMessage = error.localizedDescription
            statusText = "Delete failed."
        }
    }

    private func deleteFolder(entry: S3Entry, client: S3Client) async {
        isLoading = true
        errorMessage = nil
        statusText = "Checking objects under \(entry.displayName)"

        let keys: [String]
        do {
            let files = try await client.listRecursive(prefix: entry.key)
            var keySet = Set(files.map(\.key))
            keySet.insert(entry.key)
            keys = keySet.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
            statusText = "Could not prepare delete."
            return
        }

        isLoading = false
        guard DeleteConfirmation.shouldDeleteFolder(entry, keys: keys) else {
            statusText = "Delete cancelled."
            return
        }

        isLoading = true
        statusText = "Deleting \(entry.displayName)"
        defer { isLoading = false }

        do {
            try await client.deleteObjects(keys: keys) { [weak self] key in
                await MainActor.run {
                    self?.statusText = "Deleting \(key)"
                }
            }
            await loadCurrentPrefix()
            statusText = "Deleted \(entry.displayName) and \(keys.count) object\(keys.count == 1 ? "" : "s")."
        } catch {
            errorMessage = error.localizedDescription
            statusText = "Delete failed."
        }
    }

    private func upload(_ candidates: [UploadCandidate], client: S3Client, emptyFolderMessage: String?) async {
        guard !candidates.isEmpty else {
            if let emptyFolderMessage {
                statusText = emptyFolderMessage
            }
            return
        }

        let jobTitle = candidates.count == 1 ? candidates[0].displayName : "\(candidates.count) files"
        let jobID = addDownloadJob(title: jobTitle, detail: "Starting upload", direction: .upload)
        isLoading = true
        errorMessage = nil

        do {
            for (index, candidate) in candidates.enumerated() {
                statusText = "Uploading \(candidate.displayName)"
                updateDownloadJob(
                    jobID,
                    detail: "\(index + 1)/\(candidates.count) \(candidate.key)",
                    status: .running,
                    completed: Int64(index),
                    total: Int64(candidates.count)
                )

                let scoped = candidate.accessScopeURL.startAccessingSecurityScopedResource()
                defer {
                    if scoped {
                        candidate.accessScopeURL.stopAccessingSecurityScopedResource()
                    }
                }

                try await client.uploadObject(from: candidate.sourceURL, key: candidate.key)
            }

            updateDownloadJob(
                jobID,
                detail: uploadDestinationText,
                status: .completed,
                completed: Int64(candidates.count),
                total: Int64(candidates.count)
            )
            isLoading = false
            await loadCurrentPrefix()
            if let lastKey = candidates.last?.key,
               let uploadedEntry = entries.first(where: { $0.key == lastKey }) {
                selectedEntryID = uploadedEntry.id
            }
            statusText = "Uploaded \(candidates.count) file\(candidates.count == 1 ? "" : "s") to \(breadcrumbText)"
        } catch {
            isLoading = false
            updateDownloadJob(jobID, detail: error.localizedDescription, status: .failed)
            errorMessage = error.localizedDescription
            statusText = "Upload failed."
        }
    }

    private func uploadCandidates(forFolder folderURL: URL) throws -> [UploadCandidate] {
        let scoped = folderURL.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                folderURL.stopAccessingSecurityScopedResource()
            }
        }

        guard let enumerator = FileManager.default.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            throw S3Error.localFile("Could not read the selected folder.")
        }

        let basePath = folderURL.standardizedFileURL.path
        let rootName = folderURL.lastPathComponent
        var candidates: [UploadCandidate] = []

        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else {
                continue
            }

            let filePath = fileURL.standardizedFileURL.path
            let relativePath = String(filePath.dropFirst(basePath.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !relativePath.isEmpty else {
                continue
            }

            let uploadPath = rootName + "/" + relativePath
            candidates.append(
                UploadCandidate(
                    sourceURL: fileURL,
                    accessScopeURL: folderURL,
                    key: objectKey(for: uploadPath),
                    displayName: uploadPath,
                    size: fileSize(for: fileURL)
                )
            )
        }

        return candidates.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    private func fileSize(for url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    private func objectKey(for relativePath: String) -> String {
        let normalizedPath = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let normalizedPrefix = currentPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !normalizedPrefix.isEmpty else {
            return normalizedPath
        }
        return normalizedPrefix + "/" + normalizedPath
    }

    private var uploadDestinationText: String {
        currentPrefix.isEmpty ? "Bucket root" : breadcrumbText
    }

    private func addDownloadJob(
        title: String,
        detail: String,
        destinationURL: URL? = nil,
        direction: TransferDirection = .download
    ) -> DownloadJob.ID {
        let job = DownloadJob(
            title: title,
            detail: detail,
            status: .running,
            direction: direction,
            destinationPath: destinationURL?.path
        )
        downloadJobs.insert(job, at: 0)
        if downloadJobs.count > recentJobsLimit {
            downloadJobs.removeLast(downloadJobs.count - recentJobsLimit)
        }
        return job.id
    }

    private func updateDownloadJob(
        _ id: DownloadJob.ID,
        detail: String,
        status: DownloadJobStatus,
        completed: Int64? = nil,
        total: Int64? = nil,
        speedText: String? = nil,
        remainingText: String? = nil
    ) {
        guard let index = downloadJobs.firstIndex(where: { $0.id == id }) else {
            return
        }

        downloadJobs[index].detail = detail
        downloadJobs[index].status = status
        if let completed {
            downloadJobs[index].completedUnitCount = completed
        }
        if let total {
            downloadJobs[index].totalUnitCount = total
        }
        downloadJobs[index].speedText = speedText
        downloadJobs[index].remainingText = remainingText
    }

    private func saveProfile() {
        upsertCurrentProfile()
        saveProfiles()
        saveSelectedProfileID()
    }

    private func saveFavorites() {
        var allFavorites = loadFavoritesByProfile()
        allFavorites[profile.id.uuidString] = favorites
        if let data = try? JSONEncoder().encode(allFavorites) {
            UserDefaults.standard.set(data, forKey: favoritesByProfileStorageKey)
        }
    }

    private func resetBrowserState() {
        currentPrefix = ""
        backStack = []
        forwardStack = []
        entries = []
        selectedEntryID = nil
        shareURL = nil
        searchText = ""
        downloadJobs = []
        inlinePreviewState = .empty
        hasLoadedCurrentPrefix = false
        currentLoadFailed = false
        listScope = .currentPath
    }

    private func remember(_ entry: S3Entry) {
        guard !entry.isFolder else {
            return
        }

        recentEntries.removeAll { $0.id == entry.id }
        recentEntries.insert(entry, at: 0)
        if recentEntries.count > 5 {
            recentEntries.removeLast(recentEntries.count - 5)
        }
    }

    private func navigate(to prefix: String) async {
        guard prefix != currentPrefix else {
            await loadCurrentPrefix()
            return
        }

        backStack.append(currentPrefix)
        trimNavigationHistory()
        forwardStack = []
        currentPrefix = prefix
        await loadCurrentPrefix()
    }

    private func trimNavigationHistory() {
        let limit = 50
        if backStack.count > limit {
            backStack.removeFirst(backStack.count - limit)
        }
    }

    private func upsertCurrentProfile() {
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
    }

    private func saveProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: profilesStorageKey)
        }
    }

    private func saveSelectedProfileID() {
        UserDefaults.standard.set(profile.id.uuidString, forKey: selectedProfileStorageKey)
    }

    private func loadFavorites(for profileID: S3Profile.ID) -> [S3FavoritePath] {
        let allFavorites = loadFavoritesByProfile()
        if let stored = allFavorites[profileID.uuidString] {
            return stored
        }

        if profiles.count <= 1,
           let data = UserDefaults.standard.data(forKey: favoritesStorageKey),
           let legacyFavorites = try? JSONDecoder().decode([S3FavoritePath].self, from: data) {
            return legacyFavorites
        }

        return []
    }

    private func loadFavoritesByProfile() -> [String: [S3FavoritePath]] {
        guard let data = UserDefaults.standard.data(forKey: favoritesByProfileStorageKey),
              let stored = try? JSONDecoder().decode([String: [S3FavoritePath]].self, from: data) else {
            return [:]
        }
        return stored
    }

    private func removeFavorites(for profileID: S3Profile.ID) {
        var allFavorites = loadFavoritesByProfile()
        allFavorites.removeValue(forKey: profileID.uuidString)
        if let data = try? JSONEncoder().encode(allFavorites) {
            UserDefaults.standard.set(data, forKey: favoritesByProfileStorageKey)
        }
    }

    private static func loadProfiles(
        profilesStorageKey: String,
        profileStorageKey: String,
        legacyConnectionStorageKey: String
    ) -> [S3Profile] {
        if let data = UserDefaults.standard.data(forKey: profilesStorageKey),
           let stored = try? JSONDecoder().decode([S3Profile].self, from: data) {
            return stored
        }

        if let data = UserDefaults.standard.data(forKey: profileStorageKey),
           let stored = try? JSONDecoder().decode(S3Profile.self, from: data) {
            return [stored]
        }

        if let data = UserDefaults.standard.data(forKey: legacyConnectionStorageKey),
           let stored = try? JSONDecoder().decode(S3Connection.self, from: data) {
            return [S3Profile(name: stored.bucket.isEmpty ? "Default" : stored.bucket, connection: stored)]
        }

        return []
    }
}

enum SavePanel {
    @MainActor
    static func chooseDestination(defaultName: String, message: String) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultName
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.message = message
        return panel.runModal() == .OK ? panel.url : nil
    }
}

enum OpenPanel {
    @MainActor
    static func chooseFiles(destination: String) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = true
        panel.prompt = "Upload"
        panel.message = "Files will be uploaded to \(destination). Existing objects with the same key will be replaced."
        return panel.runModal() == .OK ? panel.urls : []
    }

    @MainActor
    static func chooseFolder(destination: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = true
        panel.prompt = "Upload"
        panel.message = "The selected folder will be uploaded to \(destination). Only files are uploaded; empty folders are skipped because S3 stores objects, not directories."
        return panel.runModal() == .OK ? panel.url : nil
    }
}

private enum UploadConfirmation {
    @MainActor
    static func shouldContinue(candidates: [UploadCandidate], replacementKeys: Set<String>, destination: String) -> Bool {
        let alert = NSAlert()
        let replacementCount = replacementKeys.count
        alert.messageText = replacementCount > 0
            ? (replacementCount == 1 ? "Upload and replace 1 object?" : "Upload and replace \(replacementCount) objects?")
            : (candidates.count == 1 ? "Upload 1 file?" : "Upload \(candidates.count) files?")
        alert.informativeText = "Target: \(destination)\nS3 stores objects, not empty folders. Only files will be uploaded."
        alert.alertStyle = replacementCount > 0 ? .warning : .informational
        alert.accessoryView = ConfirmationAccessoryView.makeUploadPreview(candidates: candidates, replacementKeys: replacementKeys)
        alert.addButton(withTitle: replacementCount > 0 ? "Upload and Replace" : "Upload")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}

enum DeleteConfirmation {
    @MainActor
    static func shouldDeleteEntries(_ entries: [S3Entry], keys: [String]) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Delete \(entries.count) selected items?"
        alert.informativeText = "This permanently deletes \(keys.count) S3 object\(keys.count == 1 ? "" : "s"), including all objects under selected prefixes."
        alert.alertStyle = .critical
        alert.accessoryView = ConfirmationAccessoryView.makeKeyPreview(title: "Objects to delete", keys: keys)
        alert.addButton(withTitle: "Delete \(keys.count) Object\(keys.count == 1 ? "" : "s")")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    @MainActor
    static func shouldDeleteObject(_ entry: S3Entry) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Delete \(entry.displayName)?"
        alert.informativeText = "This permanently deletes one S3 object."
        alert.alertStyle = .warning
        alert.accessoryView = ConfirmationAccessoryView.makeKeyPreview(title: "Object key", keys: [entry.key])
        alert.addButton(withTitle: "Delete Object")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    @MainActor
    static func shouldDeleteFolder(_ entry: S3Entry, keys: [String]) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Delete \(entry.displayName)?"
        alert.informativeText = "This is a prefix, not a real folder. S3 Explorer will permanently delete \(keys.count) object\(keys.count == 1 ? "" : "s") whose key starts with \(entry.key)."
        alert.alertStyle = .critical
        alert.accessoryView = ConfirmationAccessoryView.makeKeyPreview(title: "Objects to delete", keys: keys)
        alert.addButton(withTitle: keys.count == 1 ? "Delete Object" : "Delete \(keys.count) Objects")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}

private enum ConfirmationAccessoryView {
    static func makeUploadPreview(candidates: [UploadCandidate], replacementKeys: Set<String>) -> NSView {
        let rows = candidates.prefix(12).map { candidate -> String in
            let status = replacementKeys.contains(candidate.key) ? "Replace" : "Upload"
            return "\(candidate.displayName)\n  -> \(candidate.key)\n  \(candidate.size.byteCountText) · \(status)"
        }

        let overflow = candidates.count > rows.count ? "\n\n... \(candidates.count - rows.count) more file\(candidates.count - rows.count == 1 ? "" : "s")" : ""
        return makePreviewView(text: rows.joined(separator: "\n\n") + overflow)
    }

    static func makeKeyPreview(title: String, keys: [String]) -> NSView {
        let visibleKeys = keys.prefix(18).joined(separator: "\n")
        let overflow = keys.count > 18 ? "\n... \(keys.count - 18) more object\(keys.count - 18 == 1 ? "" : "s")" : ""
        return makePreviewView(text: "\(title):\n\(visibleKeys)\(overflow)")
    }

    private static func makePreviewView(text: String) -> NSView {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 480, height: 190))
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false

        let textView = NSTextView(frame: scrollView.bounds)
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = true
        textView.backgroundColor = .controlBackgroundColor
        textView.textColor = .secondaryLabelColor
        textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.textContainerInset = NSSize(width: 10, height: 8)
        textView.string = text

        scrollView.documentView = textView
        return scrollView
    }
}

private struct UploadCandidate {
    let sourceURL: URL
    let accessScopeURL: URL
    let key: String
    let displayName: String
    let size: Int64
}

private enum InlinePreviewCopier {
    static func copy(url: URL, entry: S3Entry) throws -> String {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        if entry.isInlineTextPreview {
            let text = try readText(from: url)
            pasteboard.setString(text, forType: .string)
            return "Copied preview text."
        }

        if entry.isInlineImagePreview,
           let image = NSImage(contentsOf: url),
           pasteboard.writeObjects([image]) {
            return "Copied preview image."
        }

        guard pasteboard.writeObjects([url as NSURL]) else {
            throw S3Error.localFile("Could not copy preview to the pasteboard.")
        }
        return "Copied preview file."
    }

    private static func readText(from url: URL) throws -> String {
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }

        var encoding = String.Encoding.utf8
        return try String(contentsOf: url, usedEncoding: &encoding)
    }
}

enum SharePresenter {
    @MainActor
    static func share(url: URL) {
        let picker = NSSharingServicePicker(items: [url])
        picker.show(relativeTo: .zero, of: NSApp.keyWindow?.contentView ?? NSView(), preferredEdge: .minY)
    }
}
