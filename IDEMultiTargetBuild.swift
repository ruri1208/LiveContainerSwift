
import Foundation
import Darwin

// MARK: - Target Models

enum IDEBuildTargetKind: String, Codable, Sendable {
    case application
    case extensions
}

struct IDEBuildTargetResource: Codable, Sendable {
    var sourceRelativePath: String
    var destinationRelativePath: String
    
    init(
        sourceRelativePath: String,
        destinationRelativePath: String
    ) {
        self.sourceRelativePath = sourceRelativePath
        self.destinationRelativePath = destinationRelativePath
    }
}

struct IDEBuildTarget: Identifiable, Codable, Sendable {
    let id: UUID
    
    var name: String
    var kind: IDEBuildTargetKind
    var bundleIdentifier: String
    
    var sourceFileIDs: [UUID]
    var infoPlistContent: String
    
    var resources: [IDEBuildTargetResource]
    
    var entrySymbol: String
    
    init(
        id: UUID = UUID(),
        name: String,
        kind: IDEBuildTargetKind,
        bundleIdentifier: String,
        sourceFileIDs: [UUID],
        infoPlistContent: String,
        resources: [IDEBuildTargetResource] = [],
        entrySymbol: String = ""
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.bundleIdentifier = bundleIdentifier
        self.sourceFileIDs = sourceFileIDs
        self.infoPlistContent = infoPlistContent
        self.resources = resources
        self.entrySymbol = entrySymbol
    }
}

// MARK: - Build Configuration

struct IDEMultiTargetBuildConfiguration: Sendable {
    let workspaceURL: URL
    let outputDirectoryURL: URL
    let iconURL: URL?
    let sdkPath: String
    let dylibURL: URL
    
    let deploymentTarget: String
    let sdkVersion: String
    let swiftVersion: String?
    
    let resourceDirectoryURL: URL
    let macroDirectoryURL: URL?
    
    let frameworkSearchPaths: [String]
    let librarySearchPaths: [String]
    
    let extraCompileFlags: [String]
    let extraLinkFlags: [String]
    
    init(
        iconURL: URL? = nil,
        workspaceURL: URL,
        outputDirectoryURL: URL,
        sdkPath: String,
        dylibURL: URL,
        deploymentTarget: String,
        sdkVersion: String,
        swiftVersion: String? = nil,
        resourceDirectoryURL: URL,
        macroDirectoryURL: URL? = nil,
        frameworkSearchPaths: [String] = [],
        librarySearchPaths: [String] = [],
        extraCompileFlags: [String] = [],
        extraLinkFlags: [String] = []
    ) {
        self.iconURL = iconURL
        self.workspaceURL = workspaceURL
        self.outputDirectoryURL = outputDirectoryURL
        self.sdkPath = sdkPath
        self.dylibURL = dylibURL
        self.deploymentTarget = deploymentTarget
        self.sdkVersion = sdkVersion
        self.swiftVersion = swiftVersion
        self.resourceDirectoryURL = resourceDirectoryURL
        self.macroDirectoryURL = macroDirectoryURL
        self.frameworkSearchPaths = frameworkSearchPaths
        self.librarySearchPaths = librarySearchPaths
        self.extraCompileFlags = extraCompileFlags
        self.extraLinkFlags = extraLinkFlags
    }
}

// MARK: - Build Plan

struct IDEMultiTargetBuildPlan: Sendable {
    let projectID: UUID
    let projectName: String
    
    let sourceFiles: [IDEFile]
    let targets: [IDEBuildTarget]
    
    init(
        projectID: UUID,
        projectName: String,
        sourceFiles: [IDEFile],
        targets: [IDEBuildTarget]
    ) {
        self.projectID = projectID
        self.projectName = projectName
        self.sourceFiles = sourceFiles
        self.targets = targets
    }
    
    var applicationTarget: IDEBuildTarget? {
        targets.first { $0.kind == .application }
    }
    
    var extensionTargets: [IDEBuildTarget] {
        targets.filter { $0.kind == .extensions }
    }
}

// MARK: - Build Result

struct IDEMultiTargetBuildResult {
    let applicationURL: URL
    let extensionURLs: [URL]
    let ipaURL: URL
}

// MARK: - Errors

enum IDEMultiTargetBuildError: LocalizedError {
    case invalidTarget(String)
    case invalidBundleIdentifier(String)
    case invalidInfoPlist(String)
    case missingSource(String)
    case missingResource(String)
    case compileFailed(String, Int32)
    case linkFailed(String, Int32)
    case invalidProduct(String)
    case cancelled
    
