
import Foundation
import Combine
import Darwin
import UIKit

// MARK: - ZIP Archive Writer

enum ProjectZIPArchive {
    
    static func readUInt16(_ data: Data, _ offset: Int) -> UInt16? {
        guard offset >= 0, offset <= data.count - 2 else { return nil }
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }
    
    static func readUInt32(_ data: Data, _ offset: Int) -> UInt32? {
        guard offset >= 0, offset <= data.count - 4 else { return nil }
        
        return UInt32(data[offset])
        | (UInt32(data[offset + 1]) << 8)
        | (UInt32(data[offset + 2]) << 16)
        | (UInt32(data[offset + 3]) << 24)
    }
    
    static func extract(data: Data) throws -> [(name: String, data: Data)] {
        
        func invalidArchive() -> NSError {
            NSError(
                domain: "ProjectZIPArchive",
                code: 10,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Unsupported or invalid project ZIP archive."
                ]
            )
        }
        
        guard data.count >= 22 else {
            throw invalidArchive()
        }
        
        var endOffset: Int?
        let minimumOffset = max(0, data.count - 65_557)
        var searchOffset = data.count - 22
        
        while searchOffset >= minimumOffset {
            if readUInt32(data, searchOffset) == 0x06054B50 {
                endOffset = searchOffset
                break
            }
            searchOffset -= 1
        }
        
        guard let eocdOffset = endOffset,
              let diskNumber = readUInt16(data, eocdOffset + 4),
              let centralDisk = readUInt16(data, eocdOffset + 6),
              let diskEntryCount = readUInt16(data, eocdOffset + 8),
              let totalEntryCount = readUInt16(data, eocdOffset + 10),
              let centralSize = readUInt32(data, eocdOffset + 12),
              let centralOffset = readUInt32(data, eocdOffset + 16),
              let commentLength = readUInt16(data, eocdOffset + 20),
              diskNumber == 0,
              centralDisk == 0,
              diskEntryCount == totalEntryCount,
              Int(eocdOffset) + 22 + Int(commentLength) == data.count,
              Int(centralOffset) + Int(centralSize) == eocdOffset else {
            throw invalidArchive()
        }
        
        struct Entry {
            let name: String
            let data: Data
            let localOffset: Int
        }
        
        var centralEntries: [Entry] = []
        var cursor = Int(centralOffset)
        
        for _ in 0..<totalEntryCount {
            
            guard readUInt32(data, cursor) == 0x02014B50,
                  let flags = readUInt16(data, cursor + 8),
                  let method = readUInt16(data, cursor + 10),
                  let checksum = readUInt32(data, cursor + 16),
                  let compressedSize = readUInt32(data, cursor + 20),
                  let uncompressedSize = readUInt32(data, cursor + 24),
                  let nameLength = readUInt16(data, cursor + 28),
                  let extraLength = readUInt16(data, cursor + 30),
                  let entryCommentLength = readUInt16(data, cursor + 32),
                  let diskStart = readUInt16(data, cursor + 34),
                  let localOffset = readUInt32(data, cursor + 42),
                  flags == 0x0800,
                  method == 0,
                  compressedSize == uncompressedSize,
                  diskStart == 0 else {
                throw invalidArchive()
            }
            
            let nameStart = cursor + 46
            let nameEnd = nameStart + Int(nameLength)
            let nextCursor = nameEnd
            + Int(extraLength)
            + Int(entryCommentLength)
            
            guard nextCursor <= eocdOffset,
                  nameEnd <= data.count,
                  let name = String(
                    data: data.subdata(in: nameStart..<nameEnd),
                    encoding: .utf8
                  ) else {
                throw invalidArchive()
            }
            
            let localPosition = Int(localOffset)
            
            guard readUInt32(data, localPosition) == 0x04034B50,
                  let localFlags = readUInt16(data, localPosition + 6),
                  let localMethod = readUInt16(data, localPosition + 8),
                  let localChecksum = readUInt32(data, localPosition + 14),
                  let localCompressedSize = readUInt32(data, localPosition + 18),
                  let localUncompressedSize = readUInt32(data, localPosition + 22),
                  let localNameLength = readUInt16(data, localPosition + 26),
                  let localExtraLength = readUInt16(data, localPosition + 28),
                  localFlags == flags,
                  localMethod == method,
                  localChecksum == checksum,
                  localCompressedSize == compressedSize,
                  localUncompressedSize == uncompressedSize,
                  Int(localNameLength) == Int(nameLength) else {
                throw invalidArchive()
            }
            
            let localNameStart = localPosition + 30
            let localNameEnd = localNameStart + Int(localNameLength)
            let fileStart = localNameEnd + Int(localExtraLength)
            let fileEnd = fileStart + Int(uncompressedSize)
            
            guard localNameEnd <= data.count,
                  fileStart <= data.count,
                  fileEnd <= data.count,
                  let localName = String(
                    data: data.subdata(in: localNameStart..<localNameEnd),
                    encoding: .utf8
                  ),
                  localName == name else {
                throw invalidArchive()
            }
            
            let fileData = data.subdata(in: fileStart..<fileEnd)
            
            guard crc32(fileData) == checksum else {
                throw invalidArchive()
            }
            
            centralEntries.append(
                Entry(
                    name: name,
                    data: fileData,
                    localOffset: localPosition
                )
            )
            
            cursor = nextCursor
        }
        
