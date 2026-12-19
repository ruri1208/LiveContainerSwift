
//
// ContainerStore.swift
// App
//
// Application installation and isolated container management.
//

import Foundation
import Combine

// MARK: - Container Store

@MainActor
final class ContainerStore: ObservableObject {
    
    static let shared = ContainerStore()
    
    @Published private(set) var installedApps: [InstalledApp] = []
    
    private let fileManager = FileManager.default
    private let paths = ContainerPaths.shared
    
    // Prevent concurrent IPA installations from generating duplicate Bundle IDs.
    private var isInstallingIPA = false
    
    // MARK: Directories
    
    var containerRootURL: URL {
        paths.rootURL
    }
    
    var appsRootURL: URL {
        paths.appsURL
    }
    
    var dataRootURL: URL {
        paths.dataURL
    }
    
    var temporaryRootURL: URL {
        paths.temporaryURL
    }
    
    private var metadataURL: URL {
        paths.installedAppsMetadataURL
    }
    
    // MARK: Initialization
    
    private init() {
        ensureBaseDirectories()
        loadInstalledApps()
    }
    // MARK: Guest Preferences Isolation
    
    func preferencesDirectoryURL(for app: InstalledApp) -> URL {
        app.dataURL
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Preferences", isDirectory: true)
    }
    
    func preferencesPlistURL(for app: InstalledApp) -> URL {
        preferencesDirectoryURL(for: app)
            .appendingPathComponent("\(app.bundleIdentifier).plist", isDirectory: false)
    }
    
    // MARK: Guest UserDefaults Cleanup
    
    /// Removes the persistent UserDefaults domain and preference plist
    /// belonging to one Guest App.
    private func clearGuestUserDefaults(
        for app: InstalledApp
    ) {
        let bundleIdentifier = app.bundleIdentifier
        
        guard !bundleIdentifier.isEmpty else {
            return
        }
        
        // Never remove the Host application's own preferences.
        if bundleIdentifier == Bundle.main.bundleIdentifier {
            return
        }
        
        // Remove the Guest's persistent UserDefaults suite.
        if let guestDefaults = UserDefaults(
            suiteName: bundleIdentifier
        ) {
            guestDefaults.removePersistentDomain(
                forName: bundleIdentifier
            )
            guestDefaults.synchronize()
        }
        
        // Also remove the preference plist from this Guest's
        // isolated data directory.
        let plistURL = preferencesPlistURL(for: app)
        
        if fileManager.fileExists(atPath: plistURL.path) {
            try? fileManager.removeItem(at: plistURL)
        }
    }
    
    /// Clears UserDefaults for all currently installed Guest Apps.
    /// Returns the number of Guest Apps processed.
    @discardableResult
    func clearAllGuestUserDefaults() -> Int {
        let apps = installedApps
        var clearedCount = 0
        
        for app in apps {
            clearGuestUserDefaults(for: app)
            clearedCount += 1
        }
        
        return clearedCount
    }
    
    // MARK: Directory Setup
    
    func ensureBaseDirectories() {
        
        do {
            
            try paths.createDirectories(
                fileManager: fileManager
            )
            
        } catch {
            
            NSLog(
                "[ContainerStore] Directory creation failed: %@",
                error.localizedDescription
            )
        }
    }
    
    // MARK: IPA Installation
    
    // Original installation API.
    // Existing callers continue to replace the matching app
    // while preserving its isolated data.
    
    func installIPA(
        from sourceURL: URL
    ) async throws -> InstalledApp {
        
        try await installIPAImplementation(
            from: sourceURL,
            asSeparateInstance: false
        )
    }
    
    // Original separate-instance installation API.
    
    func installIPA(
        from sourceURL: URL,
        asSeparateInstance: Bool
    ) async throws -> InstalledApp {
        
        try await installIPAImplementation(
            from: sourceURL,
            asSeparateInstance: asSeparateInstance
        )
    }
    
    // Custom Bundle ID suffix installation API.
    
    func installIPA(
        from sourceURL: URL,
        customBundleSuffix: String
    ) async throws -> InstalledApp {
        
        try await installIPAImplementation(
            from: sourceURL,
            asSeparateInstance: true,
            customBundleSuffix: customBundleSuffix
        )
    }
    
    // MARK: IPA Installation Implementation
    
    // Keep the original private function signature.
    
