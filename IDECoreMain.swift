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
                "Info.plist"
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
    
    public func importProject(
        from sourceURL: URL
    ) throws -> IDEProject {
        
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        
        defer {
            if accessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }
        
        let archiveData = try Data(contentsOf: sourceURL)
        let entries = try ProjectZIPArchive.extract(data: archiveData)
        
        guard !entries.isEmpty else {
            throw NSError(
                domain: "IDECore",
                code: 110,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "The ZIP archive is empty."
                ]
            )
        }
        
        let paths = entries.map(\.name)
        
        let rootNames = Set(
            paths.compactMap { path -> String? in
                let components = path.split(separator: "/")
                
                guard components.count >= 2 else {
                    return nil
                }
                
                return String(components[0])
            }
        )
        
        guard rootNames.count == 1,
              let projectName = rootNames.first,
              !projectName.isEmpty else {
            throw NSError(
                domain: "IDECore",
                code: 111,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Invalid project archive structure."
                ]
            )
        }
        
        var importedFiles: [(path: String, data: Data)] = []
        var importedInfoPlist: String?
        var importedAppIcon: Data?
        
        var seenPaths = Set<String>()
        
        for entry in entries {
            
            let components = entry.name.split(separator: "/")
            
            guard components.count >= 2,
                  String(components[0]) == projectName,
                  !entry.name.hasPrefix("/"),
                  !components.contains(".."),
                  !components.contains("."),
                  !entry.name.contains("\\"),
                  seenPaths.insert(entry.name).inserted else {
                throw NSError(
                    domain: "IDECore",
                    code: 112,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Invalid or duplicated project file path."
                    ]
                )
            }
            
            let relativePath = components
                .dropFirst()
                .map(String.init)
                .joined(separator: "/")
            
            guard !relativePath.isEmpty else {
                throw NSError(
                    domain: "IDECore",
                    code: 113,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Invalid project file name."
                    ]
                )
            }
            
            if relativePath == "Info.plist" {
                
                guard let content = String(
                    data: entry.data,
                    encoding: .utf8
                ) else {
                    throw NSError(
                        domain: "IDECore",
                        code: 114,
                        userInfo: [
                            NSLocalizedDescriptionKey:
                                "Invalid Info.plist encoding."
                        ]
                    )
                }
                
                importedInfoPlist = content
                
            } else if relativePath == "AppIcon.png" {
                
                guard UIImage(data: entry.data) != nil else {
                    throw NSError(
                        domain: "IDECore",
                        code: 115,
                        userInfo: [
                            NSLocalizedDescriptionKey:
                                "Invalid AppIcon.png."
                        ]
                    )
                }
                
                importedAppIcon = entry.data
                
            } else {
                
                importedFiles.append((
                    path: relativePath,
                    data: entry.data
                ))
            }
        }
        
        guard let infoPlist = importedInfoPlist else {
            throw NSError(
                domain: "IDECore",
                code: 116,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "This ZIP is not a valid exported project. Info.plist is missing."
                ]
            )
        }
        
        guard let createdProject = createProject(name: projectName) else {
            throw NSError(
                domain: "IDECore",
                code: 117,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        lastError ?? "Failed to create imported project."
                ]
            )
        }
        
        do {
            
            let projectDir = projectDirectory(for: createdProject.id)
            
            try fm.removeItem(at: projectDir)
            
            try fm.createDirectory(
                at: projectDir,
                withIntermediateDirectories: true
            )
            
            var restoredFiles: [IDEFile] = []
            
            for importedFile in importedFiles {
                
                let destinationURL = projectDir
                    .appendingPathComponent(importedFile.path)
                
                try fm.createDirectory(
                    at: destinationURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                
                try importedFile.data.write(
                    to: destinationURL,
                    options: .atomic
                )
                
                restoredFiles.append(
                    IDEFile(
                        name: destinationURL.lastPathComponent,
                        relativePath: importedFile.path
                    )
                )
            }
            
            try infoPlist.data(using: .utf8)?.write(
                to: infoPlistURL(for: createdProject.id),
                options: .atomic
            )
            
            if let iconData = importedAppIcon {
                try iconData.write(
                    to: appIconURL(for: createdProject.id),
                    options: .atomic
                )
            }
            
            guard let index = projects.firstIndex(
                where: { $0.id == createdProject.id }
            ) else {
                throw NSError(
                    domain: "IDECore",
                    code: 118,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Imported project metadata could not be updated."
                    ]
                )
            }
            
            projects[index].files = restoredFiles
            projects[index].infoPlistContent = infoPlist
            
            projects[index].appIconRelativePath =
            importedAppIcon == nil ? nil : "AppIcon.png"
            
            saveProjects()
            
            return projects[index]
            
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
            
            let mainFile = IDEFile(
                name: "main.swift",
                relativePath: "main.swift"
            )
            
            let mainContent = """
            import SwiftUI
            
            @main
            struct AppEntry: App {
                var body: some Scene {
                    WindowGroup {
                        ContentView()
                    }
                }
            }
            """
            
            try Data(mainContent.utf8).write(
                to: fileURL(for: project.id, file: mainFile),
                options: .atomic
            )
            
            let contentViewFile = IDEFile(
                name: "ContentView.swift",
                relativePath: "ContentView.swift"
            )
            
            let contentViewContent = """
            import SwiftUI
            
            struct ContentView: View {
                var body: some View {
                    VStack(spacing: 12) {
                        Image(systemName: "globe")
                            .font(.system(size: 48))
                            .foregroundStyle(.tint)
            
                        Text("Hello, World!")
                            .font(.largeTitle)
                            .fontWeight(.bold)
            
                        Text("Welcome to \\(trimmed)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                }
            }
            
            #Preview {
                ContentView()
            }
            """
            
            try Data(contentViewContent.utf8).write(
                to: fileURL(for: project.id, file: contentViewFile),
                options: .atomic
            )
            
            try Data(project.infoPlistContent.utf8).write(
                to: infoPlistURL(for: project.id),
                options: .atomic
            )
            
            var mutableProject = project
            
            mutableProject.files = [
                mainFile,
                contentViewFile
            ]
            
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
    
    public func exportProject(
        _ project: IDEProject
    ) throws -> URL {
        
        let rootName = project.name
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
        
        var entries: [(name: String, data: Data)] = []
        
        for file in project.files {
            
            let relativePath = file.relativePath
                .replacingOccurrences(of: "\\", with: "/")
            
            guard !relativePath.hasPrefix("/"),
                  !relativePath.split(separator: "/").contains("..") else {
                throw NSError(
                    domain: "IDECore",
                    code: 100,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Invalid project file path: \(file.relativePath)"
                    ]
                )
            }
            
            let data = try Data(
                contentsOf: fileURL(for: project.id, file: file)
            )
            
            entries.append((
                name: "\(rootName)/\(relativePath)",
                data: data
            ))
        }
        
        entries.append((
            name: "\(rootName)/Info.plist",
            data: project.infoPlistContent.data(using: .utf8) ?? Data()
        ))
        
        let iconURL = appIconURL(for: project.id)
        
        if fm.fileExists(atPath: iconURL.path) {
            
            entries.append((
                name: "\(rootName)/AppIcon.png",
                data: try Data(contentsOf: iconURL)
            ))
        }
        
        let archiveData = try ProjectZIPArchive.create(
            entries: entries
        )
        
        let safeFileName = rootName.isEmpty ? "Project" : rootName
        
        let outputURL = fm.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("\(safeFileName).zip")
        
        try fm.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        
        try archiveData.write(
            to: outputURL,
            options: .atomic
        )
        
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
        
        guard let index = projects.firstIndex(
            where: { $0.id == projectID }
        ) else {
            return nil
        }
        
        var cleanName = fileName.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        
        guard !cleanName.isEmpty,
              !cleanName.contains("/"),
              !cleanName.contains("\\"),
              cleanName != ".",
              cleanName != ".." else {
            return nil
        }
        
        if !cleanName.contains(".") {
            cleanName += ".swift"
        }
        
        let targetURL = projectDirectory(for: projectID)
            .appendingPathComponent(cleanName)
        
        if fm.fileExists(atPath: targetURL.path) {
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
            
            lastError =
            "Failed to create file: \(error.localizedDescription)"
            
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
