import SwiftUI
import UIKit
import Foundation
import CryptoKit
import Darwin

public final class ToolchainBridge {
    
    // MARK: - C Function Types
    
    public typealias CompileFn = @convention(c) (
        Int32,
        UnsafePointer<UnsafePointer<CChar>?>?,
        UnsafePointer<CChar>
    ) -> Int32
    
    public typealias LinkFn = @convention(c) (
        Int32,
        UnsafePointer<UnsafePointer<CChar>?>?,
        UnsafePointer<CChar>
    ) -> Int32
    
    public typealias LinkCanRunAgainFn = @convention(c) () -> Int32
    
    private var handle: UnsafeMutableRawPointer?
    private var libraryHandles: [UnsafeMutableRawPointer] = []
    
    public private(set) var compileSymbol: CompileFn?
    public private(set) var linkSymbol: LinkFn?
    public private(set) var linkCanRunAgainSymbol: LinkCanRunAgainFn?
    
    public private(set) var isLoaded: Bool = false
    public private(set) var isLibrarySetLoaded: Bool = false
    
    public init() {}
    
    deinit {
        unload()
    }
    
    // MARK: - Signing
    
    private func signDylib(
        at url: URL,
        hostBundleURL: URL,
        hostBundleIdentifier: String
    ) throws {
        
        do {
            try SigningEngine.signTweak(
                at: url,
                hostBundleURL: hostBundleURL,
                hostBundleIdentifier: hostBundleIdentifier
            )
        } catch {
            throw NSError(
                domain: "ToolchainBridge",
                code: 6,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Failed to sign \(url.lastPathComponent): \(error.localizedDescription)",
                    NSUnderlyingErrorKey: error
                ]
            )
        }
    }
    // MARK: - Macro Signature Cache
    
    private func macroSignatureCacheIsValid(
        at dylibURL: URL
    ) throws -> Bool {
        
        let fm = FileManager.default
        
        let stampURL = dylibURL.appendingPathExtension(
            "signed.sha256"
        )
        
        guard fm.fileExists(atPath: stampURL.path) else {
            return false
        }
        
        guard let savedHash = try? String(
            contentsOf: stampURL,
            encoding: .utf8
        ).trimmingCharacters(
            in: .whitespacesAndNewlines
        ) else {
            return false
        }
        
        let currentHash = try macroSHA256Hex(
            of: dylibURL
        )
        
        return savedHash == currentHash
    }
    
    private func updateMacroSignatureStamp(
        at dylibURL: URL
    ) throws {
        
        let hash = try macroSHA256Hex(
            of: dylibURL
        )
        
        try hash.write(
            to: dylibURL.appendingPathExtension("signed.sha256"),
            atomically: true,
            encoding: .utf8
        )
    }
    
    private func macroSHA256Hex(
        of url: URL
    ) throws -> String {
        
        let fileHandle: FileHandle
        
        do {
            fileHandle = try FileHandle(
                forReadingFrom: url
            )
        } catch {
            throw error
        }
        
        defer {
            try? fileHandle.close()
        }
        
        var hasher = SHA256()
        
        while true {
            
            let chunk = try fileHandle.read(
                upToCount: 1024 * 1024
            ) ?? Data()
            
            if chunk.isEmpty {
                break
            }
            
            hasher.update(data: chunk)
        }
        
        return hasher.finalize().map {
            String(format: "%02x", $0)
        }.joined()
    }
    // MARK: - Macro Library Signing
    
    private let macroLibraryNames: [String] = [
        
        // Macro Plugins
        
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
        "libTipKitMacros.dylib",
        
        // Supporting Libraries
        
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
        "libSwiftSyntaxMacros.dylib",
        
        // In-process Plugin Server
        
        "libSwiftInProcPluginServer.dylib"
    ]
    
    /// Signs all discovered Macro-related dylibs.
    ///
    /// Existing SHA-256 signature stamps are reused.
    /// Missing files are skipped.
    /// Any signing or cache error stops the operation.
    ///
    /// - Returns: Number of discovered dylibs processed.
    public 
    func signMacroLibraries(
        at directoryURL: URL,
        hostBundleURL: URL = Bundle.main.bundleURL,
        hostBundleIdentifier: String = Bundle.main.bundleIdentifier ?? "",
        onLog: ((String) -> Void)? = nil
    ) throws -> Int {
        
        let fm = FileManager.default
        
        guard !hostBundleIdentifier.isEmpty else {
            throw NSError(
                domain: "ToolchainBridge",
                code: 7,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Host bundle identifier is unavailable."
                ]
            )
        }
        
        var isDirectory: ObjCBool = false
        
        guard fm.fileExists(
            atPath: directoryURL.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {
            throw NSError(
                domain: "ToolchainBridge",
                code: 9,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Macro directory does not exist."
                ]
            )
        }
        
        let dylibURLs = try fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
            .filter {
                $0.pathExtension.lowercased() == "dylib"
            }
            .sorted {
                $0.lastPathComponent.localizedStandardCompare(
                    $1.lastPathComponent
                ) == .orderedAscending
            }
        
        guard !dylibURLs.isEmpty else {
            throw NSError(
                domain: "ToolchainBridge",
                code: 12,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "No Macro dylib files were found."
                ]
            )
        }
        
        onLog?(
            "Found \(dylibURLs.count) Macro dylib files."
        )
        
        onLog?(
            "Checking Macro dylib signature caches..."
        )
        
        var processedCount = 0
        var cacheHitCount = 0
        var signedCount = 0
        
        for dylibURL in dylibURLs {
            
            let name = dylibURL.lastPathComponent
            
            let values = try dylibURL.resourceValues(
                forKeys: [.isDirectoryKey]
            )
            
            guard values.isDirectory != true else {
                throw NSError(
                    domain: "ToolchainBridge",
                    code: 10,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Expected a dylib file but found a directory: \(name)"
                    ]
                )
            }
            
            processedCount += 1
            
            do {
                
                let cacheValid =
                try macroSignatureCacheIsValid(
                    at: dylibURL
                )
                
                if cacheValid {
                    
                    cacheHitCount += 1
                    
                    onLog?(
                        "Macro signature cache hit: \(name)"
                    )
                    
                    continue
                }
                
                onLog?(
                    "Signing Macro dylib: \(name)"
                )
                
                try signDylib(
                    at: dylibURL,
                    hostBundleURL: hostBundleURL,
                    hostBundleIdentifier: hostBundleIdentifier
                )
                
                try updateMacroSignatureStamp(
                    at: dylibURL
                )
                
                signedCount += 1
                
                onLog?(
                    "Macro dylib signed successfully: \(name)"
                )
                
            } catch {
                
                throw NSError(
                    domain: "ToolchainBridge",
                    code: 11,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Macro dylib signing failed (\(name)): \(error.localizedDescription)",
                        NSUnderlyingErrorKey: error
                    ]
                )
            }
        }
        
        onLog?(
        """
        Macro signing completed.
        Processed: \(processedCount)
        Signed: \(signedCount)
        Cache hits: \(cacheHitCount)
        """
        )
        
        return processedCount
    }

    
    // MARK: - Bind C ABI
    
    private func bindSymbols(
        from handles: [UnsafeMutableRawPointer]
    ) -> Bool {
        
        compileSymbol = nil
        linkSymbol = nil
        linkCanRunAgainSymbol = nil
        
        for ptr in handles {
            
            if compileSymbol == nil,
               let symbol = dlsym(ptr, "otc_frontend") {
                
                compileSymbol = unsafeBitCast(
                    symbol,
                    to: CompileFn.self
                )
            }
            
            if linkSymbol == nil,
               let symbol = dlsym(ptr, "otc_link") {
                
                linkSymbol = unsafeBitCast(
                    symbol,
                    to: LinkFn.self
                )
            }
            
            if linkCanRunAgainSymbol == nil,
               let symbol = dlsym(ptr, "otc_link_can_run_again") {
                
                linkCanRunAgainSymbol = unsafeBitCast(
                    symbol,
                    to: LinkCanRunAgainFn.self
                )
            }
        }
        
        let complete =
        compileSymbol != nil &&
        linkSymbol != nil &&
        linkCanRunAgainSymbol != nil
        
        isLoaded = complete
        
        return complete
    }
    
    // MARK: - Load Single Library
    
    @discardableResult
    public func load(
        dylibURL: URL,
        hostBundleURL: URL = Bundle.main.bundleURL,
        hostBundleIdentifier: String = Bundle.main.bundleIdentifier ?? ""
    ) -> Result<Void, Error> {
        
        unload()
        
        guard FileManager.default.fileExists(
            atPath: dylibURL.path
        ) else {
            return .failure(
                NSError(
                    domain: "ToolchainBridge",
                    code: 1,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Toolchain dylib not found at \(dylibURL.path)"
                    ]
                )
            )
        }
        
        guard !hostBundleIdentifier.isEmpty else {
            return .failure(
                NSError(
                    domain: "ToolchainBridge",
                    code: 7,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Host bundle identifier is unavailable."
                    ]
                )
            )
        }
        
        do {
            try signDylib(
                at: dylibURL,
                hostBundleURL: hostBundleURL,
                hostBundleIdentifier: hostBundleIdentifier
            )
        } catch {
            return .failure(error)
        }
        
        guard let ptr = dlopen(
            dylibURL.path,
            RTLD_NOW | RTLD_LOCAL
        ) else {
            
            let error = dlerror().map {
                String(cString: $0)
            } ?? "Unknown dlopen error"
            
            return .failure(
                NSError(
                    domain: "ToolchainBridge",
                    code: 2,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Failed to load dylib: \(error)"
                    ]
                )
            )
        }
        
        handle = ptr
        
        guard bindSymbols(from: [ptr]) else {
            
            dlclose(ptr)
            handle = nil
            
            compileSymbol = nil
            linkSymbol = nil
            linkCanRunAgainSymbol = nil
            isLoaded = false
            
            return .failure(
                NSError(
                    domain: "ToolchainBridge",
                    code: 8,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            """
                            Missing required Appwright ToolchainKit C ABI symbols.
                            Expected: otc_frontend, otc_link, otc_link_can_run_again.
                            """
                    ]
                )
            )
        }
        
        return .success(())
    }
    
    // MARK: - Load Library Set
    
    // Signs the complete package before loading any dylib.
    // Retains every handle after successful loading.
    // Binds the Appwright ToolchainKit C ABI after loading.
    
    @discardableResult
    public func loadLibrarySet(
        dylibURLs: [URL],
        hostBundleURL: URL = Bundle.main.bundleURL,
        hostBundleIdentifier: String = Bundle.main.bundleIdentifier ?? ""
    ) -> Result<Void, Error> {
        
        unload()
        
        guard !dylibURLs.isEmpty else {
            return .failure(
                NSError(
                    domain: "ToolchainBridge",
                    code: 3,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "No Toolchain dylibs were found."
                    ]
                )
            )
        }
        
        guard !hostBundleIdentifier.isEmpty else {
            return .failure(
                NSError(
                    domain: "ToolchainBridge",
                    code: 7,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Host bundle identifier is unavailable."
                    ]
                )
            )
        }
        
        // Validate all files before signing.
        
        for url in dylibURLs {
            
            guard FileManager.default.fileExists(
                atPath: url.path
            ) else {
                return .failure(
                    NSError(
                        domain: "ToolchainBridge",
                        code: 4,
                        userInfo: [
                            NSLocalizedDescriptionKey:
                                "Missing dylib: \(url.lastPathComponent)"
                        ]
                    )
                )
            }
        }
        
        // Sign every dylib before calling dlopen.
        
        for url in dylibURLs {
            
            do {
                try signDylib(
                    at: url,
                    hostBundleURL: hostBundleURL,
                    hostBundleIdentifier: hostBundleIdentifier
                )
            } catch {
                return .failure(error)
            }
        }
        
        // Load only after the complete package has been signed.
        
        var loadedHandles: [UnsafeMutableRawPointer] = []
        
        for url in dylibURLs {
            
            guard let ptr = dlopen(
                url.path,
                RTLD_NOW | RTLD_GLOBAL
            ) else {
                
                let error = dlerror().map {
                    String(cString: $0)
                } ?? "Unknown dlopen error"
                
                loadedHandles.reversed().forEach {
                    dlclose($0)
                }
                
                return .failure(
                    NSError(
                        domain: "ToolchainBridge",
                        code: 5,
                        userInfo: [
                            NSLocalizedDescriptionKey:
                                "Failed to load \(url.lastPathComponent): \(error)"
                        ]
                    )
                )
            }
            
            loadedHandles.append(ptr)
        }
        
        // Bind symbols from the loaded library set.
        
        guard bindSymbols(from: loadedHandles) else {
            
            loadedHandles.reversed().forEach {
                dlclose($0)
            }
            
            compileSymbol = nil
            linkSymbol = nil
            linkCanRunAgainSymbol = nil
            
            isLoaded = false
            isLibrarySetLoaded = false
            
            return .failure(
                NSError(
                    domain: "ToolchainBridge",
                    code: 8,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            """
                            Missing required Appwright ToolchainKit C ABI symbols.
                            Expected: otc_frontend, otc_link, otc_link_can_run_again.
                            """
                    ]
                )
            )
        }
        
        libraryHandles = loadedHandles
        isLibrarySetLoaded = true
        
        return .success(())
    }
    
    // MARK: - Unload
    
    public func unload() {
        
        if let ptr = handle {
            dlclose(ptr)
            handle = nil
        }
        
        for ptr in libraryHandles.reversed() {
            dlclose(ptr)
        }
        
        libraryHandles.removeAll()
        
        compileSymbol = nil
        linkSymbol = nil
        linkCanRunAgainSymbol = nil
        
        isLoaded = false
        isLibrarySetLoaded = false
    }
}
