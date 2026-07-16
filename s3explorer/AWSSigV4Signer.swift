//
//  AWSSigV4Signer.swift
//  s3explorer
//
//  Created by Codex on 2026/5/18.
//

import CryptoKit
import Foundation

struct AWSSigV4Signer {
    let accessKeyID: String
    let secretAccessKey: String
    let sessionToken: String
    let region: String
    let service: String

    func sign(_ request: URLRequest, payloadHash: String = "UNSIGNED-PAYLOAD", date: Date = Date()) throws -> URLRequest {
        guard let url = request.url, let host = url.host(percentEncoded: false) else {
            throw S3Error.invalidRequest("Missing request URL or host.")
        }

        let amzDate = Self.timestampFormatter.string(from: date)
        let dateStamp = Self.dateFormatter.string(from: date)
        var signedRequest = request
        let hostValue = url.port.map { "\(host):\($0)" } ?? host

        signedRequest.setValue(hostValue, forHTTPHeaderField: "Host")
        signedRequest.setValue(amzDate, forHTTPHeaderField: "x-amz-date")
        signedRequest.setValue(payloadHash, forHTTPHeaderField: "x-amz-content-sha256")
        if !sessionToken.isEmpty {
            signedRequest.setValue(sessionToken, forHTTPHeaderField: "x-amz-security-token")
        }

        let headers = canonicalHeaders(for: signedRequest)
        let signedHeaders = headers.map(\.name).joined(separator: ";")
        let canonicalHeaders = headers.map { "\($0.name):\($0.value)\n" }.joined()
        let canonicalRequest = [
            signedRequest.httpMethod ?? "GET",
            canonicalURI(for: url),
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery ?? "",
            canonicalHeaders,
            signedHeaders,
            payloadHash
        ].joined(separator: "\n")

        let credentialScope = "\(dateStamp)/\(region)/\(service)/aws4_request"
        let stringToSign = [
            "AWS4-HMAC-SHA256",
            amzDate,
            credentialScope,
            Data(canonicalRequest.utf8).sha256Hex
        ].joined(separator: "\n")

        let signature = hmacHex(signingKey(dateStamp: dateStamp), stringToSign)
        let authorization = "AWS4-HMAC-SHA256 Credential=\(accessKeyID)/\(credentialScope), SignedHeaders=\(signedHeaders), Signature=\(signature)"
        signedRequest.setValue(authorization, forHTTPHeaderField: "Authorization")
        return signedRequest
    }

    func presign(_ url: URL, method: String = "GET", expiresIn: Int, date: Date = Date()) throws -> URL {
        guard (1...604_800).contains(expiresIn) else {
            throw S3Error.invalidRequest("Download links must expire between 1 second and 7 days.")
        }
        guard let host = url.host(percentEncoded: false),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw S3Error.invalidRequest("Missing request URL or host.")
        }

        let amzDate = Self.timestampFormatter.string(from: date)
        let dateStamp = Self.dateFormatter.string(from: date)
        let credentialScope = "\(dateStamp)/\(region)/\(service)/aws4_request"
        let hostValue = url.port.map { "\(host):\($0)" } ?? host
        var queryItems = components.queryItems ?? []
        queryItems.append(contentsOf: [
            URLQueryItem(name: "X-Amz-Algorithm", value: "AWS4-HMAC-SHA256"),
            URLQueryItem(name: "X-Amz-Credential", value: "\(accessKeyID)/\(credentialScope)"),
            URLQueryItem(name: "X-Amz-Date", value: amzDate),
            URLQueryItem(name: "X-Amz-Expires", value: String(expiresIn)),
            URLQueryItem(name: "X-Amz-SignedHeaders", value: "host")
        ])
        if !sessionToken.isEmpty {
            queryItems.append(URLQueryItem(name: "X-Amz-Security-Token", value: sessionToken))
        }

        let canonicalQuery = Self.canonicalQuery(from: queryItems)
        let canonicalRequest = [
            method,
            canonicalURI(for: url),
            canonicalQuery,
            "host:\(hostValue)\n",
            "host",
            "UNSIGNED-PAYLOAD"
        ].joined(separator: "\n")
        let stringToSign = [
            "AWS4-HMAC-SHA256",
            amzDate,
            credentialScope,
            Data(canonicalRequest.utf8).sha256Hex
        ].joined(separator: "\n")
        let signature = hmacHex(signingKey(dateStamp: dateStamp), stringToSign)

        queryItems.append(URLQueryItem(name: "X-Amz-Signature", value: signature))
        components.percentEncodedQuery = Self.canonicalQuery(from: queryItems)
        guard let signedURL = components.url else {
            throw S3Error.invalidRequest("Could not create the download URL.")
        }
        return signedURL
    }

    private func canonicalHeaders(for request: URLRequest) -> [(name: String, value: String)] {
        let headers = request.allHTTPHeaderFields ?? [:]
        return headers
            .map { key, value in
                (
                    name: key.lowercased(),
                    value: value
                        .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
                        .joined(separator: " ")
                )
            }
            .sorted { $0.name < $1.name }
    }

    private func canonicalURI(for url: URL) -> String {
        let path = url.path(percentEncoded: false)
        if path.isEmpty {
            return "/"
        }

        return path
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { Self.awsEncode(String($0), encodeSlash: true) }
            .joined(separator: "/")
    }

    private func signingKey(dateStamp: String) -> Data {
        let kDate = hmac(Data("AWS4\(secretAccessKey)".utf8), dateStamp)
        let kRegion = hmac(kDate, region)
        let kService = hmac(kRegion, service)
        return hmac(kService, "aws4_request")
    }

    private func hmac(_ key: Data, _ message: String) -> Data {
        let key = SymmetricKey(data: key)
        let authenticationCode = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key)
        return Data(authenticationCode)
    }

    private func hmacHex(_ key: Data, _ message: String) -> String {
        hmac(key, message).hexEncodedString
    }

    static func awsEncode(_ value: String, encodeSlash: Bool) -> String {
        var result = ""
        for byte in value.utf8 {
            if isUnreserved(byte) {
                result.append(Character(UnicodeScalar(byte)))
            } else if byte == 47 && !encodeSlash {
                result.append("/")
            } else {
                result += String(format: "%%%02X", byte)
            }
        }
        return result
    }

    private static func canonicalQuery(from queryItems: [URLQueryItem]) -> String {
        queryItems
            .map {
                (
                    name: awsEncode($0.name, encodeSlash: true),
                    value: awsEncode($0.value ?? "", encodeSlash: true)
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

    private static func isUnreserved(_ byte: UInt8) -> Bool {
        (byte >= 65 && byte <= 90) ||
        (byte >= 97 && byte <= 122) ||
        (byte >= 48 && byte <= 57) ||
        byte == 45 ||
        byte == 46 ||
        byte == 95 ||
        byte == 126
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd"
        return formatter
    }()
}

extension Data {
    var sha256Hex: String {
        Data(SHA256.hash(data: self)).hexEncodedString
    }

    var hexEncodedString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
