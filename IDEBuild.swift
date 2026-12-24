
import Foundation
import Combine
import CryptoKit
import Darwin
import UIKit
// MARK: - Build & Archive Types

public enum BuildMode: String, CaseIterable, Sendable {
    case build = "Build (Run)"
    case archiveIPA = "Archive (IPA)"
}

public struct BuildOptions: Sendable {
    public var sdkPath: String?
    public var dylibPath: String?
    public var deploymentTarget: String
    public var sdkVersion: String?
    public var swiftVersion: String?
    public var resourceDirPath: String?
    public var moduleCachePath: String?
    public var frameworkSearchPaths: [String]
    public var librarySearchPaths: [String]
    public var extraCompileFlags: [String]
    public var extraLinkFlags: [String]
    public var entrySymbol: String
    
    public init(
        sdkPath: String? = nil,
        dylibPath: String? = nil,
        deploymentTarget: String = Self.defaultDeploymentTarget(),
        sdkVersion: String? = nil,
        swiftVersion: String? = nil,
        resourceDirPath: String? = nil,
        moduleCachePath: String? = nil,
        frameworkSearchPaths: [String] = [],
        librarySearchPaths: [String] = [],
        extraCompileFlags: [String] = [],
        extraLinkFlags: [String] = [],
        entrySymbol: String = "_main"
    ) {
        self.sdkPath = sdkPath
        self.dylibPath = dylibPath
        self.deploymentTarget = deploymentTarget
        self.sdkVersion = sdkVersion
        self.swiftVersion = swiftVersion
        self.resourceDirPath = resourceDirPath
        self.moduleCachePath = moduleCachePath
        self.frameworkSearchPaths = frameworkSearchPaths
        self.librarySearchPaths = librarySearchPaths
        self.extraCompileFlags = extraCompileFlags
        self.extraLinkFlags = extraLinkFlags
        self.entrySymbol = entrySymbol
    }
    
    public static func defaultDeploymentTarget() -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "\(os.majorVersion).0"
    }
}

public struct BuildResult: Sendable {
    public let success: Bool
    public let mode: BuildMode
    public let objectFiles: [URL]
    public let binaryURL: URL?
    public let ipaURL: URL?
    public let summary: String
}

// MARK: - Build Snapshot
 struct BuildFileInput: Sendable {
    let id: UUID
    let name: String
    let url: URL
}

struct BuildInput: Sendable {
    let projectID: UUID
    let projectName: String
    let bundleIdentifier: String
    let infoPlistContent: String
    let files: [BuildFileInput]
    
    let outputDirectory: URL
    let iconURL: URL
    
    let sdkPath: String
    let dylibURL: URL
    let deploymentTarget: String
    let sdkVersion: String
    let swiftVersion: String?
    
    let resourceDirectoryURL: URL?
    let macroDirectoryURL: URL?
    let moduleCachePath: String?
    
    let frameworkSearchPaths: [String]
    let librarySearchPaths: [String]
    let extraCompileFlags: [String]
    let extraLinkFlags: [String]
    let entrySymbol: String
    
    let mode: BuildMode
}

 enum BuildEvent: Sendable {
    case log(String)
    case progress(Double)
    case ipaCreated(URL, Int)
}

// MARK: - Pure Swift ZIP32 Writer

 
struct ZIPArchiveWriter {
    
    private struct Entry {
        let path: String
        let dataSize: UInt32
        let crc32: UInt32
        let localHeaderOffset: UInt32
        let unixMode: UInt16
        let isDirectory: Bool
    }
    
    private var buffer = Data()
    private var entries: [Entry] = []
    private var entryPaths = Set<String>()
    
    private(set) var error: String?
    
    mutating func addDirectory(
        archivePath: String
    ) {
        let normalizedPath = normalizePath(archivePath)
        
        guard !normalizedPath.isEmpty else {
            error = "Invalid ZIP directory path."
            return
        }
        
        let directoryPath = normalizedPath.hasSuffix("/")
        ? normalizedPath
        : normalizedPath + "/"
        
        guard !entryPaths.contains(directoryPath) else {
            return
        }
        
        guard buffer.count <= Int(UInt32.max) else {
            error = "ZIP32 archive size limit exceeded."
            return
        }
        
        let pathBytes = Data(directoryPath.utf8)
        
        guard pathBytes.count <= Int(UInt16.max) else {
            error = "ZIP directory path is too long."
            return
        }
        
        let offset = UInt32(buffer.count)
        
        appendUInt32(0x04034b50)
        appendUInt16(20)
        appendUInt16(0x0800)
        appendUInt16(0)
        appendUInt16(0)
        appendUInt16(0x0021)
        appendUInt32(0)
        appendUInt32(0)
        appendUInt32(0)
        appendUInt16(UInt16(pathBytes.count))
        appendUInt16(0)
        
        buffer.append(pathBytes)
        
        entries.append(
            Entry(
                path: directoryPath,
                dataSize: 0,
                crc32: 0,
                localHeaderOffset: offset,
                unixMode: 0o755,
                isDirectory: true
            )
        )
        
        entryPaths.insert(directoryPath)
    }
    
