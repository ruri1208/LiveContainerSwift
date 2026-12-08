
//
// ArchiveEngine.swift
// App
//
// ZIP / IPA extraction and validation.
// Supports ZIP32 and ZIP64 archives.
//

import Foundation
import zlib

// MARK: - Errors

enum ArchiveEngineError: LocalizedError {
    
    case invalidArchive
    case unsupportedZIP64
    case unsupportedMultiDiskArchive
    case encryptedArchive
    case unsupportedCompressionMethod(UInt16)
    case decompressionFailed
    case checksumMismatch
    case sizeMismatch
    case archiveTooLarge
    case unsafePath(String)
    case symbolicLinkNotSupported(String)
    case destinationIsNotDirectory
    case invalidIPA
    case applicationBundleNotFound
    case invalidEntry
    
    var errorDescription: String? {
        
        switch self {
            
        case .invalidArchive:
            return "The ZIP archive is invalid or corrupted."
            
        case .unsupportedZIP64:
            return "The ZIP64 archive format is not supported."
            
        case .unsupportedMultiDiskArchive:
            return "Multi-disk ZIP archives are not supported."
            
        case .encryptedArchive:
            return "Encrypted ZIP entries are not supported."
            
        case .unsupportedCompressionMethod(let method):
            return "Unsupported ZIP compression method: \(method)."
            
        case .decompressionFailed:
            return "Failed to decompress ZIP entry data."
            
        case .checksumMismatch:
            return "ZIP entry checksum verification failed."
            
        case .sizeMismatch:
            return "The extracted file size does not match the archive."
            
        case .archiveTooLarge:
            return "The archive exceeds the extraction size limit."
            
        case .unsafePath(let path):
            return "Unsafe archive entry path: \(path)"
            
        case .symbolicLinkNotSupported(let path):
            return "Symbolic links are not supported: \(path)"
            
        case .destinationIsNotDirectory:
            return "The extraction destination is not a directory."
            
        case .invalidIPA:
            return "The archive is not a valid IPA structure."
            
        case .applicationBundleNotFound:
            return "No application bundle was found in the IPA."
            
        case .invalidEntry:
            return "The ZIP archive contains an invalid entry."
        }
    }
}

// MARK: - Limits

struct ArchiveLimits {
    
    /// Maximum total uncompressed size.
    var maximumUncompressedSize: Int64 = 2_147_483_648
    
    /// Maximum number of entries.
    var maximumEntryCount: Int = 100_000
    
    static let `default` = ArchiveLimits()
}

// MARK: - Archive Engine

enum ArchiveEngine {
    
    private static let endSignature: UInt32 = 0x06054B50
    private static let zip64EndSignature: UInt32 = 0x06064B50
    private static let zip64LocatorSignature: UInt32 = 0x07064B50
    private static let centralDirectorySignature: UInt32 = 0x02014B50
    private static let localFileSignature: UInt32 = 0x04034B50
    
    private static let zip64ExtraFieldID: UInt16 = 0x0001
    
    // MARK: Public API
    
