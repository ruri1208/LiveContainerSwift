//
// CacheCleaner.swift
// App
//
// Cleans Caches and tmp contents for the Host container and installed Guest apps.
//

import Foundation

struct CacheCleanupResult {
    let removedItemsCount: Int
    let freedBytes: Int64
    let scannedDirectories: [String]
}

enum CacheCleaner {
    
    /// Removes only items inside `directoryURL` without deleting `directoryURL` or any parent directory.
    @discardableResult
    static func clearContentsOnly(
        of directoryURL: URL
    ) -> (removedCount: Int, freedBytes: Int64) {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        
        guard fileManager.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return (0, 0)
        }
        
        let basePath = directoryURL.standardizedFileURL.path
        guard !basePath.isEmpty, basePath != "/" else {
            return (0, 0)
        }
        
        guard let entries = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.fileSizeKey, .totalFileAllocatedSizeKey, .isDirectoryKey],
            options: []
        ) else {
            return (0, 0)
        }
        
        var removedCount = 0
        var freedBytes: Int64 = 0
        
        for entryURL in entries {
            let entryPath = entryURL.standardizedFileURL.path
            guard entryPath.hasPrefix(basePath + "/") else {
                continue
            }
            
            let itemSize = approximateSize(of: entryURL, fileManager: fileManager)
            do {
                try fileManager.removeItem(at: entryURL)
                removedCount += 1
                freedBytes += itemSize
            } catch {
                // Skip entries currently locked or in use by the system or a running process.
                continue
            }
        }
        
        return (removedCount, freedBytes)
    }
    
    static func clearAllCachesAndTmp(
        paths: ContainerPaths = .shared,
        installedApps: [InstalledApp] = []
    ) -> CacheCleanupResult {
        let fileManager = FileManager.default
        var targetDirectories: [URL] = []
        
        // 1. Host Caches and temporary directories.
        if let hostCachesURL = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first {
            targetDirectories.append(hostCachesURL)
        }
        targetDirectories.append(URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true))
        targetDirectories.append(paths.temporaryURL)
        
        // 2. Installed Guest app data Caches and tmp directories.
        for app in installedApps {
            targetDirectories.append(app.libraryURL.appendingPathComponent("Caches", isDirectory: true))
            targetDirectories.append(app.tmpURL)
        }
        
        // 3. Also scan Apps and Data folders on disk in case metadata is out of sync.
        appendGuestCacheAndTmpDirectories(from: paths.appsURL, into: &targetDirectories, fileManager: fileManager)
        appendGuestCacheAndTmpDirectories(from: paths.dataURL, into: &targetDirectories, fileManager: fileManager)
        
        var seenPaths = Set<String>()
        var totalRemoved = 0
        var totalFreed: Int64 = 0
        var scanned: [String] = []
        
        for directoryURL in targetDirectories {
            let standardizedPath = directoryURL.standardizedFileURL.path
            guard seenPaths.insert(standardizedPath).inserted else {
                continue
            }
            
            scanned.append(standardizedPath)
            let stats = clearContentsOnly(of: directoryURL)
            totalRemoved += stats.removedCount
            totalFreed += stats.freedBytes
        }
        
        return CacheCleanupResult(
            removedItemsCount: totalRemoved,
            freedBytes: totalFreed,
            scannedDirectories: scanned
        )
    }
    
    private static func appendGuestCacheAndTmpDirectories(
        from rootURL: URL,
        into targetDirectories: inout [URL],
        fileManager: FileManager
    ) {
        var isRootDir: ObjCBool = false
        guard fileManager.fileExists(atPath: rootURL.path, isDirectory: &isRootDir),
              isRootDir.boolValue,
              let entries = try? fileManager.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
              ) else {
            return
        }
        
        for entryURL in entries {
            var isEntryDir: ObjCBool = false
            guard fileManager.fileExists(atPath: entryURL.path, isDirectory: &isEntryDir),
                  isEntryDir.boolValue else {
                continue
            }
            
            targetDirectories.append(entryURL.appendingPathComponent("Library/Caches", isDirectory: true))
            targetDirectories.append(entryURL.appendingPathComponent("tmp", isDirectory: true))
        }
    }
    
    private static func approximateSize(
        of url: URL,
        fileManager: FileManager
    ) -> Int64 {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return 0
        }
        
        if !isDirectory.boolValue {
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            if let allocated = values?.totalFileAllocatedSize {
                return Int64(allocated)
            }
            if let size = values?.fileSize {
                return Int64(size)
            }
            return 0
        }
        
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey, .isDirectoryKey],
            options: []
        ) else {
            return 0
        }
        
        var total: Int64 = 0
        for case let childURL as URL in enumerator {
            let values = try? childURL.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey, .isDirectoryKey])
            if values?.isDirectory == true {
                continue
            }
            if let allocated = values?.totalFileAllocatedSize {
                total += Int64(allocated)
            } else if let size = values?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}
