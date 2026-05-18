//
//  S3Models.swift
//  s3explorer
//
//  Created by Codex on 2026/5/18.
//

import Foundation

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

enum S3EntryKind: String, Codable {
    case folder
    case object
}

struct S3Entry: Identifiable, Hashable {
    let key: String
    let name: String
    let kind: S3EntryKind
    let size: Int64
    let lastModified: Date?
    let eTag: String?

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