    private func installIPAImplementation(
        from sourceURL: URL,
        asSeparateInstance: Bool
    ) async throws -> InstalledApp {
        
        try await installIPAImplementation(
            from: sourceURL,
            asSeparateInstance: asSeparateInstance,
            customBundleSuffix: nil
        )
    }
    
    // Extended implementation supporting custom Bundle ID suffixes.
    
    private func installIPAImplementation(
        from sourceURL: URL,
        asSeparateInstance: Bool,
        customBundleSuffix: String?
    ) async throws -> InstalledApp {
        
        // Prevent overlapping installations.
        
        guard !isInstallingIPA else {
            
            throw NSError(
                domain: "ContainerStore",
                code: 1005,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Another app installation is already in progress."
                ]
            )
        }
        
        isInstallingIPA = true
        
        defer {
            isInstallingIPA = false
        }
        
        ensureBaseDirectories()
        
        let hasSecurityScope =
        sourceURL.startAccessingSecurityScopedResource()
        
        defer {
            
            if hasSecurityScope {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }
        
        guard fileManager.fileExists(
            atPath: sourceURL.path
        ) else {
            
            throw NSError(
                domain: "ContainerStore",
                code: 1001,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "The selected IPA file does not exist."
                ]
            )
        }
        
        guard sourceURL.pathExtension.lowercased() == "ipa" else {
            
            throw NSError(
                domain: "ContainerStore",
                code: 1002,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "The selected file is not an IPA archive."
                ]
            )
        }
        
        // Validate custom suffix before extraction.
        
        let normalizedSuffix: String?
        
        if let customBundleSuffix {
            
            let suffix = customBundleSuffix.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            
            guard !suffix.isEmpty,
                  suffix.range(
                    of: #"^[A-Za-z][A-Za-z0-9-]*$"#,
                    options: .regularExpression
                  ) != nil else {
                
                throw NSError(
                    domain: "ContainerStore",
                    code: 1006,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "The custom Bundle ID suffix is invalid. Use letters, numbers, or hyphens, beginning with a letter."
                    ]
                )
            }
            
            normalizedSuffix = suffix
            
        } else {
            
            normalizedSuffix = nil
        }
        
        guard normalizedSuffix == nil || asSeparateInstance else {
            
            throw NSError(
                domain: "ContainerStore",
                code: 1008,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "A custom Bundle ID suffix can only be used for a separate instance."
                ]
            )
        }
        
        let workID = UUID().uuidString
        
        let stagingDirectory = temporaryRootURL
            .appendingPathComponent(
                "extract_\(workID)",
                isDirectory: true
            )
        
        let appsDirectory = appsRootURL
        let dataDirectory = dataRootURL
        let existingAppsSnapshot = installedApps
        
        let newApp = try await Task.detached(
            priority: .userInitiated
        ) {
            
            let fm = FileManager.default
            
            try fm.createDirectory(
                at: stagingDirectory,
                withIntermediateDirectories: true
            )
            
            defer {
                
                try? fm.removeItem(
                    at: stagingDirectory
                )
            }
            
            // MARK: Extract IPA
            
            try ArchiveEngine.extract(
                archiveURL: sourceURL,
                to: stagingDirectory
            )
            
            // MARK: Locate App Bundle
            
            guard let sourceAppURL = Self.locateAppBundle(
                in: stagingDirectory,
                fileManager: fm
            ) else {
                
                throw ContainerError.appBundleNotFound
            }
            
            // MARK: Read Info.plist
            
            let infoURL = sourceAppURL
                .appendingPathComponent(
                    "Info.plist",
                    isDirectory: false
                )
            
            guard let infoData = try? Data(
                contentsOf: infoURL
            ) else {
                
                throw NSError(
                    domain: "ContainerStore",
                    code: 1003,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "The application Info.plist could not be read."
                    ]
                )
            }
            
            var infoFormat = PropertyListSerialization.PropertyListFormat.xml
            
            guard var infoDictionary = try?
                    PropertyListSerialization.propertyList(
                        from: infoData,
                        options: [],
                        format: &infoFormat
                    ) as? [String: Any] else {
                
                throw NSError(
                    domain: "ContainerStore",
                    code: 1004,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "The application Info.plist is invalid."
                    ]
                )
            }
            
            // MARK: Read Original Bundle ID
            
            guard let originalBundleIdentifier =
                    infoDictionary["CFBundleIdentifier"] as? String,
                  !originalBundleIdentifier.isEmpty else {
                
                throw ContainerError.invalidAppIdentifier
            }
            
            // MARK: Resolve Installation Bundle ID
            
            let bundleIdentifier: String
            
            if asSeparateInstance {
                
                if let normalizedSuffix {
                    
                    // Custom suffix:
                    // com.example.app.private
                    
                    bundleIdentifier =
                    "\(originalBundleIdentifier).\(normalizedSuffix)"
                    
                    // Reject an already-used custom Bundle ID.
                    
                    guard !existingAppsSnapshot.contains(where: {
                        $0.bundleIdentifier == bundleIdentifier
                    }) else {
                        
                        throw NSError(
                            domain: "ContainerStore",
                            code: 1007,
                            userInfo: [
                                NSLocalizedDescriptionKey:
                                    "This Bundle ID is already in use: \(bundleIdentifier)"
                            ]
                        )
                    }
                    
                } else {
                    
                    // Automatic suffix:
                    // com.example.app1
                    // com.example.app2
                    
                    var suffix = 1
                    var candidate: String
                    
                    repeat {
                        
                        candidate =
                        "\(originalBundleIdentifier)\(suffix)"
                        
                        suffix += 1
                        
                    } while existingAppsSnapshot.contains {
                    $0.bundleIdentifier == candidate
                }
                
                bundleIdentifier = candidate
            }
            
            // Update the main Guest App Info.plist.
            
            infoDictionary["CFBundleIdentifier"] = bundleIdentifier
            
            let updatedInfoData = try PropertyListSerialization.data(
                fromPropertyList: infoDictionary,
                format: infoFormat,
                options: 0
            )
            
            try updatedInfoData.write(
                to: infoURL,
                options: .atomic
            )
            
        } else {
            
            bundleIdentifier = originalBundleIdentifier
        }
        
        // MARK: Read App Metadata
        
        let displayName =
        infoDictionary["CFBundleDisplayName"] as? String
        ?? infoDictionary["CFBundleName"] as? String
        ?? sourceAppURL.deletingPathExtension()
            .lastPathComponent
        
        let version =
        infoDictionary["CFBundleShortVersionString"] as? String
        ?? infoDictionary["CFBundleVersion"] as? String
        ?? "1.0"
        
        guard let executableName =
                infoDictionary["CFBundleExecutable"] as? String,
              !executableName.isEmpty else {
            
            throw ContainerError.executableNotFound(
                sourceAppURL.path
            )
        }
        
        // MARK: Resolve Existing Installation by Bundle ID
        
        let matchingApps = existingAppsSnapshot.filter {
            $0.bundleIdentifier == bundleIdentifier
        }
        
        let existingMatch = matchingApps.first
        let isOverwriting = existingMatch != nil
        
        let appID = existingMatch?.id ?? UUID()
        
        let sandboxFolderName =
        existingMatch?.sandboxFolderName
        ?? UUID().uuidString
        
        let app = InstalledApp(
            id: appID,
            name: displayName,
            bundleIdentifier: bundleIdentifier,
            version: version,
            executableName: executableName,
            sandboxFolderName: sandboxFolderName,
            installedAt: Date()
        )
        
        let appContainerDirectory = appsDirectory
            .appendingPathComponent(
                sandboxFolderName,
                isDirectory: true
            )
        
        let appDataDirectory = dataDirectory
            .appendingPathComponent(
                sandboxFolderName,
                isDirectory: true
            )
        
        // Keep a backup of the previous bundle during overwrite
        // so rollback never touches sandbox data.
        
        let backupBundleDirectory = stagingDirectory
            .appendingPathComponent(
                "backup_\(sandboxFolderName)",
                isDirectory: true
            )
        
        var didBackupExistingBundle = false
        
        do {
            
            if isOverwriting,
               fm.fileExists(atPath: appContainerDirectory.path) {
                
                try fm.moveItem(
                    at: appContainerDirectory,
                    to: backupBundleDirectory
                )
                
                didBackupExistingBundle = true
            }
            
            try fm.createDirectory(
                at: appContainerDirectory,
                withIntermediateDirectories: true
            )
            
            // MARK: Copy App Bundle
            
            let destinationAppURL = appContainerDirectory
                .appendingPathComponent(
                    sourceAppURL.lastPathComponent,
                    isDirectory: true
                )
            
            try fm.copyItem(
                at: sourceAppURL,
                to: destinationAppURL
            )
            
            // MARK: Validate Executable
            
            let executableURL = destinationAppURL
                .appendingPathComponent(
                    executableName,
                    isDirectory: false
                )
            
            guard fm.fileExists(
                atPath: executableURL.path
            ) else {
                
                throw ContainerError.executableNotFound(
                    executableURL.path
                )
            }
            
            // MARK: Create or Preserve Isolated Data Directories
            
            try Self.createIsolatedDataDirectories(
                for: app,
                dataRootURL: dataDirectory,
                fileManager: fm
            )
            
            // Remove backup after the new bundle
            // and executable are verified.
            
            if didBackupExistingBundle {
                
                try? fm.removeItem(
                    at: backupBundleDirectory
                )
            }
            
            // Clean up stale bundle folders from extra duplicate records
            // with the same Bundle ID, while leaving sandbox data intact.
            
            for duplicate in matchingApps
            where duplicate.sandboxFolderName != sandboxFolderName {
                
                if fm.fileExists(
                    atPath: duplicate.bundleURL.path
                ) {
                    
                    try? fm.removeItem(
                        at: duplicate.bundleURL
                    )
                }
            }
            
            return app
            
        } catch {
            
            try? fm.removeItem(
                at: appContainerDirectory
            )
            
            if didBackupExistingBundle,
               fm.fileExists(atPath: backupBundleDirectory.path) {
                
                try? fm.moveItem(
                    at: backupBundleDirectory,
                    to: appContainerDirectory
                )
                
            } else if !isOverwriting {
                
                // Only clean up newly created sandbox data
                // on a brand-new installation failure.
                
                try? fm.removeItem(
                    at: appDataDirectory
                )
            }
            
            throw error
        }
        
    }.value
    
    // MARK: Update Store (Replace Duplicate Bundle IDs)
    
    installedApps.removeAll {
        $0.bundleIdentifier == newApp.bundleIdentifier
    }
    
    installedApps.append(newApp)
    
    saveInstalledApps()
    
    return newApp
}

