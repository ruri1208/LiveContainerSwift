//
// LaunchDiagnosticsStore.swift
// App
//
// Pure Swift storage breakdown and latest guest launch diagnostics helper.
//

import Foundation
import CoreGraphics
import Combine

struct SandboxStorageSummary {
    let appBundleBytes: Int64
    let dataFolderBytes: Int64
    let documentsBytes: Int64
    let libraryBytes: Int64
    let cachesBytes: Int64
    let tmpBytes: Int64
    
    /// Total space used by this guest app (Apps/<sandboxFolderName> + Data/<sandboxFolderName>).
    var totalBytes: Int64 {
        appBundleBytes + dataFolderBytes
    }
}

struct GuestLaunchDiagnosticRecord {
    let timestamp: Date
    let bundleIdentifier: String?
    let simulatorModeEnabled: Bool
    //let simulatorSize: CGSize
    let outcome: String
}

@MainActor
final class LaunchDiagnosticsStore: ObservableObject {
    
    static let shared = LaunchDiagnosticsStore()
    
    // Always holds only the latest guest launch; launching the next guest overwrites it.
    @Published private(set) var lastRecord: GuestLaunchDiagnosticRecord?
    
    private init() {}
    
    func recordLaunch(
        bundleIdentifier: String?,
        simulatorModeEnabled: Bool,
        //simulatorSize: CGSize,
        outcome: String
    ) {
        lastRecord = GuestLaunchDiagnosticRecord(
            timestamp: Date(),
            bundleIdentifier: bundleIdentifier,
            simulatorModeEnabled: simulatorModeEnabled,
            //simulatorSize: simulatorSize,
            outcome: outcome
        )
    }
    
    func recordGuestLaunch(
        bundleURL: URL,
        outcome: String = "Launching"
    ) {
        let infoPlistURL = bundleURL.appendingPathComponent("Info.plist")
        let plist = NSDictionary(contentsOf: infoPlistURL) as? [String: Any]
        let bundleID = plist?["CFBundleIdentifier"] as? String
        
        let controller = SimulatorModeController.shared
        let enabled = controller.isArmedForNativeGuest
        //let size = enabled ? SimulatorModeController.currentScreenSize : .zero
        
        recordLaunch(
            bundleIdentifier: bundleID,
            simulatorModeEnabled: enabled,
            //simulatorSize: size,
            outcome: outcome
        )
    }
    
    /// Computes total space for a guest app by scanning all files under both its
    /// `Apps/<sandboxFolderName>` directory and `Data/<sandboxFolderName>` directory.
    nonisolated static func computeSandboxStorage(
        bundleURL: URL,
        dataURL: URL,
        tmpURL: URL,
        fileManager: FileManager = .default
    ) -> SandboxStorageSummary {
        let appBundleBytes = directorySize(at: bundleURL, fileManager: fileManager)
        
        let documentsURL = dataURL.appendingPathComponent("Documents", isDirectory: true)
        let libraryURL = dataURL.appendingPathComponent("Library", isDirectory: true)
        let cachesURL = libraryURL.appendingPathComponent("Caches", isDirectory: true)
        
        let cachesBytes = directorySize(at: cachesURL, fileManager: fileManager)
        let tmpBytes = directorySize(at: tmpURL, fileManager: fileManager)
        let documentsBytes = directorySize(at: documentsURL, fileManager: fileManager)
        let libraryRawBytes = directorySize(at: libraryURL, fileManager: fileManager)
        let libraryBytes = max(0, libraryRawBytes - cachesBytes)
        
        var dataFolderBytes = directorySize(at: dataURL, fileManager: fileManager)
        let dataPath = dataURL.standardizedFileURL.path
        let dataPrefix = dataPath.hasSuffix("/") ? dataPath : dataPath + "/"
        let tmpPath = tmpURL.standardizedFileURL.path
        if tmpPath != dataPath && !tmpPath.hasPrefix(dataPrefix) {
            dataFolderBytes += tmpBytes
        }
        
        return SandboxStorageSummary(
            appBundleBytes: appBundleBytes,
            dataFolderBytes: dataFolderBytes,
            documentsBytes: documentsBytes,
            libraryBytes: libraryBytes,
            cachesBytes: cachesBytes,
            tmpBytes: tmpBytes
        )
    }
    
    nonisolated static func formattedByteCount(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, bytes))
    }
    
    nonisolated private static func directorySize(
        at url: URL,
        fileManager: FileManager
    ) -> Int64 {
        let standardized = url.standardizedFileURL
        guard fileManager.fileExists(atPath: standardized.path) else {
            return 0
        }
        
        var total: Int64 = 0
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let enumerator = fileManager.enumerator(
            at: standardized,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  let size = values.fileSize else {
                continue
            }
            total += Int64(size)
        }
        return total
    }
}
