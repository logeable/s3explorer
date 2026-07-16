//
//  S3Client.swift
//  s3explorer
//
//  Created by Codex on 2026/5/18.
//

import Foundation
import UniformTypeIdentifiers

enum S3Error: LocalizedError {
    case invalidConfiguration(String)
    case invalidRequest(String)
    case service(statusCode: Int, message: String)
    case localFile(String)

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let message), .invalidRequest(let message), .localFile(let message):
            return message
        case .service(let statusCode, let message):
            return "S3 returned HTTP \(statusCode): \(message)"
        }
    }
}

final class S3Client {
    private let connection: S3Connection
    private let signer: AWSSigV4Signer
    private let session: URLSession

    init(connection: S3Connection, session: URLSession = .shared) {
        self.connection = connection
        self.session = session
        self.signer = AWSSigV4Signer(
            accessKeyID: connection.accessKeyID,
            secretAccessKey: connection.secretAccessKey,
            sessionToken: connection.sessionToken,
            region: connection.region,
            service: "s3"
        )
    }

    func list(prefix: String) async throws -> [S3Entry] {
        var entries: [S3Entry] = []
        var continuationToken: String?

        repeat {
            var query = [
                URLQueryItem(name: "list-type", value: "2"),
                URLQueryItem(name: "delimiter", value: "/")
            ]

            if !prefix.isEmpty {
                query.append(URLQueryItem(name: "prefix", value: prefix))
            }

            if let continuationToken {
                query.append(URLQueryItem(name: "continuation-token", value: continuationToken))
            }

            let request = try signedRequest(method: "GET", key: "", queryItems: query)
            let (data, response) = try await session.data(for: request)
            try validate(response: response, data: data)

            let page = try S3ListXMLParser.parse(data: data, currentPrefix: prefix)
            entries.append(contentsOf: page.entries)
            continuationToken = page.nextContinuationToken
        } while continuationToken != nil

        return entries.sorted { left, right in
            if left.kind != right.kind {
                return left.kind == .folder
            }
            return left.displayName.localizedStandardCompare(right.displayName) == .orderedAscending
        }
    }

    func listRecursive(prefix: String) async throws -> [S3Entry] {
        var files: [S3Entry] = []
        var continuationToken: String?

        repeat {
            var query = [
                URLQueryItem(name: "list-type", value: "2")
            ]

            if !prefix.isEmpty {
                query.append(URLQueryItem(name: "prefix", value: prefix))
            }

            if let continuationToken {
                query.append(URLQueryItem(name: "continuation-token", value: continuationToken))
            }

            let request = try signedRequest(method: "GET", key: "", queryItems: query)
            let (data, response) = try await session.data(for: request)
            try validate(response: response, data: data)

            let page = try S3ListXMLParser.parse(data: data, currentPrefix: prefix)
            files.append(contentsOf: page.entries.filter { !$0.isFolder && $0.key != prefix })
            continuationToken = page.nextContinuationToken
        } while continuationToken != nil

        return files.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
    }

    func downloadObject(key: String, to destinationURL: URL) async throws {
        let request = try signedRequest(method: "GET", key: key, queryItems: [])
        let (temporaryURL, response) = try await session.download(for: request)
        try validate(response: response, data: nil)

        let fileManager = FileManager.default
        let parent = destinationURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        try fileManager.moveItem(at: temporaryURL, to: destinationURL)
    }

    func uploadObject(from sourceURL: URL, key: String) async throws {
        let sanitizedKey = key.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !sanitizedKey.isEmpty else {
            throw S3Error.invalidRequest("Upload destination key cannot be empty.")
        }

        let resourceValues = try sourceURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard resourceValues.isRegularFile == true else {
            throw S3Error.localFile("Only regular files can be uploaded.")
        }

        let headers = [
            "Content-Type": contentType(for: sourceURL)
        ]

        let request = try signedRequest(method: "PUT", key: sanitizedKey, queryItems: [], headers: headers)
        let (data, response) = try await session.upload(for: request, fromFile: sourceURL)
        try validate(response: response, data: data)
    }

    func deleteObject(key: String) async throws {
        let sanitizedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitizedKey.isEmpty else {
            throw S3Error.invalidRequest("Delete key cannot be empty.")
        }

        let request = try signedRequest(method: "DELETE", key: sanitizedKey, queryItems: [])
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
    }

    func deleteObjects(keys: [String], progress: @escaping (String) async -> Void) async throws {
        for key in keys {
            await progress(key)
            try await deleteObject(key: key)
        }
    }

