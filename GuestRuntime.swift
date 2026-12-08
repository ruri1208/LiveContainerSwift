//
// GuestRuntime.swift
// App
//
// Guest bundle context, dependency resolution and runtime planning.
//

import Foundation
import MachO

// MARK: - Errors

enum GuestRuntimeError: LocalizedError {
    
    case invalidBundle(URL)
    case missingExecutable(String)
    case invalidExecutable(String)
    case dependencyResolutionFailed(String)
    case circularDependency(String)
    case runtimeNotPrepared
    case runtimeAlreadyPrepared
    case imageNotFound(String)
    case invalidEntryAddress
    
    var errorDescription: String? {
        
        switch self {
            
        case .invalidBundle(let url):
            return "Invalid Guest application bundle: \(url.path)"
            
        case .missingExecutable(let name):
            return "Guest executable was not found: \(name)"
            
        case .invalidExecutable(let path):
            return "Invalid Guest executable: \(path)"
            
        case .dependencyResolutionFailed(let name):
            return "Unable to resolve Guest dependency: \(name)"
            
        case .circularDependency(let name):
            return "Circular dependency detected: \(name)"
            
        case .runtimeNotPrepared:
            return "Guest runtime has not been prepared."
            
        case .runtimeAlreadyPrepared:
            return "Guest runtime is already prepared."
            
        case .imageNotFound(let path):
            return "Loaded Guest image was not found in dyld images: \(path)"
            
        case .invalidEntryAddress:
            return "Computed Guest entry point address is invalid."
        }
    }
}

// MARK: - Models

enum GuestBinaryKind: String {
    
    case executable
    case framework
    case dynamicLibrary
    case unknown
}

struct GuestDependency: Identifiable {
    
    let id: String
    let name: String
    let resolvedURL: URL?
    let isSystemLibrary: Bool
    let isWeak: Bool
    let kind: GuestBinaryKind
    
    var isResolved: Bool {
        isSystemLibrary || resolvedURL != nil
    }
}

struct GuestBinary: Identifiable {
    
    let id: String
    let url: URL
    let kind: GuestBinaryKind
    let dependencies: [GuestDependency]
    
    var unresolvedDependencies: [GuestDependency] {
        
        dependencies.filter { dependency in
            !dependency.isResolved && !dependency.isWeak
        }
    }
}

struct GuestRuntimePlan {
    
    let bundleURL: URL
    let executableURL: URL
    let executableName: String
    let bundleIdentifier: String
    
    let binaries: [GuestBinary]
    let loadOrder: [URL]
    
    var unresolvedDependencies: [GuestDependency] {
        
        binaries.flatMap { binary in
            binary.unresolvedDependencies
        }
    }
    
    var isReady: Bool {
        unresolvedDependencies.isEmpty
    }
}

// MARK: - Runtime

final class GuestRuntime {
    
    typealias GuestMainEntry = @convention(c) (
        Int32,
        UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
    ) -> Int32
    
    enum State {
        
        case idle
        case preparing
        case prepared
        case failed(String)
    }
    
    private(set) var state: State = .idle
    private(set) var plan: GuestRuntimePlan?
    
    private let fileManager = FileManager.default
    
    // MARK: Prepare
    
    func prepare(
        bundleURL: URL,
        executableName: String? = nil
    ) throws -> GuestRuntimePlan {
        
        guard case .idle = state else {
            throw GuestRuntimeError.runtimeAlreadyPrepared
        }
        
        state = .preparing
        
        do {
            
            let result = try buildPlan(
                bundleURL: bundleURL,
                executableName: executableName
            )
            
            plan = result
            state = .prepared
            
            return result
            
        } catch {
            
            plan = nil
            state = .failed(error.localizedDescription)
            
            throw error
        }
    }
    
    // MARK: Reset
    
    func reset() {
        
        plan = nil
        state = .idle
    }
    
    // MARK: Entry Point Resolution & Execution (LiveContainer alignment)
    
