//
//  S3BrowserViewModel.swift
//  s3explorer
//
//  Created by Codex on 2026/5/18.
//

import AppKit
import Combine
import Foundation

@MainActor
final class S3BrowserViewModel: ObservableObject {
    @Published var profile: S3Profile
    @Published var currentPrefix = ""
    @Published var entries: [S3Entry] = []
    @Published var selectedEntryID: S3Entry.ID?
    @Published var isLoading = false
    @Published var statusText = "Create a connection profile to start browsing."
    @Published var errorMessage: String?
    @Published var shareURL: URL?
    @Published var searchText = ""
    @Published var sortKey: S3EntrySort = .name
    @Published var sortDirection: SortDirection = .ascending
    @Published var favorites: [S3FavoritePath] = []
    @Published var downloadJobs: [DownloadJob] = []

    private var client: S3Client?
    private let profileStorageKey = "s3explorer.profile"
    private let legacyConnectionStorageKey = "s3explorer.connection"
    private let favoritesStorageKey = "s3explorer.favorites"
    private let recentJobsLimit = 8

    var connection: S3Connection {
        get { profile.connection }
        set { profile.connection = newValue }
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

    var canGoUp: Bool {
        !currentPrefix.isEmpty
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
        if let data = UserDefaults.standard.data(forKey: profileStorageKey),
           let stored = try? JSONDecoder().decode(S3Profile.self, from: data) {
            profile = stored
        } else if let data = UserDefaults.standard.data(forKey: legacyConnectionStorageKey),
                  let stored = try? JSONDecoder().decode(S3Connection.self, from: data) {
            profile = S3Profile(name: stored.bucket.isEmpty ? "Default" : stored.bucket, connection: stored)
        } else {
            profile = S3Profile()
        }

        if let data = UserDefaults.standard.data(forKey: favoritesStorageKey),
           let stored = try? JSONDecoder().decode([S3FavoritePath].self, from: data) {
            favorites = stored
        }

        if hasUsableConnection {
            client = S3Client(connection: profile.connection)
            statusText = "Ready."
        }
    }

    func saveProfileAndLoad(_ editedProfile: S3Profile) async {
        profile = editedProfile
        saveProfile()
        client = S3Client(connection: profile.connection)
        currentPrefix = ""
        await loadCurrentPrefix()
    }

    func loadCurrentPrefix() async {
        guard let client else {
            return
        }

        isLoading = true
        errorMessage = nil
        shareURL = nil
        statusText = "Loading \(breadcrumbText)"
        defer { isLoading = false }

        do {
            entries = try await client.list(prefix: currentPrefix)
            selectedEntryID = nil
            statusText = "\(entries.count) item\(entries.count == 1 ? "" : "s") in \(breadcrumbText)"
        } catch {
            errorMessage = error.localizedDescription
            statusText = "Load failed."
        }
    }

    func open(_ entry: S3Entry) async {
        selectedEntryID = entry.id
        if entry.isFolder {
            currentPrefix = entry.key
            await loadCurrentPrefix()
        }
    }

    func openSelected() async {
        guard let selectedEntry else {
            return
        }
        await open(selectedEntry)
    }

    func goTo(prefix: String) async {
        currentPrefix = prefix
        await loadCurrentPrefix()
    }

    func goUp() async {
        guard canGoUp else {
            return
        }

        let trimmed = currentPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parent = trimmed.split(separator: "/").dropLast().joined(separator: "/")
        currentPrefix = parent.isEmpty ? "" : parent + "/"
        await loadCurrentPrefix()
    }

    func previewSelected() async -> URL? {
        guard let selectedEntry, !selectedEntry.isFolder, let client else {
            return nil
        }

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

    func prepareShareURL(for entry: S3Entry) async -> URL? {
        guard !entry.isFolder, let client else {
            return nil
        }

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

    func downloadSelected() async {
        guard let selectedEntry else {
            return
        }

        if selectedEntry.isFolder {
            await downloadFolder(prefix: selectedEntry.key, defaultName: selectedEntry.displayName + ".zip")
        } else {
            await downloadObject(entry: selectedEntry)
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

    func uploadFiles() async {
        guard let client else {
            return
        }

        let sourceURLs = OpenPanel.chooseFiles()
        guard !sourceURLs.isEmpty else {
            return
        }

        let candidates = sourceURLs.map {
            UploadCandidate(sourceURL: $0, accessScopeURL: $0, key: objectKey(for: $0.lastPathComponent), displayName: $0.lastPathComponent)
        }

        let existingKeys = Set(entries.filter { !$0.isFolder }.map(\.key))
        let replacementCount = candidates.filter { existingKeys.contains($0.key) }.count
        guard UploadConfirmation.shouldContinueReplacing(count: replacementCount) else {
            statusText = "Upload cancelled."
            return
        }

        await upload(candidates, client: client, emptyFolderMessage: nil)
    }

    func uploadFolder() async {
        guard let client else {
            return
        }

        guard let folderURL = OpenPanel.chooseFolder() else {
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
        let replacementCount: Int
        do {
            let existingKeys = Set(try await client.listRecursive(prefix: folderPrefix).map(\.key))
            replacementCount = candidates.filter { existingKeys.contains($0.key) }.count
        } catch {
            errorMessage = error.localizedDescription
            statusText = "Could not check existing objects."
            return
        }

        guard UploadConfirmation.shouldContinueReplacing(count: replacementCount) else {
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

    private func downloadObject(entry: S3Entry) async {
        guard let client else {
            return
        }

        guard let destinationURL = SavePanel.chooseDestination(defaultName: entry.name) else {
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

        guard let destinationURL = SavePanel.chooseDestination(defaultName: defaultName) else {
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
        guard DeleteConfirmation.shouldDeleteFolder(entry, objectCount: keys.count) else {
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
                updateDownloadJob(jobID, detail: "\(index + 1)/\(candidates.count) \(candidate.key)", status: .running)

                let scoped = candidate.accessScopeURL.startAccessingSecurityScopedResource()
                defer {
                    if scoped {
                        candidate.accessScopeURL.stopAccessingSecurityScopedResource()
                    }
                }

                try await client.uploadObject(from: candidate.sourceURL, key: candidate.key)
            }

            updateDownloadJob(jobID, detail: uploadDestinationText, status: .completed)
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
            candidates.append(UploadCandidate(sourceURL: fileURL, accessScopeURL: folderURL, key: objectKey(for: uploadPath), displayName: uploadPath))
        }

        return candidates.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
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

    private func updateDownloadJob(_ id: DownloadJob.ID, detail: String, status: DownloadJobStatus) {
        guard let index = downloadJobs.firstIndex(where: { $0.id == id }) else {
            return
        }

        downloadJobs[index].detail = detail
        downloadJobs[index].status = status
    }

    private func saveProfile() {
        if let data = try? JSONEncoder().encode(profile) {
            UserDefaults.standard.set(data, forKey: profileStorageKey)
        }
    }

    private func saveFavorites() {
        if let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: favoritesStorageKey)
        }
    }
}

enum SavePanel {
    @MainActor
    static func chooseDestination(defaultName: String) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultName
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}

enum OpenPanel {
    @MainActor
    static func chooseFiles() -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = true
        return panel.runModal() == .OK ? panel.urls : []
    }

    @MainActor
    static func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = true
        panel.prompt = "Upload"
        panel.message = "Only files inside the selected folder are uploaded. Empty folders are skipped because S3 stores objects, not directories."
        return panel.runModal() == .OK ? panel.url : nil
    }
}

enum UploadConfirmation {
    @MainActor
    static func shouldContinueReplacing(count: Int) -> Bool {
        guard count > 0 else {
            return true
        }

        let alert = NSAlert()
        alert.messageText = count == 1 ? "Replace existing object?" : "Replace \(count) existing objects?"
        alert.informativeText = "S3 uploads write objects by key. Continuing will overwrite object\(count == 1 ? "" : "s") with the same destination key."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}

enum DeleteConfirmation {
    @MainActor
    static func shouldDeleteObject(_ entry: S3Entry) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Delete \(entry.displayName)?"
        alert.informativeText = "This permanently deletes the S3 object with key:\n\(entry.key)"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    @MainActor
    static func shouldDeleteFolder(_ entry: S3Entry, objectCount: Int) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Delete \(entry.displayName)?"
        alert.informativeText = "S3 does not store a real folder here. This permanently deletes \(objectCount) object\(objectCount == 1 ? "" : "s") whose key starts with:\n\(entry.key)"
        alert.alertStyle = .critical
        alert.addButton(withTitle: "Delete Objects")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}

private struct UploadCandidate {
    let sourceURL: URL
    let accessScopeURL: URL
    let key: String
    let displayName: String
}

enum SharePresenter {
    @MainActor
    static func share(url: URL) {
        let picker = NSSharingServicePicker(items: [url])
        picker.show(relativeTo: .zero, of: NSApp.keyWindow?.contentView ?? NSView(), preferredEdge: .minY)
    }
}