    mutating func addFile(
        archivePath: String,
        data: Data,
        unixMode: UInt16 = 0o644
    ) {
        
        let normalizedPath = normalizePath(archivePath)
        
        guard !normalizedPath.isEmpty,
              !normalizedPath.hasSuffix("/") else {
            error = "Invalid ZIP file path."
            return
        }
        
        guard !entryPaths.contains(normalizedPath) else {
            error = "Duplicate ZIP entry: \(normalizedPath)"
            return
        }
        
        guard data.count <= Int(UInt32.max),
              buffer.count <= Int(UInt32.max) else {
            error = "ZIP32 size limit exceeded."
            return
        }
        
        let pathBytes = Data(normalizedPath.utf8)
        
        guard pathBytes.count <= Int(UInt16.max) else {
            error = "ZIP file path is too long."
            return
        }
        
        let dataSize = UInt32(data.count)
        let crc = Self.crc32(data)
        let offset = UInt32(buffer.count)
        
        appendUInt32(0x04034b50)
        appendUInt16(20)
        appendUInt16(0x0800)
        appendUInt16(0)
        appendUInt16(0)
        appendUInt16(0x0021)
        appendUInt32(crc)
        appendUInt32(dataSize)
        appendUInt32(dataSize)
        appendUInt16(UInt16(pathBytes.count))
        appendUInt16(0)
        
        buffer.append(pathBytes)
        buffer.append(data)
        
        entries.append(
            Entry(
                path: normalizedPath,
                dataSize: dataSize,
                crc32: crc,
                localHeaderOffset: offset,
                unixMode: unixMode,
                isDirectory: false
            )
        )
        
        entryPaths.insert(normalizedPath)
    }
    
    mutating func finalize() -> Data {
        
        guard error == nil else {
            return Data()
        }
        
        guard entries.count <= Int(UInt16.max),
              buffer.count <= Int(UInt32.max) else {
            error = "ZIP32 archive limit exceeded."
            return Data()
        }
        
        let centralStart = UInt32(buffer.count)
        
        for entry in entries {
            
            let pathBytes = Data(entry.path.utf8)
            
            let fileType: UInt32 = entry.isDirectory
            ? UInt32(S_IFDIR)
            : UInt32(S_IFREG)
            
            let externalAttr =
            (fileType | UInt32(entry.unixMode)) << 16
            
            appendUInt32(0x02014b50)
            appendUInt16(0x0314)
            appendUInt16(20)
            appendUInt16(0x0800)
            appendUInt16(0)
            appendUInt16(0)
            appendUInt16(0x0021)
            appendUInt32(entry.crc32)
            appendUInt32(entry.dataSize)
            appendUInt32(entry.dataSize)
            appendUInt16(UInt16(pathBytes.count))
            appendUInt16(0)
            appendUInt16(0)
            appendUInt16(0)
            appendUInt16(0)
            appendUInt32(externalAttr)
            appendUInt32(entry.localHeaderOffset)
            
            buffer.append(pathBytes)
        }
        
        let centralSize = UInt32(buffer.count) - centralStart
        let count = UInt16(entries.count)
        
        guard buffer.count <= Int(UInt32.max),
              centralSize <= UInt32.max else {
            error = "ZIP32 central directory limit exceeded."
            return Data()
        }
        
        appendUInt32(0x06054b50)
        appendUInt16(0)
        appendUInt16(0)
        appendUInt16(count)
        appendUInt16(count)
        appendUInt32(centralSize)
        appendUInt32(centralStart)
        appendUInt16(0)
        
        return buffer
    }
    
    private func normalizePath(
        _ path: String
    ) -> String {
        
        path.replacingOccurrences(
            of: "\\",
            with: "/"
        )
        .trimmingCharacters(
            in: CharacterSet(charactersIn: "/")
        )
    }
    
