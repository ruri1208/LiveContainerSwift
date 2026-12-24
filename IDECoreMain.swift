import SwiftUI
import Foundation
import Combine
import Darwin
import UIKit
@MainActor
public final class IDECore: ObservableObject {
    
    public static let shared = IDECore()
    
    @Published public private(set) var projects: [IDEProject] = []
    @Published public private(set) var manifest: ToolchainManifest = ToolchainManifest()
    @Published public private(set) var toolchainStatus: String = "Not Loaded"
    @Published public var lastError: String?
    
    public let workspaceRoot: URL
    public let projectsRoot: URL
    public let sdkRoot: URL
    public let toolchainRoot: URL
    public let buildRoot: URL
    
    public let bridge = ToolchainBridge()
    
    private let metadataURL: URL
    private let manifestURL: URL
    private let fm = FileManager.default
    
    private init() {
        
        let docsURL = fm.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first!
        
        self.workspaceRoot = docsURL.appendingPathComponent(
            "IDEWorkspace",
            isDirectory: true
        )
        
        self.projectsRoot = workspaceRoot.appendingPathComponent(
            "Projects",
            isDirectory: true
        )
        
        self.sdkRoot = workspaceRoot.appendingPathComponent(
            "SDKs",
            isDirectory: true
        )
        
        self.toolchainRoot = workspaceRoot.appendingPathComponent(
            "Toolchain",
            isDirectory: true
        )
        
        self.buildRoot = workspaceRoot.appendingPathComponent(
            "Build",
            isDirectory: true
        )
        
        self.metadataURL = workspaceRoot.appendingPathComponent(
            "projects.json"
        )
        
        self.manifestURL = workspaceRoot.appendingPathComponent(
            "toolchain_manifest.json"
        )
        
        bootstrapDirectories()
        loadManifest()
        loadProjects()
        autoLoadToolchainIfAvailable()
    }
    
    private func bootstrapDirectories() {
        
        for directory in [
            workspaceRoot,
            projectsRoot,
            sdkRoot,
            toolchainRoot,
            buildRoot
        ] {
            if !fm.fileExists(atPath: directory.path) {
                try? fm.createDirectory(
                    at: directory,
                    withIntermediateDirectories: true
                )
            }
        }
    }
    
    // MARK: - Persistence
    
    public func loadProjects() {
        
        if fm.fileExists(atPath: metadataURL.path),
           let data = try? Data(contentsOf: metadataURL),
           let decoded = try? JSONDecoder().decode(
            [IDEProject].self,
            from: data
           ) {
            
            let reservedNames: Set<String> = [
                "AppIcon.png",
                "Info.plist",
                "Targets.json",
                "Files.json"
            ]
            
            projects = decoded.map { project in
                
                var p = project
                let directory = projectDirectory(for: p.id)
                
                if fm.fileExists(atPath: directory.path),
                   let entries = try? fm.contentsOfDirectory(
                    atPath: directory.path
                   ) {
                    
                    let existingPaths = Set(
                        p.files.map(\.relativePath)
                    )
                    
                    for entry in entries
                    where !entry.hasPrefix(".")
                    && !reservedNames.contains(entry) {
                        
                        let fullURL = directory.appendingPathComponent(entry)
                        
                        var isDirectory: ObjCBool = false
                        
                        if fm.fileExists(
                            atPath: fullURL.path,
                            isDirectory: &isDirectory
                        ), !isDirectory.boolValue {
                            
                            if !existingPaths.contains(entry) {
                                p.files.append(
                                    IDEFile(
                                        name: entry,
                                        relativePath: entry
                                    )
                                )
                            }
                        }
                    }
                }
                
                return p
            }
            
        } else {
            projects = []
            saveProjects()
        }
    }
    
    public func saveProjects() {
        
        if let data = try? JSONEncoder().encode(projects) {
            try? data.write(
                to: metadataURL,
                options: .atomic
            )
        }
    }
    
    private func loadManifest() {
        
        guard fm.fileExists(atPath: manifestURL.path),
              let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode(
                ToolchainManifest.self,
                from: data
              ) else {
            return
        }
        
        manifest = decoded
    }
    
    private func saveManifest() {
        
        manifest.updatedAt = Date()
        
        if let data = try? JSONEncoder().encode(manifest) {
            try? data.write(
                to: manifestURL,
                options: .atomic
            )
        }
    }
    // MARK: - Managed Workspace Paths
    