    /// Extracts a ZIP archive into a destination directory.
    ///
    /// Supports ZIP32 and ZIP64 metadata.
    /// The archive is currently loaded into memory.
    static func extract(
        archiveURL: URL,
        to destinationURL: URL,
        fileManager: FileManager = .default,
        limits: ArchiveLimits = .default
    ) throws {
        
        guard limits.maximumUncompressedSize >= 0,
              limits.maximumEntryCount > 0 else {
            throw ArchiveEngineError.archiveTooLarge
        }
        
        let archiveData: Data
        
        do {
            archiveData = try Data(contentsOf: archiveURL)
        } catch {
            throw ArchiveEngineError.invalidArchive
        }
        
        guard archiveData.count >= 22 else {
            throw ArchiveEngineError.invalidArchive
        }
        
        let destination = destinationURL.standardizedFileURL
        
        if fileManager.fileExists(atPath: destination.path) {
            
            var isDirectory: ObjCBool = false
            
            guard fileManager.fileExists(
                atPath: destination.path,
                isDirectory: &isDirectory
            ), isDirectory.boolValue else {
                throw ArchiveEngineError.destinationIsNotDirectory
            }
            
        } else {
            
            try fileManager.createDirectory(
                at: destination,
                withIntermediateDirectories: true
            )
        }
        
        let endRecord = try locateEndRecord(
            in: archiveData
        )
        
        guard endRecord.diskNumber == 0,
              endRecord.centralDirectoryDisk == 0,
              endRecord.entriesOnDisk == endRecord.totalEntries else {
            throw ArchiveEngineError.unsupportedMultiDiskArchive
        }
        
        guard endRecord.totalEntries > 0 else {
            throw ArchiveEngineError.invalidArchive
        }
        
        guard endRecord.totalEntries <= UInt64(Int.max),
              endRecord.totalEntries <= UInt64(limits.maximumEntryCount) else {
            throw ArchiveEngineError.archiveTooLarge
        }
        
        guard endRecord.centralDirectoryOffset <= UInt64(Int.max),
              endRecord.centralDirectorySize <= UInt64(Int.max) else {
            throw ArchiveEngineError.archiveTooLarge
        }
        
        let entryCount = Int(endRecord.totalEntries)
        let centralStart = Int(endRecord.centralDirectoryOffset)
        let centralSize = Int(endRecord.centralDirectorySize)
        
        guard centralStart >= 0,
              centralSize >= 0,
              centralStart <= archiveData.count,
              centralSize <= archiveData.count - centralStart else {
            throw ArchiveEngineError.invalidArchive
        }
        
        let centralEnd = centralStart + centralSize
        
        guard centralEnd <= endRecord.centralDirectoryBoundary else {
            throw ArchiveEngineError.invalidArchive
        }
        
        var cursor = centralStart
        var totalUncompressedSize: UInt64 = 0
        
        let maximumUncompressedSize = UInt64(
            limits.maximumUncompressedSize
        )
        
        for _ in 0..<entryCount {
            
            guard cursor <= centralEnd,
                  centralEnd - cursor >= 46 else {
                throw ArchiveEngineError.invalidArchive
            }
            
            guard readUInt32(
                archiveData,
                at: cursor
            ) == centralDirectorySignature else {
                throw ArchiveEngineError.invalidArchive
            }
            
            let madeBy = readUInt16(
                archiveData,
                at: cursor + 4
            )
            
            let flags = readUInt16(
                archiveData,
                at: cursor + 8
            )
            
            let method = readUInt16(
                archiveData,
                at: cursor + 10
            )
            
            let expectedCRC = readUInt32(
                archiveData,
                at: cursor + 16
            )
            
            let compressedSizeRaw = readUInt32(
                archiveData,
                at: cursor + 20
            )
            
            let uncompressedSizeRaw = readUInt32(
                archiveData,
                at: cursor + 24
            )
            
            let nameLength = Int(
                readUInt16(archiveData, at: cursor + 28)
            )
            
            let extraLength = Int(
                readUInt16(archiveData, at: cursor + 30)
            )
            
            let commentLength = Int(
                readUInt16(archiveData, at: cursor + 32)
            )
            
            let diskStartRaw = readUInt16(
                archiveData,
                at: cursor + 34
            )
            
            let externalAttributes = readUInt32(
                archiveData,
                at: cursor + 38
            )
            
            let localHeaderOffsetRaw = readUInt32(
                archiveData,
                at: cursor + 42
            )
            
            let variableLength = nameLength + extraLength + commentLength
            
            guard variableLength <= centralEnd - cursor - 46 else {
                throw ArchiveEngineError.invalidArchive
            }
            
            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLength
            let extraStart = nameEnd
            let extraEnd = extraStart + extraLength
            
            let nameData = archiveData.subdata(
                in: nameStart..<nameEnd
            )
            
            let extraData = archiveData.subdata(
                in: extraStart..<extraEnd
            )
            
            guard let rawName = decodeEntryName(
                nameData,
                flags: flags
            ) else {
                throw ArchiveEngineError.invalidEntry
            }
            
            // Resolve ZIP32 / ZIP64 fields.
            
            let resolved = try resolveEntrySizes(
                compressedSizeRaw: compressedSizeRaw,
                uncompressedSizeRaw: uncompressedSizeRaw,
                localHeaderOffsetRaw: localHeaderOffsetRaw,
                diskStartRaw: diskStartRaw,
                extraData: extraData
            )
            
            guard resolved.diskStart == 0 else {
                throw ArchiveEngineError.unsupportedMultiDiskArchive
            }
            
            let compressedSize64 = resolved.compressedSize
            let uncompressedSize64 = resolved.uncompressedSize
            let localHeaderOffset64 = resolved.localHeaderOffset
            
            guard uncompressedSize64 <= maximumUncompressedSize,
                  totalUncompressedSize <= maximumUncompressedSize - uncompressedSize64 else {
                throw ArchiveEngineError.archiveTooLarge
            }
            
            totalUncompressedSize += uncompressedSize64
            
            guard compressedSize64 <= UInt64(Int.max),
                  uncompressedSize64 <= UInt64(Int.max),
                  localHeaderOffset64 <= UInt64(Int.max) else {
                throw ArchiveEngineError.archiveTooLarge
            }
            
            let compressedSize = Int(compressedSize64)
            let uncompressedSize = Int(uncompressedSize64)
            let localHeaderOffset = Int(localHeaderOffset64)
            
            // Encryption is not supported.
            
            guard flags & 0x0001 == 0,
                  flags & 0x0040 == 0,
                  flags & 0x2000 == 0 else {
                throw ArchiveEngineError.encryptedArchive
            }
            
            let path = try validatedRelativePath(rawName)
            
            let isDirectory = rawName.hasSuffix("/")
            
            if !isDirectory {
                
                try rejectSymbolicLink(
                    madeBy: madeBy,
                    externalAttributes: externalAttributes,
                    path: rawName
                )
            }
            
            let targetURL = destination
                .appendingPathComponent(
                    path,
                    isDirectory: isDirectory
                )
                .standardizedFileURL
            
            try ensureContained(
                targetURL,
                inside: destination,
                originalPath: rawName
            )
            
            if isDirectory {
                
                try fileManager.createDirectory(
                    at: targetURL,
                    withIntermediateDirectories: true
                )
                
            } else {
                
                let output = try extractEntry(
                    archiveData: archiveData,
                    localHeaderOffset: localHeaderOffset,
                    compressedSize: compressedSize,
                    uncompressedSize: uncompressedSize,
                    expectedCRC: expectedCRC,
                    centralMethod: method,
                    centralFlags: flags
                )
                
                let parent = targetURL.deletingLastPathComponent()
                
                try fileManager.createDirectory(
                    at: parent,
                    withIntermediateDirectories: true
                )
                
                try output.write(
                    to: targetURL,
                    options: .atomic
                )
            }
            
            cursor += 46 + variableLength
        }
        
        guard cursor == centralEnd else {
            throw ArchiveEngineError.invalidArchive
        }
    }
    
