//
// AppLauncher.swift
// App
//
// Unified Guest executable preparation, process-entry interception, image loading, and entry execution.
//

import Foundation
import Darwin
import MachO
import ObjectiveC
import Combine
import UIKit
// MARK: - Errors

enum AppLauncherError: LocalizedError {
    case appBundleNotFound
    case executableNotFound(String)
    case invalidExecutable(String)
    case unsupportedFileType(UInt32)
    case signingRequired
    case dependencyLoadFailed(path: String, reason: String)
    case executableLoadFailed(path: String, reason: String)
    case entryExecutionFailed(String)
    case sessionAlreadyActive
    case noActiveSession
    case hostRelaunchUnavailable
    
    var errorDescription: String? {
        switch self {
        case .appBundleNotFound:
            return "Guest application bundle was not found."
        case .executableNotFound(let path):
            return "Guest executable was not found: \(path)"
        case .invalidExecutable(let path):
            return "Invalid Guest executable: \(path)"
        case .unsupportedFileType(let type):
            return "Unsupported Mach-O file type: \(type)"
        case .signingRequired:
            return "A signing handler is required after patching the Guest executable."
        case .dependencyLoadFailed(let path, let reason):
            return "Failed to load dependency \(path): \(reason)"
        case .executableLoadFailed(let path, let reason):
            return "Failed to load Guest executable \(path): \(reason)"
        case .entryExecutionFailed(let reason):
            return "Failed to execute Guest entry point: \(reason)"
        case .sessionAlreadyActive:
            return "A Guest image is already loaded."
        case .noActiveSession:
            return "There is no active Guest image session."
        case .hostRelaunchUnavailable:
            return "Unable to request Host application relaunch."
        }
    }
}

// MARK: - State

enum AppLauncherState {
    case idle
    case preparing
    case loadingDependencies
    case loadingExecutable
    case imageLoadedAwaitingEntryPoint
    case running
    case failed(String)
}

// MARK: - Launcher

@MainActor
final class AppLauncher: ObservableObject {
    
    static let shared = AppLauncher()
    
    @Published private(set) var state: AppLauncherState = .idle
    @Published private(set) var currentSession: LaunchSession?
    @Published private(set) var lastErrorMessage: String?
    
    private var loadedHandles: [UnsafeMutableRawPointer] = []
    private var activeRuntime: GuestRuntime?
    private let fileManager = FileManager.default
    
    private static let pendingBundlePathKey = "com.ruri.livecontainer.pendingGuestBundlePath"
    private static let pendingExecutableNameKey = "com.ruri.livecontainer.pendingGuestExecutableName"
    private static let pendingDataPathKey = "com.ruri.livecontainer.pendingGuestDataPath"
    private static let pendingTmpPathKey = "com.ruri.livecontainer.pendingGuestTmpPath"
    private static let hostBundleIdentifierKey =
    "com.ruri.livecontainer.hostBundleIdentifier"
    private init() {}
    