    var errorDescription: String? {
        switch self {
        case .invalidTarget(let message):
            return "Invalid build target: \(message)"
            
        case .invalidBundleIdentifier(let value):
            return "Invalid Bundle Identifier: \(value)"
            
        case .invalidInfoPlist(let message):
            return "Invalid Info.plist: \(message)"
            
        case .missingSource(let path):
            return "Source file not found: \(path)"
            
        case .missingResource(let path):
            return "Resource not found: \(path)"
            
        case .compileFailed(let name, let code):
            return "Compile failed for \(name) (exit \(code))."
            
        case .linkFailed(let name, let code):
            return "Link failed for \(name) (exit \(code))."
            
        case .invalidProduct(let message):
            return "Invalid build product: \(message)"
            
        case .cancelled:
            return "Build cancelled."
        }
    }
}

// MARK: - Multi-Target Build Engine

enum IDEMultiTargetBuildEngine {
    
    private static let fm = FileManager.default
    private static func forwardDiagnostic(
        _ message: String,
        onLog: (String) -> Void
    ) {
        let value = message.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        
        guard !value.isEmpty else {
            return
        }
        
        let lower = value.lowercased()
        
        let isError =
        lower.contains("error:") ||
        lower.contains("fatal error:") ||
        lower.contains("undefined symbol") ||
        lower.contains("symbol(s) not found") ||
        lower.contains("linker command failed") ||
        lower.contains("failed")
        
        let isWarning =
        lower.contains("warning:")
        
        guard isError || isWarning else {
            return
        }
        
        onLog(
            "[MultiTarget] \(isError ? "ERROR" : "WARNING"): \(value)"
        )
    }
    // MARK: Mach-O Validation
    
    private static func validateMachO(
        at url: URL,
        expectedFileType: UInt32,
        targetName: String
    ) throws {
        let data = try Data(
            contentsOf: url,
            options: [.mappedIfSafe]
        )
        
        guard data.count >= 16 else {
            throw NSError(
                domain: "IDEMultiTargetBuild",
                code: 1001,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "\(targetName): Mach-O executable is too small."
                ]
            )
        }
        
        func readUInt32(
            at offset: Int,
            littleEndian: Bool
        ) throws -> UInt32 {
            guard offset >= 0, offset <= data.count - 4 else {
                throw NSError(
                    domain: "IDEMultiTargetBuild",
                    code: 1002,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "\(targetName): Invalid Mach-O header offset."
                    ]
                )
            }
            
            let b0 = UInt32(data[offset])
            let b1 = UInt32(data[offset + 1])
            let b2 = UInt32(data[offset + 2])
            let b3 = UInt32(data[offset + 3])
            
