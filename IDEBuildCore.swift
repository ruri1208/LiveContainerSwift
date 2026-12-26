import SwiftUI
import Foundation
import Combine
import CryptoKit
import Darwin
import UIKit

@MainActor
public final class IDEBuild: ObservableObject {
    @Published public private(set) var hasCompletedOperation = false
    public static let shared = IDEBuild()
    private var isMultiTargetBuild = false
    @Published public private(set) var isBuilding: Bool = false
    @Published public private(set) var progress: Double = 0.0
    @Published public private(set) var logs: [String] = []
    @Published public private(set) var lastIPAURL: URL?
    
    /// Tweak/dylib-equivalent signer applied only to toolchain dylib before dlopen.
    public var toolchainDylibSigningHandler: ((URL) throws -> Void)?
    
    private let core: IDECore
    private let fm = FileManager.default
    public let bridge = ToolchainBridge()
    private var currentTask: Task<Void, Never>?
    private var workerTask: Task<BuildResult, Never>?
    private var ipaExportCoordinator: IPAExportCoordinator?
    public init(core: IDECore = .shared) {
        self.core = core
    }
    private func findSwiftStandardLibraryInterfaces(
        in sdkURL: URL
    ) -> [URL] {
        
        guard let enumerator = FileManager.default.enumerator(
            at: sdkURL,
            includingPropertiesForKeys: [
                .isDirectoryKey,
                .isRegularFileKey
            ],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        
        var results: [URL] = []
        
        while let url = enumerator.nextObject() as? URL {
            
            guard url.lastPathComponent.hasSuffix(".swiftinterface"),
                  url.pathComponents.contains(where: {
                      $0.caseInsensitiveCompare("Swift.swiftmodule") == .orderedSame
                  }) else {
                continue
            }
            
            results.append(url)
        }
        
        return results.sorted {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
    }
    // MARK: Logs
    
    public func clearLogs() {
        logs.removeAll()
        progress = 0.0
    }
    
    private func appendLog(_ line: String) {
        
        let message = line.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        
        guard !message.isEmpty else {
            return
        }
        
        let lower = message.lowercased()
        
        // Always preserve errors and warnings.
        let isError =
        lower.contains("error:") ||
        lower.contains("fatal error:") ||
        lower.contains("undefined symbol") ||
        lower.contains("symbol(s) not found") ||
        lower.contains("linker command failed") ||
        lower.contains("[error]") ||
        lower.contains("[multitarget error]")
        
        let isWarning =
        lower.contains("warning:") ||
        lower.contains("[warning]")
        
        // Keep essential build information.
        let isImportant =
        lower.contains("starting") ||
        lower.contains("build started") ||
        lower.contains("building") ||
        lower.contains("compiling") ||
        lower.contains("linking") ||
        lower.contains("assembling") ||
        lower.contains("embedded") ||
        lower.contains("packaging") ||
        lower.contains("build completed") ||
        lower.contains("ipa exported") ||
        lower.contains("cancelled") ||
        lower.contains("cancellation") ||
        lower.contains("validated") ||
        lower.contains("target kind:") ||
        lower.contains("module name:")
        
        // Keep only meaningful output.
        guard isError || isWarning || isImportant else {
            return
        }
        
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        
        logs.append(
            "[\(formatter.string(from: Date()))] \(message)"
        )
    }
    
    private func receive(_ event: BuildEvent) {
        switch event {
        case .log(let message):
            appendLog(message)
            
        case .progress(let value):
            progress = value
            
        case .ipaCreated(let url, _):
            lastIPAURL = url
        }
    }
    
    // MARK: Cancellation
    
    public func cancelBuild() {
        guard isBuilding else {
            return
        }
        
        appendLog("[CancelTrace] cancelBuild() invoked.")
        
        for symbol in Thread.callStackSymbols.prefix(12) {
            appendLog("[CancelTrace] \(symbol)")
        }
        
        currentTask?.cancel()
        workerTask?.cancel()
        
        appendLog("[Build] Cancellation requested.")
    }
    
    // MARK: Run
    
    public func run(
        project: IDEProject,
        mode: BuildMode,
        options: BuildOptions = BuildOptions()
    ) {
        
        guard !isBuilding else {
            return
        }
        
        currentTask = Task { [weak self] in
            guard let self else {
                return
            }
            
            _ = await self.executePipeline(
                project: project,
                mode: mode,
                options: options
            )
        }
    }
    @MainActor
    private func topViewController() -> UIViewController? {
        
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        
        guard let window = scenes
            .flatMap(\.windows)
            .first(where: \.isKeyWindow),
              let root = window.rootViewController else {
            return nil
        }
        
        var current = root
        
        while let presented = current.presentedViewController {
            current = presented
        }
        
        return current
    }
    private func cleanupBuildDirectory(for ipaURL: URL) {
        
        let standardizedIPAURL = ipaURL.standardizedFileURL
        
        let buildDirectory = standardizedIPAURL
            .deletingLastPathComponent()
            .standardizedFileURL
        
        // Validate project UUID.
        guard let projectID = UUID(
            uuidString: buildDirectory.lastPathComponent
        ) else {
            
            appendLog(
                "[Cleanup] Invalid Build UUID directory. Cleanup skipped."
            )
            
            return
        }
        
        // Validate Build directory hierarchy.
        guard buildDirectory.deletingLastPathComponent()
            .lastPathComponent == "Build" else {
            
            appendLog(
                "[Cleanup] Unexpected Build directory. Cleanup skipped."
            )
            
            return
        }
        
        // Confirm the directory matches IDECore's project path.
        let expectedDirectory = core.buildDirectory(
            for: projectID
        ).standardizedFileURL
        
        guard expectedDirectory.path == buildDirectory.path else {
            
            appendLog(
                "[Cleanup] Build directory validation failed. Cleanup skipped."
            )
            
            return
        }
        
        // Confirm IPA belongs to this exact directory.
        guard standardizedIPAURL.deletingLastPathComponent().path
                == expectedDirectory.path else {
            
            appendLog(
                "[Cleanup] IPA location validation failed. Cleanup skipped."
            )
            
            return
        }
        
        do {
            
            guard fm.fileExists(atPath: expectedDirectory.path) else {
                appendLog("[Cleanup] Build directory already removed.")
                lastIPAURL = nil
                return
            }
            
            try fm.removeItem(at: expectedDirectory)
            
            lastIPAURL = nil
            
            appendLog(
                "[Cleanup] Removed Build/\(projectID.uuidString) successfully."
            )
            
        } catch {
            
            appendLog(
                "[Cleanup] Failed to remove Build directory: \(error.localizedDescription)"
            )
        }
    }
    @MainActor
    public func exportLastIPA() {
        
        guard let ipaURL = lastIPAURL else {
            appendLog("[Export] No IPA available for export.")
            return
        }
        
        presentIPAExport(for: ipaURL)
    }
    // MARK: IPA Export
    
    @MainActor
    private func presentIPAExport(for ipaURL: URL) {
        
        guard fm.fileExists(atPath: ipaURL.path) else {
            appendLog("[Export] IPA file is unavailable.")
            return
        }
        
        guard ipaExportCoordinator == nil else {
            appendLog("[Export] An IPA export is already in progress.")
            return
        }
        
        guard let presenter = topViewController() else {
            appendLog("[Export] Unable to present Files export picker.")
            return
        }
        
        let coordinator = IPAExportCoordinator()
        
        coordinator.completion = { [weak self] urls in
            
            guard let self else {
                return
            }
            
            defer {
                self.ipaExportCoordinator = nil
            }
            
            guard let destinationURLs = urls,
                  let destinationURL = destinationURLs.first else {
                
                self.appendLog(
                    "[Export] Export cancelled. Build files were preserved."
                )
                
                return
            }
            
            self.appendLog(
                "[Export] IPA exported successfully: \(destinationURL.lastPathComponent)"
            )
            
            self.cleanupBuildDirectory(for: ipaURL)
        }
        
        ipaExportCoordinator = coordinator
        
        let picker = UIDocumentPickerViewController(
            forExporting: [ipaURL],
            asCopy: true
        )
        
        picker.delegate = coordinator
        
        presenter.present(
            picker,
            animated: true
        )
        
        appendLog("[Export] Waiting for Files export...")
    }
    // MARK: Resource Directory Resolution
    
    private func resolveResourceDirectory(
        options: BuildOptions
    ) throws -> (url: URL?, accessing: Bool) {
        
        let configuredPath = options.resourceDirPath?
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        
        let manifestPath = core.manifest.resourceDirPath?
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines) ?? ""
        
        // MARK: Directory Validation
        
        func existingDirectory(_ url: URL?) -> URL? {
            guard let url else {
                return nil
            }
            
            let standardizedURL = url.standardizedFileURL
            
            var isDirectory: ObjCBool = false
            
            guard fm.fileExists(
                atPath: standardizedURL.path,
                isDirectory: &isDirectory
            ), isDirectory.boolValue else {
                return nil
            }
            
            return standardizedURL
        }
        
        // MARK: Resolve Configured Path
        
        func resolveConfiguredPath(_ path: String) -> URL? {
            
            guard !path.isEmpty else {
                return nil
            }
            
            // Absolute path.
            if path.hasPrefix("/") {
                return existingDirectory(
                    URL(
                        fileURLWithPath: path,
                        isDirectory: true
                    )
                )
            }
            
            // Workspace-relative path.
            let components = path.split(separator: "/")
            
            guard !components.isEmpty,
                  !components.contains("."),
                  !components.contains("..") else {
                return nil
            }
            
            let candidate = core.workspaceRoot
                .appendingPathComponent(
                    path,
                    isDirectory: true
                )
                .standardizedFileURL
            
            // Ensure the resolved path remains inside workspaceRoot.
            let workspacePath = core.workspaceRoot
                .standardizedFileURL.path
            
            guard candidate.path.hasPrefix(workspacePath + "/") else {
                return nil
            }
            
            return existingDirectory(candidate)
        }
        
        // MARK: Resolve ResourceDir
        
        var resourceURL: URL?
        
        // 1. Try BuildOptions path first.
        if let configuredPath,
           !configuredPath.isEmpty {
            
            resourceURL = resolveConfiguredPath(configuredPath)
        }
        
        // 2. Fall back to IDECore manifest/bookmark resolver.
        // This also handles an outdated absolute path in BuildOptions.
        if resourceURL == nil,
           !manifestPath.isEmpty
            || core.manifest.resourceDirBookmark != nil {
            
            resourceURL = existingDirectory(
                try core.resolveResourceDirectoryURL()
            )
        }
        
        // 3. Validate final result.
        guard let resourceURL else {
            
            throw NSError(
                domain: "IDEBuild.ResourceDir",
                code: 3,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Selected ResourceDir is unavailable. Please select it again."
                ]
            )
        }
        
        // MARK: Security Scoped Access
        
        let accessing =
        resourceURL.startAccessingSecurityScopedResource()
        
        return (resourceURL, accessing)
    }
    // MARK: Build Pipeline
    