    func resolveEntryPointAddress(
        executableURL: URL
    ) throws -> UnsafeMutableRawPointer {
        
        let normalizedURL = executableURL.standardizedFileURL
        let entryInfo = try MachOEngine.readEntryInfo(at: normalizedURL)
        let imageHeaderAddress = try resolveImageHeaderAddress(matchingPath: normalizedURL.path)
        
        // LC_MAIN entryOffsetFromHeader is relative to the Mach-O header base.
        // LC_UNIXTHREAD entryOffsetFromHeader is already normalized relative to 0x100000000.
        let entryAddress = imageHeaderAddress &+ UInt(entryInfo.entryOffsetFromHeader)
        
        guard entryAddress != 0,
              let pointer = UnsafeMutableRawPointer(bitPattern: entryAddress) else {
            throw GuestRuntimeError.invalidEntryAddress
        }
        
        return pointer
    }
    
    func invokeGuestEntryPoint(
        at executableURL: URL,
        argc: Int32 = CommandLine.argc,
        argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>? = CommandLine.unsafeArgv
    ) throws -> Int32 {
        
        let entryPointer = try resolveEntryPointAddress(executableURL: executableURL)
        let entryFunction = unsafeBitCast(entryPointer, to: GuestMainEntry.self)
        
        var exitCode: Int32 = 0
        if Thread.isMainThread {
            exitCode = entryFunction(argc, argv)
        } else {
            DispatchQueue.main.sync {
                exitCode = entryFunction(argc, argv)
            }
        }
        
        return exitCode
    }
    
    private func resolveImageHeaderAddress(
        matchingPath path: String
    ) throws -> UInt {
        
        let targetPath = URL(fileURLWithPath: path).standardizedFileURL.path
        let count = _dyld_image_count()
        
        for index in 0..<count {
            guard let cName = _dyld_get_image_name(index) else {
                continue
            }
            let imagePath = URL(fileURLWithPath: String(cString: cName)).standardizedFileURL.path
            if imagePath == targetPath {
                guard let header = _dyld_get_image_header(index) else {
                    break
                }
                return UInt(bitPattern: header)
            }
        }
        
        throw GuestRuntimeError.imageNotFound(path)
    }
    
    // MARK: Plan Construction
    
    private func buildPlan(
        bundleURL: URL,
        executableName: String?
    ) throws -> GuestRuntimePlan {
        
        let normalizedBundleURL = bundleURL.standardizedFileURL
        
        var isDirectory: ObjCBool = false
        
        guard fileManager.fileExists(
            atPath: normalizedBundleURL.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {
            
            throw GuestRuntimeError.invalidBundle(
                normalizedBundleURL
            )
        }
        
        let infoURL = normalizedBundleURL.appendingPathComponent(
            "Info.plist",
            isDirectory: false
        )
        
        guard let infoData = try? Data(contentsOf: infoURL),
              let propertyList = try? PropertyListSerialization.propertyList(
                from: infoData,
                options: [],
                format: nil
              ),
              let info = propertyList as? [String: Any] else {
            
            throw GuestRuntimeError.invalidBundle(
                normalizedBundleURL
            )
        }
        
        let name = executableName
        ?? (info["CFBundleExecutable"] as? String)
        ?? ""
        
        guard !name.isEmpty else {
            
            throw GuestRuntimeError.missingExecutable(
                "CFBundleExecutable"
            )
        }
        
        let executableURL = normalizedBundleURL
            .appendingPathComponent(
                name,
                isDirectory: false
            )
            .standardizedFileURL
        
        guard fileManager.fileExists(
            atPath: executableURL.path
        ) else {
            
            throw GuestRuntimeError.missingExecutable(name)
        }
        
        do {
            
            _ = try MachOEngine.read(
                from: executableURL
            )
            
        } catch {
            
            throw GuestRuntimeError.invalidExecutable(
                executableURL.path
            )
        }
        
        let bundleIdentifier =
        info["CFBundleIdentifier"] as? String ?? ""
        
        var scanner = DependencyScanner(
            bundleURL: normalizedBundleURL,
            executableURL: executableURL
        )
        
        try scanner.scan(
            executableURL,
            inheritedRunPaths: []
        )
        
        let orderedBinaries = scanner.binaries
        
        let executableBinary = orderedBinaries.first { binary in
            
            binary.url.standardizedFileURL ==
            executableURL.standardizedFileURL
        }
        
        guard executableBinary != nil else {
            
            throw GuestRuntimeError.invalidExecutable(
                executableURL.path
            )
        }
        
        let loadOrder = orderedBinaries
            .filter { binary in
                
                binary.url.standardizedFileURL !=
                executableURL.standardizedFileURL
            }
            .map { binary in
                binary.url
            }
        
        return GuestRuntimePlan(
            bundleURL: normalizedBundleURL,
            executableURL: executableURL,
            executableName: name,
            bundleIdentifier: bundleIdentifier,
            binaries: orderedBinaries,
            loadOrder: loadOrder
        )
    }
}

// MARK: - Dependency Scanner

private struct DependencyScanner {
    
