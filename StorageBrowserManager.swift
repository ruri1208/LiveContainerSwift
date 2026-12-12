
//
// StorageBrowserManager.swift
// App
//
// Read-only application sandbox browser.
//

import Foundation

// MARK: - Storage Location

enum StorageLocation: String, CaseIterable, Identifiable {
    
    case appBundle
    case documents
    case library
    case temporary
    
    var id: String { rawValue }
    
    var name: String {
        switch self {
        case .appBundle: return "App Bundle"
        case .documents: return "Documents"
        case .library: return "Library"
        case .temporary: return "tmp"
        }
    }
    
    var icon: String {
        switch self {
        case .appBundle: return "app"
        case .documents: return "folder"
        case .library: return "books.vertical"
        case .temporary: return "clock.arrow.circlepath"
        }
    }
    
    var url: URL {
        switch self {
        case .appBundle:
            return Bundle.main.bundleURL
            
        case .documents:
            return FileManager.default.urls(
                for: .documentDirectory,
                in: .userDomainMask
            )[0]
            
        case .library:
            return FileManager.default.urls(
                for: .libraryDirectory,
                in: .userDomainMask
            )[0]
            
        case .temporary:
            return FileManager.default.temporaryDirectory
        }
    }
}

// MARK: - Storage Item

struct StorageItem: Identifiable, Hashable {
    
    let url: URL
    let name: String
    let isDirectory: Bool
    let isSymbolicLink: Bool
    let fileSize: Int64?
    
    var id: String {
        url.standardizedFileURL.path
    }
    
    var fileExtension: String {
        url.pathExtension
    }
    
    var fileType: String {
        if isSymbolicLink {
            return "Symbolic Link"
        }
        
        if isDirectory {
            if url.pathExtension.lowercased() == "app" {
                return "Application Bundle"
            }
            
            return "Folder"
        }
        
        if fileExtension.isEmpty {
            return "File"
        }
        
        return fileExtension.uppercased() + " File"
    }
    
    var icon: String {
        if isSymbolicLink {
            return "link"
        }
        
        if isDirectory {
            return url.pathExtension.lowercased() == "app"
            ? "app"
            : "folder"
        }
        
        switch fileExtension.lowercased() {
        case "dylib":
            return "puzzlepiece.extension"
        case "json":
            return "curlybraces"
        case "plist":
            return "doc.text"
        case "ipa":
            return "shippingbox"
        case "png", "jpg", "jpeg", "heic":
            return "photo"
        case "txt", "md":
            return "doc.plaintext"
        default:
            return "doc"
        }
    }
    
    var formattedSize: String {
        guard let fileSize else {
            return isDirectory ? "Folder" : "Unavailable"
        }
        
        return ByteCountFormatter.string(
            fromByteCount: fileSize,
            countStyle: .file
        )
    }
}

// MARK: - Errors

enum StorageBrowserError: LocalizedError {
    
    case inaccessibleDirectory
    case invalidDirectory
    
    var errorDescription: String? {
        switch self {
        case .inaccessibleDirectory:
            return "Unable to access this directory."
        case .invalidDirectory:
            return "This location is not a valid directory."
        }
    }
}

// MARK: - Manager

final class StorageBrowserManager {
    
    static let shared = StorageBrowserManager()
    
    private let fileManager = FileManager.default
    
    private init() {}
    
    // MARK: Root Locations
    
    var rootLocations: [StorageLocation] {
        StorageLocation.allCases
    }
    
    // MARK: Directory Contents
    
    func contents(of directoryURL: URL) throws -> [StorageItem] {
        
        let directoryURL = directoryURL.standardizedFileURL
        
        let values: URLResourceValues
        
        do {
            values = try directoryURL.resourceValues(
                forKeys: [
                    .isDirectoryKey,
                    .isSymbolicLinkKey
                ]
            )
        } catch {
            throw StorageBrowserError.inaccessibleDirectory
        }
        
        guard values.isDirectory == true,
              values.isSymbolicLink != true else {
            throw StorageBrowserError.invalidDirectory
        }
        
        let urls: [URL]
        
        do {
            urls = try fileManager.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: [
                    .isDirectoryKey,
                    .isSymbolicLinkKey,
                    .fileSizeKey
                ],
                options: []
            )
        } catch {
            throw StorageBrowserError.inaccessibleDirectory
        }
        
        let items = urls.map { url -> StorageItem in
            
            let resourceValues = try? url.resourceValues(
                forKeys: [
                    .isDirectoryKey,
                    .isSymbolicLinkKey,
                    .fileSizeKey
                ]
            )
            
            let isSymbolicLink =
            resourceValues?.isSymbolicLink == true
            
            let isDirectory =
            resourceValues?.isDirectory == true
            
            let fileSize: Int64?
            
            if isDirectory || isSymbolicLink {
                fileSize = nil
            } else if let size = resourceValues?.fileSize {
                fileSize = Int64(size)
            } else {
                fileSize = nil
            }
            
            return StorageItem(
                url: url,
                name: url.lastPathComponent,
                isDirectory: isDirectory,
                isSymbolicLink: isSymbolicLink,
                fileSize: fileSize
            )
        }
        
        return items.sorted { lhs, rhs in
            
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            
            return lhs.name.localizedStandardCompare(rhs.name)
            == .orderedAscending
        }
    }
    
    // MARK: Path Validation
    
    func isInsideSandbox(_ url: URL) -> Bool {
        
        let target = url.standardizedFileURL.path
        
        return rootLocations.contains { location in
            
            let root = location.url.standardizedFileURL.path
            
            return target == root ||
            target.hasPrefix(root + "/")
        }
    }
    
    // MARK: Display Path
    
    func relativePath(for url: URL) -> String {
        
        let target = url.standardizedFileURL.path
        
        for location in rootLocations {
            
            let root = location.url.standardizedFileURL.path
            
            if target == root {
                return location.name
            }
            
            if target.hasPrefix(root + "/") {
                let relative = String(
                    target.dropFirst(root.count + 1)
                )
                
                return "\(location.name)/\(relative)"
            }
        }
        
        return target
    }
}
