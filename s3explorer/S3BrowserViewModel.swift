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
    @Published var connection: S3Connection
    @Published var currentPrefix = ""
    @Published var entries: [S3Entry] = []
    @Published var selectedEntryID: S3Entry.ID?
    @Published var isLoading = false
    @Published var statusText = "Configure your S3 connection to start browsing."
    @Published var errorMessage: String?
    @Published var shareURL: URL?

    private var client: S3Client?
    private let connectionStorageKey = "s3explorer.connection"

    var selectedEntry: S3Entry? {
        entries.first { $0.id == selectedEntryID }
    }

    var canGoUp: Bool {
        !currentPrefix.isEmpty
    }

    var breadcrumbText: String {
        currentPrefix.isEmpty ? "/" : "/" + currentPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: connectionStorageKey),
           let stored = try? JSONDecoder().decode(S3Connection.self, from: data) {
            connection = stored
            if stored.isUsable {
                client = S3Client(connection: stored)
                statusText = "Ready."
            }
        } else {
            connection = S3Connection()
        }
    }

    func connectAndLoad() async {
        guard connection.isUsable else {
            errorMessage = "Please fill endpoint, region, bucket, access key, and secret key."
            return
        }

        saveConnection()
        client = S3Client(connection: connection)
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

    func openSelected() async {
        guard let selectedEntry else {
            return
        }

        if selectedEntry.isFolder {
            currentPrefix = selectedEntry.key
            await loadCurrentPrefix()
        }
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

    func prepareShare() async {
        guard let selectedEntry, !selectedEntry.isFolder, let client else {
            return
        }

        isLoading = true
        errorMessage = nil
        statusText = "Preparing share file for \(selectedEntry.name)"
        defer { isLoading = false }

        do {
            shareURL = try await client.temporaryObjectURL(for: selectedEntry)
            statusText = "Share file ready."
        } catch {
            errorMessage = error.localizedDescription
            statusText = "Share failed."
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
            ? connection.bucket.trimmingCharacters(in: .whitespacesAndNewlines) + ".zip"
            : currentPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/")).split(separator: "/").last.map(String.init) ?? "folder.zip"

        await downloadFolder(prefix: currentPrefix, defaultName: defaultName.hasSuffix(".zip") ? defaultName : defaultName + ".zip")
    }

    private func downloadObject(entry: S3Entry) async {
        guard let client else {
            return
        }

        guard let destinationURL = SavePanel.chooseDestination(defaultName: entry.name) else {
            return
        }

        isLoading = true
        errorMessage = nil
        statusText = "Downloading \(entry.name)"
        defer { isLoading = false }

        do {
            try await client.downloadObject(key: entry.key, to: destinationURL)
            statusText = "Downloaded to \(destinationURL.path)"
        } catch {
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

        isLoading = true
        errorMessage = nil
        statusText = "Preparing folder download"
        defer { isLoading = false }

        do {
            try await client.downloadFolderAsZip(prefix: prefix, to: destinationURL) { [weak self] fileName in
                await MainActor.run {
                    self?.statusText = "Downloading \(fileName)"
                }
            }
            statusText = "Downloaded ZIP to \(destinationURL.path)"
        } catch {
            errorMessage = error.localizedDescription
            statusText = "Folder download failed."
        }
    }

    private func saveConnection() {
        if let data = try? JSONEncoder().encode(connection) {
            UserDefaults.standard.set(data, forKey: connectionStorageKey)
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