        guard cursor == eocdOffset,
              !centralEntries.isEmpty else {
            throw invalidArchive()
        }
        
        let sortedOffsets = centralEntries
            .map(\.localOffset)
            .sorted()
        
        guard sortedOffsets.first == 0 else {
            throw invalidArchive()
        }
        
        return centralEntries.map {
            (name: $0.name, data: $0.data)
        }
    }
    
    private static func appendUInt16(
        _ value: UInt16,
        to data: inout Data
    ) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }
    
    private static func appendUInt32(
        _ value: UInt32,
        to data: inout Data
    ) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
    
    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        
        for byte in data {
            crc ^= UInt32(byte)
            
            for _ in 0..<8 {
                if crc & 1 != 0 {
                    crc = (crc >> 1) ^ 0xEDB88320
                } else {
                    crc >>= 1
                }
            }
        }
        
        return crc ^ 0xFFFFFFFF
    }
    
    static func create(
        entries: [(name: String, data: Data)]
    ) throws -> Data {
        
        guard entries.count <= Int(UInt16.max) else {
            throw NSError(
                domain: "ProjectZIPArchive",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Too many files to create ZIP archive."
                ]
            )
        }
        
        struct CentralEntry {
            let name: Data
            let crc: UInt32
            let size: UInt32
            let offset: UInt32
        }
        
        var archive = Data()
        var centralEntries: [CentralEntry] = []
        
        for entry in entries {
            let nameData = Data(entry.name.utf8)
            
            guard nameData.count <= Int(UInt16.max),
                  entry.data.count <= Int(UInt32.max),
                  archive.count <= Int(UInt32.max) else {
                throw NSError(
                    domain: "ProjectZIPArchive",
                    code: 2,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "File is too large for ZIP32 format."
                    ]
                )
            }
            
            let size = UInt32(entry.data.count)
            let checksum = crc32(entry.data)
            let offset = UInt32(archive.count)
            
            appendUInt32(0x04034B50, to: &archive)
            appendUInt16(20, to: &archive)
            appendUInt16(0x0800, to: &archive)
            appendUInt16(0, to: &archive)
            appendUInt16(0, to: &archive)
            appendUInt16(0x0021, to: &archive)
            appendUInt32(checksum, to: &archive)
            appendUInt32(size, to: &archive)
            appendUInt32(size, to: &archive)
            appendUInt16(UInt16(nameData.count), to: &archive)
            appendUInt16(0, to: &archive)
            
            archive.append(nameData)
            archive.append(entry.data)
            
            centralEntries.append(
                CentralEntry(
                    name: nameData,
                    crc: checksum,
                    size: size,
                    offset: offset
                )
            )
        }
        
        guard archive.count <= Int(UInt32.max) else {
            throw NSError(
                domain: "ProjectZIPArchive",
                code: 3,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "ZIP archive exceeds ZIP32 size limit."
                ]
            )
        }
        
        let centralDirectoryOffset = UInt32(archive.count)
        
        for entry in centralEntries {
            appendUInt32(0x02014B50, to: &archive)
            appendUInt16(20, to: &archive)
            appendUInt16(20, to: &archive)
            appendUInt16(0x0800, to: &archive)
            appendUInt16(0, to: &archive)
            appendUInt16(0, to: &archive)
            appendUInt16(0x0021, to: &archive)
            appendUInt32(entry.crc, to: &archive)
            appendUInt32(entry.size, to: &archive)
            appendUInt32(entry.size, to: &archive)
            appendUInt16(UInt16(entry.name.count), to: &archive)
            appendUInt16(0, to: &archive)
            appendUInt16(0, to: &archive)
            appendUInt16(0, to: &archive)
            appendUInt16(0, to: &archive)
            appendUInt32(0, to: &archive)
            appendUInt32(entry.offset, to: &archive)
            
            archive.append(entry.name)
        }
        
        let centralDirectorySize = UInt32(
            archive.count - Int(centralDirectoryOffset)
        )
        
        appendUInt32(0x06054B50, to: &archive)
        appendUInt16(0, to: &archive)
        appendUInt16(0, to: &archive)
        appendUInt16(UInt16(centralEntries.count), to: &archive)
        appendUInt16(UInt16(centralEntries.count), to: &archive)
        appendUInt32(centralDirectorySize, to: &archive)
        appendUInt32(centralDirectoryOffset, to: &archive)
        appendUInt16(0, to: &archive)
        
        return archive
    }
}