    func temporaryObjectURL(for entry: S3Entry) async throws -> URL {
        let targetURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("s3explorer-previews", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent(entry.name)

        try await downloadObject(key: entry.key, to: targetURL)
        return targetURL
    }

    func downloadURL(for entry: S3Entry, expiresIn: Int = 3_600) throws -> URL {
        guard !entry.isFolder else {
            throw S3Error.invalidRequest("Download links can only be created for files.")
        }
        guard let url = buildURL(
            key: entry.key,
            queryItems: [URLQueryItem(name: "response-content-disposition", value: "attachment")]
        ) else {
            throw S3Error.invalidConfiguration("Invalid endpoint, bucket, or object key.")
        }
        return try signer.presign(url, expiresIn: expiresIn)
    }

    func downloadFolderAsZip(prefix: String, to destinationURL: URL, progress: @escaping (String) async -> Void) async throws {
        let files = try await listRecursive(prefix: prefix)
        if files.isEmpty {
            throw S3Error.localFile("This folder does not contain any files.")
        }

        let temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("s3explorer-folder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)

        var localFiles: [(source: URL, pathInArchive: String)] = []
        for file in files {
            await progress(file.name)
            let relativePath = archivePath(for: file.key, removing: prefix)
            let localURL = temporaryRoot.appendingPathComponent(relativePath)
            try await downloadObject(key: file.key, to: localURL)
            localFiles.append((localURL, relativePath))
        }

        await progress("Creating ZIP archive")
        try ZipArchiveWriter.write(files: localFiles, to: destinationURL)
        try? FileManager.default.removeItem(at: temporaryRoot)
    }

    private func archivePath(for key: String, removing prefix: String) -> String {
        let trimmed = key.hasPrefix(prefix) ? String(key.dropFirst(prefix.count)) : key
        let result = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return result.isEmpty ? URL(fileURLWithPath: key).lastPathComponent : result
    }

    private func signedRequest(
        method: String,
        key: String,
        queryItems: [URLQueryItem],
        headers: [String: String] = [:]
    ) throws -> URLRequest {
        guard let url = buildURL(key: key, queryItems: queryItems) else {
            throw S3Error.invalidConfiguration("Invalid endpoint, bucket, or object key.")
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        headers.forEach { key, value in
            request.setValue(value, forHTTPHeaderField: key)
        }
        return try signer.sign(request)
    }

    private func contentType(for url: URL) -> String {
        if let type = UTType(filenameExtension: url.pathExtension),
           let mimeType = type.preferredMIMEType {
            return mimeType
        }
        return "application/octet-stream"
    }

    private func buildURL(key: String, queryItems: [URLQueryItem]) -> URL? {
        guard let endpoint = connection.normalizedEndpoint,
              var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let bucket = connection.bucket.trimmingCharacters(in: .whitespacesAndNewlines)
        let pathSegments = key.split(separator: "/", omittingEmptySubsequences: false).map(String.init)

        if connection.usePathStyle {
            components.percentEncodedPath = "/" + ([bucket] + pathSegments)
                .filter { !$0.isEmpty }
                .map { AWSSigV4Signer.awsEncode($0, encodeSlash: true) }
                .joined(separator: "/")
        } else {
            guard let host = components.host else { return nil }
            components.host = "\(bucket).\(host)"
            components.percentEncodedPath = pathSegments.isEmpty || key.isEmpty
                ? "/"
                : "/" + pathSegments.map { AWSSigV4Signer.awsEncode($0, encodeSlash: true) }.joined(separator: "/")
        }

        components.percentEncodedQuery = canonicalQuery(from: queryItems)
        return components.url
    }

    private func canonicalQuery(from queryItems: [URLQueryItem]) -> String? {
        guard !queryItems.isEmpty else {
            return nil
        }

        return queryItems
            .map {
                (
                    name: AWSSigV4Signer.awsEncode($0.name, encodeSlash: true),
                    value: AWSSigV4Signer.awsEncode($0.value ?? "", encodeSlash: true)
                )
            }
            .sorted {
                if $0.name == $1.name {
                    return $0.value < $1.value
                }
                return $0.name < $1.name
            }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "&")
    }

    private func validate(response: URLResponse, data: Data?) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw S3Error.service(statusCode: -1, message: "Missing HTTP response.")
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            var message = HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode)
            if let data,
               let responseBody = String(data: data, encoding: .utf8) {
                let trimmedBody = responseBody.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
                if !trimmedBody.isEmpty {
                    message = trimmedBody
                }
            }
            throw S3Error.service(statusCode: httpResponse.statusCode, message: message)
        }
    }
}