    private func workspaceRelativePath(
        for url: URL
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
    
    private func resolveWorkspacePath(
        _ storedPath: String?,
        fallbackURL: URL? = nil
    ) -> URL? {
        
        if let storedPath,
           !storedPath.isEmpty {
            
            // Legacy absolute path.
            if storedPath.hasPrefix("/") {
                let legacyURL = URL(fileURLWithPath: storedPath)
                    .standardizedFileURL
                
                if fm.fileExists(atPath: legacyURL.path) {
                    return legacyURL
                }
            } else {
                
                let components = storedPath.split(separator: "/")
                
                guard !components.isEmpty,
                      !components.contains(".."),
                      !components.contains(".") else {
                    return nil
                }
                
                let resolvedURL = workspaceRoot
                    .appendingPathComponent(storedPath)
                    .standardizedFileURL
                
                let rootPath = workspaceRoot.standardizedFileURL.path
                
                guard resolvedURL.path.hasPrefix(rootPath + "/") else {
                    return nil
                }
                
                if fm.fileExists(atPath: resolvedURL.path) {
                    return resolvedURL
                }
            }
        }
        
        if let fallbackURL,
           fm.fileExists(atPath: fallbackURL.path) {
            return fallbackURL
        }
        
        return nil
    }
    // MARK: - Paths
    public func resolveSDKDirectoryURL() throws -> URL {
        
        let defaultSDK = sdkRoot.appendingPathComponent(
            "iPhoneOS.sdk",
            isDirectory: true
        )
        
        guard let sdkURL = resolveWorkspacePath(
            manifest.sdkPath,
            fallbackURL: defaultSDK
        ), isDirectory(sdkURL) else {
            
            throw toolchainError(
                "iOS SDK is unavailable. Please import the SDK again.",
                code: 271
            )
        }
        
        let systemDirectory = sdkURL.appendingPathComponent(
            "System",
            isDirectory: true
        )
        
        guard isDirectory(systemDirectory) else {
            throw toolchainError(
                "The selected iOS SDK is incomplete.",
                code: 272
            )
        }
        
        return sdkURL
    }
    
    public func resolveResourceDirectoryURL() throws -> URL {
        
        let localResourceDir = workspaceRoot.appendingPathComponent(
            "ResourceDir",
            isDirectory: true
        )
        
        // Resolve workspace-relative or legacy absolute paths.
        if manifest.resourceDirBookmark == nil {
            
            if let resolvedURL = resolveWorkspacePath(
                manifest.resourceDirPath,
                fallbackURL: localResourceDir
            ), isDirectory(resolvedURL) {
                
                return resolvedURL
            }
            
            throw toolchainError(
                "ResourceDir is no longer available. Please import it again.",
                code: 232
            )
        }
        
        // Resolve legacy external security-scoped bookmark.
        guard let bookmark = manifest.resourceDirBookmark else {
            throw toolchainError(
                "ResourceDir has not been imported.",
                code: 233
            )
        }
        
        var isStale = false
        
        let resolvedURL = try URL(
            resolvingBookmarkData: bookmark,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        
        guard isDirectory(resolvedURL) else {
            throw toolchainError(
                "ResourceDir is no longer available. Please import it again.",
                code: 234
            )
        }
        
        if isStale {
            
            let refreshedBookmark = try resolvedURL.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            
            manifest.resourceDirBookmark = refreshedBookmark
            manifest.resourceDirPath = resolvedURL.path
            
            saveManifest()
        }
        
        return resolvedURL
    }
    
    public func projectDirectory(for projectID: UUID) -> URL {
        projectsRoot.appendingPathComponent(
            projectID.uuidString,
            isDirectory: true
        )
    }
    
    public func fileURL(
        for projectID: UUID,
        file: IDEFile
    ) -> URL {
        projectDirectory(for: projectID)
            .appendingPathComponent(file.relativePath)
    }
    
    public func buildDirectory(for projectID: UUID) -> URL {
        buildRoot.appendingPathComponent(
            projectID.uuidString,
            isDirectory: true
        )
    }
    
    public func appIconURL(for projectID: UUID) -> URL {
        projectDirectory(for: projectID)
            .appendingPathComponent("AppIcon.png")
    }
    
    public func infoPlistURL(for projectID: UUID) -> URL {
        projectDirectory(for: projectID)
            .appendingPathComponent("Info.plist")
    }
    
    // MARK: - Project Import
    
    public func importProject(from sourceURL: URL) throws -> IDEProject {
        
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }
        
        func importError(_ message: String) -> NSError {
            NSError(
                domain: "IDECore.ProjectImport",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: message]
            )
        }
        
        func validateRelativePath(_ path: String) throws -> String {
            
            guard !path.isEmpty,
                  !path.hasPrefix("/"),
                  !path.contains("\\"),
                  !path.contains("\0") else {
                throw importError("Invalid file path: \(path)")
            }
            
            let components = path.split(
                separator: "/",
                omittingEmptySubsequences: false
            )
            
            guard !components.isEmpty,
                  components.allSatisfy({
                      !$0.isEmpty && $0 != "." && $0 != ".."
                  }) else {
                throw importError("Unsafe file path: \(path)")
            }
            
            return components.joined(separator: "/")
        }
        
        func isValidBundleIdentifier(_ value: String) -> Bool {
            let pattern = #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#
            
            return value.range(
                of: pattern,
                options: .regularExpression
            ) != nil
        }
        
        func validateTargets(
            _ input: [IDEBuildTarget],
            files: [IDEFile],
            importedPaths: Set<String>,
            fallbackInfoPlist: String
        ) throws -> [IDEBuildTarget] {
            
            var result = input
            
            guard !result.isEmpty else {
                throw importError("Targets.json is empty.")
            }
            
            var targetIDs = Set<UUID>()
            var bundleIDs = Set<String>()
            
            let applicationTargets = result.filter {
                $0.kind == .application
            }
            
            guard applicationTargets.count == 1 else {
                throw importError(
                    "The project must contain exactly one Main App Target."
                )
            }
            
            let fileMap = Dictionary(
                uniqueKeysWithValues: files.map { ($0.id, $0) }
            )
            
            for target in result {
                
                guard targetIDs.insert(target.id).inserted else {
                    throw importError(
                        "Duplicate Target ID: \(target.id.uuidString)"
                    )
                }
                
                guard !target.name.trimmingCharacters(
                    in: .whitespacesAndNewlines
                ).isEmpty else {
                    throw importError("A Target has an empty name.")
                }
                
                guard isValidBundleIdentifier(target.bundleIdentifier) else {
                    throw importError(
                        "Invalid Bundle Identifier: \(target.bundleIdentifier)"
                    )
                }
                
                guard bundleIDs.insert(target.bundleIdentifier).inserted else {
                    throw importError(
                        "Duplicate Bundle Identifier: \(target.bundleIdentifier)"
                    )
                }
                
                guard !target.sourceFileIDs.isEmpty else {
                    throw importError(
                        "\(target.name) has no source files."
                    )
                }
                
                guard Set(target.sourceFileIDs).count == target.sourceFileIDs.count else {
                    throw importError(
                        "\(target.name) contains duplicate source file IDs."
                    )
                }
                
                for fileID in target.sourceFileIDs {
                    
                    guard let file = fileMap[fileID] else {
                        throw importError(
                            "\(target.name) references a missing file ID: \(fileID)"
                        )
                    }
                    
                    guard file.relativePath.lowercased().hasSuffix(".swift") else {
                        throw importError(
                            "\(target.name) references a non-Swift source file: \(file.relativePath)"
                        )
                    }
                }
                
                guard let plistData = target.infoPlistContent.data(using: .utf8),
                      let plist = try? PropertyListSerialization.propertyList(
                        from: plistData,
                        options: [],
                        format: nil
                      ) as? [String: Any] else {
                    throw importError(
                        "\(target.name) contains an invalid Info.plist."
                    )
                }
                
                if target.kind == .extensions {
                    
                    guard let extensionDictionary =
                            plist["NSExtension"] as? [String: Any],
                          let extensionPoint =
                            extensionDictionary["NSExtensionPointIdentifier"] as? String,
                          !extensionPoint.isEmpty else {
                        throw importError(
                            "\(target.name) is missing NSExtensionPointIdentifier."
                        )
                    }
                }
                
                for resource in target.resources {
                    
                    let sourcePath = try validateRelativePath(
                        resource.sourceRelativePath
                    )
                    
                    _ = try validateRelativePath(
                        resource.destinationRelativePath
                    )
                    
                    guard importedPaths.contains(sourcePath) else {
                        throw importError(
                            "\(target.name) references a missing resource: \(sourcePath)"
                        )
                    }
                }
            }
            
            if !result.contains(where: { $0.kind == .extensions }) {
                
                guard let appIndex = result.firstIndex(
                    where: { $0.kind == .application }
                ) else {
                    throw importError("Missing Main App Target.")
                }
                
                result[appIndex].sourceFileIDs = files
                    .filter {
                        $0.relativePath.lowercased().hasSuffix(".swift")
                    }
                    .map(\.id)
                
                if result[appIndex].infoPlistContent.isEmpty {
                    result[appIndex].infoPlistContent = fallbackInfoPlist
                }
            }
            
            return result
        }
        
        // MARK: Read ZIP
        
        let archiveData = try Data(contentsOf: sourceURL)
        
        let entries = try ProjectZIPArchive.extract(data: archiveData)
        
        guard !entries.isEmpty else {
            throw importError("The ZIP archive is empty.")
        }
        
        // MARK: Validate Archive Paths
        
        var rootNames = Set<String>()
        var importedDataByPath: [String: Data] = [:]
        
        for entry in entries {
            
            let path = try validateRelativePath(entry.name)
            let components = path.split(separator: "/")
            
            guard components.count >= 2 else {
                throw importError(
                    "Invalid project archive structure: \(entry.name)"
                )
            }
            
            rootNames.insert(String(components[0]))
            
            let relativePath = components
                .dropFirst()
                .joined(separator: "/")
            
            guard !relativePath.isEmpty else {
                throw importError("Invalid archive entry: \(entry.name)")
            }
            
            guard importedDataByPath[relativePath] == nil else {
                throw importError(
                    "Duplicate archive path: \(relativePath)"
                )
            }
            
            importedDataByPath[relativePath] = entry.data
        }
        
        guard rootNames.count == 1,
              let rootName = rootNames.first else {
            throw importError(
                "The archive must contain exactly one project root folder."
            )
        }
        
        guard let infoPlistData = importedDataByPath["Info.plist"],
              let infoPlist = String(
                data: infoPlistData,
                encoding: .utf8
              ) else {
            throw importError("The project is missing a valid Info.plist.")
        }
        
        // MARK: Read Project Bundle Identifier
        
        var importedBundleIdentifier: String?
        
        if let plist = try? PropertyListSerialization.propertyList(
            from: infoPlistData,
            options: [],
            format: nil
        ) as? [String: Any] {
            importedBundleIdentifier =
            plist["CFBundleIdentifier"] as? String
        }
        
        // MARK: Collect Ordinary Files
        
        let reservedPaths: Set<String> = [
            "Info.plist",
            "AppIcon.png",
            "Targets.json",
            "Files.json"
        ]
        
        var ordinaryPaths = Set<String>()
        
        for path in importedDataByPath.keys {
            
            if reservedPaths.contains(path) {
                continue
            }
            
            if path == "Targets.json"
                || path == "Files.json"
                || path == "Info.plist"
                || path == "AppIcon.png" {
                continue
            }
            
            ordinaryPaths.insert(path)
        }
        
        let lowercasedPaths = ordinaryPaths.map {
            $0.lowercased()
        }
        
        guard Set(lowercasedPaths).count == lowercasedPaths.count else {
            throw importError(
                "The archive contains paths that differ only by letter case."
            )
        }
        
        // MARK: Restore Files.json
        
        var restoredFiles: [IDEFile] = []
        
        if let filesData = importedDataByPath["Files.json"] {
            
            let metadataFiles: [IDEFile]
            
            do {
                metadataFiles = try JSONDecoder().decode(
                    [IDEFile].self,
                    from: filesData
                )
            } catch {
                throw importError(
                    "Files.json cannot be decoded: \(error.localizedDescription)"
                )
            }
            
            var ids = Set<UUID>()
            var paths = Set<String>()
            
            for file in metadataFiles {
                
                let path = try validateRelativePath(file.relativePath)
                
                guard !reservedPaths.contains(path) else {
                    throw importError(
                        "Files.json contains a reserved path: \(path)"
                    )
                }
                
                guard ids.insert(file.id).inserted else {
                    throw importError(
                        "Files.json contains duplicate file IDs."
                    )
                }
                
                guard paths.insert(path).inserted else {
                    throw importError(
                        "Files.json contains duplicate paths: \(path)"
                    )
                }
                
                guard ordinaryPaths.contains(path) else {
                    throw importError(
                        "Files.json references a missing archive file: \(path)"
                    )
                }
                
                restoredFiles.append(
                    IDEFile(
                        id: file.id,
                        name: file.name,
                        relativePath: path,
                        updatedAt: file.updatedAt
                    )
                )
            }
            
            guard paths == ordinaryPaths else {
                throw importError(
                    "Files.json does not match the files contained in the archive."
                )
            }
            
        } else {
            
            if importedDataByPath["Targets.json"] != nil {
                throw importError(
                    "This archive contains Targets.json but is missing Files.json. Source file IDs cannot be restored safely."
                )
            }
            
            for path in ordinaryPaths.sorted() {
                
                restoredFiles.append(
                    IDEFile(
                        name: URL(fileURLWithPath: path).lastPathComponent,
                        relativePath: path
                    )
                )
            }
        }
        
        // MARK: Read Targets.json
        
        var restoredTargets: [IDEBuildTarget] = []
        
        if let targetsData = importedDataByPath["Targets.json"] {
            
            do {
                restoredTargets = try JSONDecoder().decode(
                    [IDEBuildTarget].self,
                    from: targetsData
                )
            } catch {
                throw importError(
                    "Targets.json cannot be decoded: \(error.localizedDescription)"
                )
            }
            
        } else {
            
            let swiftFileIDs = restoredFiles
                .filter {
                    $0.relativePath.lowercased().hasSuffix(".swift")
                }
                .map(\.id)
            
            let bundleIdentifier = importedBundleIdentifier
                .flatMap {
                    isValidBundleIdentifier($0) ? $0 : nil
                }
            ?? "com.imported.project"
            
            let singleTarget = IDEBuildTarget(
                name: "App",
                kind: .application,
                bundleIdentifier: bundleIdentifier,
                sourceFileIDs: swiftFileIDs,
                infoPlistContent: infoPlist,
                resources: [],
                entrySymbol: "_main"
            )
            
            restoredTargets = [singleTarget]
        }
        
        // MARK: Validate Targets
        
        let validatedTargets = try validateTargets(
            restoredTargets,
            files: restoredFiles,
            importedPaths: Set(importedDataByPath.keys),
            fallbackInfoPlist: infoPlist
        )
        
        // MARK: Create Project
        
        guard let createdProject = createProject(name: rootName) else {
            throw importError(
                lastError ?? "Unable to create imported project."
            )
        }
        
        do {
            
            let projectURL = projectDirectory(for: createdProject.id)
            
            if fm.fileExists(atPath: projectURL.path) {
                try fm.removeItem(at: projectURL)
            }
            
            try fm.createDirectory(
                at: projectURL,
                withIntermediateDirectories: true
            )
            
            // MARK: Restore Ordinary Files
            
            for file in restoredFiles {
                
                guard let data = importedDataByPath[file.relativePath] else {
                    throw importError(
                        "Missing file data: \(file.relativePath)"
                    )
                }
                
                let destinationURL = projectURL
                    .appendingPathComponent(file.relativePath)
                    .standardizedFileURL
                
                let projectRootPath = projectURL.standardizedFileURL.path
                
                guard destinationURL.path.hasPrefix(projectRootPath + "/") else {
                    throw importError(
                        "File path escapes the project directory: \(file.relativePath)"
                    )
                }
                
                try fm.createDirectory(
                    at: destinationURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                
                try data.write(
                    to: destinationURL,
                    options: .atomic
                )
            }
            
            // MARK: Restore Info.plist
            
            try infoPlistData.write(
                to: projectURL.appendingPathComponent("Info.plist"),
                options: .atomic
            )
            
            // MARK: Restore App Icon
            
            if let iconData = importedDataByPath["AppIcon.png"] {
                
                guard !iconData.isEmpty else {
                    throw importError("AppIcon.png is empty.")
                }
                
                try iconData.write(
                    to: projectURL.appendingPathComponent("AppIcon.png"),
                    options: .atomic
                )
            }
            
            // MARK: Restore Files.json
            
            let filesJSON = try JSONEncoder().encode(restoredFiles)
            
            try filesJSON.write(
                to: projectURL.appendingPathComponent("Files.json"),
                options: .atomic
            )
            
            // MARK: Restore Targets.json
            
            let targetsJSON = try JSONEncoder().encode(validatedTargets)
            
            try targetsJSON.write(
                to: projectURL.appendingPathComponent("Targets.json"),
                options: .atomic
            )
            
            // MARK: Update Project Metadata
            
            var updatedProject = createdProject
            
            updatedProject.files = restoredFiles
            updatedProject.infoPlistContent = infoPlist
            
            if let importedBundleIdentifier,
               isValidBundleIdentifier(importedBundleIdentifier) {
                updatedProject.bundleIdentifier = importedBundleIdentifier
            }
            
            if importedDataByPath["AppIcon.png"] != nil {
                updatedProject.appIconRelativePath = "AppIcon.png"
            } else {
                updatedProject.appIconRelativePath = nil
            }
            
            if let index = projects.firstIndex(
                where: { $0.id == createdProject.id }
            ) {
                projects[index] = updatedProject
            }
            
            saveProjects()
            
            lastError = nil
            
            return updatedProject
            
        } catch {
            
            
            deleteProject(projectID: createdProject.id)
            
            throw error
        }
    }
    
    // MARK: - Project CRUD
    
    @discardableResult
    public func createProject(name: String) -> IDEProject? {
        
        let trimmed = name.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        
        guard !trimmed.isEmpty else {
            lastError = "Project name cannot be empty."
            return nil
        }
        
        let project = IDEProject(name: trimmed)
        let directory = projectDirectory(for: project.id)
        
        do {
            
            try fm.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            
            try Data(project.infoPlistContent.utf8).write(
                to: infoPlistURL(for: project.id),
                options: .atomic
            )
            
            var mutableProject = project
            mutableProject.files = []
            
            projects.insert(mutableProject, at: 0)
            saveProjects()
            
            return mutableProject
            
        } catch {
            
            try? fm.removeItem(at: directory)
            
            lastError =
            "Failed to create project: \(error.localizedDescription)"
            
            return nil
        }
    }

    func updateBundleIdentifier(
        for projectID: UUID,
        bundleIdentifier: String
    ) {
        let trimmed = bundleIdentifier.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        
        guard !trimmed.isEmpty,
              let index = projects.firstIndex(
                where: { $0.id == projectID }
              ) else {
            return
        }
        
        projects[index].bundleIdentifier = trimmed
        
        saveProjects()
    }
    public func renameProject(
        projectID: UUID,
        newName: String
    ) {
        
        let trimmed = newName.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        
        guard !trimmed.isEmpty,
              let index = projects.firstIndex(
                where: { $0.id == projectID }
              ) else {
            return
        }
        
        projects[index].name = trimmed
        saveProjects()
    }
    
    public func deleteProject(projectID: UUID) {
        
        guard let index = projects.firstIndex(
            where: { $0.id == projectID }
        ) else {
            return
        }
        
        try? fm.removeItem(
            at: projectDirectory(for: projectID)
        )
        
        try? fm.removeItem(
            at: buildDirectory(for: projectID)
        )
        
        projects.remove(at: index)
        saveProjects()
    }
    
    // MARK: - Project Export
    
    public func exportProject(_ project: IDEProject) throws -> URL {
        
        func exportError(_ message: String) -> NSError {
            NSError(
                domain: "IDECore.ProjectExport",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: message]
            )
        }
        
        func validateRelativePath(_ path: String) throws -> String {
            
            guard !path.isEmpty,
                  !path.hasPrefix("/"),
                  !path.contains("\\"),
                  !path.contains("\0") else {
                throw exportError("Invalid file path: \(path)")
            }
            
            let components = path.split(
                separator: "/",
                omittingEmptySubsequences: false
            )
            
            guard !components.isEmpty,
                  components.allSatisfy({
                      !$0.isEmpty && $0 != "." && $0 != ".."
                  }) else {
                throw exportError("Unsafe file path: \(path)")
            }
            
            return components.joined(separator: "/")
        }
        
        func isValidBundleIdentifier(_ value: String) -> Bool {
            
            let pattern = #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#
            
            return value.range(
                of: pattern,
                options: .regularExpression
            ) != nil
        }
        
        // MARK: Project Directory
        
        let projectURL = projectDirectory(for: project.id)
        
        guard fm.fileExists(atPath: projectURL.path) else {
            throw exportError("Project directory does not exist.")
        }
        
        // MARK: Root Name
        
        let rawRootName = project.name
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        let rootName = rawRootName
            .filter {
                $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-"
            }
        
        guard !rootName.isEmpty else {
            throw exportError("Invalid project name.")
        }
        
        // MARK: Collect Files
        
        var archiveEntries: [(name: String, data: Data)] = []
        var includedPaths = Set<String>()
        
        func addEntry(
            path: String,
            data: Data
        ) throws {
            
            let validatedPath = try validateRelativePath(path)
            
            guard includedPaths.insert(validatedPath).inserted else {
                throw exportError(
                    "Duplicate export path: \(validatedPath)"
                )
            }
            
            archiveEntries.append(
                (
                    name: "\(rootName)/\(validatedPath)",
                    data: data
                )
            )
        }
        
        // MARK: Validate Project Files
        
        var fileIDs = Set<UUID>()
        var filePaths = Set<String>()
        
        for file in project.files {
            
            let path = try validateRelativePath(file.relativePath)
            
            guard fileIDs.insert(file.id).inserted else {
                throw exportError(
                    "Duplicate IDEFile ID: \(file.id.uuidString)"
                )
            }
            
            guard filePaths.insert(path).inserted else {
                throw exportError(
                    "Duplicate project file path: \(path)"
                )
            }
            
            let reservedPaths: Set<String> = [
                "Info.plist",
                "AppIcon.png",
                "Targets.json",
                "Files.json"
            ]
            
            guard !reservedPaths.contains(path) else {
                throw exportError(
                    "Project file uses a reserved path: \(path)"
                )
            }
            
            let fileURL = projectURL
                .appendingPathComponent(path)
                .standardizedFileURL
            
            guard fileURL.path.hasPrefix(
                projectURL.standardizedFileURL.path + "/"
            ) else {
                throw exportError(
                    "File escapes project directory: \(path)"
                )
            }
            
            guard fm.fileExists(atPath: fileURL.path) else {
                throw exportError(
                    "Project file is missing: \(path)"
                )
            }
            
            let values = try fileURL.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            )
            
            guard values.isRegularFile == true,
                  values.isSymbolicLink != true else {
                throw exportError(
                    "Invalid project file: \(path)"
                )
            }
            
            let data = try Data(contentsOf: fileURL)
            
            try addEntry(
                path: path,
                data: data
            )
        }
        