// MARK: App Removal


// MARK: App Removal

func deleteApp(
    _ app: InstalledApp
) async throws {
    
    let appDirectory = app.bundleURL
    let dataDirectory = app.dataURL
    
    // Remove this Guest App's UserDefaults before deleting its data.
    clearGuestUserDefaults(for: app)
    
    if fileManager.fileExists(
        atPath: appDirectory.path
    ) {
        
        try fileManager.removeItem(
            at: appDirectory
        )
    }
    
    if fileManager.fileExists(
        atPath: dataDirectory.path
    ) {
        
        try fileManager.removeItem(
            at: dataDirectory
        )
    }
    
    installedApps.removeAll {
        $0.id == app.id
    }
    
    saveInstalledApps()
}


// MARK: Reset App Data

func resetAppData(
    _ app: InstalledApp
) throws {
    
    let dataDirectory = app.dataURL
    
    let stagingDirectory = temporaryRootURL
        .appendingPathComponent(
            "reset_\(UUID().uuidString)",
            isDirectory: true
        )
    
    let backupDirectory = temporaryRootURL
        .appendingPathComponent(
            "backup_\(UUID().uuidString)",
            isDirectory: true
        )
    
    defer {
        try? fileManager.removeItem(at: stagingDirectory)
        try? fileManager.removeItem(at: backupDirectory)
    }
    
    try Self.createIsolatedDataDirectories(
        for: app,
        dataRootURL: temporaryRootURL,
        fileManager: fileManager
    )
    
    let stagedDataDirectory = temporaryRootURL
        .appendingPathComponent(
            app.sandboxFolderName,
            isDirectory: true
        )
    
    defer {
        try? fileManager.removeItem(at: stagedDataDirectory)
    }
    
    try fileManager.moveItem(
        at: stagedDataDirectory,
        to: stagingDirectory
    )
    
    var didBackup = false
    
    do {
        
        if fileManager.fileExists(atPath: dataDirectory.path) {
            
            try fileManager.moveItem(
                at: dataDirectory,
                to: backupDirectory
            )
            
            didBackup = true
        }
        
        try fileManager.moveItem(
            at: stagingDirectory,
            to: dataDirectory
        )
        
        if didBackup {
            try? fileManager.removeItem(at: backupDirectory)
        }
        
    } catch {
        
        try? fileManager.removeItem(at: dataDirectory)
        
        if didBackup,
           fileManager.fileExists(atPath: backupDirectory.path) {
            
            try? fileManager.moveItem(
                at: backupDirectory,
                to: dataDirectory
            )
        }
        
        throw error
    }
}