    private mutating func appendUInt16(
        _ value: UInt16
    ) {
        var littleEndian = value.littleEndian
        
        withUnsafeBytes(of: &littleEndian) {
            buffer.append(contentsOf: $0)
        }
    }
    
    private mutating func appendUInt32(
        _ value: UInt32
    ) {
        var littleEndian = value.littleEndian
        
        withUnsafeBytes(of: &littleEndian) {
            buffer.append(contentsOf: $0)
        }
    }
    
    private static let crcTable: [UInt32] = {
        (0..<256).map { index in
            
            var value = UInt32(index)
            
            for _ in 0..<8 {
                value = (value & 1) != 0
                ? (0xEDB88320 ^ (value >> 1))
                : (value >> 1)
            }
            
            return value
        }
    }()
    
    private static func crc32(
        _ data: Data
    ) -> UInt32 {
        
        var crc: UInt32 = 0xFFFFFFFF
        
        for byte in data {
            
            let index = Int(
                (crc ^ UInt32(byte)) & 0xFF
            )
            
            crc = crcTable[index] ^ (crc >> 8)
        }
        
        return crc ^ 0xFFFFFFFF
    }
}


 // MARK: - Resource Header Discovery

 enum ResourceHeaderScanner {
    
    private static let headerExtensions: Set<String> = [
        "h", "hh", "hpp", "hxx", "inc", "def"
    ]
    
    struct Result {
        let includeRoot: URL
        let headerDirectories: [URL]
        let headerCount: Int
        let moduleMapCount: Int
    }
    
    static func scan(
        resourceDir: URL,
        fileManager: FileManager
    ) throws -> Result {
        
        // Appwright ResourceDir layout:
        // ResourceDir/
        // └── clang/
        //     └── include/
        
        let includeRoot = resourceDir
            .appendingPathComponent(
                "clang",
                isDirectory: true
            )
            .appendingPathComponent(
                "include",
                isDirectory: true
            )
        
        var isDirectory: ObjCBool = false
        
        guard fileManager.fileExists(
            atPath: includeRoot.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {
            throw NSError(
                domain: "IDEBuild.ResourceDir",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "ResourceDir/clang/include directory is missing."
                ]
            )
        }
        
        guard let enumerator = fileManager.enumerator(
            at: includeRoot,
            includingPropertiesForKeys: [
                .isDirectoryKey,
                .isRegularFileKey,
                .isSymbolicLinkKey
            ],
            options: []
        ) else {
            throw NSError(
                domain: "IDEBuild.ResourceDir",
                code: 2,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Unable to enumerate ResourceDir/clang/include."
                ]
            )
        }
        
        var headerCount = 0
        var moduleMapCount = 0
        
        while let item = enumerator.nextObject() as? URL {
            
            let values = try item.resourceValues(
                forKeys: [
                    .isDirectoryKey,
                    .isRegularFileKey,
                    .isSymbolicLinkKey
                ]
            )
            
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            
            guard values.isRegularFile == true else {
                continue
            }
            
            let fileName = item.lastPathComponent
            let fileExtension = item.pathExtension.lowercased()
            
            if headerExtensions.contains(fileExtension) {
                headerCount += 1
            }
            
            if fileName == "module.modulemap"
                || fileName == "module.map" {
                moduleMapCount += 1
            }
        }
        
        return Result(
            includeRoot: includeRoot.standardizedFileURL,
            
            // Clang resource headers are resolved through -resource-dir.
            // Do not convert these directories into ordinary -I paths.
            headerDirectories: [],
            
            headerCount: headerCount,
            moduleMapCount: moduleMapCount
        )
    }
}

