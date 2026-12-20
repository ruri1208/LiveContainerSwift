import SwiftUI
import Foundation
import Combine
import CryptoKit
import Darwin
import UIKit
final class ToolchainSession {
    
    typealias CompileFn = @convention(c) (
        Int32,
        UnsafePointer<UnsafePointer<CChar>?>?,
        UnsafePointer<CChar>
    ) -> Int32
    
    typealias LinkFn = @convention(c) (
        Int32,
        UnsafePointer<UnsafePointer<CChar>?>?,
        UnsafePointer<CChar>
    ) -> Int32
    
    typealias LinkCanRunAgainFn = @convention(c) () -> Int32
    typealias SignDylibFn = (URL) throws -> Void
    
    private var handle: UnsafeMutableRawPointer?
    var logFileURL: URL {
        URL(fileURLWithPath: logPath)
    }
    let compileFn: CompileFn
    let linkFn: LinkFn
    let linkCanRunAgainFn: LinkCanRunAgainFn
    
    let logDirectoryURL: URL
    let logPath: String
    
    init(
        dylibURL: URL,
        signDylib: SignDylibFn? = nil,
        onLog: ((String) -> Void)? = nil
    ) throws {
        
        let fm = FileManager.default
        
        guard fm.fileExists(atPath: dylibURL.path) else {
            throw Self.error(
                1,
                "Toolchain dylib not found at \(dylibURL.path)"
            )
        }
        
        try Self.ensureDylibSigned(
            at: dylibURL,
            signDylib: signDylib,
            onLog: onLog
        )
        
        let logDirectory = fm.temporaryDirectory
            .appendingPathComponent(
                "LiveContainerSwift-Toolchain",
                isDirectory: true
            )
        
        do {
            try fm.createDirectory(
                at: logDirectory,
                withIntermediateDirectories: true
            )
        } catch {
            throw Self.error(
                6,
                "Unable to create Toolchain log directory: \(error.localizedDescription)"
            )
        }
        
        let logFile = logDirectory.appendingPathComponent(
            "toolchain-\(UUID().uuidString).log"
        )
        
        guard fm.createFile(
            atPath: logFile.path,
            contents: Data()
        ) else {
            throw Self.error(
                7,
                "Unable to create Toolchain log file."
            )
        }
        
        logDirectoryURL = logDirectory
        logPath = logFile.path
        
        _ = dlerror()
        
        guard let ptr = dlopen(
            dylibURL.path,
            RTLD_NOW | RTLD_LOCAL
        ) else {
            let reason = dlerror().map {
                String(cString: $0)
            } ?? "Unknown dlopen error"
            
            throw Self.error(
                2,
                "Failed to dlopen \(dylibURL.lastPathComponent): \(reason)"
            )
        }
        
        handle = ptr
        
        guard let symCompile = dlsym(ptr, "otc_frontend") else {
            dlclose(ptr)
            handle = nil
            throw Self.error(
                3,
                "Missing symbol otc_frontend in \(dylibURL.lastPathComponent)"
            )
        }
        
        guard let symLink = dlsym(ptr, "otc_link") else {
            dlclose(ptr)
            handle = nil
            throw Self.error(
                4,
                "Missing symbol otc_link in \(dylibURL.lastPathComponent)"
            )
        }
        
        guard let symLinkCanRunAgain = dlsym(
            ptr,
            "otc_link_can_run_again"
        ) else {
            dlclose(ptr)
            handle = nil
            throw Self.error(
                8,
                "Missing symbol otc_link_can_run_again in \(dylibURL.lastPathComponent)"
            )
        }
        
        compileFn = unsafeBitCast(
            symCompile,
            to: CompileFn.self
        )
        
        linkFn = unsafeBitCast(
            symLink,
            to: LinkFn.self
        )
        
        linkCanRunAgainFn = unsafeBitCast(
            symLinkCanRunAgain,
            to: LinkCanRunAgainFn.self
        )
        
        onLog?("Appwright ToolchainKit C ABI loaded.")
        onLog?("Compiler symbol: otc_frontend")
        onLog?("Linker symbol: otc_link")
        onLog?("Linker state symbol: otc_link_can_run_again")
        onLog?("Toolchain log: \(logPath)")
    }
    
    func compile(
        argc: Int32,
        argv: UnsafePointer<UnsafePointer<CChar>?>?
    ) -> Int32 {
        logPath.withCString { pathPointer in
            compileFn(argc, argv, pathPointer)
        }
    }
    
    func link(
        argc: Int32,
        argv: UnsafePointer<UnsafePointer<CChar>?>?
    ) -> Int32 {
        logPath.withCString { pathPointer in
            linkFn(argc, argv, pathPointer)
        }
    }
    
    var canRunLinkerAgain: Bool {
        linkCanRunAgainFn() != 0
    }
    
    // MARK: Signature Cache
    
    static func signatureCacheIsValid(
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
        
        let currentHash = try sha256Hex(
            of: dylibURL,
            fileManager: fm
        )
        
        return savedHash == currentHash
    }
    
    static func updateSignatureStamp(
        at dylibURL: URL
    ) throws {
        
        let hash = try sha256Hex(
            of: dylibURL,
            fileManager: .default
        )
        
        try hash.write(
            to: dylibURL.appendingPathExtension("signed.sha256"),
            atomically: true,
            encoding: .utf8
        )
    }
    
    private static func ensureDylibSigned(
        at dylibURL: URL,
        signDylib: SignDylibFn?,
        onLog: ((String) -> Void)?
    ) throws {
        
        guard let signDylib else {
            return
        }
        
        if try signatureCacheIsValid(at: dylibURL) {
            onLog?("Toolchain dylib signature cache hit.")
            return
        }
        
        onLog?("Signing toolchain dylib (Tweak/dylib flow)...")
        
        try signDylib(dylibURL)
        try updateSignatureStamp(at: dylibURL)
    }
    
    private static func sha256Hex(
        of url: URL,
        fileManager: FileManager
    ) throws -> String {
        
        guard let fileHandle = try? FileHandle(
            forReadingFrom: url
        ) else {
            throw error(
                5,
                "Unable to read \(url.lastPathComponent) for hashing."
            )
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
    
    private static func error(
        _ code: Int,
        _ message: String
    ) -> NSError {
        NSError(
            domain: "IDEBuild.Toolchain",
            code: code,
            userInfo: [
                NSLocalizedDescriptionKey: message
            ]
        )
    }
    
    func unload() {
        if let ptr = handle {
            dlclose(ptr)
            handle = nil
        }
    }
    
    deinit {
        unload()
    }
}