    // MARK: - LiveContainer Two-Phase Process Entry Launch
    // MARK: - Host Process Relaunch
    private static func clearPendingGuestFlags() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: pendingBundlePathKey)
        defaults.removeObject(forKey: pendingExecutableNameKey)
        defaults.removeObject(forKey: pendingDataPathKey)
        defaults.removeObject(forKey: pendingTmpPathKey)
        defaults.synchronize()
    }
    
    private static func returnToHostFromGuest() {
        _ = GuestBundleEnvironment.syncGuestPreferences()
        GuestBundleEnvironment.setGuestDefaultsIsolationEnabled(false)
        
        Task { @MainActor in
            
            let defaults = UserDefaults.standard
            
            // Never use Bundle.main here.
            // Bundle.main has already been switched to the Guest bundle.
            guard let hostBundleID = defaults.string(
                forKey: hostBundleIdentifierKey
            ), !hostBundleID.isEmpty else {
                NSLog("[AppLauncher] Missing saved Host bundle identifier.")
                return
            }
            
            GuestReturnController.tearDown()
            clearPendingGuestFlags()
            SimulatorModeController.shared.disarm()
            
            let success = requestHostRelaunch(
                bundleIdentifier: hostBundleID
            )
            
            if !success {
                NSLog("[AppLauncher] Host relaunch request failed.")
            }
        }
    }
    private static func requestHostRelaunch(
        bundleIdentifier: String
    ) -> Bool {
        
        guard
            !bundleIdentifier.isEmpty,
            let workspaceClass = NSClassFromString("LSApplicationWorkspace"),
            let configurationClass = NSClassFromString(
                "_LSOpenConfiguration"
            ) as? NSObject.Type
        else {
            return false
        }
        
        let defaultSelector = NSSelectorFromString("defaultWorkspace")
        
        guard let defaultMethod = class_getClassMethod(
            workspaceClass,
            defaultSelector
        ) else {
            return false
        }
        
        typealias DefaultWorkspaceFunction =
        @convention(c) (AnyObject, Selector) -> AnyObject
        
        let defaultWorkspaceFunction = unsafeBitCast(
            method_getImplementation(defaultMethod),
            to: DefaultWorkspaceFunction.self
        )
        
        let workspace = defaultWorkspaceFunction(
            workspaceClass,
            defaultSelector
        )
        
        let configuration = configurationClass.init()
        
        let openSelector = NSSelectorFromString(
            "openApplicationWithBundleIdentifier:configuration:completionHandler:"
        )
        
        guard let openMethod = class_getInstanceMethod(
            type(of: workspace),
            openSelector
        ) else {
            return false
        }
        
        typealias OpenApplicationFunction = @convention(c) (
            AnyObject,
            Selector,
            NSString,
            AnyObject?,
            @convention(block) (Bool, NSError?) -> Void
        ) -> Void
        
        let openApplicationFunction = unsafeBitCast(
            method_getImplementation(openMethod),
            to: OpenApplicationFunction.self
        )
        
        let completion: @convention(block) (Bool, NSError?) -> Void = {
            success, error in
            
            if success {
                raise(SIGKILL)
            } else if let error {
                NSLog(
                    "[AppLauncher] Host relaunch failed: %@",
                    error.localizedDescription
                )
            }
        }
        
        // Match LiveContainer's two-attempt relaunch behavior.
        for _ in 0..<2 {
            openApplicationFunction(
                workspace,
                openSelector,
                bundleIdentifier as NSString,
                configuration,
                completion
            )
        }
        
        return true
    }
    
    /// Phase 1 (Called from Host UI): Patches and signs the guest binary if needed,
    /// persists target paths, and exits the Host process so the next launch intercepts before UIApplicationMain.
    func scheduleGuestLaunchAndRelaunch(
        _ app: InstalledApp,
        signingHandler: ((URL) throws -> Void)? = nil
    ) throws {
        guard let bundleURL = app.appBundleURL else {
            throw AppLauncherError.appBundleNotFound
        }
        guard let hostBundleID = Bundle.main.bundleIdentifier,
              !hostBundleID.isEmpty else {
            throw AppLauncherError.hostRelaunchUnavailable
        }
        let executableURL = bundleURL
            .appendingPathComponent(app.executableName, isDirectory: false)
            .standardizedFileURL
        
        guard fileManager.fileExists(atPath: executableURL.path) else {
            throw AppLauncherError.executableNotFound(executableURL.path)
        }
        
        let originalInfo: MachOLoadCommandInfo
        do {
            originalInfo = try MachOEngine.read(from: executableURL)
        } catch {
            throw AppLauncherError.invalidExecutable(executableURL.path)
        }
        
        if originalInfo.fileType == UInt32(MH_EXECUTE) {
            //try MachOEngine.patchExecutableForGuest(at: executableURL)
            try MachOEngine.patchExecutableForGuest(at: bundleURL)
            if let signingHandler {
                try signingHandler(bundleURL)
            } else {
                try SigningEngine.signApp(at: bundleURL)
            }
        } else if originalInfo.fileType != UInt32(MH_DYLIB) &&
                    originalInfo.fileType != UInt32(MH_BUNDLE) {
            throw AppLauncherError.unsupportedFileType(originalInfo.fileType)
        }
        
        let didArmSimulator = SimulatorModeController.shared.prepareForNativeGuestLaunch(
            bundleURL: bundleURL
        )
        
        LaunchDiagnosticsStore.shared.recordGuestLaunch(
            bundleURL: bundleURL,
            outcome: didArmSimulator
            ? "Scheduled relaunch (9:16 Simulator Armed)"
            : "Scheduled relaunch (Native Mode)"
        )
        
        let defaults = UserDefaults.standard
        
        defaults.set(
            hostBundleID,
            forKey: Self.hostBundleIdentifierKey
        )
        
        defaults.set(bundleURL.path, forKey: Self.pendingBundlePathKey)
        defaults.set(app.executableName, forKey: Self.pendingExecutableNameKey)
        defaults.set(app.dataURL.path, forKey: Self.pendingDataPathKey)
        defaults.set(app.tmpURL.path, forKey: Self.pendingTmpPathKey)
        defaults.synchronize()
        
        if !didArmSimulator {
            SimulatorModeController.shared.disarm()
        }
        
        //exit(0)
        guard Self.requestHostRelaunch(
            bundleIdentifier: hostBundleID
        ) else {
            throw AppLauncherError.hostRelaunchUnavailable
        }
    }
    
    
    /// Phase 2 (Called at the very top of ContainerEntryPoint.main() BEFORE IPAContainerApp.main()):
    /// Sets up sandbox environment, swizzles Bundle.main, dlopens dependencies & executable, and invokes entry point once.
    nonisolated static func launchPendingGuestAtProcessEntry() -> Bool {
        let defaults = UserDefaults.standard
        guard let bundlePath = defaults.string(forKey: pendingBundlePathKey),
              !bundlePath.isEmpty,
              let executableName = defaults.string(forKey: pendingExecutableNameKey),
              !executableName.isEmpty else {
            return false
        }
        
        let dataPath = defaults.string(forKey: pendingDataPathKey)
        let tmpPath = defaults.string(forKey: pendingTmpPathKey)
        
        // Capture Host bundle info before Bundle.main is swizzled to the Guest bundle.
        // Capture Host bundle info and Tweaks directory before Guest paths / Bundle.main are switched.
        let hostBundleURL = Bundle.main.bundleURL.standardizedFileURL
        let hostBundleIdentifier = Bundle.main.bundleIdentifier ?? ""
        
        // Resolve the current Host Tweak directory.
        // Always use the Documents-based ContainerPaths root.
        // Preserve the Host Tweak directory before Guest Bundle swizzling.
        let hostTweaksDirectory = ContainerPaths.shared.tweaksURL
            .standardizedFileURL
        
        if !hostBundleIdentifier.isEmpty {
            defaults.set(
                hostTweaksDirectory.path,
                forKey: "\(hostBundleIdentifier).hostTweaksDir"
            )
            defaults.set(
                hostBundleIdentifier,
                forKey: hostBundleIdentifierKey
            )
            defaults.synchronize()
            GuestBundleEnvironment.configureHostReservedPrefix(
                hostBundleIdentifier: hostBundleIdentifier
            )
        }
        
        // Clear launch flags immediately so a failed guest launch does not boot-loop.
        defaults.removeObject(forKey: pendingBundlePathKey)
        defaults.removeObject(forKey: pendingExecutableNameKey)
        defaults.removeObject(forKey: pendingDataPathKey)
        defaults.removeObject(forKey: pendingTmpPathKey)
        defaults.synchronize()
        
        let bundleURL = URL(fileURLWithPath: bundlePath, isDirectory: true).standardizedFileURL
        let executableURL = bundleURL
            .appendingPathComponent(executableName, isDirectory: false)
            .standardizedFileURL
        
        guard FileManager.default.fileExists(atPath: executableURL.path) else {
            NSLog("[AppLauncher] Guest executable missing at %@", executableURL.path)
            Task { @MainActor in
                SimulatorModeController.shared.disarm()
                LaunchDiagnosticsStore.shared.recordGuestLaunch(
                    bundleURL: bundleURL,
                    outcome: "Failed: Executable not found"
                )
            }
            return false
        }
        
        let guestBundleID: String = {
            let guestInfoURL = bundleURL.appendingPathComponent("Info.plist", isDirectory: false)
            if let data = try? Data(contentsOf: guestInfoURL),
               let plist = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
               ) as? [String: Any],
               let bid = plist["CFBundleIdentifier"] as? String,
               !bid.isEmpty {
                return bid
            }
            return Bundle(url: bundleURL)?.bundleIdentifier ?? ""
        }()
        
        do {
            try GuestBundleEnvironment.applyPaths(
                bundleURL: bundleURL,
                dataPath: dataPath,
                tmpPath: tmpPath
            )
            
            if !guestBundleID.isEmpty {
                GuestBundleEnvironment.configurePreferencesIsolation(
                    dataPath: dataPath,
                    bundleURL: bundleURL,
                    guestBundleIdentifier: guestBundleID
                )
            }
            
            // Install Guest File Picker compatibility hooks before Bundle.main
            // is switched and before Guest executable loading.
            if !hostBundleIdentifier.isEmpty,
               defaults.bool(forKey: "\(hostBundleIdentifier).fixFilePicker") {
                GuestFilePickerFix.install()
            }
            
            GuestBundleEnvironment.switchMainBundle(to: bundleURL)
            
            let armedAtEntry: Bool = MainActor.assumeIsolated {
                let armed = SimulatorModeController.shared.prepareForNativeGuestLaunch(
                    bundleURL: bundleURL
                )
                LaunchDiagnosticsStore.shared.recordGuestLaunch(
                    bundleURL: bundleURL,
                    outcome: armed
                    ? "Launching at entry (9:16 Simulator Armed)"
                    : "Launching at entry (Native Mode)"
                )
                return armed
            }
            _ = armedAtEntry
            
            let runtime = GuestRuntime()
            let plan = try runtime.prepare(
                bundleURL: bundleURL,
                executableName: executableName
            )
            guard plan.isReady else {
                let missing = plan.unresolvedDependencies.map(\.name).joined(separator: ", ")
                NSLog("[AppLauncher] Unresolved dependencies: %@", missing)
                MainActor.assumeIsolated {
                    SimulatorModeController.shared.disarm()
                    LaunchDiagnosticsStore.shared.recordGuestLaunch(
                        bundleURL: bundleURL,
                        outcome: "Failed: Unresolved dependencies (\(missing))"
                    )
                }
                return false
            }
            
            for depURL in plan.loadOrder {
                _ = dlerror()
                if dlopen(depURL.path, RTLD_NOW | RTLD_GLOBAL) == nil {
                    let msg = dlerror().map { String(cString: $0) } ?? "Unknown dyld error"
                    NSLog("[AppLauncher] Failed loading dependency %@: %@", depURL.path, msg)
                    MainActor.assumeIsolated {
                        SimulatorModeController.shared.disarm()
                        LaunchDiagnosticsStore.shared.recordGuestLaunch(
                            bundleURL: bundleURL,
                            outcome: "Failed loading dependency: \(msg)"
                        )
                    }
                    return false
                }
            }
            
            _ = dlerror()
            if dlopen(executableURL.path, RTLD_NOW | RTLD_GLOBAL) == nil {
                let msg = dlerror().map { String(cString: $0) } ?? "Unknown dyld error"
                NSLog("[AppLauncher] Failed loading executable %@: %@", executableURL.path, msg)
                MainActor.assumeIsolated {
                    SimulatorModeController.shared.disarm()
                    LaunchDiagnosticsStore.shared.recordGuestLaunch(
                        bundleURL: bundleURL,
                        outcome: "Failed loading executable: \(msg)"
                    )
                }
                return false
            }
            
            let tweakReport = TweakLoader.loadEnabledTweaks(
                hostBundleURL: hostBundleURL,
                hostBundleIdentifier: hostBundleIdentifier
            )
            
            for fileName in tweakReport.loaded {
                NSLog("[TweakLoader] Loaded: %@", fileName)
            }
            
            for failure in tweakReport.failures {
                NSLog(
                    "[TweakLoader] Failed: %@ - %@",
                    failure.fileName,
                    failure.message
                )
            }
            
            MainActor.assumeIsolated {
                LaunchDiagnosticsStore.shared.recordGuestLaunch(
                    bundleURL: bundleURL,
                    outcome: "Entry point invoked"
                )
                GuestReturnController.attachWhenReady {
                    Self.returnToHostFromGuest()
                }
            }
            
            _ = try runtime.invokeGuestEntryPoint(at: executableURL)
            return true
        } catch {
            NSLog("[AppLauncher] Entry launch failed: %@", error.localizedDescription)
            MainActor.assumeIsolated {
                SimulatorModeController.shared.disarm()
                LaunchDiagnosticsStore.shared.recordGuestLaunch(
                    bundleURL: bundleURL,
                    outcome: "Failed: \(error.localizedDescription)"
                )
            }
            return false
        }
    }
    
    // MARK: - In-Process Inspection / Loading API (Optional)
    
    typealias SigningHandler = (URL) async throws -> Void
    
    @discardableResult
    func prepareAndLoad(
        app: InstalledApp,
        signingHandler: SigningHandler? = nil,
        executeEntryPoint: Bool = false,
        onProgress: ((String) -> Void)? = nil
    ) async throws -> LaunchSession {
        guard currentSession == nil else {
            throw AppLauncherError.sessionAlreadyActive
        }
        
        state = .preparing
        lastErrorMessage = nil
        var temporaryHandles: [UnsafeMutableRawPointer] = []
        let didArmSimulator = app.appBundleURL.map {
            SimulatorModeController.shared.prepareForNativeGuestLaunch(bundleURL: $0)
        } ?? false
        
        if let bundleURL = app.appBundleURL {
            LaunchDiagnosticsStore.shared.recordGuestLaunch(
                bundleURL: bundleURL,
                outcome: executeEntryPoint
                ? "Running in-process launch"
                : "Loading image in-process"
            )
        }
        
        do {
            guard let bundleURL = app.appBundleURL else {
                throw AppLauncherError.appBundleNotFound
            }
            
            let executableURL = bundleURL
                .appendingPathComponent(app.executableName, isDirectory: false)
                .standardizedFileURL
            
            guard fileManager.fileExists(atPath: executableURL.path) else {
                throw AppLauncherError.executableNotFound(executableURL.path)
            }
            
            onProgress?("Preparing Guest data directories...")
            try prepareDataDirectories(for: app)
            
            setenv("HOME", app.dataURL.path, 1)
            setenv("CFFIXED_USER_HOME", app.dataURL.path, 1)
            setenv("TMPDIR", app.tmpURL.path, 1)
            
            onProgress?("Inspecting Guest executable...")
            let originalInfo: MachOLoadCommandInfo
            do {
                originalInfo = try MachOEngine.read(from: executableURL)
            } catch {
                throw AppLauncherError.invalidExecutable(executableURL.path)
            }
            
            if originalInfo.fileType == UInt32(MH_EXECUTE) {
                guard let signingHandler else {
                    throw AppLauncherError.signingRequired
                }
                onProgress?("Patching Guest executable...")
                //  try MachOEngine.patchExecutableForGuest(at: executableURL)
                try MachOEngine.patchExecutableForGuest(at: bundleURL)
                onProgress?("Signing patched Guest application...")
                try await signingHandler(bundleURL)
            } else if originalInfo.fileType != UInt32(MH_DYLIB) &&
                        originalInfo.fileType != UInt32(MH_BUNDLE) {
                throw AppLauncherError.unsupportedFileType(originalInfo.fileType)
            }
            
            let patchedInfo: MachOLoadCommandInfo
            do {
                patchedInfo = try MachOEngine.read(from: executableURL)
            } catch {
                throw AppLauncherError.invalidExecutable(executableURL.path)
            }
            
            guard patchedInfo.fileType == UInt32(MH_DYLIB) ||
                    patchedInfo.fileType == UInt32(MH_BUNDLE) else {
                throw AppLauncherError.unsupportedFileType(patchedInfo.fileType)
            }
            
            do {
                _ = try MachOEngine.readEntryInfo(at: executableURL)
            } catch {
                throw AppLauncherError.invalidExecutable(executableURL.path)
            }
            
            onProgress?("Resolving Guest dependencies...")
            let runtime = GuestRuntime()
            let runtimePlan = try runtime.prepare(
                bundleURL: bundleURL,
                executableName: app.executableName
            )
            
            guard runtimePlan.isReady else {
                let missing = runtimePlan.unresolvedDependencies.map(\.name).joined(separator: ", ")
                throw AppLauncherError.invalidExecutable("Unresolved dependencies: \(missing)")
            }
            
            state = .loadingDependencies
            onProgress?("Loading Guest frameworks and libraries...")
            
            var loadedLibraryNames: [String] = []
            for libraryURL in runtimePlan.loadOrder {
                let path = libraryURL.path
                _ = dlerror()
                guard let handle = dlopen(path, RTLD_NOW | RTLD_GLOBAL) else {
                    throw AppLauncherError.dependencyLoadFailed(path: path, reason: currentDlError())
                }
                temporaryHandles.append(handle)
                loadedLibraryNames.append(libraryURL.lastPathComponent)
            }
            
            state = .loadingExecutable
            onProgress?("Loading Guest executable image...")
            _ = dlerror()
            guard let mainHandle = dlopen(executableURL.path, RTLD_NOW | RTLD_GLOBAL) else {
                throw AppLauncherError.executableLoadFailed(path: executableURL.path, reason: currentDlError())
            }
            temporaryHandles.append(mainHandle)
            
            let session = LaunchSession(app: app, loadedLibraries: loadedLibraryNames)
            loadedHandles = temporaryHandles
            temporaryHandles.removeAll()
            activeRuntime = runtime
            currentSession = session
            
            if executeEntryPoint {
                try executeLoadedGuestEntryPoint(
                    executableURL: executableURL,
                    runtime: runtime,
                    onProgress: onProgress
                )
            } else {
                state = .imageLoadedAwaitingEntryPoint
                onProgress?("Guest executable image loaded. Entry-point execution is pending.")
            }
            
            return session
        } catch {
            if didArmSimulator {
                SimulatorModeController.shared.disarm()
            }
            releaseHandles(temporaryHandles)
            state = .failed(error.localizedDescription)
            lastErrorMessage = error.localizedDescription
            if let bundleURL = app.appBundleURL {
                LaunchDiagnosticsStore.shared.recordGuestLaunch(
                    bundleURL: bundleURL,
                    outcome: "Failed: \(error.localizedDescription)"
                )
            }
            throw error
        }
    }
    
    func executeLoadedGuestEntryPoint(
        executableURL: URL? = nil,
        runtime: GuestRuntime? = nil,
        onProgress: ((String) -> Void)? = nil
    ) throws {
        let targetRuntime = runtime ?? activeRuntime
        guard let targetRuntime, let activePlan = targetRuntime.plan else {
            throw AppLauncherError.noActiveSession
        }
        
        let targetExecutableURL = (executableURL ?? activePlan.executableURL).standardizedFileURL
        state = .running
        onProgress?("Executing Guest entry point...")
        
        do {
            _ = try targetRuntime.invokeGuestEntryPoint(at: targetExecutableURL)
        } catch {
            throw AppLauncherError.entryExecutionFailed(error.localizedDescription)
        }
    }
    
    func unloadCurrentImage() throws {
        guard currentSession != nil else {
            throw AppLauncherError.noActiveSession
        }
        SimulatorModeController.shared.disarm()
        releaseHandles(loadedHandles)
        loadedHandles.removeAll()
        activeRuntime?.reset()
        activeRuntime = nil
        currentSession = nil
        lastErrorMessage = nil
        state = .idle
    }
    
    private func prepareDataDirectories(for app: InstalledApp) throws {
        let directories: [URL] = [
            app.dataURL,
            app.documentsURL,
            app.libraryURL,
            app.tmpURL,
            app.libraryURL.appendingPathComponent("Caches", isDirectory: true),
            app.libraryURL.appendingPathComponent("Preferences", isDirectory: true)
        ]
        for directory in directories {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }
    
    private func releaseHandles(_ handles: [UnsafeMutableRawPointer]) {
        for handle in handles.reversed() {
            dlclose(handle)
        }
    }
    
    private func currentDlError() -> String {
        guard let message = dlerror() else {
            return "Unknown dyld error."
        }
        return String(cString: message)
    }
}