    public func executePipeline(
        project: IDEProject,
        mode: BuildMode,
        options: BuildOptions = BuildOptions()
    ) async -> BuildResult {
        
        guard !isBuilding else {
            return BuildResult(
                success: false,
                mode: mode,
                objectFiles: [],
                binaryURL: nil,
                ipaURL: nil,
                summary: "Build already in progress"
            )
        }
        
        isBuilding = true
        hasCompletedOperation = false
        progress = 0.0
        lastIPAURL = nil
        logs.removeAll()
        
        let targetsURL = core.projectDirectory(for: project.id)
            .appendingPathComponent("Targets.json")
        
        isMultiTargetBuild = false
        
        defer {
            isBuilding = false
            hasCompletedOperation = true
            
            currentTask = nil
            workerTask = nil
            isMultiTargetBuild = false
        }
        // MARK: Resolve Build Targets
        
        var multiTargetPlan: IDEMultiTargetBuildPlan?
        
        if fm.fileExists(atPath: targetsURL.path) {
            do {
                let data = try Data(contentsOf: targetsURL)
                
                let targets = try JSONDecoder().decode(
                    [IDEBuildTarget].self,
                    from: data
                )
                
                guard !targets.isEmpty else {
                    throw IDEMultiTargetBuildError.invalidTarget(
                        "Targets.json contains no targets."
                    )
                }
                
                let hasExtensionTargets = targets.contains {
                    $0.kind == .extensions
                }
                
                if hasExtensionTargets {
                    isMultiTargetBuild = true
                    
                    multiTargetPlan = IDEMultiTargetBuildPlan(
                        projectID: project.id,
                        projectName: project.name,
                        sourceFiles: project.files,
                        targets: targets
                    )
                    
                    appendLog(
                        "[MultiTarget] Loaded \(targets.count) target(s)."
                    )
                    
                } else {
                    // Single-Target:
                    // Targets.json exists, but there are no Extensions.
                    // Use the original BuildWorker pipeline.
                    
                    isMultiTargetBuild = false
                    multiTargetPlan = nil
                    
                    appendLog(
                        "[Build] Single-Target configuration detected."
                    )
                }
                
            } catch {
                appendLog(
                    "[Error] Unable to load Targets.json: \(error.localizedDescription)"
                )
                
                return BuildResult(
                    success: false,
                    mode: mode,
                    objectFiles: [],
                    binaryURL: nil,
                    ipaURL: nil,
                    summary: "Invalid Target configuration"
                )
            }
            
        } else {
            // Legacy project without Targets.json.
            // Preserve the original Single-Target pipeline.
            
            isMultiTargetBuild = false
            multiTargetPlan = nil
            
            appendLog(
                "[Build] Single-Target configuration detected."
            )
        }
        // MARK: Resolve Toolchain
        
        func resolveDylibPath(_ storedPath: String?) -> URL? {
            
            guard let path = storedPath?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !path.isEmpty else {
                return nil
            }
            
            func existingFile(_ url: URL) -> URL? {
                
                let standardizedURL = url.standardizedFileURL
                
                var isDirectory: ObjCBool = false
                
                guard fm.fileExists(
                    atPath: standardizedURL.path,
                    isDirectory: &isDirectory
                ), !isDirectory.boolValue else {
                    return nil
                }
                
                return standardizedURL
            }
            
            // 1. Absolute path: preserve valid existing legacy paths.
            if path.hasPrefix("/") {
                
                if let absoluteURL = existingFile(
                    URL(fileURLWithPath: path)
                ) {
                    return absoluteURL
                }
                
                // 2. Legacy workspace path.
                let relativePath = String(path.dropFirst())
                
                let components = relativePath.split(separator: "/")
                
                guard !components.isEmpty,
                      !components.contains("."),
                      !components.contains("..") else {
                    return nil
                }
                
                let workspaceURL = core.workspaceRoot
                    .appendingPathComponent(relativePath)
                    .standardizedFileURL
                
                let workspacePath = core.workspaceRoot
                    .standardizedFileURL.path
                
                guard workspaceURL.path.hasPrefix(workspacePath + "/") else {
                    return nil
                }
                
                return existingFile(workspaceURL)
            }
            
            // 3. Workspace-relative path.
            let components = path.split(separator: "/")
            
            guard !components.isEmpty,
                  !components.contains("."),
                  !components.contains("..") else {
                return nil
            }
            
            let workspaceURL = core.workspaceRoot
                .appendingPathComponent(path)
                .standardizedFileURL
            
            let workspacePath = core.workspaceRoot
                .standardizedFileURL.path
            
            guard workspaceURL.path.hasPrefix(workspacePath + "/") else {
                return nil
            }
            
            return existingFile(workspaceURL)
        }
        
        // Prefer BuildOptions path, then fall back to Manifest.
        let dylibURL: URL
        
        if let resolvedURL = resolveDylibPath(options.dylibPath) {
            
            dylibURL = resolvedURL
            
        } else if let resolvedURL = resolveDylibPath(
            core.manifest.dylibPath
        ) {
            
            dylibURL = resolvedURL
            
        } else {
            
            appendLog(
                "[Error] Toolchain dylib is unavailable. Please check the Toolchain configuration."
            )
            
            return BuildResult(
                success: false,
                mode: mode,
                objectFiles: [],
                binaryURL: nil,
                ipaURL: nil,
                summary: "Missing toolchain"
            )
        }
        
        appendLog("Resolved Toolchain dylib: \(dylibURL.path)")
        
        // MARK: Resolve SDK
        
        let sdkURL: URL
        
        do {
            if let configuredPath = options.sdkPath?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !configuredPath.isEmpty {
                
                // Explicit BuildOptions path.
                sdkURL = URL(
                    fileURLWithPath: configuredPath,
                    isDirectory: true
                ).standardizedFileURL
                
                var isDirectory: ObjCBool = false
                
                guard fm.fileExists(
                    atPath: sdkURL.path,
                    isDirectory: &isDirectory
                ), isDirectory.boolValue else {
                    throw NSError(
                        domain: "IDEBuild.SDK",
                        code: 1,
                        userInfo: [
                            NSLocalizedDescriptionKey:
                                "The configured iOS SDK directory does not exist."
                        ]
                    )
                }
                
            } else {
                
                // Resolve manifest path, including workspace-relative paths.
                sdkURL = try core.resolveSDKDirectoryURL()
            }
            
        } catch {
            
            appendLog(
                "[Error] iOS SDK resolution failed: \(error.localizedDescription)"
            )
            
            return BuildResult(
                success: false,
                mode: mode,
                objectFiles: [],
                binaryURL: nil,
                ipaURL: nil,
                summary: "Missing SDK"
            )
        }
        
        let resolvedSDKPath = sdkURL.standardizedFileURL.path
        
        appendLog("Resolved iOS SDK: \(resolvedSDKPath)")
        
        // MARK: Validate Imported SDK
        
        let sdkSettingsURL = sdkURL.appendingPathComponent(
            "SDKSettings.plist"
        )
        
        guard fm.fileExists(atPath: sdkSettingsURL.path) else {
            
            appendLog(
                "[Error] SDKSettings.plist not found in imported SDK."
            )
            
            return BuildResult(
                success: false,
                mode: mode,
                objectFiles: [],
                binaryURL: nil,
                ipaURL: nil,
                summary: "Invalid SDK"
            )
        }
        
        // MARK: Use Imported SDK Directly
        
        let buildSDKPath = resolvedSDKPath
        
        appendLog(
            "Using imported SDK directly: \(buildSDKPath)"
        )
        
        let deploymentTarget = options.deploymentTarget
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        let sdkVersion =
        (options.sdkVersion?.isEmpty == false
         ? options.sdkVersion
         : BuildWorker.detectSDKVersion(from: resolvedSDKPath))
        ?? deploymentTarget
        
        // MARK: Prepare Output Directory
        
        let outputDirectory = core.buildDirectory(
            for: project.id
        )
        
        do {
            try fm.createDirectory(
                at: outputDirectory,
                withIntermediateDirectories: true
            )
        } catch {
            
            appendLog(
                "[Error] Failed to prepare output directory: \(error.localizedDescription)"
            )
            
            return BuildResult(
                success: false,
                mode: mode,
                objectFiles: [],
                binaryURL: nil,
                ipaURL: nil,
                summary: "Build directory error"
            )
        }
        
        // MARK: Macro Directory Resolution
        
        let macroDirectoryCandidate = core.workspaceRoot
            .appendingPathComponent(
                "Toolchain",
                isDirectory: true
            )
            .appendingPathComponent(
                "Macro",
                isDirectory: true
            )
            .standardizedFileURL
        
        var macroDirectoryIsDirectory: ObjCBool = false
        
        let macroDirectoryURL: URL?
        
        if fm.fileExists(
            atPath: macroDirectoryCandidate.path,
            isDirectory: &macroDirectoryIsDirectory
        ), macroDirectoryIsDirectory.boolValue {
            
            macroDirectoryURL = macroDirectoryCandidate
            
            appendLog(
                "Resolved Macro directory: \(macroDirectoryCandidate.path)"
            )
            
            // These are filename-based candidates.
            // Actual plugin compatibility is verified separately.
            let macroPluginLibraryNames: [String] = [
                "libApplntentsMacros.dylib",
                "libBaseBoardMacros.dylib",
                "libFinanceMacros.dylib",
                "libFoundationMacros.dylib",
                "libFoundationModelsMacros.dylib",
                "libMMIOMacros.dylib",
                "libObservationMacros.dylib",
                "libPreviewsMacros.dylib",
                "libStateReportingMacros.dylib",
                "libSwiftDataMacros.dylib",
                "libSwiftUIMacros.dylib",
                "libTestingMacros.dylib",
                "libTipKitMacros.dylib"
            ]
            
            // Supporting libraries.
            // These are not loaded as Macro plugins here.
            let macroSupportLibraryNames: [String] = [
                "libApplntentSchemas.dylib",
                "libMacroOSCompat.dylib",
                "libSwiftBasicFormat.dylib",
                "libSwiftCompilerPluginMessageHandling.dylib",
                "libSwiftDiagnostics.dylib",
                "libSwiftIfConfig.dylib",
                "libSwiftLibraryPluginProvider.dylib",
                "libSwiftMacros.dylib",
                "libSwiftOperators.dylib",
                "libSwiftParser.dylib",
                "libSwiftParserDiagnostics.dylib",
                "libSwiftSyntax.dylib",
                "libSwiftSyntaxBuilder.dylib",
                "libSwiftSyntaxMacroExpansion.dylib",
                "libSwiftSyntaxMacros.dylib"
            ]
            
            func existingMacroLibraries(
                _ names: [String]
            ) -> [URL] {
                
                names.compactMap { name in
                    
                    let url = macroDirectoryCandidate
                        .appendingPathComponent(name)
                    
                    var isDirectory: ObjCBool = false
                    
                    guard fm.fileExists(
                        atPath: url.path,
                        isDirectory: &isDirectory
                    ), !isDirectory.boolValue else {
                        return nil
                    }
                    
                    return url
                }
            }
            
            let discoveredMacroPlugins = existingMacroLibraries(
                macroPluginLibraryNames
            )
            
            let discoveredMacroSupportLibraries = existingMacroLibraries(
                macroSupportLibraryNames
            )
            
            let discoveredMacroPluginNames = Set(
                discoveredMacroPlugins.map {
                    $0.lastPathComponent
                }
            )
            
            let discoveredMacroSupportNames = Set(
                discoveredMacroSupportLibraries.map {
                    $0.lastPathComponent
                }
            )
            
            appendLog(
                "Macro Plugin Candidates: \(discoveredMacroPlugins.count)/\(macroPluginLibraryNames.count)"
            )
            
            for pluginURL in discoveredMacroPlugins {
                appendLog(
                    "Macro Plugin Candidate: \(pluginURL.lastPathComponent)"
                )
            }
            
            for missingName in macroPluginLibraryNames
            where !discoveredMacroPluginNames.contains(missingName) {
                
                appendLog(
                    "[Warning] Missing Macro Plugin Candidate: \(missingName)"
                )
            }
            
            appendLog(
                "Macro Support Libraries: \(discoveredMacroSupportLibraries.count)/\(macroSupportLibraryNames.count)"
            )
            
            for supportURL in discoveredMacroSupportLibraries {
                appendLog(
                    "Macro Support Library: \(supportURL.lastPathComponent)"
                )
            }
            
            for missingName in macroSupportLibraryNames
            where !discoveredMacroSupportNames.contains(missingName) {
                
                appendLog(
                    "[Warning] Missing Macro Support Library: \(missingName)"
                )
            }
            
            // In-process Plugin Server.
            let pluginServerURL = macroDirectoryCandidate
                .appendingPathComponent(
                    "libSwiftInProcPluginServer.dylib"
                )
            
            var pluginServerIsDirectory: ObjCBool = false
            
            if fm.fileExists(
                atPath: pluginServerURL.path,
                isDirectory: &pluginServerIsDirectory
            ), !pluginServerIsDirectory.boolValue {
                
                appendLog(
                    "Found Macro Plugin Server: \(pluginServerURL.lastPathComponent)"
                )
                
            } else {
                
                appendLog(
                    "[Warning] Macro Plugin Server not found."
                )
            }
            
            appendLog(
                "Macro directory scan completed."
            )
            
        } else {
            
            macroDirectoryURL = nil
            
            appendLog(
                "[Info] Macro directory unavailable. Building without external Macro plugins."
            )
        }
        
        // MARK: ResourceDir Resolution
        
        let resourceContext: (url: URL?, accessing: Bool)
        
        do {
            resourceContext = try resolveResourceDirectory(
                options: options
            )
        } catch {
            
            appendLog(
                "[Error] ResourceDir: \(error.localizedDescription)"
            )
            
            return BuildResult(
                success: false,
                mode: mode,
                objectFiles: [],
                binaryURL: nil,
                ipaURL: nil,
                summary: "ResourceDir unavailable"
            )
        }
        
        defer {
            if resourceContext.accessing,
               let resourceURL = resourceContext.url {
                
                resourceURL.stopAccessingSecurityScopedResource()
                appendLog("ResourceDir access released.")
            }
        }
        
        if let resourceURL = resourceContext.url,
           resourceContext.accessing {
            
            appendLog(
                "ResourceDir access granted: \(resourceURL.path)"
            )
        }
        
        // MARK: Resolve Bundle Identifier
        
        let resolvedBundleIdentifier: String
        
        if let plistData = project.infoPlistContent.data(using: .utf8),
           let plist = try? PropertyListSerialization.propertyList(
            from: plistData,
            options: [],
            format: nil
           ) as? [String: Any],
           let identifier = plist["CFBundleIdentifier"] as? String {
            
            let trimmed = identifier.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            
            if !trimmed.isEmpty {
                resolvedBundleIdentifier = trimmed
            } else {
                resolvedBundleIdentifier = project.bundleIdentifier
            }
            
        } else {
            
            resolvedBundleIdentifier = project.bundleIdentifier
        }
        
        appendLog(
            "Resolved Bundle Identifier: \(resolvedBundleIdentifier)"
        )
        
        // MARK: Resolve Project Paths
        
        let iconURL = core.appIconURL(
            for: project.id
        )
        
        let fileInputs = project.files.map { file in
            BuildFileInput(
                id: file.id,
                name: file.name,
                url: core.fileURL(
                    for: project.id,
                    file: file
                )
            )
        }
        
        let input = BuildInput(
            projectID: project.id,
            projectName: project.name,
            bundleIdentifier: resolvedBundleIdentifier,
            infoPlistContent: project.infoPlistContent,
            files: fileInputs,
            outputDirectory: outputDirectory,
            iconURL: iconURL,
            sdkPath: buildSDKPath,
            dylibURL: dylibURL,
            deploymentTarget: deploymentTarget,
            sdkVersion: sdkVersion,
            swiftVersion: options.swiftVersion,
            resourceDirectoryURL: resourceContext.url,
            macroDirectoryURL: macroDirectoryURL,
            moduleCachePath: options.moduleCachePath,
            frameworkSearchPaths: options.frameworkSearchPaths,
            librarySearchPaths: options.librarySearchPaths,
            extraCompileFlags: options.extraCompileFlags,
            extraLinkFlags: options.extraLinkFlags,
            entrySymbol: options.entrySymbol,
            mode: mode
        )
        
        // MARK: Signature Cache / Toolchain Signing
        
        if let signer = toolchainDylibSigningHandler {
            
            appendLog(
                "Checking toolchain dylib signature cache..."
            )
            
            do {
                let cacheValid = try await Task.detached(
                    priority: .utility
                ) {
                    try ToolchainSession.signatureCacheIsValid(
                        at: dylibURL
                    )
                }.value
                
                if cacheValid {
                    
                    appendLog(
                        "Toolchain dylib signature cache hit."
                    )
                    
                } else {
                    
                    appendLog(
                        "Signing toolchain dylib (Tweak/dylib flow)..."
                    )
                    
                    // The existing signer remains on MainActor.
                    try signer(dylibURL)
                    
                    try await Task.detached(
                        priority: .utility
                    ) {
                        try ToolchainSession.updateSignatureStamp(
                            at: dylibURL
                        )
                    }.value
                }
                
            } catch {
                
                appendLog(
                    "[Error] Toolchain signing failed: \(error.localizedDescription)"
                )
                
                return BuildResult(
                    success: false,
                    mode: mode,
                    objectFiles: [],
                    binaryURL: nil,
                    ipaURL: nil,
                    summary: "Toolchain signing failed"
                )
            }
        }
        
        // MARK: Macro Dylib Signing
        
        if let macroDirectoryURL {
            
            appendLog(
                "Starting Macro dylib signing..."
            )
            
            do {
                
                let processedCount = try bridge.signMacroLibraries(
                    at: macroDirectoryURL,
                    hostBundleURL: Bundle.main.bundleURL,
                    hostBundleIdentifier: Bundle.main.bundleIdentifier ?? "",
                    onLog: { [weak self] message in
                        self?.appendLog(message)
                    }
                )
                
                appendLog(
                    "Macro dylib signing stage completed: \(processedCount) file(s) processed."
                )
                
            } catch {
                
                appendLog(
                    "[Error] Macro dylib signing failed: \(error.localizedDescription)"
                )
                
                return BuildResult(
                    success: false,
                    mode: mode,
                    objectFiles: [],
                    binaryURL: nil,
                    ipaURL: nil,
                    summary: "Macro dylib signing failed"
                )
            }
            
        } else {
            
            appendLog(
                "[Info] Skipping Macro dylib signing because the Macro directory is unavailable."
            )
        }
        
        // MARK: Cancellation Check
        
        if Task.isCancelled {
            
            appendLog("[Build] Cancelled before worker startup.")
            
            return BuildResult(
                success: false,
                mode: mode,
                objectFiles: [],
                binaryURL: nil,
                ipaURL: nil,
                summary: "Cancelled"
            )
        }
        
        // MARK: Start Background Worker
        
        appendLog(
            "Starting background build worker..."
        )
        
        let stream = AsyncStream<BuildEvent>.makeStream()
        
        let continuation = stream.continuation
        let workspaceURL = core.projectDirectory(
            for: project.id
        )
        let task = Task.detached(
            priority: .userInitiated
        ) {
            let result: BuildResult
            
            if let plan = multiTargetPlan {
                
                continuation.yield(
                    .log("[MultiTarget] Starting Multi-Target Build...")
                )
                
                do {
                    guard let resourceDirectoryURL = input.resourceDirectoryURL else {
                        throw IDEMultiTargetBuildError.invalidTarget(
                            "Swift Resource Directory is unavailable."
                        )
                    }
                    
                    let configuration = IDEMultiTargetBuildConfiguration(
                        iconURL: input.iconURL,
                        workspaceURL: workspaceURL,
                        outputDirectoryURL: input.outputDirectory,
                        sdkPath: input.sdkPath,
                        dylibURL: input.dylibURL,
                        
                        deploymentTarget: input.deploymentTarget,
                        sdkVersion: input.sdkVersion,
                        swiftVersion: input.swiftVersion,
                        resourceDirectoryURL: resourceDirectoryURL,
                        macroDirectoryURL: input.macroDirectoryURL,
                        frameworkSearchPaths: input.frameworkSearchPaths,
                        librarySearchPaths: input.librarySearchPaths,
                        extraCompileFlags: input.extraCompileFlags,
                        extraLinkFlags: input.extraLinkFlags
                    )
                    
                    let multiResult = try IDEMultiTargetBuildEngine.build(
                        plan: plan,
                        configuration: configuration,
                        onLog: { [weak self] message in
                            Task { @MainActor in
                                self?.appendLog(message)
                            }
                        },
                        onProgress: { [weak self] value in
                            Task { @MainActor in
                                self?.progress = value
                            }
                        }
                    )
                    
                    continuation.yield(
                        .ipaCreated(multiResult.ipaURL, 0)
                    )
                    
                    result = BuildResult(
                        success: true,
                        mode: input.mode,
                        objectFiles: [],
                        binaryURL: nil,
                        ipaURL: multiResult.ipaURL,
                        summary: "Multi-Target Build completed successfully."
                    )
                    
                } catch {
                    
                    continuation.yield(
                        .log("[MultiTarget Error] \(error.localizedDescription)")
                    )
                    
                    result = BuildResult(
                        success: false,
                        mode: input.mode,
                        objectFiles: [],
                        binaryURL: nil,
                        ipaURL: nil,
                        summary: error.localizedDescription
                    )
                }
                
            } else {
                
                // Preserve the original Single Target pipeline.
                result = BuildWorker.execute(
                    input: input,
                    continuation: continuation
                )
            }
            
            continuation.finish()
            return result
        }
        
        workerTask = task
        
        // MARK: Receive Build Events
        
        for await event in stream.stream {
            receive(event)
        }
        
        let result = await task.value
        
        guard result.success else {
            if result.summary == "Cancelled" {
                appendLog("[Build] Cancelled.")
            }
            return result
        }
        
        appendLog(result.summary)
        
        // MARK: Handle Run / Archive
        
        switch result.mode {
            
        case .build:
            
            guard let ipaURL = result.ipaURL,
                  fm.fileExists(atPath: ipaURL.path) else {
                
                appendLog("[Error] Generated IPA is unavailable.")
                
                return BuildResult(
                    success: false,
                    mode: result.mode,
                    objectFiles: result.objectFiles,
                    binaryURL: result.binaryURL,
                    ipaURL: nil,
                    summary: "IPA unavailable"
                )
            }
            
            // MARK: Install / Overwrite Guest App
            
            let installedApp: InstalledApp
            
            do {
                appendLog("[Run] Installing Guest App...")
                
                installedApp = try await ContainerStore.shared.installIPA(
                    from: ipaURL
                )
                
                appendLog("[Run] Guest App installed successfully.")
                
            } catch {
                
                appendLog(
                    "[Run] Installation failed: \(error.localizedDescription)"
                )
                
                return BuildResult(
                    success: false,
                    mode: result.mode,
                    objectFiles: result.objectFiles,
                    binaryURL: result.binaryURL,
                    ipaURL: ipaURL,
                    summary: "Guest installation failed"
                )
            }
            
            // MARK: Cleanup Before Launch
            
            appendLog("[Run] Cleaning build artifacts...")
            
            cleanupBuildDirectory(for: ipaURL)
            
            // MARK: Schedule Guest Launch
            
            do {
                appendLog("[Run] Scheduling Guest App launch...")
                
                try AppLauncher.shared.scheduleGuestLaunchAndRelaunch(
                    installedApp
                )
                
                appendLog("[Run] Guest launch scheduled.")
                
                return BuildResult(
                    success: true,
                    mode: result.mode,
                    objectFiles: result.objectFiles,
                    binaryURL: nil,
                    ipaURL: nil,
                    summary: "Guest App launch scheduled"
                )
                
            } catch {
                
                appendLog(
                    "[Run] Guest launch scheduling failed: \(error.localizedDescription)"
                )
                
                return BuildResult(
                    success: false,
                    mode: result.mode,
                    objectFiles: result.objectFiles,
                    binaryURL: nil,
                    ipaURL: nil,
                    summary: "Guest launch scheduling failed"
                )
            }
            
        case .archiveIPA:
            
            guard let ipaURL = result.ipaURL else {
                appendLog("[Error] Generated IPA URL is unavailable.")
                return result
            }
            
            Task { @MainActor [weak self] in
                self?.presentIPAExport(for: ipaURL)
            }
            
            return result
        }
    }
}