// MARK: - Models

public struct IDEProject: Identifiable, Codable, Hashable {
    
    public let id: UUID
    public var name: String
    public var bundleIdentifier: String
    public var createdAt: Date
    public var files: [IDEFile]
    public var appIconRelativePath: String?
    public var infoPlistContent: String
    
    public init(
        id: UUID = UUID(),
        name: String,
        bundleIdentifier: String? = nil,
        createdAt: Date = Date(),
        files: [IDEFile] = [],
        appIconRelativePath: String? = nil,
        infoPlistContent: String? = nil
    ) {
        self.id = id
        self.name = name
        
        let sanitized = name.lowercased().filter {
            $0.isLetter || $0.isNumber
        }
        
        let exec = name.filter {
            $0.isLetter || $0.isNumber || $0 == "_"
        }
        
        let executableName = exec.isEmpty ? "AppTarget" : exec
        
        let bundleID = bundleIdentifier
        ?? "com.ideworkspace.\(sanitized.isEmpty ? "app" : sanitized)"
        
        self.bundleIdentifier = bundleID
        self.createdAt = createdAt
        self.files = files
        self.appIconRelativePath = appIconRelativePath
        
        self.infoPlistContent = infoPlistContent
        ?? Self.defaultInfoPlist(
            displayName: name,
            bundleIdentifier: bundleID,
            executableName: executableName
        )
    }
    