// MARK: - Toolchain Log Reader
 final class ToolchainLogTailer: @unchecked Sendable {
    
    private let fileURL: URL
    private let continuation: AsyncStream<BuildEvent>.Continuation
    
    private let queue = DispatchQueue(
        label: "LiveContainerSwift.ToolchainLogTailer",
        qos: .utility
    )
    
    private var timer: DispatchSourceTimer?
    private var fileHandle: FileHandle?
    private var pendingData = Data()
    private var stopped = false
    
    private var currentError = ""
    private var emittedErrors = Set<String>()
    private var insideError = false
    
    init(
        fileURL: URL,
        continuation: AsyncStream<BuildEvent>.Continuation
    ) {
        self.fileURL = fileURL
        self.continuation = continuation
    }
    
    func start() {
        queue.async { [weak self] in
            guard let self, !self.stopped else {
                return
            }
            
            guard let handle = try? FileHandle(
                forReadingFrom: self.fileURL
            ) else {
                return
            }
            
            self.fileHandle = handle
            
            let timer = DispatchSource.makeTimerSource(
                queue: self.queue
            )
            
            timer.schedule(
                deadline: .now(),
                repeating: .milliseconds(300)
            )
            
            timer.setEventHandler { [weak self] in
                self?.readNewData()
            }
            
            self.timer = timer
            timer.resume()
        }
    }
    
    private func readNewData() {
        guard !stopped, let fileHandle else {
            return
        }
        
        guard let data = try? fileHandle.read(
            upToCount: 256 * 1024
        ), !data.isEmpty else {
            return
        }
        
        pendingData.append(data)
        processCompleteLines()
    }
    
    private func processCompleteLines() {
        while let newline = pendingData.firstIndex(of: 0x0A) {
            
            let lineData = pendingData.prefix(upTo: newline)
            pendingData.removeSubrange(...newline)
            
            guard let line = String(
                data: lineData,
                encoding: .utf8
            ) else {
                continue
            }
            
            processLine(line)
        }
    }
    
    private func processLine(_ rawLine: String) {
        let line = rawLine.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        
        guard !line.isEmpty else {
            return
        }
        
        if line.contains("error:") ||
            line.contains("fatal error:") {
            
            flushCurrentError()
            
            insideError = true
            currentError = line
            return
        }
        
        guard insideError else {
            return
        }
        
        if line.hasPrefix("note:") ||
            line.hasPrefix("warning:") ||
            line.hasPrefix("#include") ||
            line.hasPrefix("In file included from") ||
            line.contains("included from") {
            return
        }
        
        // Ignore source-code line-number excerpts.
        if line.range(
            of: #"^\d+\s*\|"#,
            options: .regularExpression
        ) != nil {
            return
        }
        
        currentError += "\n" + line
        
        // Avoid unlimited diagnostic blocks.
        if currentError.count >= 12000 {
            flushCurrentError()
        }
    }
    
    private func flushCurrentError() {
        defer {
            currentError = ""
            insideError = false
        }
        
        guard !currentError.isEmpty else {
            return
        }
        
        let key = normalizeError(currentError)
        
        guard !key.isEmpty,
              emittedErrors.insert(key).inserted else {
            return
        }
        
        continuation.yield(.log(currentError))
    }
    
    private func normalizeError(_ message: String) -> String {
        message
            .components(separatedBy: .newlines)
            .map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
    
    private func emitRemainingData() {
        guard !pendingData.isEmpty else {
            return
        }
        
        if let line = String(
            data: pendingData,
            encoding: .utf8
        ) {
            processLine(line)
        }
        
        pendingData.removeAll()
    }
    
    func stopAndFlush() {
        queue.sync {
            guard !stopped else {
                return
            }
            
            stopped = true
            
            timer?.cancel()
            timer = nil
            
            if let fileHandle {
                while let data = try? fileHandle.read(
                    upToCount: 256 * 1024
                ), !data.isEmpty {
                    pendingData.append(data)
                    processCompleteLines()
                }
            }
            
            emitRemainingData()
            flushCurrentError()
            
            try? fileHandle?.close()
            fileHandle = nil
        }
    }
}



// MARK: - Background Build Worker

 
// MARK: - SDK Architecture Compatibility

private 
enum SDKCompatibilityOverlay {
    
    struct Result {
        let url: URL
        let filteredStubCount: Int
    }
    
    static func prepare(
        sourceSDK: URL,
        destination: URL,
        fileManager: FileManager
    ) throws -> Result {
        
        let source = sourceSDK.standardizedFileURL
        let target = destination.standardizedFileURL
        
        var isDirectory: ObjCBool = false
        
        guard fileManager.fileExists(
            atPath: source.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {
            throw makeError("The source SDK directory is unavailable.")
        }
        
        guard !target.path.hasPrefix(source.path + "/"),
              target.path != source.path else {
            throw makeError(
                "SDK overlay cannot be created inside the source SDK."
            )
        }
        
        if fileManager.fileExists(atPath: target.path) {
            try fileManager.removeItem(at: target)
        }
        
        try fileManager.createDirectory(
            at: target,
            withIntermediateDirectories: true
        )
        
        guard let enumerator = fileManager.enumerator(
            at: source,
            includingPropertiesForKeys: [
                .isDirectoryKey,
                .isRegularFileKey,
                .isSymbolicLinkKey
            ],
            options: []
        ) else {
            throw makeError("Unable to enumerate the source SDK.")
        }
        
        var filteredStubCount = 0
        
        while let sourceItem = enumerator.nextObject() as? URL {
            
            let relativePath = String(
                sourceItem.path.dropFirst(source.path.count + 1)
            )
            
            guard !relativePath.isEmpty else {
                continue
            }
            
            let destinationItem = target.appendingPathComponent(
                relativePath
            )
            
            let values = try sourceItem.resourceValues(
                forKeys: [
                    .isDirectoryKey,
                    .isRegularFileKey,
                    .isSymbolicLinkKey
                ]
            )
            
            // MARK: - Symbolic Links
            
            if values.isSymbolicLink == true {
                
                let originalDestination =
                try fileManager.destinationOfSymbolicLink(
                    atPath: sourceItem.path
                )
                
                let resolvedDestination: URL
                
                if originalDestination.hasPrefix("/") {
                    
                    resolvedDestination = URL(
                        fileURLWithPath: originalDestination
                    )
                    
                } else {
                    
                    resolvedDestination = sourceItem
                        .deletingLastPathComponent()
                        .appendingPathComponent(
                            originalDestination
                        )
                }
                
                let absoluteDestination = resolvedDestination
                    .standardizedFileURL.path
                
                try fileManager.createDirectory(
                    at: destinationItem.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                
                try fileManager.createSymbolicLink(
                    atPath: destinationItem.path,
                    withDestinationPath: absoluteDestination
                )
                
                enumerator.skipDescendants()
                continue
            }
            
            // MARK: - Directories
            
            if values.isDirectory == true {
                
                try fileManager.createDirectory(
                    at: destinationItem,
                    withIntermediateDirectories: true
                )
                
                continue
            }
            
            // MARK: - Regular Files
            
            guard values.isRegularFile == true else {
                continue
            }
            
            try fileManager.createDirectory(
                at: destinationItem.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            
            // MARK: - Filter Unsupported TBD Architectures
            
            if sourceItem.pathExtension.lowercased() == "tbd",
               let original = try? String(
                contentsOf: sourceItem,
                encoding: .utf8
               ) {
                
                let filtered = filterUnsupportedArchitecture(
                    original
                )
                
                if filtered != original {
                    
                    try filtered.write(
                        to: destinationItem,
                        atomically: true,
                        encoding: .utf8
                    )
                    
                    filteredStubCount += 1
                    continue
                }
            }
            
            // MARK: - Preserve Original SDK Data
            
            try fileManager.createSymbolicLink(
                atPath: destinationItem.path,
                withDestinationPath: sourceItem.path
            )
        }
        
        return Result(
            url: target,
            filteredStubCount: filteredStubCount
        )
    }
    
    // MARK: - Architecture Filtering
    
    private static func filterUnsupportedArchitecture(
        _ source: String
    ) -> String {
        
        var result = source
        
        result = result.replacingOccurrences(
            of: #"(?m)^[ \t]*-[ \t]*arm64e\.x1(?:-[A-Za-z0-9_.-]+)?[ \t]*\r?\n"#,
            with: "",
            options: .regularExpression
        )
        
        result = result.replacingOccurrences(
            of: #"arm64e\.x1(?:-[A-Za-z0-9_.-]+)?"#,
            with: "",
            options: .regularExpression
        )
        
        result = result.replacingOccurrences(
            of: #"\[\s*,"#,
            with: "[ ",
            options: .regularExpression
        )
        
        result = result.replacingOccurrences(
            of: #",\s*,"#,
            with: ", ",
            options: .regularExpression
        )
        
        result = result.replacingOccurrences(
            of: #",\s*\]"#,
            with: " ]",
            options: .regularExpression
        )
        
        return result
    }
    
    // MARK: - Errors
    
    private static func makeError(
        _ message: String
    ) -> NSError {
        
        NSError(
            domain: "IDEBuild.SDKCompatibility",
            code: 1,
            userInfo: [
                NSLocalizedDescriptionKey: message
            ]
        )
    }
}
@MainActor
 final class IPAExportCoordinator: NSObject, UIDocumentPickerDelegate {
    
    var completion: (([URL]?) -> Void)?
    
    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        completion?(urls.isEmpty ? nil : urls)
        completion = nil
    }
    
    func documentPickerWasCancelled(
        _ controller: UIDocumentPickerViewController
    ) {
        completion?(nil)
        completion = nil
    }
}
