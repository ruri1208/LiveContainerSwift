
//
// ContainerModels.swift
// App
//
// Shared models and container paths.
//

import Foundation

// MARK: - Container Paths

struct ContainerPaths {
    
    static let shared = ContainerPaths()
    
    let rootURL: URL
    let appsURL: URL
    let dataURL: URL
    let tweaksURL: URL
    let metaDataURL: URL
    let temporaryURL: URL
    
    let installedAppsMetadataURL: URL
    let installedTweaksMetadataURL: URL
    
    init(
        fileManager: FileManager = .default
    ) {
        
        let documentsURL = fileManager.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory
        
        // Documents is now the container root.
        self.rootURL = documentsURL
        
        self.appsURL = documentsURL.appendingPathComponent(
            "Apps",
            isDirectory: true
        )
        
        self.dataURL = documentsURL.appendingPathComponent(
            "Data",
            isDirectory: true
        )
        
        self.tweaksURL = documentsURL.appendingPathComponent(
            "Tweaks",
            isDirectory: true
        )
        
        let metaDataDirectory = documentsURL.appendingPathComponent(
            "MetaData",
            isDirectory: true
        )
        
        self.metaDataURL = metaDataDirectory
        
        self.installedAppsMetadataURL = metaDataDirectory.appendingPathComponent(
            "installed_apps.json"
        )
        
        self.installedTweaksMetadataURL = metaDataDirectory.appendingPathComponent(
            "installed_tweaks.json"
        )
        
        // Temporary files remain outside Documents.
        self.temporaryURL = fileManager.temporaryDirectory
            .appendingPathComponent(
                "LiveContainerTemp",
                isDirectory: true
            )
    }
    
    func createDirectories(
        fileManager: FileManager = .default
    ) throws {
        
        let directories = [
            appsURL,
            dataURL,
            tweaksURL,
            metaDataURL,
            temporaryURL
        ]
        
        for directory in directories {
            
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
        }
    }
}

// MARK: - Installed App

struct InstalledApp: Identifiable, Codable, Equatable {
    
    let id: UUID
    
    let name: String
    
    let bundleIdentifier: String
    
    let version: String
    
    let executableName: String
    
    let sandboxFolderName: String
    
    let installedAt: Date
    
    // MARK: Container URLs
    
    var bundleURL: URL {
        
        ContainerPaths.shared.appsURL
            .appendingPathComponent(
                sandboxFolderName,
                isDirectory: true
            )
    }
    
    var appBundleURL: URL? {
        
        let fileManager = FileManager.default
        
        guard let contents = try? fileManager.contentsOfDirectory(
            at: bundleURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        
        return contents.first { url in
            
            guard url.pathExtension.lowercased() == "app" else {
                return false
            }
            
            let values = try? url.resourceValues(
                forKeys: [.isDirectoryKey]
            )
            
            return values?.isDirectory == true
        }
    }
    
    var dataURL: URL {
        
        ContainerPaths.shared.dataURL
            .appendingPathComponent(
                sandboxFolderName,
                isDirectory: true
            )
    }
    
    var documentsURL: URL {
        
        dataURL.appendingPathComponent(
            "Documents",
            isDirectory: true
        )
    }
    
    var libraryURL: URL {
        
        dataURL.appendingPathComponent(
            "Library",
            isDirectory: true
        )
    }
    
    var tmpURL: URL {
        
        dataURL.appendingPathComponent(
            "tmp",
            isDirectory: true
        )
    }
}

// MARK: - Certificate Information

struct CertificateInfo: Codable, Equatable {
    
    let fileName: String
    
    let organizationalUnit: String?
    
    let expirationDate: Date
    
    let importedDate: Date
    
    var isExpired: Bool {
        expirationDate <= Date()
    }
}

// MARK: - Provisioning Profile

struct ContainerProvisioningProfile {
    
    let rawData: Data
    
    let plist: [String: Any]
    
    let name: String?
    
    let teamIdentifier: String?
    
    let expirationDate: Date?
    
    let entitlements: [String: Any]
    
    var isExpired: Bool {
        
        guard let expirationDate else {
            return false
        }
        
        return expirationDate <= Date()
    }
    
    var entitlementsXMLData: Data? {
        
        guard !entitlements.isEmpty else {
            return nil
        }
        
        return try? PropertyListSerialization.data(
            fromPropertyList: entitlements,
            format: .xml,
            options: 0
        )
    }
}

// MARK: - Launch Session

struct LaunchSession: Identifiable {
    
    let id: UUID
    
    let app: InstalledApp
    
    let startedAt: Date
    
    var loadedLibraries: [String]
    
    var activeEntrySymbol: String?
    
    init(
        id: UUID = UUID(),
        app: InstalledApp,
        startedAt: Date = Date(),
        loadedLibraries: [String] = [],
        activeEntrySymbol: String? = nil
    ) {
        
        self.id = id
        self.app = app
        self.startedAt = startedAt
        self.loadedLibraries = loadedLibraries
        self.activeEntrySymbol = activeEntrySymbol
    }
}

// MARK: - Container Errors

enum ContainerError: LocalizedError {
    
    case directoryCreationFailed(String)
    
    case invalidAppIdentifier
    
    case appNotInstalled
    
    case appBundleNotFound
    
    case executableNotFound(String)
    
    case metadataReadFailed
    
    case metadataWriteFailed
    
    var errorDescription: String? {
        
        switch self {
            
        case .directoryCreationFailed(let path):
            return "Unable to create container directory: \(path)"
            
        case .invalidAppIdentifier:
            return "Invalid application bundle identifier."
            
        case .appNotInstalled:
            return "The requested application is not installed."
            
        case .appBundleNotFound:
            return "The application bundle could not be found."
            
        case .executableNotFound(let path):
            return "Application executable not found: \(path)"
            
        case .metadataReadFailed:
            return "Unable to read installed application metadata."
            
        case .metadataWriteFailed:
            return "Unable to save installed application metadata."
        }
    }
}