            if littleEndian {
                return b0
                | (b1 << 8)
                | (b2 << 16)
                | (b3 << 24)
            } else {
                return (b0 << 24)
                | (b1 << 16)
                | (b2 << 8)
                | b3
            }
        }
        
        let magic = try readUInt32(
            at: 0,
            littleEndian: true
        )
        
        let isLittleEndian: Bool
        
        switch magic {
        case 0xFEEDFACF:
            isLittleEndian = true
            
        case 0xCFFAEDFE:
            isLittleEndian = false
            
        default:
            throw NSError(
                domain: "IDEMultiTargetBuild",
                code: 1003,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "\(targetName): Invalid or unsupported Mach-O magic: \(String(format: "0x%08X", magic))."
                ]
            )
        }
        
        let actualFileType = try readUInt32(
            at: 12,
            littleEndian: isLittleEndian
        )
        
        guard actualFileType == expectedFileType else {
            let expected = String(
                format: "0x%08X",
                expectedFileType
            )
            
            let actual = String(
                format: "0x%08X",
                actualFileType
            )
            
            throw NSError(
                domain: "IDEMultiTargetBuild",
                code: 1004,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "\(targetName): Incorrect Mach-O file type. Expected \(expected), got \(actual)."
                ]
            )
        }
    }
    
    // MARK: Public Entry
    
    static func build(
        plan: IDEMultiTargetBuildPlan,
        configuration: IDEMultiTargetBuildConfiguration,
        onLog: @escaping (String) -> Void = { _ in },
        onProgress: @escaping (Double) -> Void = { _ in }
    ) throws -> IDEMultiTargetBuildResult {
        
        try validate(
            plan: plan,
            configuration: configuration
        )
        
        if Task.isCancelled {
            throw IDEMultiTargetBuildError.cancelled
        }
        
        try fm.createDirectory(
            at: configuration.outputDirectoryURL,
            withIntermediateDirectories: true
        )
        
        let allTargets = plan.targets
        
        let fileMap = Dictionary(
            uniqueKeysWithValues: plan.sourceFiles.map {
                ($0.id, $0)
            }
        )
        
        let totalCompileCount = allTargets.reduce(0) {
            total, target in
            
            total + target.sourceFileIDs.filter { id in
                guard let file = fileMap[id] else {
                    return false
                }
                
                return file.relativePath
                    .lowercased()
                    .hasSuffix(".swift")
            }.count
        }
        
        let totalSteps = max(
            1,
            totalCompileCount + allTargets.count + 2
        )
        
        var completedSteps = 0
        
        func advanceProgress() {
            completedSteps += 1
            
            let value = 0.05
            + Double(completedSteps)
            / Double(totalSteps) * 0.95
            
            onProgress(min(value, 1.0))
        }
        
        onProgress(0.0)
        onLog("[MultiTarget] Preparing")
        
        let session = try ToolchainSession(
            dylibURL: configuration.dylibURL,
            signDylib: nil,
            onLog: { message in
                forwardDiagnostic(
                    message,
                    onLog: onLog
                )
            }
        )
        
        if Task.isCancelled {
            throw IDEMultiTargetBuildError.cancelled
        }
        
        guard let applicationTarget = plan.applicationTarget else {
            throw IDEMultiTargetBuildError.invalidTarget(
                "Missing Main App Target."
            )
        }
        
        let applicationURL = try buildTarget(
            target: applicationTarget,
            plan: plan,
            configuration: configuration,
            session: session,
            onLog: onLog,
            onStepCompleted: advanceProgress
        )
        
        var extensionURLs: [URL] = []
        
        for target in plan.extensionTargets {
            
            if Task.isCancelled {
                throw IDEMultiTargetBuildError.cancelled
            }
            
            let extensionURL = try buildTarget(
                target: target,
                plan: plan,
                configuration: configuration,
                session: session,
                onLog: onLog,
                onStepCompleted: advanceProgress
            )
            
            extensionURLs.append(extensionURL)
        }
        
        if Task.isCancelled {
            throw IDEMultiTargetBuildError.cancelled
        }
        
        let plugInsURL = applicationURL
            .appendingPathComponent(
                "PlugIns",
                isDirectory: true
            )
        
        try fm.createDirectory(
            at: plugInsURL,
            withIntermediateDirectories: true
        )
        
        for extensionURL in extensionURLs {
            
            if Task.isCancelled {
                throw IDEMultiTargetBuildError.cancelled
            }
            
            let destinationURL = plugInsURL
                .appendingPathComponent(
                    extensionURL.lastPathComponent,
                    isDirectory: true
                )
            
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            
            try fm.copyItem(
                at: extensionURL,
                to: destinationURL
            )
        }
        
        advanceProgress()
        
        if Task.isCancelled {
            throw IDEMultiTargetBuildError.cancelled
        }
        
        onLog("[MultiTarget] Packaging IPA")
        
        let ipaURL = configuration.outputDirectoryURL
            .appendingPathComponent(
                "\(applicationTarget.name).ipa"
            )
        
        try packageIPA(
            applicationURL: applicationURL,
            ipaURL: ipaURL,
            expectedExtensionBundleIdentifiers: plan.targets
                .filter { $0.kind == .extensions }
                .map { $0.bundleIdentifier },
            onLog: { message in
                forwardDiagnostic(
                    message,
                    onLog: onLog
                )
            }
        )
        
        advanceProgress()
        
        onProgress(1.0)
        
        onLog("[MultiTarget] Build completed")
        
        return IDEMultiTargetBuildResult(
            applicationURL: applicationURL,
            extensionURLs: extensionURLs,
            ipaURL: ipaURL
        )
    }
    
    // MARK: Validation
    
    private static func validate(
        plan: IDEMultiTargetBuildPlan,
        configuration: IDEMultiTargetBuildConfiguration
    ) throws {
        
        let applications = plan.targets.filter {
            $0.kind == .application
        }
        
        guard applications.count == 1 else {
            throw IDEMultiTargetBuildError.invalidTarget(
                "Exactly one Main App Target is required."
            )
        }
        
        var bundleIdentifiers = Set<String>()
        var targetIDs = Set<UUID>()
        
        for target in plan.targets {
            
            guard targetIDs.insert(target.id).inserted else {
                throw IDEMultiTargetBuildError.invalidTarget(
                    "Duplicate Target ID: \(target.id)"
                )
            }
            
            guard isValidBundleIdentifier(
                target.bundleIdentifier
            ) else {
                throw IDEMultiTargetBuildError.invalidBundleIdentifier(
                    target.bundleIdentifier
                )
            }
            
            guard bundleIdentifiers.insert(
                target.bundleIdentifier
            ).inserted else {
                throw IDEMultiTargetBuildError.invalidTarget(
                    "Duplicate Bundle Identifier: \(target.bundleIdentifier)"
                )
            }
            
            guard !target.sourceFileIDs.isEmpty else {
                throw IDEMultiTargetBuildError.invalidTarget(
                    "\(target.name) has no source files."
                )
            }
            
            let plistData = Data(
                target.infoPlistContent.utf8
            )
            
            guard
                let plist = try? PropertyListSerialization.propertyList(
                    from: plistData,
                    options: [],
                    format: nil
                ),
                let dictionary = plist as? [String: Any]
            else {
                throw IDEMultiTargetBuildError.invalidInfoPlist(
                    "\(target.name)"
                )
            }
            
            if target.kind == .extensions {
                guard dictionary["NSExtension"] is [String: Any] else {
                    throw IDEMultiTargetBuildError.invalidInfoPlist(
                        "\(target.name) is missing NSExtension."
                    )
                }
            }
            
            for resource in target.resources {
                try validateRelativePath(
                    resource.sourceRelativePath
                )
                
                try validateRelativePath(
                    resource.destinationRelativePath
                )
            }
        }
        
        guard fm.fileExists(
            atPath: configuration.sdkPath
        ) else {
            throw IDEMultiTargetBuildError.invalidTarget(
                "SDK not found."
            )
        }
        
        guard fm.fileExists(
            atPath: configuration.dylibURL.path
        ) else {
            throw IDEMultiTargetBuildError.invalidTarget(
                "Toolchain dylib not found."
            )
        }
        
        guard fm.fileExists(
            atPath: configuration.resourceDirectoryURL.path
        ) else {
            throw IDEMultiTargetBuildError.invalidTarget(
                "Swift Resource Directory not found."
            )
        }
    }
    
    private static func isValidBundleIdentifier(
        _ value: String
    ) -> Bool {
        
        let pattern = #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#
        
        return value.range(
            of: pattern,
            options: .regularExpression
        ) != nil
    }
    
    private static func validateRelativePath(
        _ path: String
    ) throws {
        
        let components = path
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
        
        guard
            !path.isEmpty,
            !path.hasPrefix("/"),
            !components.contains("..")
        else {
            throw IDEMultiTargetBuildError.invalidTarget(
                "Unsafe relative path: \(path)"
            )
        }
    }
    
    // MARK: Build Target
    
    private static func buildTarget(
        target: IDEBuildTarget,
        plan: IDEMultiTargetBuildPlan,
        configuration: IDEMultiTargetBuildConfiguration,
        session: ToolchainSession,
        onLog: @escaping (String) -> Void,
        onStepCompleted: @escaping () -> Void
    ) throws -> URL {
        
        let targetRootURL = configuration.outputDirectoryURL
            .appendingPathComponent(
                target.id.uuidString,
                isDirectory: true
            )
        
        let objectDirectoryURL = targetRootURL
            .appendingPathComponent(
                "Objects",
                isDirectory: true
            )
        
        let productDirectoryURL = targetRootURL
            .appendingPathComponent(
                "Product",
                isDirectory: true
            )
        
        try fm.createDirectory(
            at: objectDirectoryURL,
            withIntermediateDirectories: true
        )
        
        try fm.createDirectory(
            at: productDirectoryURL,
            withIntermediateDirectories: true
        )
        
        let executableName = sanitizedName(target.name)
        
        let productName = target.name
        + (target.kind == .application ? ".app" : ".appex")
        
        let productURL = productDirectoryURL
            .appendingPathComponent(
                productName,
                isDirectory: true
            )
        
        if fm.fileExists(atPath: productURL.path) {
            try fm.removeItem(at: productURL)
        }
        
        try fm.createDirectory(
            at: productURL,
            withIntermediateDirectories: true
        )
        
        // MARK: Resolve Sources
        
        let fileMap = Dictionary(
            uniqueKeysWithValues: plan.sourceFiles.map {
                ($0.id, $0)
            }
        )
        
        var sourceURLs: [URL] = []
        
        for fileID in target.sourceFileIDs {
            
            guard let file = fileMap[fileID] else {
                throw IDEMultiTargetBuildError.missingSource(
                    fileID.uuidString
                )
            }
            
            let sourceURL = configuration.workspaceURL
                .appendingPathComponent(
                    file.relativePath
                )
                .standardizedFileURL
            
            guard fm.fileExists(
                atPath: sourceURL.path
            ) else {
                throw IDEMultiTargetBuildError.missingSource(
                    sourceURL.path
                )
            }
            
            guard sourceURL.pathExtension.lowercased() == "swift" else {
                continue
            }
            
            sourceURLs.append(sourceURL)
        }
        
        guard !sourceURLs.isEmpty else {
            throw IDEMultiTargetBuildError.invalidTarget(
                "\(target.name) has no Swift source files."
            )
        }
        
        let sourcePaths = sourceURLs.map(\.path)
        
        // MARK: Compile
        
        onLog(
            "[MultiTarget] Compiling target \(target.name) (\(sourceURLs.map { $0.lastPathComponent }.joined(separator: ", ")))"
        )
        
        var objectURLs: [URL] = []
        
        let moduleCacheURL = targetRootURL
            .appendingPathComponent(
                "ModuleCache",
                isDirectory: true
            )
        
        try fm.createDirectory(
            at: moduleCacheURL,
            withIntermediateDirectories: true
        )
        
        for sourceURL in sourceURLs {
            
            if Task.isCancelled {
                throw IDEMultiTargetBuildError.cancelled
            }
            
            let objectURL = objectDirectoryURL
                .appendingPathComponent(
                    UUID().uuidString + ".o"
                )
            
            let result = BuildWorker.invokeCompile(
                session: session,
                moduleName: executableName,
                sourcePath: sourceURL.path,
                sourcePaths: sourcePaths,
                objectPath: objectURL.path,
                sdkPath: configuration.sdkPath,
                deploymentTarget: configuration.deploymentTarget,
                swiftVersion: configuration.swiftVersion,
                resourceDirPath: configuration.resourceDirectoryURL.path,
                macroDirectoryURL: configuration.macroDirectoryURL,
                headerSearchPaths: [],
                moduleCachePath: moduleCacheURL.path,
                frameworkSearchPaths: configuration.frameworkSearchPaths,
                extraCompileFlags: configuration.extraCompileFlags,
                log: { message in
                    forwardDiagnostic(
                        message,
                        onLog: onLog
                    )
                }
            )
            
            guard result == 0,
                  fm.fileExists(atPath: objectURL.path) else {
                throw IDEMultiTargetBuildError.compileFailed(
                    sourceURL.lastPathComponent,
                    result
                )
            }
            
            objectURLs.append(objectURL)
            
            onStepCompleted()
        }
        
        // MARK: Link
        
        if Task.isCancelled {
            throw IDEMultiTargetBuildError.cancelled
        }
        
        onLog(
            "[MultiTarget] Linking \(target.name)"
        )
        
        let binaryURL = productURL
            .appendingPathComponent(executableName)
        
        let resolvedEntrySymbol: String
        
        switch target.kind {
        case .application:
            resolvedEntrySymbol = "_main"
            
        case .extensions:
            resolvedEntrySymbol = "_NSExtensionMain"
        }
        
        let linkResult = BuildWorker.invokeLink(
            session: session,
            objectPaths: objectURLs.map(\.path),
            outputPath: binaryURL.path,
            sdkPath: configuration.sdkPath,
            deploymentTarget: configuration.deploymentTarget,
            sdkVersion: configuration.sdkVersion,
            entrySymbol: resolvedEntrySymbol,
            frameworkSearchPaths: configuration.frameworkSearchPaths,
            librarySearchPaths: configuration.librarySearchPaths,
            extraLinkFlags: configuration.extraLinkFlags,
            isBundle: false,
            log: { message in
                forwardDiagnostic(
                    message,
                    onLog: onLog
                )
            }
        )
        
        guard linkResult == 0,
              fm.fileExists(atPath: binaryURL.path) else {
            throw IDEMultiTargetBuildError.linkFailed(
                target.name,
                linkResult
            )
        }
        
        // MARK: Mach-O Validation
        
        try validateMachO(
            at: binaryURL,
            expectedFileType: 0x2,
            targetName: target.name
        )
        
        try fm.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: binaryURL.path
        )
        
        onStepCompleted()
        
        // MARK: App Icon
        
        var hasAppIcon = false
        
        if target.kind == .application,
           let iconURL = configuration.iconURL,
           fm.fileExists(atPath: iconURL.path) {
            
            let iconData = try Data(contentsOf: iconURL)
            
            guard !iconData.isEmpty else {
                throw IDEMultiTargetBuildError.invalidProduct(
                    "App Icon is empty."
                )
            }
            
            let destinationURL = productURL
                .appendingPathComponent("AppIcon.png")
            
            try iconData.write(
                to: destinationURL,
                options: .atomic
            )
            
            hasAppIcon = true
        }
        
        // MARK: Info.plist
        
        let plistURL = productURL
            .appendingPathComponent("Info.plist")
        
        let plistData = try makeInfoPlist(
            target: target,
            executableName: executableName,
            hasAppIcon: hasAppIcon
        )
        
        try plistData.write(
            to: plistURL,
            options: .atomic
        )
        
        // MARK: Resources
        
        try copyResources(
            target: target,
            configuration: configuration,
            productURL: productURL
        )
        
        return productURL
    }
    
    // MARK: Info.plist
    
    private static func makeInfoPlist(
        target: IDEBuildTarget,
        executableName: String,
        hasAppIcon:Bool
    ) throws -> Data {
        
        let rawContent = target.infoPlistContent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        var dictionary: [String: Any] = [:]
        
        if !rawContent.isEmpty,
           let data = rawContent.data(using: .utf8),
           let parsed = try? PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
           ) as? [String: Any] {
            dictionary = parsed
        }
        
        dictionary["CFBundleIdentifier"] = target.bundleIdentifier
        dictionary["CFBundleExecutable"] = executableName
        dictionary["CFBundleName"] = target.name
        dictionary["CFBundleDisplayName"] = target.name
        
        dictionary["CFBundlePackageType"] =
        target.kind == .application ? "APPL" : "XPC!"
        if target.kind == .application,
           hasAppIcon {
            dictionary["CFBundleIconFile"] = "AppIcon"
        }
        if dictionary["CFBundleInfoDictionaryVersion"] == nil {
            dictionary["CFBundleInfoDictionaryVersion"] = "6.0"
        }
        
        if dictionary["CFBundleShortVersionString"] == nil {
            dictionary["CFBundleShortVersionString"] = "1.0"
        }
        
        if dictionary["CFBundleVersion"] == nil {
            dictionary["CFBundleVersion"] = "1"
        }
        
        if target.kind == .application {
            
            if dictionary["LSRequiresIPhoneOS"] == nil {
                dictionary["LSRequiresIPhoneOS"] = true
            }
            
        } else {
            
            guard var extensionDictionary =
                    dictionary["NSExtension"] as? [String: Any] else {
                throw IDEMultiTargetBuildError.invalidTarget(
                    "Extension \(target.name) is missing NSExtension."
                )
            }
            
            guard let extensionPoint =
                    extensionDictionary["NSExtensionPointIdentifier"] as? String,
                  !extensionPoint.isEmpty else {
                throw IDEMultiTargetBuildError.invalidTarget(
                    "Extension \(target.name) is missing NSExtensionPointIdentifier."
                )
            }
            
            dictionary["NSExtension"] = extensionDictionary
        }
        
        return try PropertyListSerialization.data(
            fromPropertyList: dictionary,
            format: .xml,
            options: 0
        )
    }
    
    // MARK: Resource Copy
    
    private static func copyResources(
        target: IDEBuildTarget,
        configuration: IDEMultiTargetBuildConfiguration,
        productURL: URL
    ) throws {
        
        for resource in target.resources {
            
            try validateRelativePath(
                resource.sourceRelativePath
            )
            
            try validateRelativePath(
                resource.destinationRelativePath
            )
            
            let sourceURL = configuration.workspaceURL
                .appendingPathComponent(
                    resource.sourceRelativePath
                )
                .standardizedFileURL
            
            guard fm.fileExists(
                atPath: sourceURL.path
            ) else {
                throw IDEMultiTargetBuildError.missingResource(
                    sourceURL.path
                )
            }
            
            let destinationURL = productURL
                .appendingPathComponent(
                    resource.destinationRelativePath
                )
                .standardizedFileURL
            
            guard destinationURL.path.hasPrefix(
                productURL.standardizedFileURL.path + "/"
            ) else {
                throw IDEMultiTargetBuildError.invalidTarget(
                    "Resource destination escapes product directory."
                )
            }
            
            try fm.createDirectory(
                at: destinationURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            
            try fm.copyItem(
                at: sourceURL,
                to: destinationURL
            )
        }
    }
    
    // MARK: IPA Packaging
    
    private static func packageIPA(
        applicationURL: URL,
        ipaURL: URL,
        expectedExtensionBundleIdentifiers: [String],
        onLog: (String) -> Void
    ) throws {
        
        // MARK: Validate Main App
        
        let rootURL = applicationURL.standardizedFileURL
        
        guard rootURL.pathExtension.lowercased() == "app" else {
            throw IDEMultiTargetBuildError.invalidProduct(
                "Main product must be an .app bundle."
            )
        }
        
        func readBundleInfo(
            at bundleURL: URL
        ) throws -> [String: Any] {
            
            let infoURL = bundleURL.appendingPathComponent("Info.plist")
            
            let values = try infoURL.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            )
            
            guard values.isRegularFile == true,
                  values.isSymbolicLink != true else {
                throw IDEMultiTargetBuildError.invalidProduct(
                    "Missing or invalid Info.plist: \(bundleURL.path)"
                )
            }
            
            let data = try Data(contentsOf: infoURL)
            
            guard let dictionary = try PropertyListSerialization
                .propertyList(
                    from: data,
                    options: [],
                    format: nil
                ) as? [String: Any] else {
                throw IDEMultiTargetBuildError.invalidProduct(
                    "Invalid Info.plist: \(bundleURL.path)"
                )
            }
            
            return dictionary
        }
        
        func validateBundle(
            _ bundleURL: URL,
            isMainApp: Bool
        ) throws -> (URL, String) {
            
            let dictionary = try readBundleInfo(at: bundleURL)
            
            guard let executableName =
                    dictionary["CFBundleExecutable"] as? String,
                  !executableName.isEmpty,
                  executableName == URL(fileURLWithPath: executableName)
                .lastPathComponent,
                  executableName != ".",
                  executableName != ".." else {
                throw IDEMultiTargetBuildError.invalidProduct(
                    "Invalid CFBundleExecutable: \(bundleURL.path)"
                )
            }
            
            guard let bundleIdentifier =
                    dictionary["CFBundleIdentifier"] as? String,
                  !bundleIdentifier.isEmpty else {
                throw IDEMultiTargetBuildError.invalidProduct(
                    "Missing CFBundleIdentifier: \(bundleURL.path)"
                )
            }
            
            if isMainApp {
                
                guard dictionary["CFBundlePackageType"] as? String == "APPL" else {
                    throw IDEMultiTargetBuildError.invalidProduct(
                        "Main App has an invalid CFBundlePackageType."
                    )
                }
                
            } else if bundleURL.pathExtension.lowercased() == "appex" {
                
                guard dictionary["CFBundlePackageType"] as? String == "XPC!" else {
                    throw IDEMultiTargetBuildError.invalidProduct(
                        "Extension must use CFBundlePackageType XPC!: \(bundleURL.path)"
                    )
                }
                
                guard let extensionDictionary =
                        dictionary["NSExtension"] as? [String: Any],
                      let extensionPoint =
                        extensionDictionary["NSExtensionPointIdentifier"] as? String,
                      !extensionPoint.isEmpty else {
                    throw IDEMultiTargetBuildError.invalidProduct(
                        "Extension is missing NSExtensionPointIdentifier: \(bundleURL.path)"
                    )
                }
            }
            
            let executableURL = bundleURL
                .appendingPathComponent(executableName)
                .standardizedFileURL
            
            let bundlePath = bundleURL.standardizedFileURL.path
            let executablePath = executableURL.path
            
            guard executablePath.hasPrefix(bundlePath + "/") else {
                throw IDEMultiTargetBuildError.invalidProduct(
                    "Executable escapes bundle directory: \(executableName)"
                )
            }
            
            let executableValues = try executableURL.resourceValues(
                forKeys: [
                    .isRegularFileKey,
                    .isSymbolicLinkKey
                ]
            )
            
            guard executableValues.isRegularFile == true,
                  executableValues.isSymbolicLink != true else {
                throw IDEMultiTargetBuildError.invalidProduct(
                    "Bundle executable is missing or invalid: \(executableURL.path)"
                )
            }
            
            let executableData = try Data(contentsOf: executableURL)
            
            guard !executableData.isEmpty else {
                throw IDEMultiTargetBuildError.invalidProduct(
                    "Bundle executable is empty: \(executableURL.path)"
                )
            }
            
            return (executableURL, bundleIdentifier)
        }
        
        // MARK: Collect Bundles and Files
        
        var bundleURLs: [URL] = [rootURL]
        var regularFiles: [URL] = []
        var directoryURLs: [URL] = []
        
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [
                .isDirectoryKey,
                .isRegularFileKey,
                .isSymbolicLinkKey
            ],
            options: []
        ) else {
            throw IDEMultiTargetBuildError.invalidProduct(
                "Unable to enumerate Main App."
            )
        }
        
        let rootPath = rootURL.path
        
        while let fileURL = enumerator.nextObject() as? URL {
            
            if Task.isCancelled {
                throw IDEMultiTargetBuildError.cancelled
            }
            
            let values = try fileURL.resourceValues(
                forKeys: [
                    .isDirectoryKey,
                    .isRegularFileKey,
                    .isSymbolicLinkKey
                ]
            )
            
            guard values.isSymbolicLink != true else {
                throw IDEMultiTargetBuildError.invalidProduct(
                    "Symbolic links are not supported: \(fileURL.path)"
                )
            }
            
            let relativePath = String(
                fileURL.standardizedFileURL.path
                    .dropFirst(rootPath.count + 1)
            )
            
            let components = relativePath.split(separator: "/")
            
            // Ignore stale signing material.
            
            if components.contains("_CodeSignature")
                || fileURL.lastPathComponent == "embedded.mobileprovision"
                || fileURL.lastPathComponent == "CodeResources" {
                
                if values.isDirectory == true {
                    enumerator.skipDescendants()
                }
                
                continue
            }
            
            if values.isDirectory == true {
                
                directoryURLs.append(fileURL.standardizedFileURL)
                
                let ext = fileURL.pathExtension.lowercased()
                
                if ext == "appex" || ext == "framework" {
                    bundleURLs.append(fileURL.standardizedFileURL)
                }
                
                continue
            }
            
            guard values.isRegularFile == true else {
                continue
            }
            
            // Never package compiler source or intermediate files.
            
            let forbiddenExtensions: Set<String> = [
                "swift",
                "o",
                "d",
                "dia",
                "swiftmodule",
                "swiftdoc",
                "swiftsourceinfo",
                "pcm",
                "pch"
            ]
            
            if forbiddenExtensions.contains(
                fileURL.pathExtension.lowercased()
            ) {
                onLog(
                    "[MultiTarget] Excluded build artifact: \(relativePath)"
                )
                continue
            }
            
            regularFiles.append(fileURL.standardizedFileURL)
        }
        
        // MARK: Validate Bundle Executables
        
        var executablePaths = Set<String>()
        var discoveredExtensionBundleIDs = Set<String>()
        
        for bundleURL in bundleURLs {
            
            if Task.isCancelled {
                throw IDEMultiTargetBuildError.cancelled
            }
            
            let isMainApp = bundleURL.standardizedFileURL == rootURL
            
            let (executableURL, bundleIdentifier) = try validateBundle(
                bundleURL,
                isMainApp: isMainApp
            )
            
            executablePaths.insert(executableURL.path)
            
            if bundleURL.pathExtension.lowercased() == "appex" {
                
                let relativePath = String(
                    bundleURL.path.dropFirst(rootPath.count + 1)
                )
                
                guard relativePath.hasPrefix("PlugIns/"),
                      relativePath.dropFirst("PlugIns/".count)
                    .contains("/") == false else {
                    throw IDEMultiTargetBuildError.invalidProduct(
                        "Extension must be directly embedded in PlugIns/: \(relativePath)"
                    )
                }
                
                guard discoveredExtensionBundleIDs.insert(
                    bundleIdentifier
                ).inserted else {
                    throw IDEMultiTargetBuildError.invalidProduct(
                        "Duplicate Extension Bundle Identifier: \(bundleIdentifier)"
                    )
                }
                
                onLog(
                    "[MultiTarget] Validated Extension: \(bundleIdentifier)"
                )
            }
        }
        
        // MARK: Verify Expected Extensions
        
        let expectedIDs = Set(expectedExtensionBundleIdentifiers)
        
        guard expectedIDs.count == expectedExtensionBundleIdentifiers.count else {
            throw IDEMultiTargetBuildError.invalidProduct(
                "Duplicate Extension Bundle Identifiers in build targets."
            )
        }
        
        guard discoveredExtensionBundleIDs == expectedIDs else {
            
            let missing = expectedIDs.subtracting(
                discoveredExtensionBundleIDs
            )
            
            let unexpected = discoveredExtensionBundleIDs.subtracting(
                expectedIDs
            )
            
            throw IDEMultiTargetBuildError.invalidProduct(
                "Embedded Extensions do not match build targets. Missing: \(missing.sorted()), Unexpected: \(unexpected.sorted())"
            )
        }
        
        // Standalone dynamic libraries are executable code too.
        
        for fileURL in regularFiles where
        fileURL.pathExtension.lowercased() == "dylib" {
            
            executablePaths.insert(fileURL.path)
        }
        
        // MARK: Create IPA Archive
        
        var archive = ZIPArchiveWriter()
        
        let appArchivePath = "Payload/\(rootURL.lastPathComponent)"
        
        archive.addDirectory(
            archivePath: "Payload"
        )
        
        archive.addDirectory(
            archivePath: appArchivePath
        )
        
        // Add all nested directories explicitly.
        
        for directoryURL in directoryURLs {
            
            let relativePath = String(
                directoryURL.path.dropFirst(rootPath.count + 1)
            )
            
            archive.addDirectory(
                archivePath: "\(appArchivePath)/\(relativePath)"
            )
        }
        
        // Add regular files.
        
        for fileURL in regularFiles {
            
            if Task.isCancelled {
                throw IDEMultiTargetBuildError.cancelled
            }
            
            let relativePath = String(
                fileURL.path.dropFirst(rootPath.count + 1)
            )
            
            let archivePath = "\(appArchivePath)/\(relativePath)"
            
            let data = try Data(contentsOf: fileURL)
            
            guard !data.isEmpty || fileURL.lastPathComponent == "Info.plist" else {
                throw IDEMultiTargetBuildError.invalidProduct(
                    "Unexpected empty file: \(relativePath)"
                )
            }
            
            let unixMode: UInt16 =
            executablePaths.contains(fileURL.path)
            ? 0o755
            : 0o644
            
            archive.addFile(
                archivePath: archivePath,
                data: data,
                unixMode: unixMode
            )
        }
        
        // MARK: Validate Archive
        
        guard !regularFiles.isEmpty else {
            throw IDEMultiTargetBuildError.invalidProduct(
                "Main App contains no files."
            )
        }
        
        let data = archive.finalize()
        
        guard archive.error == nil,
              !data.isEmpty else {
            throw IDEMultiTargetBuildError.invalidProduct(
                archive.error ?? "Failed to finalize IPA archive."
            )
        }
        
        // MARK: Write IPA
        
        if fm.fileExists(atPath: ipaURL.path) {
            try fm.removeItem(at: ipaURL)
        }
        
        try fm.createDirectory(
            at: ipaURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        
        try data.write(
            to: ipaURL,
            options: .atomic
        )
        
        guard fm.fileExists(atPath: ipaURL.path),
              (try ipaURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0 else {
            throw IDEMultiTargetBuildError.invalidProduct(
                "IPA archive was not written correctly."
            )
        }
        
        onLog(
            "[MultiTarget] Validated Main App executable."
        )
        
        onLog(
            "[MultiTarget] Validated \(discoveredExtensionBundleIDs.count) Extension(s)."
        )
        
        onLog(
            "[MultiTarget] IPA exported: \(ipaURL.lastPathComponent) (\(data.count) bytes)"
        )
    }
    
    // MARK: Helpers
    
    private static func sanitizedName(
        _ value: String
    ) -> String {
        
        let result = value.filter {
            $0.isLetter || $0.isNumber || $0 == "_"
        }
        
        return result.isEmpty ? "AppTarget" : result
    }
}

extension IDEFile: @unchecked Sendable {}