    let bundleURL: URL
    let executableURL: URL
    
    private(set) var binaries: [GuestBinary] = []
    
    private var scannedPaths: Set<String> = []
    private var activePaths: Set<String> = []
    
    private let fileManager = FileManager.default
    
    // MARK: Initializer
    
    init(
        bundleURL: URL,
        executableURL: URL
    ) {
        
        self.bundleURL = bundleURL.standardizedFileURL
        self.executableURL = executableURL.standardizedFileURL
    }
    
    // MARK: Scan
    
    mutating func scan(
        _ binaryURL: URL,
        inheritedRunPaths: [URL]
    ) throws {
        
        let normalizedURL = binaryURL.standardizedFileURL
        let path = normalizedURL.path
        
        if scannedPaths.contains(path) {
            return
        }
        
        guard !activePaths.contains(path) else {
            
            throw GuestRuntimeError.circularDependency(
                path
            )
        }
        
        activePaths.insert(path)
        
        defer {
            activePaths.remove(path)
        }
        
        let info: MachOLoadCommandInfo
        
        do {
            
            info = try MachOEngine.read(
                from: normalizedURL
            )
            
        } catch {
            
            throw GuestRuntimeError.invalidExecutable(path)
        }
        
        let ownRunPaths = resolveRunPaths(
            info.runPaths,
            loaderURL: normalizedURL,
            inheritedRunPaths: inheritedRunPaths
        )
        
        var dependencies: [GuestDependency] = []
        
        for dylib in info.dylibs {
            
            // LC_ID_DYLIB is an install-name declaration,
            // not a dependency.
            
            if dylib.command == 0x0D {
                continue
            }
            
            let name = dylib.name
            
            let isWeak = dylib.command == 0x80000018
            
            if isSystemLibrary(name) {
                
                dependencies.append(
                    GuestDependency(
                        id: "\(path)|\(name)",
                        name: name,
                        resolvedURL: nil,
                        isSystemLibrary: true,
                        isWeak: isWeak,
                        kind: .unknown
                    )
                )
                
                continue
            }
            
            guard let resolvedURL = resolveDependency(
                name,
                loaderURL: normalizedURL,
                inheritedRunPaths: ownRunPaths
            ) else {
                
                dependencies.append(
                    GuestDependency(
                        id: "\(path)|\(name)",
                        name: name,
                        resolvedURL: nil,
                        isSystemLibrary: false,
                        isWeak: isWeak,
                        kind: .unknown
                    )
                )
                
                continue
            }
            
            let normalizedDependencyURL =
            resolvedURL.standardizedFileURL
            
            let kind = determineKind(
                for: normalizedDependencyURL
            )
            
            dependencies.append(
                GuestDependency(
                    id: "\(path)|\(name)",
                    name: name,
                    resolvedURL: normalizedDependencyURL,
                    isSystemLibrary: false,
                    isWeak: isWeak,
                    kind: kind
                )
            )
            
            try scan(
                normalizedDependencyURL,
                inheritedRunPaths: ownRunPaths
            )
        }
        
        let binary = GuestBinary(
            id: path,
            url: normalizedURL,
            kind: determineKind(
                for: normalizedURL,
                isMainExecutable:
                    normalizedURL == executableURL.standardizedFileURL
            ),
            dependencies: dependencies
        )
        
        binaries.append(binary)
        
        scannedPaths.insert(path)
    }
    