// MARK: App Lookup

func app(
    withID id: UUID
) -> InstalledApp? {
    
    installedApps.first {
        $0.id == id
    }
}

func app(
    withBundleIdentifier identifier: String
) -> InstalledApp? {
    
    installedApps.first {
        $0.bundleIdentifier == identifier
    }
}

// MARK: Bundle Discovery

nonisolated private static func locateAppBundle(
    in extractedRoot: URL,
    fileManager: FileManager
) -> URL? {
    
    let payloadURL = extractedRoot
        .appendingPathComponent(
            "Payload",
            isDirectory: true
        )
    
    if let result = findFirstAppBundle(
        in: payloadURL,
        fileManager: fileManager
    ) {
        
        return result
    }
    
    guard let enumerator = fileManager.enumerator(
        at: extractedRoot,
        includingPropertiesForKeys: [
            .isDirectoryKey
        ],
        options: [
            .skipsHiddenFiles
        ]
    ) else {
        
        return nil
    }
    
    for case let itemURL as URL in enumerator {
        
        if itemURL.lastPathComponent == "__MACOSX" {
            enumerator.skipDescendants()
            continue
        }
        
        guard itemURL.pathExtension.lowercased() == "app" else {
            continue
        }
        
        var isDirectory: ObjCBool = false
        
        if fileManager.fileExists(
            atPath: itemURL.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue {
            
            return itemURL
        }
    }
    
    return nil
}

nonisolated private static func findFirstAppBundle(
    in directoryURL: URL,
    fileManager: FileManager
) -> URL? {
    
    var isDirectory: ObjCBool = false
    
    guard fileManager.fileExists(
        atPath: directoryURL.path,
        isDirectory: &isDirectory
    ), isDirectory.boolValue else {
        
        return nil
    }
    
    guard let items = try? fileManager.contentsOfDirectory(
        at: directoryURL,
        includingPropertiesForKeys: [
            .isDirectoryKey
        ],
        options: [
            .skipsHiddenFiles
        ]
    ) else {
        
        return nil
    }
    
    for item in items {
        
        guard item.lastPathComponent != "__MACOSX",
              item.pathExtension.lowercased() == "app" else {
            
            continue
        }
        
        var itemIsDirectory: ObjCBool = false
        
        if fileManager.fileExists(
            atPath: item.path,
            isDirectory: &itemIsDirectory
        ), itemIsDirectory.boolValue {
            
            return item
        }
    }
    
    return nil
}

// MARK: Isolated Data Directories

nonisolated private static func createIsolatedDataDirectories(
    for app: InstalledApp,
    dataRootURL: URL,
    fileManager: FileManager
) throws {
    
    let baseDataDirectory = dataRootURL
        .appendingPathComponent(
            app.sandboxFolderName,
            isDirectory: true
        )
    
    let libraryDirectory = baseDataDirectory
        .appendingPathComponent(
            "Library",
            isDirectory: true
        )
    
    let directories = [
        
        baseDataDirectory,
        
        baseDataDirectory.appendingPathComponent(
            "Documents",
            isDirectory: true
        ),
        
        libraryDirectory,
        
        baseDataDirectory.appendingPathComponent(
            "tmp",
            isDirectory: true
        ),
        
        libraryDirectory.appendingPathComponent(
            "Caches",
            isDirectory: true
        ),
        
        libraryDirectory.appendingPathComponent(
            "Preferences",
            isDirectory: true
        )
    ]
    
    for directory in directories {
        
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
    }
}

// MARK: Persistence

private func saveInstalledApps() {
    
    do {
        
        try fileManager.createDirectory(
            at: paths.metaDataURL,
            withIntermediateDirectories: true
        )
        
        let data = try JSONEncoder().encode(
            installedApps
        )
        
        try data.write(
            to: metadataURL,
            options: .atomic
        )
        
    } catch {
        
        NSLog(
            "[ContainerStore] Save failed: %@",
            error.localizedDescription
        )
    }
}

private func loadInstalledApps() {
    
    guard fileManager.fileExists(
        atPath: metadataURL.path
    ) else {
        
        installedApps = []
        return
    }
    
    do {
        
        let data = try Data(
            contentsOf: metadataURL
        )
        
        installedApps = try JSONDecoder().decode(
            [InstalledApp].self,
            from: data
        )
        
    } catch {
        
        NSLog(
            "[ContainerStore] Metadata loading failed: %@",
            error.localizedDescription
        )
        
        installedApps = []
    }
}
}
