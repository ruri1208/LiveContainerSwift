import SwiftUI
import Foundation
import Combine
import CryptoKit
import Darwin
import UIKit
enum BuildWorker {
    
    static 
    func execute(
        input: BuildInput,
        continuation: AsyncStream<BuildEvent>.Continuation
    ) -> BuildResult {
        
        let fm = FileManager.default
        
        func log(_ message: String) {
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            
            let lower = trimmed.lowercased()
            
            // Hide compiler internal messages.
            if lower.contains("[frontend] starting compilation") {
                return
            }
            
            // Hide ordinary warnings.
            if lower.contains("[warning]") ||
                lower.contains("warning:") {
                return
            }
            
            // Hide redundant toolchain information.
            if lower.contains("starting macro dylib signing") ||
                lower.contains("starting background build worker") {
                return
            }
            
            continuation.yield(.log(trimmed))
        }
        
        func progress(_ value: Double) {
            continuation.yield(.progress(value))
        }
        
        func failure(
            _ summary: String,
            objectFiles: [URL] = [],
            binaryURL: URL? = nil
        ) -> BuildResult {
            BuildResult(
                success: false,
                mode: input.mode,
                objectFiles: objectFiles,
                binaryURL: binaryURL,
                ipaURL: nil,
                summary: summary
            )
        }
        
        func cancelled(
            objectFiles: [URL] = [],
            binaryURL: URL? = nil
        ) -> BuildResult {
            log("[Build] Aborted.")
            
            return failure(
                "Cancelled",
                objectFiles: objectFiles,
                binaryURL: binaryURL
            )
        }
        
        progress(0.05)
        
        
        log("[Build] Preparing \(input.projectName)")
        
        if let swiftVersion = input.swiftVersion,
           !swiftVersion.isEmpty {
            log("Requested Swift language version: \(swiftVersion)")
        }
        
        // MARK: ResourceDir Scan
        
        var resourceDirPath: String?
        let headerSearchPaths: [String] = []
        
        if let resourceURL = input.resourceDirectoryURL {
            
            if Task.isCancelled {
                return cancelled()
            }
            
            do {
                let scanResult = try ResourceHeaderScanner.scan(
                    resourceDir: resourceURL,
                    fileManager: fm
                )
                
                resourceDirPath = resourceURL.standardizedFileURL.path
                
                log("ResourceDir: \(resourceDirPath ?? "")")
                log("Clang resource include: \(scanResult.includeRoot.path)")
                log("ResourceDir headers discovered: \(scanResult.headerCount)")
                log("ResourceDir module maps discovered: \(scanResult.moduleMapCount)")
                log("Additional Clang header search directories: 0")
                
                if scanResult.headerCount == 0,
                   scanResult.moduleMapCount == 0 {
                    log("[Warning] No headers or module maps were found under ResourceDir/clang/include.")
                }
                
            } catch {
                log("[Error] ResourceDir scan failed: \(error.localizedDescription)")
                return failure("ResourceDir scan failed")
            }
            
        } else {
            log("[Warning] ResourceDir is not configured. Clang resource headers will not be added.")
        }
        
        if Task.isCancelled {
            return cancelled()
        }
        
        // MARK: Load Toolchain
        
        log(
            "Preparing toolchain dylib: \(input.dylibURL.lastPathComponent)"
        )
        
        let session: ToolchainSession
        
        do {
            session = try ToolchainSession(
                dylibURL: input.dylibURL,
                signDylib: nil,
                onLog: log
            )
        } catch {
            log("[Error] \(error.localizedDescription)")
            return failure("Toolchain load failed")
        }
        
        let logTailer = ToolchainLogTailer(
            fileURL: session.logFileURL,
            continuation: continuation
        )
        
        // Toolchain logs are still exported to toolchain-latest.log.
        // Do not stream raw compiler output into the build UI.
        
        // MARK: Export Toolchain Log
        
        defer {
            
            logTailer.stopAndFlush()
            
            let documentsURL = fm.urls(
                for: .documentDirectory,
                in: .userDomainMask
            ).first
            
            if let documentsURL {
                
                let logsDirectory = documentsURL
                    .appendingPathComponent(
                        "IDEWorkspace",
                        isDirectory: true
                    )
                    .appendingPathComponent(
                        "Logs",
                        isDirectory: true
                    )
                
                do {
                    try fm.createDirectory(
                        at: logsDirectory,
                        withIntermediateDirectories: true
                    )
                    
                    let destinationURL = logsDirectory
                        .appendingPathComponent(
                            "toolchain-latest.log"
                        )
                    
                    if fm.fileExists(
                        atPath: session.logFileURL.path
                    ) {
                        
                        if fm.fileExists(
                            atPath: destinationURL.path
                        ) {
                            try fm.removeItem(
                                at: destinationURL
                            )
                        }
                        
                        try fm.copyItem(
                            at: session.logFileURL,
                            to: destinationURL
                        )
                        
                        log(
                            "[Build] Toolchain log exported: \(destinationURL.path)"
                        )
                        
                    } else {
                        log(
                            "[Warning] Toolchain log file does not exist."
                        )
                    }
                    
                } catch {
                    log(
                        "[Warning] Failed to export Toolchain log: \(error.localizedDescription)"
                    )
                }
                
            } else {
                log(
                    "[Warning] Documents directory is unavailable."
                )
            }
            
            session.unload()
            
            log("Unloaded \(input.dylibURL.lastPathComponent).")
        }
        
        if Task.isCancelled {
            return cancelled()
        }
        
        // MARK: Prepare Directories
        
        let outDir = input.outputDirectory
        
        let objDir = outDir.appendingPathComponent(
            "Objects",
            isDirectory: true
        )
        
        let moduleCacheURL = URL(
            fileURLWithPath:
                input.moduleCachePath
            ?? outDir.appendingPathComponent(
                "ModuleCache",
                isDirectory: true
            ).path
        )
        
        do {
            if fm.fileExists(atPath: objDir.path) {
                try fm.removeItem(at: objDir)
            }
            
            try fm.createDirectory(
                at: objDir,
                withIntermediateDirectories: true
            )
            
            try fm.createDirectory(
                at: moduleCacheURL,
                withIntermediateDirectories: true
            )
            
        } catch {
            log("[Error] Failed to prepare build directories: \(error.localizedDescription)")
            return failure("Build directory error")
        }
        
        // MARK: Collect Swift Sources
        
        let swiftFiles = input.files.filter {
            $0.name.lowercased().hasSuffix(".swift")
        }
        
        guard !swiftFiles.isEmpty else {
            log("[Error] No .swift source files found in project.")
            return failure("No Swift files")
        }
        
        let execName = sanitizedExecutableName(
            from: input.projectName
        )
        
        let sourcePaths = swiftFiles.map {
            $0.url.path
        }
        
        log("Swift source files discovered: \(swiftFiles.count)")
        log("Compilation mode: Multi-file primary-file compilation")
        
        // MARK: Compile
        
        var objectFiles: [URL] = []
        
        let totalFiles = Double(swiftFiles.count)
        
        for (index, file) in swiftFiles.enumerated() {
            
            if Task.isCancelled {
                return cancelled(objectFiles: objectFiles)
            }
            
            let objURL = objDir.appendingPathComponent(
                "\(file.id.uuidString).o"
            )
            
            log(
                "[Build] Compiling \(file.name) (\(index + 1)/\(swiftFiles.count))"
            )
            
            let compileCode = invokeCompile(
                session: session,
                moduleName: execName,
                sourcePath: file.url.path,
                sourcePaths: sourcePaths,
                objectPath: objURL.path,
                sdkPath: input.sdkPath,
                deploymentTarget: input.deploymentTarget,
                swiftVersion: input.swiftVersion,
                resourceDirPath: resourceDirPath,
                macroDirectoryURL: input.macroDirectoryURL,
                headerSearchPaths: headerSearchPaths,
                moduleCachePath: moduleCacheURL.path,
                frameworkSearchPaths: input.frameworkSearchPaths,
                extraCompileFlags: input.extraCompileFlags,
                log: { message in
                    log(message)
                }
            )
            
            guard compileCode == 0,
                  fm.fileExists(atPath: objURL.path) else {
                
                log(
                    "[Error] Compile failed for \(file.name) (exit=\(compileCode))."
                )
                
                return failure(
                    "Compile failed",
                    objectFiles: objectFiles
                )
            }
            
            objectFiles.append(objURL)
            
            progress(
                0.1 + (0.45 * (Double(index + 1) / totalFiles))
            )
        }
        
        if Task.isCancelled {
            return cancelled(objectFiles: objectFiles)
        }
        
        log("All \(objectFiles.count) object files compiled successfully.")
        
        // MARK: Link
        
        progress(0.6)
        
        let linkedBinaryURL = outDir.appendingPathComponent(execName)
        
        log("[Build] Linking")
        
        let linkCode = invokeLink(
            session: session,
            objectPaths: objectFiles.map(\.path),
            outputPath: linkedBinaryURL.path,
            sdkPath: input.sdkPath,
            deploymentTarget: input.deploymentTarget,
            sdkVersion: input.sdkVersion,
            entrySymbol: input.entrySymbol,
            frameworkSearchPaths: input.frameworkSearchPaths,
            librarySearchPaths: input.librarySearchPaths,
            extraLinkFlags: input.extraLinkFlags, log: { message in
                log(message)
            }
        )
        
        guard linkCode == 0,
              fm.fileExists(atPath: linkedBinaryURL.path) else {
            
            log("[Error] Link failed (exit=\(linkCode)).")
            
            return failure(
                "Link failed",
                objectFiles: objectFiles
            )
        }
        
        try? fm.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: linkedBinaryURL.path
        )
        
