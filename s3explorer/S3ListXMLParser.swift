//
//  S3ListXMLParser.swift
//  s3explorer
//
//  Created by Codex on 2026/5/18.
//

import Foundation

struct S3ListPage {
    let entries: [S3Entry]
    let nextContinuationToken: String?
}

final class S3ListXMLParser: NSObject, XMLParserDelegate {
    private let currentPrefix: String
    private var entries: [S3Entry] = []
    private var nextContinuationToken: String?
    private var buffer = ""
    private var currentObject: [String: String]?
    private var currentCommonPrefix: String?

    private static let dateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let fallbackDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    init(currentPrefix: String) {
        self.currentPrefix = currentPrefix
    }

    static func parse(data: Data, currentPrefix: String) throws -> S3ListPage {
        let delegate = S3ListXMLParser(currentPrefix: currentPrefix)
        let parser = XMLParser(data: data)
        parser.delegate = delegate

        guard parser.parse() else {
            throw S3Error.service(statusCode: -1, message: parser.parserError?.localizedDescription ?? "Unable to parse S3 XML response.")
        }

        return S3ListPage(entries: delegate.entries, nextContinuationToken: delegate.nextContinuationToken)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        buffer = ""

        if elementName == "Contents" {
            currentObject = [:]
        } else if elementName == "CommonPrefixes" {
            currentCommonPrefix = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)

        if currentObject != nil {
            switch elementName {
            case "Key", "LastModified", "ETag", "Size", "StorageClass":
                currentObject?[elementName] = value
            case "Contents":
                appendObject()
                currentObject = nil
            default:
                break
            }
        } else if currentCommonPrefix != nil {
            if elementName == "Prefix" {
                currentCommonPrefix = value
            } else if elementName == "CommonPrefixes" {
                appendFolder()
                currentCommonPrefix = nil
            }
        } else if elementName == "NextContinuationToken" {
            nextContinuationToken = value.isEmpty ? nil : value
        }

        buffer = ""
    }

    private func appendObject() {
        guard let currentObject,
              let key = currentObject["Key"],
              key != currentPrefix else {
            return
        }

        let size = Int64(currentObject["Size"] ?? "") ?? 0
        let lastModifiedText = currentObject["LastModified"] ?? ""
        let lastModified = Self.dateFormatter.date(from: lastModifiedText) ?? Self.fallbackDateFormatter.date(from: lastModifiedText)
        let name = nameForObject(key: key)

        entries.append(S3Entry(
            key: key,
            name: name,
            kind: .object,
            size: size,
            lastModified: lastModified,
            eTag: currentObject["ETag"]?.trimmingCharacters(in: CharacterSet(charactersIn: "\"")),
            storageClass: currentObject["StorageClass"]
        ))
    }

    private func appendFolder() {
        guard let prefix = currentCommonPrefix, !prefix.isEmpty else {
            return
        }

        entries.append(S3Entry(
            key: prefix,
            name: nameForFolder(prefix: prefix),
            kind: .folder,
            size: 0,
            lastModified: nil,
            eTag: nil,
            storageClass: nil
        ))
    }

    private func nameForFolder(prefix: String) -> String {
        let trimmed = prefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return trimmed.split(separator: "/").last.map(String.init) ?? prefix
    }

    private func nameForObject(key: String) -> String {
        let trimmed = currentPrefix.isEmpty ? key : String(key.dropFirst(currentPrefix.count))
        return trimmed.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? key
    }
}