    public static func defaultInfoPlist(
        displayName: String,
        bundleIdentifier: String,
        executableName: String
    ) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>CFBundleName</key>
            <string>\(displayName)</string>
            <key>CFBundleDisplayName</key>
            <string>\(displayName)</string>
            <key>CFBundleIdentifier</key>
            <string>\(bundleIdentifier)</string>
            <key>CFBundleExecutable</key>
            <string>\(executableName)</string>
            <key>CFBundlePackageType</key>
            <string>APPL</string>
            <key>CFBundleShortVersionString</key>
            <string>1.0</string>
            <key>CFBundleVersion</key>
            <string>1</string>
            <key>MinimumOSVersion</key>
            <string>16.0</string>
            <key>UILaunchScreen</key>
            <dict/>
        </dict>
        </plist>
        """
    }
}

public struct IDEFile: Identifiable, Codable, Hashable {
    
    public let id: UUID
    public var name: String
    public var relativePath: String
    public var updatedAt: Date
    
    public init(
        id: UUID = UUID(),
        name: String,
        relativePath: String,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.relativePath = relativePath
        self.updatedAt = updatedAt
    }
}

public struct ToolchainManifest: Codable, Equatable, Sendable {
    
    // Paths are relative to IDECore.workspaceRoot.
    // Legacy absolute paths are still supported during migration.
    public var sdkPath: String?
    public var sdkVersion: String?
    public var dylibPath: String?
    
    public var resourceDirPath: String?
    public var resourceDirBookmark: Data?
    
    public var updatedAt: Date
    
    public init(
        sdkPath: String? = nil,
        sdkVersion: String? = nil,
        dylibPath: String? = nil,
        resourceDirPath: String? = nil,
        resourceDirBookmark: Data? = nil,
        updatedAt: Date = Date()
    ) {
        self.sdkPath = sdkPath
        self.sdkVersion = sdkVersion
        self.dylibPath = dylibPath
        self.resourceDirPath = resourceDirPath
        self.resourceDirBookmark = resourceDirBookmark
        self.updatedAt = updatedAt
    }
}
// MARK: - IDE Background Import Worker

enum IDEImportWorker {
    
    private static let fm = FileManager.default
    
    // MARK: - Background Execution
    
    static func run<T: Sendable>(
        _ operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        
        try await Task.detached(
            priority: .userInitiated,
            operation: operation
        ).value
    }
    
    // MARK: - Errors
    
    static func toolchainError(
        _ message: String,
        code: Int
    ) -> NSError {
        
        NSError(
            domain: "IDECore.Toolchain",
            code: code,
            userInfo: [
                NSLocalizedDescriptionKey: message
            ]
        )
    }
    
    // MARK: - File Validation
    
    static func isDirectory(_ url: URL) -> Bool {
        
        guard let values = try? url.resourceValues(
            forKeys: [.isDirectoryKey]
        ) else {
            return false
        }
        
        return values.isDirectory == true
    }
    
    static func isSymbolicLink(_ url: URL) -> Bool {
        
        guard let values = try? url.resourceValues(
            forKeys: [.isSymbolicLinkKey]
        ) else {
            return false
        }
        
        return values.isSymbolicLink == true
    }
    
    // MARK: - Workspace Paths
    
    static func workspaceRelativePath(
        for url: URL,
        workspaceRoot: URL
    ) throws -> String {
        
        let rootPath = workspaceRoot.standardizedFileURL.path
        let targetPath = url.standardizedFileURL.path
        
        guard targetPath.hasPrefix(rootPath + "/") else {
            throw toolchainError(
                "The selected path is outside the IDE workspace.",
                code: 270
            )
        }
        
        return String(
            targetPath.dropFirst(rootPath.count + 1)
        )
    }
    
    // MARK: - Toolchain Validation
    
    static func validateToolchainDirectory(
        _ directory: URL
    ) throws -> [URL] {
        
        let requiredFiles: Set<String> = [
            "libToolchainKit.dylib",
            "libclang_rt.ios_dynamic.dylib"
        ]
        
        guard isDirectory(directory) else {
            throw toolchainError(
                "The selected location is not a directory.",
                code: 200
            )
        }
        
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [
                .isDirectoryKey,
                .isRegularFileKey,
                .isSymbolicLinkKey
            ],
            options: []
        ) else {
            throw toolchainError(
                "Unable to recursively scan the selected directory.",
                code: 201
            )
        }
        
        var dylibs: [URL] = []
        var foundRequiredFiles = Set<String>()
        
        while let item = enumerator.nextObject() as? URL {
            
            if isSymbolicLink(item) {
                enumerator.skipDescendants()
                continue
            }
            
            if isDirectory(item) {
                continue
            }
            
            guard item.pathExtension.lowercased() == "dylib" else {
                continue
            }
            
            let values = try item.resourceValues(
                forKeys: [.isRegularFileKey]
            )
            
            guard values.isRegularFile == true else {
                continue
            }
            
            dylibs.append(item)
            
            if requiredFiles.contains(item.lastPathComponent) {
                foundRequiredFiles.insert(item.lastPathComponent)
            }
        }
        
        for name in requiredFiles.sorted() {
            guard foundRequiredFiles.contains(name) else {
                throw toolchainError(
                    "Required Toolchain library was not found: \(name)",
                    code: 202
                )
            }
        }
        
        guard !dylibs.isEmpty else {
            throw toolchainError(
                "No Toolchain dylibs were found in the selected directory or its subdirectories.",
                code: 203
            )
        }
        
        return dylibs.sorted {
            $0.standardizedFileURL.path <
                $1.standardizedFileURL.path
        }
    }
    
    static func orderedToolchainDylibs(
        _ urls: [URL]
    ) -> [URL] {
        
        urls.sorted { lhs, rhs in
            
            func priority(_ url: URL) -> Int {
                
                let name = url.lastPathComponent
                
                if name == "libclang_rt.ios_dynamic.dylib" {
                    return 0
                }
                
                if name == "libToolchainKit.dylib" {
                    return 2
                }
                
                return 1
            }
            
            return priority(lhs) < priority(rhs)
        }
    }
    
    // MARK: - ResourceDir Copy
    
    static func collectResourceHeaders(
        from sourceURL: URL,
        to destinationURL: URL
    ) throws -> Int {
        
        guard isDirectory(sourceURL) else {
            throw toolchainError(
                "The selected ResourceDir is not a directory.",
                code: 250
            )
        }
        
        let sourceRoot = sourceURL.standardizedFileURL
        let sourcePath = sourceRoot.path
        
        guard let enumerator = fm.enumerator(
            at: sourceRoot,
            includingPropertiesForKeys: [
                .isDirectoryKey,
                .isRegularFileKey,
                .isSymbolicLinkKey
            ],
            options: []
        ) else {
            throw toolchainError(
                "Unable to scan the selected ResourceDir.",
                code: 251
            )
        }
        
        var fileCount = 0
        
        while let item = enumerator.nextObject() as? URL {
            
            let values = try item.resourceValues(
                forKeys: [
                    .isDirectoryKey,
                    .isRegularFileKey,
                    .isSymbolicLinkKey
                ]
            )
            
            guard values.isSymbolicLink != true else {
                enumerator.skipDescendants()
                
                throw toolchainError(
                    "Symbolic links are not supported in ResourceDir: \(item.lastPathComponent)",
                    code: 252
                )
            }
            
            let itemPath = item.standardizedFileURL.path
            
            guard itemPath.hasPrefix(sourcePath + "/") else {
                throw toolchainError(
                    "ResourceDir contains an invalid file path.",
                    code: 253
                )
            }
            
            guard values.isDirectory == true
                    || values.isRegularFile == true else {
                throw toolchainError(
                    "Unsupported file type in ResourceDir: \(item.lastPathComponent)",
                    code: 254
                )
            }
            
            if values.isRegularFile == true {
                fileCount += 1
            }
        }
        
        guard fileCount > 0 else {
            throw toolchainError(
                "ResourceDir contains no files.",
                code: 255
            )
        }
        
        try fm.createDirectory(
            at: destinationURL,
            withIntermediateDirectories: true
        )
        
        let topLevelItems = try fm.contentsOfDirectory(
            at: sourceRoot,
            includingPropertiesForKeys: nil,
            options: []
        )
        
        for item in topLevelItems {
            
            let destination = destinationURL
                .appendingPathComponent(item.lastPathComponent)
            
            try fm.copyItem(
                at: item,
                to: destination
            )
        }
        
        return fileCount
    }
}
enum IDEImportToolchainOutcome: Sendable {
    case success(relativePath: String)
    case failure(message: String)
    case rollbackFailure(message: String)
}
enum IDESDKImportOutcome: Sendable {
    case success(relativePath: String)
    case failure(message: String)
    case rollbackFailure(message: String)
}
enum IDEResourceImportOutcome: Sendable {
    case success(relativePath: String)
    case failure(message: String)
    case rollbackFailure(message: String)
}
// MARK: - Import Result

enum IDEImportWorkerResult: Sendable{
    case success(relativePath: String)
    case failure(String)
    
    var isSuccess: Bool {
        if case .success = self {
            return true
        }
        return false
    }
    
    var relativePath: String? {
        guard case .success(let path) = self else {
            return nil
        }
        return path
    }
    
    var errorMessage: String? {
        guard case .failure(let message) = self else {
            return nil
        }
        return message
    }
}

// MARK: - Import Errors

private enum IDEImportError: LocalizedError {
    case invalidDirectory
    case invalidRelativePath
    case noToolchainDylibs
    case invalidSDK
    case invalidResourceDirectory
    case symbolicLinkNotSupported
    case replacementFailed
    
    var errorDescription: String? {
        switch self {
        case .invalidDirectory:
            return "The selected folder is invalid."
        case .invalidRelativePath:
            return "The selected folder contains an invalid relative path."
        case .noToolchainDylibs:
            return "No Toolchain dylib files were found."
        case .invalidSDK:
            return "The selected folder is not a valid iOS SDK."
        case .invalidResourceDirectory:
            return "The selected folder is not a valid ResourceDir."
        case .symbolicLinkNotSupported:
            return "Symbolic links are not supported in imported resources."
        case .replacementFailed:
            return "The imported resources could not replace the existing directory."
        }
    }
}
