//
//  S3Models.swift
//  s3explorer
//
//  Created by Codex on 2026/5/18.
//

import Foundation
import UniformTypeIdentifiers

struct S3Connection: Codable, Equatable {
    var endpoint: String = "https://s3.amazonaws.com"
    var region: String = "us-east-1"
    var bucket: String = ""
    var accessKeyID: String = ""
    var secretAccessKey: String = ""
    var sessionToken: String = ""
    var usePathStyle: Bool = true

    var normalizedEndpoint: URL? {
        var value = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.contains("://") {
            value = "https://" + value
        }
        return URL(string: value)
    }

    var isUsable: Bool {
        normalizedEndpoint != nil &&
        !region.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !bucket.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !accessKeyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !secretAccessKey.isEmpty
    }
}

struct S3Profile: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String = "Default"
    var connection = S3Connection()

    var displayName: String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty {
            return trimmedName
        }

        let bucket = connection.bucket.trimmingCharacters(in: .whitespacesAndNewlines)
        return bucket.isEmpty ? "Untitled Profile" : bucket
    }
}

struct S3FavoritePath: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var prefix: String
}

enum S3EntryKind: String, Codable {
    case folder
    case object
}

enum S3EntrySort: String, CaseIterable {
    case name
    case size
    case modified
    case type
    case storageClass
}

enum SortDirection {
    case ascending
    case descending
}

enum S3ListScope: Hashable {
    case currentPath
    case recursive
}

enum DownloadJobStatus: String, Codable {
    case running
    case completed
    case failed
}

enum TransferDirection: String, Codable {
    case download
    case upload
}

struct DownloadJob: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var detail: String
    var status: DownloadJobStatus
    var direction: TransferDirection = .download
    var destinationPath: String?
    var createdAt = Date()
    var completedUnitCount: Int64 = 0
    var totalUnitCount: Int64 = 0
    var speedText: String?
    var remainingText: String?

    var fractionCompleted: Double? {
        guard totalUnitCount > 0 else {
            return nil
        }
        return min(1, max(0, Double(completedUnitCount) / Double(totalUnitCount)))
    }
}

struct S3Entry: Identifiable, Hashable {
    let key: String
    let name: String
    let kind: S3EntryKind
    let size: Int64
    let lastModified: Date?
    let eTag: String?
    let storageClass: String?

    var id: String { "\(kind.rawValue):\(key)" }

    var isFolder: Bool {
        kind == .folder
    }

    var displayName: String {
        name.isEmpty ? "/" : name
    }

    var fileExtension: String {
        URL(fileURLWithPath: name).pathExtension.lowercased()
    }

    var parentPrefix: String {
        let trimmed = key.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parts = trimmed.split(separator: "/").dropLast()
        guard !parts.isEmpty else {
            return ""
        }
        return parts.joined(separator: "/") + "/"
    }

    var storageClassText: String {
        guard !isFolder else {
            return "-"
        }

        let value = storageClass?.trimmingCharacters(in: .whitespacesAndNewlines)
        return value?.isEmpty == false ? value! : "STANDARD"
    }

    var contentTypeText: String {
        guard !isFolder else {
            return "Prefix"
        }

        if let type = UTType(filenameExtension: fileExtension),
           let mimeType = type.preferredMIMEType {
            return mimeType
        }
        return "application/octet-stream"
    }

    var supportsInlinePreview: Bool {
        !isFolder && Self.inlinePreviewExtensions.contains(fileExtension)
    }

    var isInlineImagePreview: Bool {
        Self.inlineImagePreviewExtensions.contains(fileExtension)
    }

    var isInlineTextPreview: Bool {
        Self.inlineTextPreviewExtensions.contains(fileExtension)
    }

    var isInlineMediaPreview: Bool {
        Self.inlineMediaPreviewExtensions.contains(fileExtension)
    }

    var inlinePreviewLimit: Int64 {
        switch fileExtension {
        case "mp4", "mov", "m4v", "mp3", "wav", "m4a", "flac":
            return 25 * 1_024 * 1_024
        default:
            return 10 * 1_024 * 1_024
        }
    }

    var canAutoLoadInlinePreview: Bool {
        supportsInlinePreview && size <= inlinePreviewLimit
    }

    var systemImage: String {
        if isFolder {
            return "folder"
        }

        switch fileExtension {
        case "jpg", "jpeg", "png", "gif", "heic", "webp":
            return "photo"
        case "mp4", "mov", "m4v":
            return "film"
        case "mp3", "wav", "m4a", "flac":
            return "waveform"
        case "pdf":
            return "doc.richtext"
        case "txt", "md", "json", "xml", "csv", "log", "swift", "js", "ts", "html", "css":
            return "doc.text"
        case "zip", "gz", "tar", "rar", "7z":
            return "archivebox"
        default:
            return "doc"
        }
    }

    private static let inlinePreviewExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "heic", "webp", "tiff", "bmp",
        "pdf",
        "txt", "md", "json", "xml", "csv", "log", "yaml", "yml",
        "swift", "js", "ts", "html", "css", "py", "rb", "go", "rs", "java", "kt", "c", "cpp", "h", "hpp",
        "mp4", "mov", "m4v", "mp3", "wav", "m4a", "flac"
    ]

    private static let inlineImagePreviewExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "heic", "webp", "tiff", "bmp"
    ]

    private static let inlineTextPreviewExtensions: Set<String> = [
        "txt", "md", "json", "xml", "csv", "log", "yaml", "yml",
        "swift", "js", "ts", "html", "css", "py", "rb", "go", "rs", "java", "kt", "c", "cpp", "h", "hpp"
    ]

    private static let inlineMediaPreviewExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mp3", "wav", "m4a", "flac"
    ]
}

extension Int64 {
    var byteCountText: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}

extension Date {
    var listText: String {
        formatted(date: .abbreviated, time: .shortened)
    }
}
