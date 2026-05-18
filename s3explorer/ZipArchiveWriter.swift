//
//  ZipArchiveWriter.swift
//  s3explorer
//
//  Created by Codex on 2026/5/18.
//

import Foundation

enum ZipArchiveWriter {
    struct CentralDirectoryRecord {
        let fileName: Data
        let crc32: UInt32
        let size: UInt32
        let offset: UInt32
    }

    static func write(files: [(source: URL, pathInArchive: String)], to destinationURL: URL) throws {
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }

        FileManager.default.createFile(atPath: destinationURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destinationURL)
        defer { try? handle.close() }

        var records: [CentralDirectoryRecord] = []
        var offset: UInt32 = 0

        for file in files {
            let data = try Data(contentsOf: file.source)
            guard data.count <= UInt32.max else {
                throw S3Error.localFile("ZIP64 is not supported yet. \(file.pathInArchive) is too large.")
            }

            let fileName = Data(file.pathInArchive.utf8)
            let size = UInt32(data.count)
            let crc32 = CRC32.checksum(data)
            let localHeaderSize = UInt32(30 + fileName.count)

            handle.writeUInt32LE(0x04034b50)
            handle.writeUInt16LE(20)
            handle.writeUInt16LE(0)
            handle.writeUInt16LE(0)
            handle.writeUInt16LE(0)
            handle.writeUInt16LE(0)
            handle.writeUInt32LE(crc32)
            handle.writeUInt32LE(size)
            handle.writeUInt32LE(size)
            handle.writeUInt16LE(UInt16(fileName.count))
            handle.writeUInt16LE(0)
            handle.write(fileName)
            handle.write(data)

            records.append(CentralDirectoryRecord(fileName: fileName, crc32: crc32, size: size, offset: offset))
            offset += localHeaderSize + size
        }

        let centralDirectoryOffset = offset

        for record in records {
            handle.writeUInt32LE(0x02014b50)
            handle.writeUInt16LE(20)
            handle.writeUInt16LE(20)
            handle.writeUInt16LE(0)
            handle.writeUInt16LE(0)
            handle.writeUInt16LE(0)
            handle.writeUInt16LE(0)
            handle.writeUInt32LE(record.crc32)
            handle.writeUInt32LE(record.size)
            handle.writeUInt32LE(record.size)
            handle.writeUInt16LE(UInt16(record.fileName.count))
            handle.writeUInt16LE(0)
            handle.writeUInt16LE(0)
            handle.writeUInt16LE(0)
            handle.writeUInt16LE(0)
            handle.writeUInt32LE(0)
            handle.writeUInt32LE(record.offset)
            handle.write(record.fileName)

            offset += UInt32(46 + record.fileName.count)
        }

        let centralDirectorySize = offset - centralDirectoryOffset
        guard records.count <= UInt16.max else {
            throw S3Error.localFile("ZIP64 is not supported yet. The folder contains too many files.")
        }

        handle.writeUInt32LE(0x06054b50)
        handle.writeUInt16LE(0)
        handle.writeUInt16LE(0)
        handle.writeUInt16LE(UInt16(records.count))
        handle.writeUInt16LE(UInt16(records.count))
        handle.writeUInt32LE(centralDirectorySize)
        handle.writeUInt32LE(centralDirectoryOffset)
        handle.writeUInt16LE(0)
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 {
            if crc & 1 == 1 {
                crc = 0xedb88320 ^ (crc >> 1)
            } else {
                crc >>= 1
            }
        }
        return crc
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffffffff
        for byte in data {
            let index = Int((crc ^ UInt32(byte)) & 0xff)
            crc = table[index] ^ (crc >> 8)
        }
        return crc ^ 0xffffffff
    }
}

extension FileHandle {
    func writeUInt16LE(_ value: UInt16) {
        var littleEndian = value.littleEndian
        write(Data(bytes: &littleEndian, count: MemoryLayout<UInt16>.size))
    }

    func writeUInt32LE(_ value: UInt32) {
        var littleEndian = value.littleEndian
        write(Data(bytes: &littleEndian, count: MemoryLayout<UInt32>.size))
    }
}