        progress(0.78)
        
        
        
        if Task.isCancelled {
            return cancelled(
                objectFiles: objectFiles,
                binaryURL: linkedBinaryURL
            )
        }
        
        // MARK: Package IPA
        
        log("[Build] Packaging IPA")
        
        let appBundlePrefix = "Payload/\(execName).app"
        
        let ipaURL = outDir.appendingPathComponent(
            "\(execName).ipa"
        )
        
        do {
            let binaryData = try Data(
                contentsOf: linkedBinaryURL
            )
            
            let plistData = resolvedInfoPlistData(
                projectName: input.projectName,
                bundleIdentifier: input.bundleIdentifier,
                infoPlistContent: input.infoPlistContent,
                iconExists: fm.fileExists(atPath: input.iconURL.path),
                executableName: execName,
                deploymentTarget: input.deploymentTarget
            )
            
            var zip = ZIPArchiveWriter()
            
            zip.addFile(
                archivePath: "\(appBundlePrefix)/\(execName)",
                data: binaryData,
                unixMode: 0o755
            )
            
            zip.addFile(
                archivePath: "\(appBundlePrefix)/Info.plist",
                data: plistData,
                unixMode: 0o644
            )
            
            if fm.fileExists(atPath: input.iconURL.path) {
                
                let iconData = try Data(
                    contentsOf: input.iconURL
                )
                
                zip.addFile(
                    archivePath: "\(appBundlePrefix)/AppIcon.png",
                    data: iconData,
                    unixMode: 0o644
                )
                
                log("Included AppIcon.png in \(execName).app")
            }
            
            if Task.isCancelled {
                return cancelled(
                    objectFiles: objectFiles,
                    binaryURL: linkedBinaryURL
                )
            }
            
            let ipaData = zip.finalize()
            
            if fm.fileExists(atPath: ipaURL.path) {
                try fm.removeItem(at: ipaURL)
            }
            
            try ipaData.write(
                to: ipaURL,
                options: .atomic
            )
            
            progress(1.0)
            
            log(
                "Archive IPA created at: \(ipaURL.path) (\(ipaData.count) bytes)"
            )
            
            continuation.yield(
                .ipaCreated(ipaURL, ipaData.count)
            )
            
            return BuildResult(
                success: true,
                mode: input.mode,
                objectFiles: objectFiles,
                binaryURL: linkedBinaryURL,
                ipaURL: ipaURL,
                summary: input.mode == .build ? "Ready to install and launch" : "IPA archived"
            )
            
        } catch {
            log("[Error] Archive IPA failed: \(error.localizedDescription)")
            
            return failure(
                "Archive failed",
                objectFiles: objectFiles,
                binaryURL: linkedBinaryURL
            )
        }
    }
    
    
    
    
    // MARK: SDK Version
    
    static func detectSDKVersion(
        from sdkPath: String
    ) -> String? {
        
        let settingsURL = URL(
            fileURLWithPath: sdkPath
        ).appendingPathComponent("SDKSettings.plist")
        
        guard let data = try? Data(contentsOf: settingsURL),
              let plist = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
              ) as? [String: Any] else {
            return nil
        }
        
        if let version = plist["Version"] as? String,
           !version.isEmpty {
            return version
        }
        
        return nil
    }
    
    // MARK: Info.plist
    
    private static func resolvedInfoPlistData(
        projectName: String,
        bundleIdentifier: String,
        infoPlistContent: String,
        iconExists: Bool,
        executableName: String,
        deploymentTarget: String
    ) -> Data {
        
        let rawContent = infoPlistContent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        if let rawData = rawContent.data(using: .utf8),
           var dict = (
            try? PropertyListSerialization.propertyList(
                from: rawData,
                options: [],
                format: nil
            )
           ) as? [String: Any] {
            
            let plistBundleIdentifier = (
                dict["CFBundleIdentifier"] as? String
            )?.trimmingCharacters(in: .whitespacesAndNewlines)
            
            if plistBundleIdentifier?.isEmpty != false {
                dict["CFBundleIdentifier"] = bundleIdentifier
            }
            
            dict["CFBundleExecutable"] = executableName
            
            if dict["CFBundleName"] == nil {
                dict["CFBundleName"] = projectName
            }
            
            if dict["MinimumOSVersion"] == nil {
                dict["MinimumOSVersion"] = deploymentTarget
            }
            
            if iconExists {
                dict["CFBundleIconFile"] = "AppIcon"
            }
            
            if let serialized = try? PropertyListSerialization.data(
                fromPropertyList: dict,
                format: .xml,
                options: 0
            ) {
                return serialized
            }
        }
        
        let fallback: [String: Any] = [
            "CFBundleName": projectName,
            "CFBundleDisplayName": projectName,
            "CFBundleIdentifier": bundleIdentifier,
            "CFBundleExecutable": executableName,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "MinimumOSVersion": deploymentTarget
        ]
        
        return (
            try? PropertyListSerialization.data(
                fromPropertyList: fallback,
                format: .xml,
                options: 0
            )
        ) ?? Data()
    }
    
    // MARK: Executable Name
    
    private static func sanitizedExecutableName(
        from name: String
    ) -> String {
        
        let filtered = name.filter {
            $0.isLetter || $0.isNumber || $0 == "_"
        }
        
        return filtered.isEmpty ? "AppTarget" : filtered
    }
    // MARK: Compile
    public static 
    func invokeCompile(
        session: ToolchainSession,
        moduleName: String,
        sourcePath: String,
        sourcePaths: [String],
        objectPath: String,
        sdkPath: String,
        deploymentTarget: String,
        swiftVersion: String?,
        resourceDirPath: String?,
        macroDirectoryURL: URL?,
        headerSearchPaths: [String],
        moduleCachePath: String,
        frameworkSearchPaths: [String],
        extraCompileFlags: [String],
        log: (String) -> Void
    ) -> Int32 {
        
        let fm = FileManager.default
        
        // MARK: - Validate Inputs
        
        guard sourcePaths.contains(sourcePath) else {
            log("[Frontend] Source file not found: \(sourcePath)")
            return 1
        }
        
        guard fm.fileExists(atPath: sourcePath) else {
            log("[Frontend] Primary source file not found: \(sourcePath)")
            return 1
        }
        
        guard fm.fileExists(atPath: sdkPath) else {
            log("[Frontend] Imported SDK not found: \(sdkPath)")
            return 1
        }
        
        guard let resourceDirPath,
              !resourceDirPath.isEmpty,
              fm.fileExists(atPath: resourceDirPath) else {
            log("[Frontend] Swift Resource Directory is unavailable.")
            return 1
        }
        
        // MARK: - Resolve Imported SDK Root
        
        let sdkContainerURL = URL(
            fileURLWithPath: sdkPath,
            isDirectory: true
        ).standardizedFileURL
        
        func isSDKRoot(_ url: URL) -> Bool {
            
            let settingsURL = url.appendingPathComponent(
                "SDKSettings.plist"
            )
            
            let systemURL = url.appendingPathComponent(
                "System",
                isDirectory: true
            )
            
            let usrURL = url.appendingPathComponent(
                "usr",
                isDirectory: true
            )
            
            var systemIsDirectory: ObjCBool = false
            var usrIsDirectory: ObjCBool = false
            
            return fm.fileExists(atPath: settingsURL.path)
            && fm.fileExists(
                atPath: systemURL.path,
                isDirectory: &systemIsDirectory
            )
            && systemIsDirectory.boolValue
            && fm.fileExists(
                atPath: usrURL.path,
                isDirectory: &usrIsDirectory
            )
            && usrIsDirectory.boolValue
        }
        
        func resolveSDKRoot(in container: URL) -> URL? {
            
            if isSDKRoot(container) {
                return container
            }
            
            guard let enumerator = fm.enumerator(
                at: container,
                includingPropertiesForKeys: [
                    .isDirectoryKey
                ],
                options: [.skipsHiddenFiles]
            ) else {
                log("[Frontend] Unable to inspect imported SDK directory.")
                return nil
            }
            
            var candidates: [URL] = []
            
            while let url = enumerator.nextObject() as? URL {
                
                guard url.pathExtension.lowercased() == "sdk" else {
                    continue
                }
                
                if isSDKRoot(url) {
                    candidates.append(url.standardizedFileURL)
                }
                
                enumerator.skipDescendants()
            }
            
            guard candidates.count == 1 else {
                
                if candidates.isEmpty {
                    log("[Frontend] No valid imported SDK found.")
                } else {
                    log("[Frontend] Multiple SDK directories found:")
                    
                    for candidate in candidates {
                        log("[Frontend] SDK candidate: \(candidate.path)")
                    }
                }
                
                return nil
            }
            
            return candidates.first
        }
        
        guard let actualSDKURL = resolveSDKRoot(
            in: sdkContainerURL
        ) else {
            log("[Frontend] Unable to resolve a unique imported SDK root.")
            return 1
        }
        
        let actualSDKPath = actualSDKURL.standardizedFileURL.path
        
        log("[Frontend] SDK container: \(sdkContainerURL.path)")
        log("[Frontend] Using imported SDK directly: \(actualSDKPath)")
        
        // MARK: - Validate Imported SDK
        
        let sdkSettingsURL = actualSDKURL.appendingPathComponent(
            "SDKSettings.plist"
        )
        
        guard let sdkSettingsData = try? Data(
            contentsOf: sdkSettingsURL
        ),
              let sdkSettings = try? PropertyListSerialization.propertyList(
                from: sdkSettingsData,
                options: [],
                format: nil
              ) as? [String: Any] else {
            
            log("[Frontend] Unable to read imported SDKSettings.plist.")
            return 1
        }
        
        if let canonicalName = sdkSettings["CanonicalName"] as? String {
            log("[Frontend] SDK Canonical Name: \(canonicalName)")
        }
        
        if let version = sdkSettings["Version"] as? String {
            log("[Frontend] SDK Version: \(version)")
        }
        
        if let buildVersion = sdkSettings["ProductBuildVersion"] as? String {
            log("[Frontend] SDK Build Version: \(buildVersion)")
        }
        
        // MARK: - Target
        
        let targetTriple = "arm64-apple-ios\(deploymentTarget)"
        
        // MARK: - Resource Directory
        
        let resourceDir = URL(
            fileURLWithPath: resourceDirPath,
            isDirectory: true
        ).standardizedFileURL.path
        
        let clangResourceDir = URL(
            fileURLWithPath: resourceDir,
            isDirectory: true
        )
            .appendingPathComponent(
                "clang",
                isDirectory: true
            )
            .standardizedFileURL.path
        
        // MARK: - Validate Clang Resource Directory
        
        guard fm.fileExists(atPath: clangResourceDir) else {
            log(
                "[Frontend] Clang Resource Directory not found: "
                + clangResourceDir
            )
            return 1
        }
        
        log("[Frontend] Target: \(targetTriple)")
        log("[Frontend] SDK: \(actualSDKPath)")
        log("[Frontend] Swift Resource Directory: \(resourceDir)")
        log("[Frontend] Clang Resource Directory: \(clangResourceDir)")
        
        // MARK: - Resolve Macro Plugin Directory
        
        var resolvedMacroDirectoryURL: URL?
        var macroPluginServerURL: URL?
        var macroLibraryCount = 0
        
        if let macroDirectoryURL {
            
            let macroDirectory = macroDirectoryURL.standardizedFileURL
            
            var isDirectory: ObjCBool = false
            
            guard fm.fileExists(
                atPath: macroDirectory.path,
                isDirectory: &isDirectory
            ), isDirectory.boolValue else {
                
                log(
                    "[Frontend] Macro directory is invalid: "
                    + macroDirectory.path
                )
                
                return 1
            }
            
            let serverURL = macroDirectory
                .appendingPathComponent(
                    "libSwiftInProcPluginServer.dylib"
                )
                .standardizedFileURL
            
            var serverIsDirectory: ObjCBool = false
            
            guard fm.fileExists(
                atPath: serverURL.path,
                isDirectory: &serverIsDirectory
            ), !serverIsDirectory.boolValue else {
                
                log(
                    "[Frontend] Macro Plugin Server is missing: "
                    + serverURL.path
                )
                
                return 1
            }
            
            guard let contents = try? fm.contentsOfDirectory(
                at: macroDirectory,
                includingPropertiesForKeys: [
                    .isRegularFileKey
                ],
                options: [.skipsHiddenFiles]
            ) else {
                
                log("[Frontend] Unable to inspect Macro directory.")
                return 1
            }
            
            let dylibURLs = contents.filter {
                $0.pathExtension.lowercased() == "dylib"
            }
            
            macroLibraryCount = dylibURLs.count
            
            resolvedMacroDirectoryURL = macroDirectory
            macroPluginServerURL = serverURL
            
            log("[Frontend] Macro directory: \(macroDirectory.path)")
            log("[Frontend] Macro dylib files: \(macroLibraryCount)")
            log("[Frontend] Plugin server: \(serverURL.path)")
            
            log(
                "[Frontend] Appwright-style Macro plugin directory resolved."
            )
            
        } else {
            
            log(
                "[Frontend] Macro directory unavailable. "
                + "Compiling without external Macro plugins."
            )
        }
        
        // MARK: - Frontend Arguments
        
        var args: [String] = [
            "-c",
            "-parse-as-library",
            "-primary-file",
            sourcePath
        ]
        
        args.append(contentsOf: sourcePaths.filter {
            $0 != sourcePath
        })
        
        args.append(contentsOf: [
            "-o",
            objectPath,
            
            "-module-name",
            moduleName,
            
            "-resource-dir",
            resourceDir,
            
            "-sdk",
            actualSDKPath,
            
            "-target",
            targetTriple,
            
            "-module-cache-path",
            moduleCachePath
        ])
        
        // MARK: - Module Loading Diagnostics
        
        args.append("-Rmodule-loading")
        
        // MARK: - Macro Plugin Server
        
        if let macroPluginServerURL,
           let resolvedMacroDirectoryURL {
            
            args.append(contentsOf: [
                "-in-process-plugin-server-path",
                macroPluginServerURL.path
            ])
            
            log(
                "[Frontend] In-process Macro Plugin Server enabled."
            )
            
            // MARK: - Macro Plugin Search Path
            
            args.append(contentsOf: [
                "-plugin-path",
                resolvedMacroDirectoryURL.path
            ])
            
            log(
                "[Frontend] Macro plugin search path enabled."
            )
        }
        
        // MARK: - Clang Resource Directory
        
        args.append(contentsOf: [
            "-Xcc",
            "-resource-dir",
            "-Xcc",
            clangResourceDir
        ])
        
        // MARK: - Clang SDK Sysroot
        
        args.append(contentsOf: [
            "-Xcc",
            "-isysroot",
            "-Xcc",
            actualSDKPath
        ])
        
        // MARK: - Swift Version
        
        if let swiftVersion,
           !swiftVersion.isEmpty {
            
            args.append(contentsOf: [
                "-swift-version",
                swiftVersion
            ])
        }
        
        // MARK: - Additional Header Search Paths
        
        for path in headerSearchPaths where !path.isEmpty {
            
            args.append(contentsOf: [
                "-Xcc",
                "-I",
                "-Xcc",
                path
            ])
        }
        
        // MARK: - Framework Search Paths
        
        for path in frameworkSearchPaths where !path.isEmpty {
            
            args.append(contentsOf: [
                "-F",
                path
            ])
        }
        
        // MARK: - Additional Compile Flags
        
        args.append(contentsOf: extraCompileFlags)
        
        // MARK: - Log Arguments
        
        log("========== Swift Frontend Arguments ==========")
        
        for (index, argument) in args.enumerated() {
            log("[\(index)] \(argument)")
        }
        
        log("========== End Frontend Arguments ==========")
        
        // MARK: - Compile
        
        log("[Frontend] Starting compilation: \(sourcePath)")
        
        let result = withCStringArray(args) {
            argc,
            argv in
            
            session.compile(
                argc: argc,
                argv: argv
            )
        }
        
        log("[Frontend] Compilation exit code: \(result)")
        
        return result
    }
    // MARK: Link
    
    public static func invokeLink(
        session: ToolchainSession,
        objectPaths: [String],
        outputPath: String,
        sdkPath: String,
        deploymentTarget: String,
        sdkVersion: String,
        entrySymbol: String,
        frameworkSearchPaths: [String],
        librarySearchPaths: [String],
        extraLinkFlags: [String],
        isBundle: Bool = false,
        log: @escaping (String) -> Void
    ) -> Int32 {
        
        let sdkURL = URL(
            fileURLWithPath: sdkPath,
            isDirectory: true
        )
        
        // MARK: - SDK Paths
        
        let sdkSwiftLibraryPath = sdkURL
            .appendingPathComponent("usr/lib/swift")
            .path
        
        let sdkLibraryPath = sdkURL
            .appendingPathComponent("usr/lib")
            .path
        
        let sdkFrameworkPath = sdkURL
            .appendingPathComponent("System/Library/Frameworks")
            .path
        
        // MARK: - Compiler Runtime
        
        let workspaceURL = sdkURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        
        let resourceDirURL = workspaceURL
            .appendingPathComponent(
                "ResourceDir",
                isDirectory: true
            )
        
        let platformRuntimeArchive = resourceDirURL
            .appendingPathComponent("libclang_rt.ios.a")
        
        guard FileManager.default.fileExists(
            atPath: platformRuntimeArchive.path
        ) else {
            log("[Linker] iOS compiler runtime archive not found.")
            return 1
        }
        
        // MARK: - Base Arguments
        
        var args: [String] = []
        
        args.append("-o")
        args.append(outputPath)
        
        args.append("-syslibroot")
        args.append(sdkPath)
        
        args.append("-platform_version")
        args.append("ios")
        args.append(deploymentTarget)
        args.append(sdkVersion)
        
        args.append("-arch")
        args.append("arm64")
        
        // MARK: - Output Type
        
        if isBundle {
            args.append("-bundle")
            log("[Linker] Output type: MH_BUNDLE")
        } else {
            args.append("-e")
            args.append(entrySymbol)
            log("[Linker] Output type: MH_EXECUTE")
            log("[Linker] Entry symbol: \(entrySymbol)")
        }
        
        args.append("-lc++")
        args.append("-lSystem")
        
        // MARK: - SDK Search Paths
        
        args.append("-L")
        args.append(sdkSwiftLibraryPath)
        
        args.append("-L")
        args.append(sdkLibraryPath)
        
        args.append("-F")
        args.append(sdkFrameworkPath)
        
        // MARK: - Additional Framework Search Paths
        
        for frameworkPath in frameworkSearchPaths
        where !frameworkPath.isEmpty {
            args.append("-F")
            args.append(frameworkPath)
        }
        
        // MARK: - Additional Library Search Paths
        
        for libraryPath in librarySearchPaths
        where !libraryPath.isEmpty {
            args.append("-L")
            args.append(libraryPath)
        }
        
        // MARK: - Object Files
        
        args.append(contentsOf: objectPaths)
        
        // MARK: - iOS Compiler Runtime
        
        args.append(platformRuntimeArchive.path)
        
        // MARK: - Additional Linker Arguments
        
        args.append(contentsOf: extraLinkFlags)
        
        // MARK: - Link
        
        return withCStringArray(args) { argc, argv in
            
            let previousLogData =
            (try? Data(contentsOf: session.logFileURL)) ?? Data()
            
            log("[Linker] Starting otc_link...")
            
            let result = session.link(
                argc: argc,
                argv: argv
            )
            
            log("[Linker] Exit code: \(result)")
            
            // Read diagnostics generated during this linker invocation.
            
            if let currentLogData = try? Data(
                contentsOf: session.logFileURL
            ) {
                
                let newLogData: Data
                
                if currentLogData.count > previousLogData.count {
                    newLogData = currentLogData.suffix(
                        currentLogData.count - previousLogData.count
                    )
                } else {
                    newLogData = currentLogData
                }
                
                let output = String(
                    decoding: newLogData,
                    as: UTF8.self
                ).trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
                
                if !output.isEmpty {
                    
                    log("========== Toolchain Linker Output ==========")
                    
                    output.enumerateLines { line, _ in
                        log("[otc_link] \(line)")
                    }
                    
                    log("========== End Toolchain Linker Output ==========")
                    
                } else {
                    log("[Linker] No additional diagnostics in Toolchain log.")
                }
                
            } else {
                log("[Linker] Failed to read Toolchain log file.")
            }
            
            return result
        }
    }

    
    
    // MARK: C Argument Bridge
    
    private static func withCStringArray<R>(
        _ strings: [String],
        body: (
            Int32,
            UnsafePointer<UnsafePointer<CChar>?>?
        ) -> R
    ) -> R {
        
        let cStrings: [UnsafeMutablePointer<CChar>?] =
        strings.map {
            strdup($0)
        }
        
        defer {
            for pointer in cStrings {
                if let pointer {
                    free(pointer)
                }
            }
        }
        
        let cPointers: [UnsafePointer<CChar>?] =
        cStrings.map {
            $0.map {
                UnsafePointer($0)
            }
        }
        
        return cPointers.withUnsafeBufferPointer {
            buffer in
            
            body(
                Int32(strings.count),
                buffer.baseAddress
            )
        }
    }
}