    /// Extracts an IPA and returns its Payload/*.app directory.
    static func extractIPA(
        at archiveURL: URL,
        to destinationURL: URL,
        fileManager: FileManager = .default,
        limits: ArchiveLimits = .default
    ) throws -> URL {
        
        try extract(
            archiveURL: archiveURL,
            to: destinationURL,
            fileManager: fileManager,
            limits: limits
        )
        
        let payloadURL = destinationURL
            .appendingPathComponent(
                "Payload",
                isDirectory: true
            )
        
        var isDirectory: ObjCBool = false
        
        guard fileManager.fileExists(
            atPath: payloadURL.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {
            throw ArchiveEngineError.invalidIPA
        }
        
        let contents = try fileManager.contentsOfDirectory(
            at: payloadURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        
        let appBundles = contents.filter { url in
            
            guard url.pathExtension.lowercased() == "app" else {
                return false
            }
            
            let values = try? url.resourceValues(
                forKeys: [.isDirectoryKey]
            )
            
            return values?.isDirectory == true
        }
        
        guard let appBundle = appBundles.first else {
            throw ArchiveEngineError.applicationBundleNotFound
        }
        
        return appBundle
    }
    
    // MARK: - End Records
    
    private struct EndRecord {
        
        let offset: Int
        
        let diskNumber: UInt32
        
        let centralDirectoryDisk: UInt32
        
        let entriesOnDisk: UInt64
        
        let totalEntries: UInt64
        
        let centralDirectorySize: UInt64
        
        let centralDirectoryOffset: UInt64
        
        let centralDirectoryBoundary: Int
    }
    
    private static func locateEndRecord(
        in data: Data
    ) throws -> EndRecord {
        
        let minimumOffset = max(
            0,
            data.count - 22 - 65_535
        )
        
        var offset = data.count - 22
        
        while offset >= minimumOffset {
            
            if readUInt32(data, at: offset) == endSignature {
                
                let commentLength = Int(
                    readUInt16(data, at: offset + 20)
                )
                
                guard commentLength <= data.count - offset - 22 else {
                    throw ArchiveEngineError.invalidArchive
                }
                
                let diskNumber = UInt32(
                    readUInt16(data, at: offset + 4)
                )
                
                let centralDirectoryDisk = UInt32(
                    readUInt16(data, at: offset + 6)
                )
                
                let entriesOnDisk = UInt64(
                    readUInt16(data, at: offset + 8)
                )
                
                let totalEntries = UInt64(
                    readUInt16(data, at: offset + 10)
                )
                
                let centralDirectorySize = UInt64(
                    readUInt32(data, at: offset + 12)
                )
                
                let centralDirectoryOffset = UInt64(
                    readUInt32(data, at: offset + 16)
                )
                
                // ZIP64 locator must immediately precede
                // the classic End of Central Directory.
                
                if offset >= 20,
                   readUInt32(data, at: offset - 20) == zip64LocatorSignature {
                    
                    return try locateZIP64EndRecord(
                        in: data,
                        classicEndOffset: offset
                    )
                }
                
                // ZIP64 sentinel values without a locator
                // indicate an incomplete or invalid ZIP64 archive.
                
                if entriesOnDisk == UInt64(UInt16.max) ||
                    totalEntries == UInt64(UInt16.max) ||
                    centralDirectorySize == UInt64(UInt32.max) ||
                    centralDirectoryOffset == UInt64(UInt32.max) {
                    
                    throw ArchiveEngineError.unsupportedZIP64
                }
                
                return EndRecord(
                    offset: offset,
                    diskNumber: diskNumber,
                    centralDirectoryDisk: centralDirectoryDisk,
                    entriesOnDisk: entriesOnDisk,
                    totalEntries: totalEntries,
                    centralDirectorySize: centralDirectorySize,
                    centralDirectoryOffset: centralDirectoryOffset,
                    centralDirectoryBoundary: offset
                )
            }
            
            if offset == minimumOffset {
                break
            }
            
            offset -= 1
        }
        
        throw ArchiveEngineError.invalidArchive
    }
    
    // MARK: - ZIP64 End Record
    
    private static func locateZIP64EndRecord(
        in data: Data,
        classicEndOffset: Int
    ) throws -> EndRecord {
        
        let locatorOffset = classicEndOffset - 20
        
        guard locatorOffset >= 0,
              readUInt32(data, at: locatorOffset) == zip64LocatorSignature else {
            throw ArchiveEngineError.invalidArchive
        }
        
        let zip64DiskNumber = readUInt32(
            data,
            at: locatorOffset + 4
        )
        
        let zip64EndOffsetRaw = readUInt64(
            data,
            at: locatorOffset + 8
        )
        
        let totalDisks = readUInt32(
            data,
            at: locatorOffset + 16
        )
        
        guard zip64DiskNumber == 0,
              totalDisks == 1 else {
            throw ArchiveEngineError.unsupportedMultiDiskArchive
        }
        
        guard zip64EndOffsetRaw <= UInt64(Int.max) else {
            throw ArchiveEngineError.archiveTooLarge
        }
        
        let zip64EndOffset = Int(zip64EndOffsetRaw)
        
        guard zip64EndOffset >= 0,
              zip64EndOffset <= locatorOffset,
              locatorOffset - zip64EndOffset >= 56 else {
            throw ArchiveEngineError.invalidArchive
        }
        
        guard readUInt32(
            data,
            at: zip64EndOffset
        ) == zip64EndSignature else {
            throw ArchiveEngineError.invalidArchive
        }
        
        let recordSize = readUInt64(
            data,
            at: zip64EndOffset + 4
        )
        
        // The fixed ZIP64 EOCD body is at least 44 bytes.
        
        guard recordSize >= 44,
              recordSize <= UInt64(Int.max) else {
            throw ArchiveEngineError.invalidArchive
        }
        
        let recordSizeInt = Int(recordSize)
        
        guard recordSizeInt <= locatorOffset - zip64EndOffset - 12 else {
            throw ArchiveEngineError.invalidArchive
        }
        
        let recordEnd = zip64EndOffset + 12 + recordSizeInt
        
        guard recordEnd <= locatorOffset else {
            throw ArchiveEngineError.invalidArchive
        }
        
        let diskNumber = readUInt32(
            data,
            at: zip64EndOffset + 16
        )
        
        let centralDirectoryDisk = readUInt32(
            data,
            at: zip64EndOffset + 20
        )
        
        let entriesOnDisk = readUInt64(
            data,
            at: zip64EndOffset + 24
        )
        
        let totalEntries = readUInt64(
            data,
            at: zip64EndOffset + 32
        )
        
        let centralDirectorySize = readUInt64(
            data,
            at: zip64EndOffset + 40
        )
        
        let centralDirectoryOffset = readUInt64(
            data,
            at: zip64EndOffset + 48
        )
        
        return EndRecord(
            offset: classicEndOffset,
            diskNumber: diskNumber,
            centralDirectoryDisk: centralDirectoryDisk,
            entriesOnDisk: entriesOnDisk,
            totalEntries: totalEntries,
            centralDirectorySize: centralDirectorySize,
            centralDirectoryOffset: centralDirectoryOffset,
            centralDirectoryBoundary: zip64EndOffset
        )
    }
    
    // MARK: - ZIP64 Entry Fields
    
    private struct ResolvedEntrySizes {
        
        let compressedSize: UInt64
        let uncompressedSize: UInt64
        let localHeaderOffset: UInt64
        let diskStart: UInt32
    }
    
    private static func resolveEntrySizes(
        compressedSizeRaw: UInt32,
        uncompressedSizeRaw: UInt32,
        localHeaderOffsetRaw: UInt32,
        diskStartRaw: UInt16,
        extraData: Data
    ) throws -> ResolvedEntrySizes {
        
        let needsUncompressedSize =
        uncompressedSizeRaw == UInt32.max
        
        let needsCompressedSize =
        compressedSizeRaw == UInt32.max
        
        let needsLocalHeaderOffset =
        localHeaderOffsetRaw == UInt32.max
        
        let needsDiskStart =
        diskStartRaw == UInt16.max
        
        var uncompressedSize = UInt64(uncompressedSizeRaw)
        var compressedSize = UInt64(compressedSizeRaw)
        var localHeaderOffset = UInt64(localHeaderOffsetRaw)
        var diskStart = UInt32(diskStartRaw)
        
        let needsZIP64 =
        needsUncompressedSize ||
        needsCompressedSize ||
        needsLocalHeaderOffset ||
        needsDiskStart
        
        if needsZIP64 {
            
            guard let zip64Values = try findZIP64ExtraField(
                in: extraData,
                needsUncompressedSize: needsUncompressedSize,
                needsCompressedSize: needsCompressedSize,
                needsLocalHeaderOffset: needsLocalHeaderOffset,
                needsDiskStart: needsDiskStart
            ) else {
                throw ArchiveEngineError.invalidEntry
            }
            
            var cursor = 0
            
            if needsUncompressedSize {
                uncompressedSize = zip64Values.values[cursor]
                cursor += 1
            }
            
            if needsCompressedSize {
                compressedSize = zip64Values.values[cursor]
                cursor += 1
            }
            
            if needsLocalHeaderOffset {
                localHeaderOffset = zip64Values.values[cursor]
                cursor += 1
            }
            
            if needsDiskStart {
                guard zip64Values.diskStart != nil else {
                    throw ArchiveEngineError.invalidEntry
                }
                
                diskStart = zip64Values.diskStart!
            }
        }
        
        return ResolvedEntrySizes(
            compressedSize: compressedSize,
            uncompressedSize: uncompressedSize,
            localHeaderOffset: localHeaderOffset,
            diskStart: diskStart
        )
    }
    
    private struct ZIP64ExtraValues {
        
        let values: [UInt64]
        let diskStart: UInt32?
    }
    
    private static func findZIP64ExtraField(
        in extraData: Data,
        needsUncompressedSize: Bool,
        needsCompressedSize: Bool,
        needsLocalHeaderOffset: Bool,
        needsDiskStart: Bool
    ) throws -> ZIP64ExtraValues? {
        
        var cursor = 0
        
        while cursor < extraData.count {
            
            guard extraData.count - cursor >= 4 else {
                throw ArchiveEngineError.invalidEntry
            }
            
            let fieldID = readUInt16(
                extraData,
                at: cursor
            )
            
            let fieldLength = Int(
                readUInt16(
                    extraData,
                    at: cursor + 2
                )
            )
            
            cursor += 4
            
            guard fieldLength <= extraData.count - cursor else {
                throw ArchiveEngineError.invalidEntry
            }
            
            let fieldEnd = cursor + fieldLength
            
            if fieldID == zip64ExtraFieldID {
                
                let fieldData = extraData.subdata(
                    in: cursor..<fieldEnd
                )
                
                var values: [UInt64] = []
                var valueCursor = 0
                
                if needsUncompressedSize {
                    
                    guard fieldData.count - valueCursor >= 8 else {
                        throw ArchiveEngineError.invalidEntry
                    }
                    
                    values.append(
                        readUInt64(fieldData, at: valueCursor)
                    )
                    
                    valueCursor += 8
                }
                
                if needsCompressedSize {
                    
                    guard fieldData.count - valueCursor >= 8 else {
                        throw ArchiveEngineError.invalidEntry
                    }
                    
                    values.append(
                        readUInt64(fieldData, at: valueCursor)
                    )
                    
                    valueCursor += 8
                }
                
                if needsLocalHeaderOffset {
                    
                    guard fieldData.count - valueCursor >= 8 else {
                        throw ArchiveEngineError.invalidEntry
                    }
                    
                    values.append(
                        readUInt64(fieldData, at: valueCursor)
                    )
                    
                    valueCursor += 8
                }
                
                var diskStart: UInt32?
                
                if needsDiskStart {
                    
                    guard fieldData.count - valueCursor >= 4 else {
                        throw ArchiveEngineError.invalidEntry
                    }
                    
                    diskStart = readUInt32(
                        fieldData,
                        at: valueCursor
                    )
                }
                
                return ZIP64ExtraValues(
                    values: values,
                    diskStart: diskStart
                )
            }
            
            cursor = fieldEnd
        }
        
        return nil
    }
    
    // MARK: - Entry Extraction
    
    private static func extractEntry(
        archiveData: Data,
        localHeaderOffset: Int,
        compressedSize: Int,
        uncompressedSize: Int,
        expectedCRC: UInt32,
        centralMethod: UInt16,
        centralFlags: UInt16
    ) throws -> Data {
        
        guard localHeaderOffset >= 0,
              localHeaderOffset <= archiveData.count,
              archiveData.count - localHeaderOffset >= 30 else {
            throw ArchiveEngineError.invalidArchive
        }
        
        guard readUInt32(
            archiveData,
            at: localHeaderOffset
        ) == localFileSignature else {
            throw ArchiveEngineError.invalidArchive
        }
        
        let localFlags = readUInt16(
            archiveData,
            at: localHeaderOffset + 6
        )
        
        let localMethod = readUInt16(
            archiveData,
            at: localHeaderOffset + 8
        )
        
        let localNameLength = Int(
            readUInt16(
                archiveData,
                at: localHeaderOffset + 26
            )
        )
        
        let localExtraLength = Int(
            readUInt16(
                archiveData,
                at: localHeaderOffset + 28
            )
        )
        
        guard localFlags == centralFlags,
              localMethod == centralMethod else {
            throw ArchiveEngineError.invalidArchive
        }
        
        let headerLength = 30 + localNameLength + localExtraLength
        
        guard headerLength <= archiveData.count - localHeaderOffset else {
            throw ArchiveEngineError.invalidArchive
        }
        
        let payloadStart = localHeaderOffset + headerLength
        
        guard compressedSize >= 0,
              compressedSize <= archiveData.count - payloadStart else {
            throw ArchiveEngineError.invalidArchive
        }
        
        let payloadEnd = payloadStart + compressedSize
        
        let compressedData = archiveData.subdata(
            in: payloadStart..<payloadEnd
        )
        
        let output: Data
        
        switch centralMethod {
            
        case 0:
            
            guard compressedSize == uncompressedSize else {
                throw ArchiveEngineError.sizeMismatch
            }
            
            output = compressedData
            
        case 8:
            
            output = try inflateRaw(
                compressedData,
                expectedSize: uncompressedSize
            )
            
        default:
            
            throw ArchiveEngineError.unsupportedCompressionMethod(
                centralMethod
            )
        }
        
        guard output.count == uncompressedSize else {
            throw ArchiveEngineError.sizeMismatch
        }
        
        let actualCRC = calculateCRC32(output)
        
        guard actualCRC == expectedCRC else {
            throw ArchiveEngineError.checksumMismatch
        }
        
        return output
    }
    
    // MARK: - Deflate
    
    private static func inflateRaw(
        _ input: Data,
        expectedSize: Int
    ) throws -> Data {
        
        guard expectedSize >= 0 else {
            throw ArchiveEngineError.invalidEntry
        }
        
        var stream = z_stream()
        
        let initStatus = inflateInit2_(
            &stream,
            -MAX_WBITS,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        
        guard initStatus == Z_OK else {
            throw ArchiveEngineError.decompressionFailed
        }
        
        defer {
            inflateEnd(&stream)
        }
        
        let chunkSize = 65_536
        let inputChunkSize = 1_048_576
        
        var output = Data()
        output.reserveCapacity(expectedSize)
        
        let outputBuffer = UnsafeMutablePointer<UInt8>.allocate(
            capacity: chunkSize
        )
        
        defer {
            outputBuffer.deallocate()
        }
        
        try input.withUnsafeBytes {
            (rawBuffer: UnsafeRawBufferPointer) in
            
            let inputBase = rawBuffer.baseAddress?
                .assumingMemoryBound(to: Bytef.self)
            
            var inputOffset = 0
            var reachedEnd = false
            
            while !reachedEnd {
                
                // Feed zlib another input chunk when needed.
                
                if stream.avail_in == 0,
                   inputOffset < input.count,
                   let inputBase {
                    
                    let remaining = input.count - inputOffset
                    
                    let currentChunk = min(
                        remaining,
                        inputChunkSize
                    )
                    
                    stream.next_in = UnsafeMutablePointer<Bytef>(
                        mutating: inputBase.advanced(by: inputOffset)
                    )
                    
                    stream.avail_in = uInt(currentChunk)
                    
                    inputOffset += currentChunk
                }
                
                stream.next_out = outputBuffer
                stream.avail_out = uInt(chunkSize)
                
                let status = inflate(
                    &stream,
                    Z_NO_FLUSH
                )
                
                let produced = chunkSize - Int(stream.avail_out)
                
                if produced > 0 {
                    
                    guard output.count <= expectedSize,
                          produced <= expectedSize - output.count else {
                        throw ArchiveEngineError.sizeMismatch
                    }
                    
                    output.append(
                        outputBuffer,
                        count: produced
                    )
                }
                
                if status == Z_STREAM_END {
                    
                    reachedEnd = true
                    
                } else if status != Z_OK {
                    
                    throw ArchiveEngineError.decompressionFailed
                    
                } else if stream.avail_in == 0,
                          inputOffset >= input.count,
                          produced == 0 {
                    
                    throw ArchiveEngineError.decompressionFailed
                }
            }
            
            // The deflate stream must consume the complete
            // compressed data range.
            
            let consumedInput = inputOffset - Int(stream.avail_in)
            
            guard consumedInput == input.count else {
                throw ArchiveEngineError.invalidEntry
            }
        }
        
        guard output.count == expectedSize else {
            throw ArchiveEngineError.sizeMismatch
        }
        
        return output
    }
    
    // MARK: - CRC32
    
    private static func calculateCRC32(
        _ data: Data
    ) -> UInt32 {
        
        return data.withUnsafeBytes {
            (buffer: UnsafeRawBufferPointer) -> UInt32 in
            
            guard let baseAddress = buffer.bindMemory(
                to: Bytef.self
            ).baseAddress else {
                
                return UInt32(
                    truncatingIfNeeded: crc32(0, nil, 0)
                )
            }
            
            return UInt32(
                truncatingIfNeeded: crc32(
                    0,
                    baseAddress,
                    uInt(data.count)
                )
            )
        }
    }
    
    // MARK: - Path Validation
    
    private static func validatedRelativePath(
        _ originalPath: String
    ) throws -> String {
        
        guard !originalPath.isEmpty,
              !originalPath.contains("\0") else {
            throw ArchiveEngineError.unsafePath(originalPath)
        }
        
        let normalized = originalPath.replacingOccurrences(
            of: "\\",
            with: "/"
        )
        
        guard !normalized.hasPrefix("/"),
              !normalized.hasPrefix("~"),
              !normalized.contains(":") else {
            throw ArchiveEngineError.unsafePath(originalPath)
        }
        
        let isDirectory = normalized.hasSuffix("/")
        
        let components = normalized.split(
            separator: "/",
            omittingEmptySubsequences: true
        )
        
        guard !components.isEmpty else {
            throw ArchiveEngineError.unsafePath(originalPath)
        }
        
        for component in components {
            
            guard component != ".",
                  component != ".." else {
                throw ArchiveEngineError.unsafePath(originalPath)
            }
        }
        
        let result = components.joined(separator: "/")
        
        return isDirectory ? result + "/" : result
    }
    
    private static func ensureContained(
        _ target: URL,
        inside destination: URL,
        originalPath: String
    ) throws {
        
        let rootPath = destination.standardizedFileURL.path
        let targetPath = target.standardizedFileURL.path
        
        let prefix = rootPath.hasSuffix("/")
        ? rootPath
        : rootPath + "/"
        
        guard targetPath == rootPath ||
                targetPath.hasPrefix(prefix) else {
            throw ArchiveEngineError.unsafePath(originalPath)
        }
    }
    
    // MARK: - Symlink Protection
    
    private static func rejectSymbolicLink(
        madeBy: UInt16,
        externalAttributes: UInt32,
        path: String
    ) throws {
        
        let operatingSystem = madeBy >> 8
        
        let unixMode = UInt16(
            (externalAttributes >> 16) & 0xFFFF
        )
        
        let fileType = unixMode & 0xF000
        
        // Unix host identifier is 3.
        // Symbolic link file type is 0xA000.
        
        if operatingSystem == 3 && fileType == 0xA000 {
            
            throw ArchiveEngineError.symbolicLinkNotSupported(
                path
            )
        }
    }
    
    // MARK: - Filename Decoding
    
    private static func decodeEntryName(
        _ data: Data,
        flags: UInt16
    ) -> String? {
        
        // General purpose bit 11 means UTF-8.
        
        if flags & 0x0800 != 0 {
            return String(data: data, encoding: .utf8)
        }
        
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        
        return nil
    }
    
    // MARK: - Integer Reading
    
    private static func readUInt16(
        _ data: Data,
        at offset: Int
    ) -> UInt16 {
        
        let b0 = UInt16(data[offset])
        let b1 = UInt16(data[offset + 1])
        
        return b0 | (b1 << 8)
    }
    
    private static func readUInt32(
        _ data: Data,
        at offset: Int
    ) -> UInt32 {
        
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1])
        let b2 = UInt32(data[offset + 2])
        let b3 = UInt32(data[offset + 3])
        
        return b0
        | (b1 << 8)
        | (b2 << 16)
        | (b3 << 24)
    }
    
    private static func readUInt64(
        _ data: Data,
        at offset: Int
    ) -> UInt64 {
        
        let low = UInt64(
            readUInt32(data, at: offset)
        )
        
        let high = UInt64(
            readUInt32(data, at: offset + 4)
        )
        
        return low | (high << 32)
    }
}