// MARK: - Guest Sandbox & Bundle Swizzling

private enum GuestBundleEnvironment {
    
    private static var activeGuestBundle: Bundle?
    private static var swizzledMain = false
    private static var swizzledDefaults = false
    private static var guestDefaultsIsolationEnabled = false
    
    private static var guestUserDefaults: UserDefaults?
    private static var hostReservedPrefixes: [String] = {
        if let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty {
            return [bundleID.hasSuffix(".") ? bundleID : "\(bundleID)."]
        }
        return []
    }()
    private static let preferencesQueue = DispatchQueue(
        label: {
            let baseID = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
            return "\(baseID).guestPreferences"
        }()
    )
    private static let hostReservedKeys: Set<String> = [
        "com.ruri.livecontainer.hostBundleIdentifier",
        "com.ruri.livecontainer.pendingGuestBundlePath",
        "com.ruri.livecontainer.pendingGuestExecutableName",
        "com.ruri.livecontainer.pendingGuestDataPath",
        "com.ruri.livecontainer.pendingGuestTmpPath"
    ]
    static func applyPaths(
        bundleURL: URL,
        dataPath: String?,
        tmpPath: String?
    ) throws {
        let fm = FileManager.default
        let resolvedDataURL: URL
        if let dataPath, !dataPath.isEmpty {
            resolvedDataURL = URL(fileURLWithPath: dataPath, isDirectory: true)
        } else {
            resolvedDataURL = bundleURL.deletingLastPathComponent().appendingPathComponent("Data", isDirectory: true)
        }
        
        let resolvedTmpURL: URL
        if let tmpPath, !tmpPath.isEmpty {
            resolvedTmpURL = URL(fileURLWithPath: tmpPath, isDirectory: true)
        } else {
            resolvedTmpURL = resolvedDataURL.appendingPathComponent("tmp", isDirectory: true)
        }
        
        let libraryURL = resolvedDataURL.appendingPathComponent("Library", isDirectory: true)
        let documentsURL = resolvedDataURL.appendingPathComponent("Documents", isDirectory: true)
        let dirs = [
            resolvedDataURL,
            documentsURL,
            libraryURL,
            resolvedTmpURL,
            libraryURL.appendingPathComponent("Caches", isDirectory: true),
            libraryURL.appendingPathComponent("Preferences", isDirectory: true)
        ]
        
        for dir in dirs {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        
        setenv("HOME", resolvedDataURL.path, 1)
        setenv("CFFIXED_USER_HOME", resolvedDataURL.path, 1)
        setenv("TMPDIR", resolvedTmpURL.path, 1)
    }
    
    static func configureHostReservedPrefix(hostBundleIdentifier: String) {
        let trimmed = hostBundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        preferencesQueue.sync {
            guard !trimmed.isEmpty else {
                hostReservedPrefixes = []
                return
            }
            let dynamicPrefix = trimmed.hasSuffix(".") ? trimmed : "\(trimmed)."
            hostReservedPrefixes = [dynamicPrefix]
        }
    }
    
    static func configurePreferencesIsolation(
        dataPath: String?,
        bundleURL: URL,
        guestBundleIdentifier: String
    ) {
        let resolvedDataURL: URL
        if let dataPath, !dataPath.isEmpty {
            resolvedDataURL = URL(fileURLWithPath: dataPath, isDirectory: true)
        } else {
            resolvedDataURL = bundleURL.deletingLastPathComponent().appendingPathComponent("Data", isDirectory: true)
        }
        
        let guestPreferencesDir = resolvedDataURL
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Preferences", isDirectory: true)
        
        try? FileManager.default.createDirectory(
            at: guestPreferencesDir,
            withIntermediateDirectories: true
        )
        
        let bundleID = guestBundleIdentifier.isEmpty
        ? (Bundle(url: bundleURL)?.bundleIdentifier ?? "")
        : guestBundleIdentifier
        
        guard !bundleID.isEmpty,
              let suiteDefaults = UserDefaults(suiteName: bundleID) else {
            preferencesQueue.sync {
                guestUserDefaults = nil
                guestDefaultsIsolationEnabled = false
            }
            return
        }
        
        preferencesQueue.sync {
            guestUserDefaults = suiteDefaults
            guestDefaultsIsolationEnabled = true
        }
        
        installUserDefaultsSwizzleIfNeeded()
    }
    
    static func setGuestDefaultsIsolationEnabled(_ enabled: Bool) {
        preferencesQueue.sync {
            guestDefaultsIsolationEnabled = enabled && (guestUserDefaults != nil)
        }
    }
    
    private static func isHostReservedKey(_ key: String) -> Bool {
        if hostReservedKeys.contains(key) {
            return true
        }
        
        return hostReservedPrefixes.contains { prefix in
            key.hasPrefix(prefix)
        }
    }
    
    static func switchMainBundle(to bundleURL: URL) {
        guard let bundle = Bundle(url: bundleURL) else { return }
        activeGuestBundle = bundle
        
        guard !swizzledMain else { return }
        swizzledMain = true
        
        if let orig = class_getClassMethod(Bundle.self, #selector(getter: Bundle.main)),
           let swiz = class_getClassMethod(Bundle.self, #selector(Bundle.lc_guestMainBundle)) {
            method_exchangeImplementations(orig, swiz)
        }
    }
    
    static func currentBundle() -> Bundle? {
        activeGuestBundle
    }
    
    private static func installUserDefaultsSwizzleIfNeeded() {
        guard !swizzledDefaults else { return }
        swizzledDefaults = true
        
        let origObjSel = #selector(UserDefaults.object(forKey:))
        let swizObjSel = #selector(UserDefaults.lc_object(forKey:))
        if let origObj = class_getInstanceMethod(UserDefaults.self, origObjSel),
           let swizObj = class_getInstanceMethod(UserDefaults.self, swizObjSel) {
            method_exchangeImplementations(origObj, swizObj)
        }
        
        let origSetSel = #selector(UserDefaults.set(_:forKey:) as (UserDefaults) -> (Any?, String) -> Void)
        let swizSetSel = #selector(UserDefaults.lc_set(_:forKey:))
        if let origSet = class_getInstanceMethod(UserDefaults.self, origSetSel),
           let swizSet = class_getInstanceMethod(UserDefaults.self, swizSetSel) {
            method_exchangeImplementations(origSet, swizSet)
        }
        
        let origRemSel = #selector(UserDefaults.removeObject(forKey:))
        let swizRemSel = #selector(UserDefaults.lc_removeObject(forKey:))
        if let origRem = class_getInstanceMethod(UserDefaults.self, origRemSel),
           let swizRem = class_getInstanceMethod(UserDefaults.self, swizRemSel) {
            method_exchangeImplementations(origRem, swizRem)
        }
        
        let origSyncSel = #selector(UserDefaults.synchronize)
        let swizSyncSel = #selector(UserDefaults.lc_synchronize)
        if let origSync = class_getInstanceMethod(UserDefaults.self, origSyncSel),
           let swizSync = class_getInstanceMethod(UserDefaults.self, swizSyncSel) {
            method_exchangeImplementations(origSync, swizSync)
        }
    }
    
    fileprivate static func targetGuestDefaults(forKey key: String) -> UserDefaults? {
        preferencesQueue.sync {
            guard guestDefaultsIsolationEnabled,
                  !isHostReservedKey(key) else {
                return nil
            }
            return guestUserDefaults
        }
    }
    
    fileprivate static func syncGuestPreferences() -> Bool {
        let target: UserDefaults? = preferencesQueue.sync {
            guard guestDefaultsIsolationEnabled else { return nil }
            return guestUserDefaults
        }
        guard let target else { return false }
        return target.lc_synchronize()
    }
}

private extension UserDefaults {
    @objc func lc_object(forKey defaultName: String) -> Any? {
        if let guestDefaults = GuestBundleEnvironment.targetGuestDefaults(forKey: defaultName),
           self !== guestDefaults {
            return guestDefaults.lc_object(forKey: defaultName)
        }
        return lc_object(forKey: defaultName)
    }
    
    @objc func lc_set(_ value: Any?, forKey defaultName: String) {
        if let guestDefaults = GuestBundleEnvironment.targetGuestDefaults(forKey: defaultName),
           self !== guestDefaults {
            guestDefaults.lc_set(value, forKey: defaultName)
            return
        }
        lc_set(value, forKey: defaultName)
    }
    
    @objc func lc_removeObject(forKey defaultName: String) {
        if let guestDefaults = GuestBundleEnvironment.targetGuestDefaults(forKey: defaultName),
           self !== guestDefaults {
            guestDefaults.lc_removeObject(forKey: defaultName)
            return
        }
        lc_removeObject(forKey: defaultName)
    }
    
    @objc func lc_synchronize() -> Bool {
        if GuestBundleEnvironment.syncGuestPreferences() {
            return true
        }
        return lc_synchronize()
    }
}

private extension Bundle {
    @objc class func lc_guestMainBundle() -> Bundle {
        if let guest = GuestBundleEnvironment.currentBundle() {
            return guest
        }
        return lc_guestMainBundle()
    }
}