        // MARK: Info.plist
        
        let infoURL = infoPlistURL(for: project.id)
        
        guard fm.fileExists(atPath: infoURL.path) else {
            throw exportError("Info.plist is missing.")
        }
        
        let infoData = try Data(contentsOf: infoURL)
        
        guard let infoPlist = String(
            data: infoData,
            encoding: .utf8
        ) else {
            throw exportError("Info.plist is not valid UTF-8.")
        }
        
        guard let parsedInfo = try? PropertyListSerialization.propertyList(
            from: infoData,
            options: [],
            format: nil
        ) as? [String: Any] else {
            throw exportError("Info.plist is invalid.")
        }
        
        let projectBundleIdentifier =
        parsedInfo["CFBundleIdentifier"] as? String
        ?? project.bundleIdentifier
        
        guard isValidBundleIdentifier(projectBundleIdentifier) else {
            throw exportError(
                "Invalid project Bundle Identifier: \(projectBundleIdentifier)"
            )
        }
        
        try addEntry(
            path: "Info.plist",
            data: infoData
        )
        
        // MARK: App Icon
        
        let iconURL = appIconURL(for: project.id)
        
        if fm.fileExists(atPath: iconURL.path) {
            
            let iconData = try Data(contentsOf: iconURL)
            
            guard !iconData.isEmpty else {
                throw exportError("AppIcon.png is empty.")
            }
            
            try addEntry(
                path: "AppIcon.png",
                data: iconData
            )
        }
        