    // MARK: Dependency Resolution
    
    private func resolveDependency(
        _ name: String,
        loaderURL: URL,
        inheritedRunPaths: [URL]
    ) -> URL? {
        
        let loaderDirectory = loaderURL
            .deletingLastPathComponent()
        
        let executableDirectory = executableURL
            .deletingLastPathComponent()
        
        let candidates: [URL]
        
        if name.hasPrefix("@executable_path/") {
            
            let relative = String(
                name.dropFirst("@executable_path/".count)
            )
            
            candidates = [
                executableDirectory.appendingPathComponent(
                    relative
                )
            ]
            
        } else if name.hasPrefix("@loader_path/") {
            
            let relative = String(
                name.dropFirst("@loader_path/".count)
            )
            
            candidates = [
                loaderDirectory.appendingPathComponent(
                    relative
                )
            ]
            
        } else if name.hasPrefix("@rpath/") {
            
            let relative = String(
                name.dropFirst("@rpath/".count)
            )
            
            candidates = inheritedRunPaths.map { runPath in
                
                runPath.appendingPathComponent(relative)
            }
            
        } else if name.hasPrefix("/") {
            
            candidates = [
                URL(fileURLWithPath: name)
            ]
            
        } else {
            
            candidates = [
                loaderDirectory.appendingPathComponent(name),
                
                bundleURL
                    .appendingPathComponent(
                        "Frameworks",
                        isDirectory: true
                    )
                    .appendingPathComponent(name),
                
                bundleURL.appendingPathComponent(name)
            ]
        }
        
        for candidate in candidates {
            
            let normalized = candidate.standardizedFileURL
            
            if fileManager.fileExists(
                atPath: normalized.path
            ) {
                
                return normalized
            }
        }
        
        return nil
    }
    
    // MARK: Run Paths
    
    private func resolveRunPaths(
        _ paths: [String],
        loaderURL: URL,
        inheritedRunPaths: [URL]
    ) -> [URL] {
        
        let loaderDirectory = loaderURL
            .deletingLastPathComponent()
        
        let executableDirectory = executableURL
            .deletingLastPathComponent()
        
        var result: [URL] = []
        
        for path in paths {
            
            let resolved: URL
            
            if path == "@loader_path" {
                
                resolved = loaderDirectory
                
            } else if path.hasPrefix("@loader_path/") {
                
                let relative = String(
                    path.dropFirst("@loader_path/".count)
                )
                
                resolved = loaderDirectory.appendingPathComponent(
                    relative
                )
                
            } else if path == "@executable_path" {
                
                resolved = executableDirectory
                
            } else if path.hasPrefix("@executable_path/") {
                
                let relative = String(
                    path.dropFirst("@executable_path/".count)
                )
                
                resolved = executableDirectory.appendingPathComponent(
                    relative
                )
                
            } else if path.hasPrefix("/") {
                
                resolved = URL(
                    fileURLWithPath: path
                )
                
            } else {
                
                resolved = loaderDirectory.appendingPathComponent(
                    path
                )
            }
            
            result.append(
                resolved.standardizedFileURL
            )
        }
        
        result.append(
            contentsOf: inheritedRunPaths
        )
        
        return result
    }
    
    // MARK: System Libraries
    
    private func isSystemLibrary(
        _ name: String
    ) -> Bool {
        
        let prefixes = [
            "/System/Library/",
            "/usr/lib/",
            "/System/iOSSupport/"
        ]
        
        return prefixes.contains { prefix in
            name.hasPrefix(prefix)
        }
    }
    
    // MARK: Binary Kind
    
    private func determineKind(
        for url: URL,
        isMainExecutable: Bool = false
    ) -> GuestBinaryKind {
        
        if isMainExecutable {
            return .executable
        }
        
        let components = url.pathComponents
        
        if components.contains(where: { component in
            component.lowercased().hasSuffix(".framework")
        }) {
            
            return .framework
        }
        
        if url.pathExtension.lowercased() == "dylib" {
            return .dynamicLibrary
        }
        
        return .unknown
    }
}