        // MARK: Files.json
        
        let filesJSON = try JSONEncoder().encode(project.files)
        
        try addEntry(
            path: "Files.json",
            data: filesJSON
        )
        
        // MARK: Targets.json
        
        let targetsURL = projectURL
            .appendingPathComponent("Targets.json")
        
        var targets: [IDEBuildTarget]
        
        if fm.fileExists(atPath: targetsURL.path) {
            
            let targetsData = try Data(contentsOf: targetsURL)
            
            do {
                targets = try JSONDecoder().decode(
                    [IDEBuildTarget].self,
                    from: targetsData
                )
            } catch {
                throw exportError(
                    "Targets.json cannot be decoded: \(error.localizedDescription)"
                )
            }
            
        } else {
            
            
            let swiftFileIDs = project.files
                .filter {
                    $0.relativePath.lowercased().hasSuffix(".swift")
                }
                .map(\.id)
            
            targets = [
                IDEBuildTarget(
                    name: "App",
                    kind: .application,
                    bundleIdentifier: projectBundleIdentifier,
                    sourceFileIDs: swiftFileIDs,
                    infoPlistContent: infoPlist,
                    resources: [],
                    entrySymbol: "_main"
                )
            ]
        }
        
        // MARK: Validate Targets
        
        guard !targets.isEmpty else {
            throw exportError("Targets.json is empty.")
        }
        
        let applicationTargets = targets.filter {
            $0.kind == .application
        }
        
        guard applicationTargets.count == 1 else {
            throw exportError(
                "Exactly one Main App Target is required."
            )
        }
        
        var targetIDs = Set<UUID>()
        var bundleIDs = Set<String>()
        
        for target in targets {
            
            guard targetIDs.insert(target.id).inserted else {
                throw exportError(
                    "Duplicate Target ID: \(target.id.uuidString)"
                )
            }
            
            guard isValidBundleIdentifier(target.bundleIdentifier) else {
                throw exportError(
                    "Invalid Bundle Identifier: \(target.bundleIdentifier)"
                )
            }
            
            guard bundleIDs.insert(target.bundleIdentifier).inserted else {
                throw exportError(
                    "Duplicate Bundle Identifier: \(target.bundleIdentifier)"
                )
            }
            
            guard !target.sourceFileIDs.isEmpty else {
                throw exportError(
                    "\(target.name) has no source files."
                )
            }
            
            guard Set(target.sourceFileIDs).count == target.sourceFileIDs.count else {
                throw exportError(
                    "\(target.name) contains duplicate source IDs."
                )
            }
            
            for fileID in target.sourceFileIDs {
                
                guard let file = project.files.first(
                    where: { $0.id == fileID }
                ) else {
                    throw exportError(
                        "\(target.name) references a missing source file ID: \(fileID)"
                    )
                }
                
                guard file.relativePath.lowercased().hasSuffix(".swift") else {
                    throw exportError(
                        "\(target.name) references a non-Swift file: \(file.relativePath)"
                    )
                }
            }
            
            guard let plistData = target.infoPlistContent.data(using: .utf8),
                  let plist = try? PropertyListSerialization.propertyList(
                    from: plistData,
                    options: [],
                    format: nil
                  ) as? [String: Any] else {
                throw exportError(
                    "\(target.name) has an invalid Info.plist."
                )
            }
            
            if target.kind == .extensions {
                
                guard let extensionDictionary =
                        plist["NSExtension"] as? [String: Any],
                      let extensionPoint =
                        extensionDictionary["NSExtensionPointIdentifier"] as? String,
                      !extensionPoint.isEmpty else {
                    throw exportError(
                        "\(target.name) is missing NSExtensionPointIdentifier."
                    )
                }
            }
            
            for resource in target.resources {
                
                let sourcePath = try validateRelativePath(
                    resource.sourceRelativePath
                )
                
                _ = try validateRelativePath(
                    resource.destinationRelativePath
                )
                
                let sourceURL = projectURL
                    .appendingPathComponent(sourcePath)
                    .standardizedFileURL
                
                guard sourceURL.path.hasPrefix(
                    projectURL.standardizedFileURL.path + "/"
                ),
                      fm.fileExists(atPath: sourceURL.path) else {
                    throw exportError(
                        "\(target.name) resource is missing: \(sourcePath)"
                    )
                }
                
                let values = try sourceURL.resourceValues(
                    forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
                )
                
                guard values.isSymbolicLink != true,
                      values.isRegularFile == true else {
                    throw exportError(
                        "Target resource must be a regular file: \(sourcePath)"
                    )
                }
                
                
                if !includedPaths.contains(sourcePath) {
                    
                    let data = try Data(contentsOf: sourceURL)
                    
                    try addEntry(
                        path: sourcePath,
                        data: data
                    )
                }
            }
        }
        
        // MARK: Normalize Single-Target Mode
        
        if !targets.contains(where: { $0.kind == .extensions }) {
            
            guard let appIndex = targets.firstIndex(
                where: { $0.kind == .application }
            ) else {
                throw exportError("Missing Main App Target.")
            }
            
            
            targets[appIndex].sourceFileIDs = project.files
                .filter {
                    $0.relativePath.lowercased().hasSuffix(".swift")
                }
                .map(\.id)
        }
        
        // MARK: Write Permanent Targets.json
        
        let normalizedTargetsData = try JSONEncoder().encode(targets)
        
       
        try normalizedTargetsData.write(
            to: targetsURL,
            options: .atomic
        )
        
        try addEntry(
            path: "Targets.json",
            data: normalizedTargetsData
        )
        
        // MARK: Create ZIP
        
        let zipData = try ProjectZIPArchive.create(
            entries: archiveEntries
        )
        
        guard !zipData.isEmpty else {
            throw exportError("Failed to create project ZIP.")
        }
        
        // MARK: Export Destination
        
        let exportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        
        try fm.createDirectory(
            at: exportDirectory,
            withIntermediateDirectories: true
        )
        
        let outputURL = exportDirectory
            .appendingPathComponent("\(rootName).zip")
        
        try zipData.write(
            to: outputURL,
            options: .atomic
        )
        
        guard fm.fileExists(atPath: outputURL.path),
              (try outputURL.resourceValues(
                forKeys: [.fileSizeKey]
              ).fileSize ?? 0) > 0 else {
            throw exportError("Exported ZIP file is invalid.")
        }
        
        lastError = nil
        
        return outputURL
    }
    
    // MARK: - App Icon & Info.plist
    
    public func setAppIcon(
        for projectID: UUID,
        imageData: Data
    ) {
        
        guard let index = projects.firstIndex(
            where: { $0.id == projectID }
        ),
              let image = UIImage(data: imageData),
              let pngData = image.pngData() else {
            
            lastError = "Invalid image data for App Icon."
            return
        }
        
        do {
            
            try pngData.write(
                to: appIconURL(for: projectID),
                options: .atomic
            )
            
            projects[index].appIconRelativePath = "AppIcon.png"
            saveProjects()
            
        } catch {
            
            lastError =
            "Failed to save App Icon: \(error.localizedDescription)"
        }
    }
    
    public func loadAppIconImage(
        for projectID: UUID
    ) -> UIImage? {
        
        let url = appIconURL(for: projectID)
        
        guard fm.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        
        return UIImage(data: data)
    }
    
    public func updateInfoPlist(
        for projectID: UUID,
        content: String
    ) {
        
        guard let index = projects.firstIndex(
            where: { $0.id == projectID }
        ) else {
            return
        }
        
        projects[index].infoPlistContent = content
        
        if let data = content.data(using: .utf8) {
            try? data.write(
                to: infoPlistURL(for: projectID),
                options: .atomic
            )
        }
        
        saveProjects()
    }
    
    // MARK: - File CRUD
    
    @discardableResult
    public func createFile(
        in projectID: UUID,
        fileName: String,
        initialContent: String = ""
    ) -> IDEFile? {
        
        guard let index = projects.firstIndex(where: {
            $0.id == projectID
        }) else {
            return nil
        }
        
        var cleanName = fileName.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        
        guard
            !cleanName.isEmpty,
            !cleanName.contains("/"),
            !cleanName.contains("\\"),
            !cleanName.contains("\0"),
            cleanName != ".",
            cleanName != ".."
        else {
            return nil
        }
        
        if !cleanName.contains(".") {
            cleanName += ".swift"
        }
        
        let reservedNames: Set<String> = [
            "Targets.json",
            "Files.json",
            "Info.plist",
            "AppIcon.png"
        ]
        
        guard !reservedNames.contains(where: {
            $0.caseInsensitiveCompare(cleanName) == .orderedSame
        }) else {
            lastError = "This file name is reserved."
            return nil
        }
        
        guard !projects[index].files.contains(where: {
            $0.relativePath.caseInsensitiveCompare(cleanName) == .orderedSame
        }) else {
            lastError = "File '\(cleanName)' already exists."
            return nil
        }
        
        let projectURL = projectDirectory(for: projectID)
        let targetURL = projectURL.appendingPathComponent(cleanName)
        
        guard targetURL.deletingLastPathComponent().standardizedFileURL
                == projectURL.standardizedFileURL else {
            lastError = "Invalid file path."
            return nil
        }
        
        guard !fm.fileExists(atPath: targetURL.path) else {
            lastError = "File '\(cleanName)' already exists."
            return nil
        }
        
        do {
            try Data(initialContent.utf8).write(
                to: targetURL,
                options: .atomic
            )
            
            let newFile = IDEFile(
                name: cleanName,
                relativePath: cleanName
            )
            
            projects[index].files.append(newFile)
            saveProjects()
            
            return newFile
            
        } catch {
            lastError = "Failed to create file: \(error.localizedDescription)"
            return nil
        }
    }

    
    public func renameFile(
        in projectID: UUID,
        fileID: UUID,
        newName: String
    ) {
        
        guard let projectIndex = projects.firstIndex(
            where: { $0.id == projectID }
        ),
              let fileIndex = projects[projectIndex].files.firstIndex(
                where: { $0.id == fileID }
              ) else {
            return
        }
        
        var targetName = newName.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        
        guard !targetName.isEmpty,
              !targetName.contains("/"),
              !targetName.contains("\\"),
              targetName != ".",
              targetName != ".." else {
            return
        }
        
        let oldFile = projects[projectIndex].files[fileIndex]
        
        if oldFile.name.hasSuffix(".swift")
            && !targetName.contains(".") {
            targetName += ".swift"
        }
        
        let oldURL = fileURL(
            for: projectID,
            file: oldFile
        )
        
        let newURL = projectDirectory(for: projectID)
            .appendingPathComponent(targetName)
        
        guard !fm.fileExists(atPath: newURL.path) else {
            lastError = "A file with this name already exists."
            return
        }
        
        do {
            
            if fm.fileExists(atPath: oldURL.path) {
                try fm.moveItem(at: oldURL, to: newURL)
            }
            
            projects[projectIndex].files[fileIndex].name = targetName
            projects[projectIndex].files[fileIndex].relativePath = targetName
            projects[projectIndex].files[fileIndex].updatedAt = Date()
            
            saveProjects()
            
        } catch {
            
            lastError =
            "Failed to rename file: \(error.localizedDescription)"
        }
    }
    
    public func deleteFile(
        in projectID: UUID,
        fileID: UUID
    ) {
        
        guard let projectIndex = projects.firstIndex(
            where: { $0.id == projectID }
        ),
              let fileIndex = projects[projectIndex].files.firstIndex(
                where: { $0.id == fileID }
              ) else {
            return
        }
        
        let file = projects[projectIndex].files[fileIndex]
        
        try? fm.removeItem(
            at: fileURL(for: projectID, file: file)
        )
        
        projects[projectIndex].files.remove(at: fileIndex)
        saveProjects()
    }
    
    public func readFileContent(
        projectID: UUID,
        file: IDEFile
    ) -> String {
        
        let url = fileURL(
            for: projectID,
            file: file
        )
        
        return (try? String(
            contentsOf: url,
            encoding: .utf8
        )) ?? ""
    }
    
    public func writeFileContent(
        projectID: UUID,
        fileID: UUID,
        content: String
    ) {
        
        guard let projectIndex = projects.firstIndex(
            where: { $0.id == projectID }
        ),
              let fileIndex = projects[projectIndex].files.firstIndex(
                where: { $0.id == fileID }
              ) else {
            return
        }
        
        let url = fileURL(
            for: projectID,
            file: projects[projectIndex].files[fileIndex]
        )
        
        do {
            
            try Data(content.utf8).write(
                to: url,
                options: .atomic
            )
            
            projects[projectIndex].files[fileIndex].updatedAt = Date()
            saveProjects()
            
        } catch {
            
            lastError =
            "Failed to save file: \(error.localizedDescription)"
        }
    }
    
    // MARK: - Toolchain ZIP Import
    
    private func toolchainError(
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
    
    private func isDirectory(
        _ url: URL
    ) -> Bool {
        
        guard let values = try? url.resourceValues(
            forKeys: [.isDirectoryKey]
        ) else {
            return false
        }
        
        return values.isDirectory == true
    }
    
    private func isSymbolicLink(
        _ url: URL
    ) -> Bool {
        
        guard let values = try? url.resourceValues(
            forKeys: [.isSymbolicLinkKey]
        ) else {
            return false
        }
        
        return values.isSymbolicLink == true
    }
    
    private 
    func validateToolchainDirectory(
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
    
    
    private func orderedToolchainDylibs(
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

    @discardableResult
    public func importToolchainDirectory(
        from sourceURL: URL
    ) async -> Bool {
        
        let previousManifest = manifest
        
        let workspaceRoot = workspaceRoot
        let toolchainRoot = toolchainRoot
        
        let stagedURL = workspaceRoot.appendingPathComponent(
            ".toolchain-staged-\(UUID().uuidString)",
            isDirectory: true
        )
        
        let backupURL = workspaceRoot.appendingPathComponent(
            ".toolchain-backup-\(UUID().uuidString)",
            isDirectory: true
        )
        
        let outcome: IDEImportToolchainOutcome
        
        do {
            
            outcome = try await IDEImportWorker.run {
                
                let fm = FileManager.default
                
                let accessing = sourceURL.startAccessingSecurityScopedResource()
                
                defer {
                    if accessing {
                        sourceURL.stopAccessingSecurityScopedResource()
                    }
                }
                
                var oldMoved = false
                var newInstalled = false
                
                do {
                    
                    // MARK: - Validate Source
                    
                    guard IDEImportWorker.isDirectory(sourceURL) else {
                        throw IDEImportWorker.toolchainError(
                            "The selected location is not a directory.",
                            code: 240
                        )
                    }
                    
                    let standardizedSourceURL =
                    sourceURL.standardizedFileURL
                    
                    let sourceRootPath =
                    standardizedSourceURL.path
                    
                    // MARK: - Recursively Find dylibs
                    
                    func scanToolchainDirectory(
                        _ directory: URL
                    ) throws -> [URL] {
                        
                        guard IDEImportWorker.isDirectory(directory) else {
                            throw IDEImportWorker.toolchainError(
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
                            throw IDEImportWorker.toolchainError(
                                "Unable to recursively scan the selected directory.",
                                code: 201
                            )
                        }
                        
                        let requiredFiles: Set<String> = [
                            "libToolchainKit.dylib",
                            "libclang_rt.ios_dynamic.dylib"
                        ]
                        
                        var dylibs: [URL] = []
                        var foundRequiredFiles = Set<String>()
                        
                        while let item = enumerator.nextObject() as? URL {
                            
                            if IDEImportWorker.isSymbolicLink(item) {
                                enumerator.skipDescendants()
                                continue
                            }
                            
                            if IDEImportWorker.isDirectory(item) {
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
                                throw IDEImportWorker.toolchainError(
                                    "Required Toolchain library was not found: \(name)",
                                    code: 202
                                )
                            }
                        }
                        
                        guard !dylibs.isEmpty else {
                            throw IDEImportWorker.toolchainError(
                                "No Toolchain dylibs were found in the selected directory or its subdirectories.",
                                code: 203
                            )
                        }
                        
                        return dylibs.sorted {
                            $0.standardizedFileURL.path <
                                $1.standardizedFileURL.path
                        }
                    }
                    
                    let sourceDylibs = try scanToolchainDirectory(
                        standardizedSourceURL
                    )
                    
                    // MARK: - Create Staging Directory
                    
                    try fm.createDirectory(
                        at: stagedURL,
                        withIntermediateDirectories: true
                    )
                    
                    var copiedPaths = Set<String>()
                    
                    for sourceFile in sourceDylibs {
                        
                        let standardizedFile =
                        sourceFile.standardizedFileURL
                        
                        let sourcePath =
                        standardizedFile.path
                        
                        guard sourcePath.hasPrefix(sourceRootPath + "/") else {
                            throw IDEImportWorker.toolchainError(
                                "A dylib is outside the selected directory.",
                                code: 242
                            )
                        }
                        
                        let relativePath = String(
                            sourcePath.dropFirst(sourceRootPath.count + 1)
                        )
                        
                        let components = relativePath.split(
                            separator: "/"
                        )
                        
                        guard !components.isEmpty,
                              !components.contains(".."),
                              !components.contains("."),
                              !relativePath.hasPrefix("/") else {
                            
                            throw IDEImportWorker.toolchainError(
                                "Invalid Toolchain file path: \(relativePath)",
                                code: 243
                            )
                        }
                        
                        guard copiedPaths.insert(relativePath).inserted else {
                            throw IDEImportWorker.toolchainError(
                                "Duplicate Toolchain file path: \(relativePath)",
                                code: 244
                            )
                        }
                        
                        let destinationURL = stagedURL
                            .appendingPathComponent(relativePath)
                        
                        try fm.createDirectory(
                            at: destinationURL.deletingLastPathComponent(),
                            withIntermediateDirectories: true
                        )
                        
                        try fm.copyItem(
                            at: standardizedFile,
                            to: destinationURL
                        )
                    }
                    
                    // MARK: - Validate Staged Files
                    
                    let stagedDylibs = try scanToolchainDirectory(
                        stagedURL
                    )
                    
                    guard stagedDylibs.count == sourceDylibs.count else {
                        throw IDEImportWorker.toolchainError(
                            "The staged Toolchain does not contain all discovered dylibs.",
                            code: 245
                        )
                    }
                    
                    guard let toolkitURL = stagedDylibs.first(
                        where: {
                            $0.lastPathComponent == "libToolchainKit.dylib"
                        }
                    ) else {
                        throw IDEImportWorker.toolchainError(
                            "libToolchainKit.dylib is missing.",
                            code: 246
                        )
                    }
                    
                    guard stagedDylibs.contains(
                        where: {
                            $0.lastPathComponent == "libclang_rt.ios_dynamic.dylib"
                        }
                    ) else {
                        throw IDEImportWorker.toolchainError(
                            "libclang_rt.ios_dynamic.dylib is missing.",
                            code: 247
                        )
                    }
                    
                    let stagedRootPath =
                    stagedURL.standardizedFileURL.path
                    
                    let toolkitPath =
                    toolkitURL.standardizedFileURL.path
                    
                    guard toolkitPath.hasPrefix(stagedRootPath + "/") else {
                        throw IDEImportWorker.toolchainError(
                            "Invalid Toolchain library path.",
                            code: 248
                        )
                    }
                    
                    let toolkitRelativePath = String(
                        toolkitPath.dropFirst(stagedRootPath.count + 1)
                    )
                    
                    // MARK: - Prepare Manifest Path
                    
                    let installedToolkitURL =
                    toolchainRoot.appendingPathComponent(
                        toolkitRelativePath
                    )
                    
                    let relativePath =
                    try IDEImportWorker.workspaceRelativePath(
                        for: installedToolkitURL,
                        workspaceRoot: workspaceRoot
                    )
                    
                    // MARK: - Backup Existing Toolchain
                    
                    if fm.fileExists(atPath: toolchainRoot.path) {
                        
                        try fm.moveItem(
                            at: toolchainRoot,
                            to: backupURL
                        )
                        
                        oldMoved = true
                    }
                    
                    // MARK: - Install New Toolchain
                    
                    try fm.moveItem(
                        at: stagedURL,
                        to: toolchainRoot
                    )
                    
                    newInstalled = true
                    
                    // MARK: - Import Completed
                    
                    if oldMoved {
                        try? fm.removeItem(at: backupURL)
                        oldMoved = false
                    }
                    
                    return IDEImportToolchainOutcome.success(
                        relativePath: relativePath
                    )
                    
                } catch {
                    
                    // MARK: - Rollback
                    
                    let originalError = error.localizedDescription
                    
                    if newInstalled {
                        try? fm.removeItem(at: toolchainRoot)
                    }
                    
                    if oldMoved,
                       fm.fileExists(atPath: backupURL.path) {
                        
                        do {
                            
                            try fm.moveItem(
                                at: backupURL,
                                to: toolchainRoot
                            )
                            
                            oldMoved = false
                            
                        } catch {
                            
                            try? fm.removeItem(at: stagedURL)
                            
                            return IDEImportToolchainOutcome.rollbackFailure(
                                message: "Toolchain import failed and the previous Toolchain could not be restored: \(error.localizedDescription)"
                            )
                        }
                    }
                    
                    try? fm.removeItem(at: stagedURL)
                    
                    return IDEImportToolchainOutcome.failure(
                        message: originalError
                    )
                }
            }
            
        } catch {
            
            manifest = previousManifest
            saveManifest()
            
            toolchainStatus = "Import Failed"
            lastError =
            "Failed to import Toolchain: \(error.localizedDescription)"
            
            return false
        }
        
        // MARK: - Update MainActor State
        
        switch outcome {
            
        case .success(let relativePath):
            
            manifest.dylibPath = relativePath
            saveManifest()
            
            toolchainStatus = "Toolchain Imported"
            lastError = nil
            
            return true
            
        case .failure(let message):
            
            manifest = previousManifest
            saveManifest()
            
            toolchainStatus = "Import Failed"
            lastError = "Failed to import Toolchain: \(message)"
            
            return false
            
        case .rollbackFailure(let message):
            
            manifest = previousManifest
            saveManifest()
            
            toolchainStatus = "Rollback Failed"
            lastError = message
            
            return false
        }
    }

    // MARK: - Legacy Single Dylib Import
    
    public func importToolchainDylib(
        from sourceURL: URL
    ) async {
        
        let destinationURL = toolchainRoot
            .appendingPathComponent("swifttoolchain.dylib")
        
        let temporaryURL = toolchainRoot
            .appendingPathComponent(".swifttoolchain-\(UUID().uuidString).dylib")
        
        let workspaceRoot = workspaceRoot
        
        bridge.unload()
        
        do {
            try await IDEImportWorker.run {
                let fm = FileManager.default
                
                let accessing = sourceURL.startAccessingSecurityScopedResource()
                defer {
                    if accessing {
                        sourceURL.stopAccessingSecurityScopedResource()
                    }
                }
                
                do {
                    try fm.copyItem(
                        at: sourceURL,
                        to: temporaryURL
                    )
                    
                    if fm.fileExists(atPath: destinationURL.path) {
                        try fm.removeItem(at: destinationURL)
                    }
                    
                    try fm.moveItem(
                        at: temporaryURL,
                        to: destinationURL
                    )
                } catch {
                    try? fm.removeItem(at: temporaryURL)
                    throw error
                }
            }
            
            manifest.dylibPath = try IDEImportWorker.workspaceRelativePath(
                for: destinationURL,
                workspaceRoot: workspaceRoot
            )
            
            saveManifest()
            
            _ = loadToolchain(at: destinationURL)
            
        } catch {
            lastError =
            "Failed to import swifttoolchain.dylib: \(error.localizedDescription)"
        }
    }
    
    // MARK: - SDK Import
    
    public func importSDKDirectory(
        from sourceURL: URL,
        versionLabel: String = "iOS.sdk"
    ) async {
        
        let previousManifest = manifest
        let workspaceRoot = workspaceRoot
        let sdkRoot = sdkRoot
        
        let targetSDKDir = sdkRoot.appendingPathComponent(
            "iPhoneOS.sdk",
            isDirectory: true
        )
        
        let temporarySDKDir = sdkRoot.appendingPathComponent(
            ".iPhoneOS-sdk-\(UUID().uuidString)",
            isDirectory: true
        )
        
        let backupSDKDir = sdkRoot.appendingPathComponent(
            ".iPhoneOS-sdk-backup-\(UUID().uuidString)",
            isDirectory: true
        )
        
        let outcome: IDESDKImportOutcome
        
        do {
            outcome = try await IDEImportWorker.run {
            let fm = FileManager.default
            
            let accessing = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if accessing {
                    sourceURL.stopAccessingSecurityScopedResource()
                }
            }
            
            var oldMoved = false
            var newInstalled = false
            
            do {
                
                // MARK: - Validate Source
                
                guard IDEImportWorker.isDirectory(sourceURL) else {
                    throw IDEImportWorker.toolchainError(
                        "The selected SDK location is not a directory.",
                        code: 220
                    )
                }
                
                let standardizedSource = sourceURL.standardizedFileURL
                let standardizedTarget = targetSDKDir.standardizedFileURL
                
                guard standardizedSource != standardizedTarget else {
                    throw IDEImportWorker.toolchainError(
                        "The selected SDK is already installed at the destination.",
                        code: 222
                    )
                }
                
                // MARK: - Stage SDK
                
                try fm.copyItem(
                    at: standardizedSource,
                    to: temporarySDKDir
                )
                
                let systemDirectory = temporarySDKDir.appendingPathComponent(
                    "System",
                    isDirectory: true
                )
                
                let usrDirectory = temporarySDKDir.appendingPathComponent(
                    "usr",
                    isDirectory: true
                )
                
                guard IDEImportWorker.isDirectory(systemDirectory),
                      IDEImportWorker.isDirectory(usrDirectory) else {
                    throw IDEImportWorker.toolchainError(
                        "The selected folder does not appear to be a complete iOS SDK.",
                        code: 221
                    )
                }
                
                // MARK: - Normalize TAPI Target Lists
                
                let pattern = try NSRegularExpression(
                    pattern: #"\[([^\[\]]*-ios[^\[\]]*)\]"#,
                    options: []
                )
                
                func normalizeTBD(_ content: String) -> String {
                    
                    let source = content as NSString
                    
                    let matches = pattern.matches(
                        in: content,
                        range: NSRange(
                            location: 0,
                            length: source.length
                        )
                    )
                    
                    var result = content
                    
                    for match in matches.reversed() {
                        
                        guard match.numberOfRanges > 1 else {
                            continue
                        }
                        
                        let targetRange = match.range(at: 1)
                        let targetText = source.substring(
                            with: targetRange
                        )
                        
                        var targets = targetText
                            .split(separator: ",")
                            .map {
                                $0.trimmingCharacters(
                                    in: .whitespacesAndNewlines
                                )
                            }
                            .filter {
                                !$0.isEmpty
                            }
                        
                        targets.removeAll {
                            $0.hasPrefix("arm64e.x1-")
                        }
                        
                        if targets.contains("arm64e-ios"),
                           !targets.contains("arm64-ios") {
                            targets.insert("arm64-ios", at: 0)
                        }
                        
                        let replacement = "[ " +
                        targets.joined(separator: ", ") +
                        " ]"
                        
                        let fullRange = match.range(at: 0)
                        
                        if let range = Range(fullRange, in: result) {
                            result.replaceSubrange(
                                range,
                                with: replacement
                            )
                        }
                    }
                    
                    return result
                }
                
                // MARK: - Scan and Normalize TBD Files
                
                guard let enumerator = fm.enumerator(
                    at: temporarySDKDir,
                    includingPropertiesForKeys: [
                        .isRegularFileKey,
                        .isSymbolicLinkKey
                    ],
                    options: []
                ) else {
                    throw IDEImportWorker.toolchainError(
                        "Unable to scan the imported SDK.",
                        code: 223
                    )
                }
                
                while let fileURL = enumerator.nextObject() as? URL {
                    
                    guard fileURL.pathExtension.lowercased() == "tbd" else {
                        continue
                    }
                    
                    let values = try fileURL.resourceValues(
                        forKeys: [
                            .isRegularFileKey,
                            .isSymbolicLinkKey
                        ]
                    )
                    
                    guard values.isSymbolicLink != true,
                          values.isRegularFile == true else {
                        continue
                    }
                    
                    let originalData = try Data(contentsOf: fileURL)
                    
                    guard let originalText = String(
                        data: originalData,
                        encoding: .utf8
                    ) else {
                        throw IDEImportWorker.toolchainError(
                            "Unable to read SDK stub file: \(fileURL.lastPathComponent)",
                            code: 224
                        )
                    }
                    
                    let normalizedText = normalizeTBD(originalText)
                    
                    if normalizedText != originalText {
                        
                        guard let normalizedData = normalizedText.data(
                            using: .utf8
                        ) else {
                            throw IDEImportWorker.toolchainError(
                                "Unable to encode SDK stub file: \(fileURL.lastPathComponent)",
                                code: 225
                            )
                        }
                        
                        try normalizedData.write(
                            to: fileURL,
                            options: .atomic
                        )
                    }
                }
                
                // MARK: - Validate Staged SDK
                
                guard IDEImportWorker.isDirectory(
                    temporarySDKDir.appendingPathComponent(
                        "System",
                        isDirectory: true
                    )
                ), IDEImportWorker.isDirectory(
                    temporarySDKDir.appendingPathComponent(
                        "usr",
                        isDirectory: true
                    )
                ) else {
                    throw IDEImportWorker.toolchainError(
                        "The staged iOS SDK is incomplete.",
                        code: 226
                    )
                }
                
                // MARK: - Backup Existing SDK
                
                if fm.fileExists(atPath: targetSDKDir.path) {
                    
                    try fm.moveItem(
                        at: targetSDKDir,
                        to: backupSDKDir
                    )
                    
                    oldMoved = true
                }
                
                // MARK: - Install SDK
                
                try fm.moveItem(
                    at: temporarySDKDir,
                    to: targetSDKDir
                )
                
                newInstalled = true
                
                // MARK: - Remove Backup
                
                if oldMoved {
                    try? fm.removeItem(at: backupSDKDir)
                    oldMoved = false
                }
                
                let relativePath = try IDEImportWorker.workspaceRelativePath(
                    for: targetSDKDir,
                    workspaceRoot: workspaceRoot
                )
                
                return IDESDKImportOutcome.success(
                    relativePath: relativePath
                )
                
            } catch {
                
                let originalError = error.localizedDescription
                
                // MARK: - Rollback
                
                if newInstalled {
                    try? fm.removeItem(at: targetSDKDir)
                }
                
                if oldMoved,
                   fm.fileExists(atPath: backupSDKDir.path) {
                    
                    do {
                        try fm.moveItem(
                            at: backupSDKDir,
                            to: targetSDKDir
                        )
                        
                        oldMoved = false
                        
                    } catch {
                        
                        try? fm.removeItem(at: temporarySDKDir)
                        
                        return .rollbackFailure(
                        message: """
                        SDK import failed and the previous SDK could not be restored: \
                        \(error.localizedDescription)
                        """
                        )
                    }
                }
                
                try? fm.removeItem(at: temporarySDKDir)
                
                return .failure(message: originalError)
            }
            }
        } catch {
            manifest = previousManifest
            saveManifest()
            
            lastError = "Failed to import SDK: \(error.localizedDescription)"
            return
        }
        
        // MARK: - Update MainActor State
        
        switch outcome {
            
        case .success(let relativePath):
            manifest.sdkPath = relativePath
            manifest.sdkVersion = versionLabel
            saveManifest()
            lastError = nil
            
        case .failure(let message):
            manifest = previousManifest
            saveManifest()
            
            lastError = "Failed to import SDK: \(message)"
            
        case .rollbackFailure(let message):
            manifest = previousManifest
            saveManifest()
            
            lastError = message
        }
    }
    
    
    // MARK: - ResourceDir Selection
    public func importResourceDirectory(from sourceURL: URL) async {
        
        let previousManifest = manifest
        let workspaceRoot = workspaceRoot
        
        let targetResourceDir = workspaceRoot.appendingPathComponent(
            "ResourceDir",
            isDirectory: true
        )
        
        let stagingURL = workspaceRoot.appendingPathComponent(
            ".resource-staged-\(UUID().uuidString)",
            isDirectory: true
        )
        
        let backupURL = workspaceRoot.appendingPathComponent(
            ".resource-backup-\(UUID().uuidString)",
            isDirectory: true
        )
        
        let outcome: IDEResourceImportOutcome
        
        do {
            outcome = try await IDEImportWorker.run {
            let fm = FileManager.default
            
            let accessing = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if accessing {
                    sourceURL.stopAccessingSecurityScopedResource()
                }
            }
            
            var oldMoved = false
            var newInstalled = false
            
            do {
                
                // MARK: - Validate Source
                
                guard IDEImportWorker.isDirectory(sourceURL) else {
                    throw IDEImportWorker.toolchainError(
                        "The selected ResourceDir location is not a directory.",
                        code: 230
                    )
                }
                
                let clangIncludeURL = sourceURL
                    .appendingPathComponent("clang", isDirectory: true)
                    .appendingPathComponent("include", isDirectory: true)
                
                let runtimeURL = sourceURL
                    .appendingPathComponent("libclang_rt.ios.a")
                
                guard IDEImportWorker.isDirectory(clangIncludeURL) else {
                    throw IDEImportWorker.toolchainError(
                        "ResourceDir is missing clang/include.",
                        code: 231
                    )
                }
                
                let runtimeValues = try runtimeURL.resourceValues(
                    forKeys: [
                        .isRegularFileKey,
                        .isSymbolicLinkKey
                    ]
                )
                
                guard runtimeValues.isSymbolicLink != true,
                      runtimeValues.isRegularFile == true else {
                    throw IDEImportWorker.toolchainError(
                        "ResourceDir is missing a valid libclang_rt.ios.a.",
                        code: 232
                    )
                }
                
                // MARK: - Stage ResourceDir
                
                let copiedHeaderCount = try IDEImportWorker.collectResourceHeaders(
                    from: sourceURL,
                    to: stagingURL
                )
                
                guard copiedHeaderCount > 0 else {
                    throw IDEImportWorker.toolchainError(
                        "No Clang resource headers were found.",
                        code: 233
                    )
                }
                
                // MARK: - Validate Staged ResourceDir
                
                let stagedIncludeURL = stagingURL
                    .appendingPathComponent("clang", isDirectory: true)
                    .appendingPathComponent("include", isDirectory: true)
                
                let stagedRuntimeURL = stagingURL
                    .appendingPathComponent("libclang_rt.ios.a")
                
                let stagedRuntimeValues = try stagedRuntimeURL.resourceValues(
                    forKeys: [
                        .isRegularFileKey,
                        .isSymbolicLinkKey
                    ]
                )
                
                guard IDEImportWorker.isDirectory(stagedIncludeURL),
                      stagedRuntimeValues.isSymbolicLink != true,
                      stagedRuntimeValues.isRegularFile == true else {
                    throw IDEImportWorker.toolchainError(
                        "The staged ResourceDir is incomplete.",
                        code: 234
                    )
                }
                
                // MARK: - Backup Existing ResourceDir
                
                if fm.fileExists(atPath: targetResourceDir.path) {
                    try fm.moveItem(
                        at: targetResourceDir,
                        to: backupURL
                    )
                    oldMoved = true
                }
                
                // MARK: - Install ResourceDir
                
                try fm.moveItem(
                    at: stagingURL,
                    to: targetResourceDir
                )
                newInstalled = true
                
                // MARK: - Remove Backup
                
                if oldMoved {
                    try? fm.removeItem(at: backupURL)
                    oldMoved = false
                }
                
                let relativePath = try IDEImportWorker.workspaceRelativePath(
                    for: targetResourceDir,
                    workspaceRoot: workspaceRoot
                )
                
                return IDEResourceImportOutcome.success(
                    relativePath: relativePath
                )
                
            } catch {
                
                // MARK: - Rollback
                
                let originalError = error.localizedDescription
                
                if newInstalled {
                    try? fm.removeItem(at: targetResourceDir)
                }
                
                if oldMoved,
                   fm.fileExists(atPath: backupURL.path) {
                    
                    do {
                        try fm.moveItem(
                            at: backupURL,
                            to: targetResourceDir
                        )
                        oldMoved = false
                        
                    } catch {
                        try? fm.removeItem(at: stagingURL)
                        
                        return .rollbackFailure(
                        message:  """
                        ResourceDir import failed and the previous ResourceDir could not be restored: \
                        \(error.localizedDescription)
                        """
                        )
                    }
                }
                
                try? fm.removeItem(at: stagingURL)
                
                return .failure(message: originalError)
            }
            }
        } catch {
            manifest = previousManifest
            saveManifest()
            
            lastError = "Failed to import ResourceDir: \(error.localizedDescription)"
            return
        }
        
        // MARK: - Update MainActor State
        
        switch outcome {
            
        case .success(let relativePath):
            manifest.resourceDirPath = relativePath
            manifest.resourceDirBookmark = nil
            saveManifest()
            lastError = nil
            
        case .failure(let message):
            manifest = previousManifest
            saveManifest()
            
            lastError = "Failed to import ResourceDir: \(message)"
            
        case .rollbackFailure(let message):
            manifest = previousManifest
            saveManifest()
            
            lastError = message
        }
    }
    
    
    public func clearResourceDirectory() {
        
        manifest.resourceDirBookmark = nil
        manifest.resourceDirPath = nil
        
        saveManifest()
    }
    
    // Resolves the stored bookmark.
    // The caller should use withResourceDirectoryAccess for actual file access.
    
    public func resolveResourceDirectory(
        options: BuildOptions
    ) throws -> (url: URL?, accessing: Bool) {
        
        let configuredPath = options.resourceDirPath?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        let manifestPath = manifest.resourceDirPath?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        
        let resourceURL: URL
        
        // 1. Explicit BuildOptions path has highest priority.
        if let configuredPath,
           !configuredPath.isEmpty {
            
            // Resolve both absolute and workspace-relative paths.
            guard let resolvedURL = resolveWorkspacePath(configuredPath) else {
                throw NSError(
                    domain: "IDEBuild.ResourceDir",
                    code: 3,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Selected ResourceDir is unavailable. Please select it again."
                    ]
                )
            }
            
            resourceURL = resolvedURL.standardizedFileURL
            
            // 2. Resolve manifest path or external bookmark.
        } else if !manifestPath.isEmpty
                    || manifest.resourceDirBookmark != nil {
            
            resourceURL = try resolveResourceDirectoryURL()
                .standardizedFileURL
            
        } else {
            return (nil, false)
        }
        
        // 3. Validate directory.
        var isDirectory: ObjCBool = false
        
        guard fm.fileExists(
            atPath: resourceURL.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {
            
            throw NSError(
                domain: "IDEBuild.ResourceDir",
                code: 3,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Selected ResourceDir is unavailable. Please select it again."
                ]
            )
        }
        
        // 4. Start security-scoped access when available.
        let accessing =
        resourceURL.startAccessingSecurityScopedResource()
        
        return (resourceURL, accessing)
    }
    
    
    
    // Security-scoped access is active only during the closure.
    public func withResourceDirectoryAccess<T>(
        _ body: (URL) throws -> T
    ) throws -> T {
        
        let url = try resolveResourceDirectoryURL()
        
        let accessing = url.startAccessingSecurityScopedResource()
        
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        
        return try body(url)
    }
    
    
    private func collectResourceHeaders(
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
        
        // Reject symbolic links to prevent copying files outside
        // the selected ResourceDir.
        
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
        
        // Copy the complete directory contents.
        // This preserves every original relative path.
        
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
    
    
    // MARK: - Toolchain Loading
    
    public func autoLoadToolchainIfAvailable() {
        
        let legacyURL = toolchainRoot
            .appendingPathComponent("swifttoolchain.dylib")
        
        do {
            
            let dylibs = try validateToolchainDirectory(toolchainRoot)
            
            let ordered = orderedToolchainDylibs(dylibs)
            
            switch bridge.loadLibrarySet(
                dylibURLs: ordered
            ) {
                
            case .success:
                
                if let toolkit = dylibs.first(
                    where: {
                        $0.lastPathComponent == "libToolchainKit.dylib"
                    }
                ) {
                    manifest.dylibPath = try? workspaceRelativePath(
                        for: toolkit
                    )
                    saveManifest()
                }
                
                toolchainStatus =
                "Libraries Loaded (Compiler ABI Not Verified)"
                
                lastError = nil
                
            case .failure(let error):
                
                toolchainStatus = "Load Failed"
                lastError = error.localizedDescription
            }
            
        } catch {
            
            if fm.fileExists(atPath: legacyURL.path) {
                
                _ = loadToolchain(at: legacyURL)
                
            } else if let url = resolveWorkspacePath(
                manifest.dylibPath
            ) {
                
                _ = loadToolchain(at: url)
                
            } else {
                
                toolchainStatus = "Toolchain Not Loaded"
            }
        }
        
        let defaultSDK = sdkRoot.appendingPathComponent(
            "iPhoneOS.sdk",
            isDirectory: true
        )
        
        if let resolvedSDK = resolveWorkspacePath(
            manifest.sdkPath,
            fallbackURL: defaultSDK
        ), isDirectory(resolvedSDK) {
            
            if let relativePath = try? workspaceRelativePath(
                for: resolvedSDK
            ) {
                manifest.sdkPath = relativePath
            }
            
            manifest.sdkVersion =
            manifest.sdkVersion ?? "iPhoneOS.sdk"
            
            saveManifest()
        }
    }
    
    @discardableResult
    public func loadToolchain(
        at url: URL
    ) -> Bool {
        
        switch bridge.load(dylibURL: url) {
            
        case .success:
            
            let hasCompile = bridge.compileSymbol != nil
            let hasLink = bridge.linkSymbol != nil
            
            toolchainStatus =
            "Loaded (compile=\(hasCompile), link=\(hasLink))"
            
            return true
            
        case .failure(let error):
            
            toolchainStatus = "Load Failed"
            lastError = error.localizedDescription
            
            return false
        }
    }
}
