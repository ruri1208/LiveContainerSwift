
//
// SigningEngine.swift
// App
//
// LiveContainer-style signing engine.
// Uses exactly one signing identity stored by SigningCredentialManager.
// Uses the container's embedded provisioning profile.
// Uses Apple's Security framework and dynamically loaded
// Security code-signing SPI.
//

import Foundation
import Security
import CoreFoundation
import Darwin

// MARK: - Errors

enum SigningEngineError: LocalizedError {
    
    case invalidIdentity
    case missingPKCS12
    case invalidPKCS12
    case missingIdentity
    case certificateUnavailable
    case profileUnavailable(String)
    case profileValidationFailed(String)
    case invalidContainerEntitlements
    case entitlementBuildFailed(String)
    case signingAPIUnavailable(String)
    case signingFailed(String)
    case noMachOFiles
    case intermediateDataRequired
    case fileOperationFailed(String)
    
    var errorDescription: String? {
        
        switch self {
            
        case .invalidIdentity:
            return "The PKCS#12 identity is invalid."
            
        case .missingPKCS12:
            return "The container signing identity is missing."
            
        case .invalidPKCS12:
            return "The saved PKCS#12 file or password is invalid."
            
        case .missingIdentity:
            return "No signing identity was found in the saved PKCS#12 file."
            
        case .certificateUnavailable:
            return "Unable to retrieve the signing certificate."
            
        case .profileUnavailable(let message):
            return "Container provisioning profile unavailable: \(message)"
            
        case .profileValidationFailed(let message):
            return "Container provisioning profile validation failed: \(message)"
            
        case .invalidContainerEntitlements:
            return "Container provisioning entitlements are invalid."
            
        case .entitlementBuildFailed(let message):
            return "Unable to build Guest signing entitlements: \(message)"
            
        case .signingAPIUnavailable(let name):
            return "Security signing API is unavailable: \(name)"
            
        case .signingFailed(let message):
            return "Code signing failed: \(message)"
            
        case .noMachOFiles:
            return "No Mach-O executables were found."
            
        case .intermediateDataRequired:
            return "Apple G3 intermediate certificate data is required for retry."
            
        case .fileOperationFailed(let message):
            return "File operation failed: \(message)"
        }
    }
}

// MARK: - Engine

enum SigningEngine {
    
    private static let credentialManager =
    SigningCredentialManager.shared
    
    private static let profileManager =
    ProvisioningProfileManager.shared
    // MARK: - Tweak Signing
    
    static func signTweak(
        at tweakURL: URL,
        hostBundleURL: URL,
        hostBundleIdentifier: String
    ) throws {
        
        guard FileManager.default.fileExists(
            atPath: tweakURL.path
        ) else {
            throw SigningEngineError.fileOperationFailed(
                "Tweak file does not exist: \(tweakURL.lastPathComponent)"
            )
        }
        
        guard isMachOFile(tweakURL) else {
            throw SigningEngineError.signingFailed(
                "The selected Tweak is not a supported Mach-O file."
            )
        }
        
        let password = try credentialManager.loadStoredPassword()
        
        // Tweak 專用：明確使用 Host 的 Bundle 資訊。
        let identity = try loadTweakSigningIdentity(
            password: password,
            hostBundleURL: hostBundleURL,
            hostBundleIdentifier: hostBundleIdentifier
        )
        
        let parameters = try makeSigningParameters(
            identity: identity,
            identifier: hostBundleIdentifier,
            entitlements: nil
        )
        
        let spi = try SecurityCodeSigningSPI.load()
        
        let signer = try spi.createSigner(
            parameters: parameters as CFDictionary
        )
        
        try signSingleFile(
            tweakURL,
            signer: signer,
            appleIntermediateDERData: AppleCertificates.wwdrG3DERData,
            
        )
    }
    // MARK: Main Executable
    
    private static func mainExecutableURL(
        in appURL: URL
    ) throws -> URL {
        
        let infoURL = appURL.appendingPathComponent("Info.plist")
        
        guard
            let data = try? Data(contentsOf: infoURL),
            let plist = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
            ) as? [String: Any],
            let executable = plist["CFBundleExecutable"] as? String,
            !executable.isEmpty
        else {
            throw SigningEngineError.fileOperationFailed(
                "Guest CFBundleExecutable is missing or invalid."
            )
        }
        
        return appURL
            .appendingPathComponent(executable)
            .standardizedFileURL
    }
    
    // MARK: PKCS#12
    
    private static func importStoredIdentity(
        password: String
    ) throws -> SecIdentity {
        
        let data: Data
        
        do {
            data = try credentialManager.loadPKCS12()
        } catch {
            throw SigningEngineError.missingPKCS12
        }
        
        guard !data.isEmpty else {
            throw SigningEngineError.missingPKCS12
        }
        
        do {
            return try PKCS12Parser.identity(
                with: data,
                password: password
            )
        } catch {
            throw SigningEngineError.invalidPKCS12
        }
    }
    
    private static func certificate(
        from identity: SecIdentity
    ) throws -> SecCertificate {
        
        var certificate: SecCertificate?
        
        let status = SecIdentityCopyCertificate(
            identity,
            &certificate
        )
        
        guard status == errSecSuccess,
              let certificate else {
            throw SigningEngineError.certificateUnavailable
        }
        
        return certificate
    }
    
    // MARK: Container Provisioning Profile
    
    private static func resolveContainerProfile() throws
    -> ProvisioningProfile {
        
        let profileURL = Bundle.main.bundleURL
            .appendingPathComponent("embedded.mobileprovision")
        
        guard FileManager.default.fileExists(
            atPath: profileURL.path
        ) else {
            
            throw SigningEngineError.profileUnavailable(
                "embedded.mobileprovision was not found."
            )
        }
        
        do {
            return try profileManager.load(
                from: profileURL
            )
        } catch {
            throw SigningEngineError.profileUnavailable(
                error.localizedDescription
            )
        }
    }
    
    private static func validateContainerIdentity(
        identity: SecIdentity,
        profile: ProvisioningProfile
    ) throws {
        
        guard let containerBundleIdentifier =
                Bundle.main.bundleIdentifier,
              !containerBundleIdentifier.isEmpty else {
            
            throw SigningEngineError.profileValidationFailed(
                "Container Bundle ID is unavailable."
            )
        }
        
        let signingCertificate = try certificate(
            from: identity
        )
        
        let certificateData = SecCertificateCopyData(
            signingCertificate
        ) as Data
        
        let validation: ProvisioningProfileValidation
        
        do {
            validation = try profileManager.validate(
                profile: profile,
                bundleIdentifier: containerBundleIdentifier,
                signingCertificate: certificateData,
                deviceUDID: nil
            )
        } catch {
            throw SigningEngineError.profileValidationFailed(
                error.localizedDescription
            )
        }
        
        guard validation.canSign else {
            throw SigningEngineError.profileValidationFailed(
                "The container profile does not authorize this signing identity."
            )
        }
    }
    
    private static func loadContainerSigningIdentity(
        password: String
    ) throws -> (
        identity: SecIdentity,
        profile: ProvisioningProfile
    ) {
        
        let identity = try importStoredIdentity(
            password: password
        )
        
        let profile = try resolveContainerProfile()
        
        try validateContainerIdentity(
            identity: identity,
            profile: profile
        )
        
        return (
            identity: identity,
            profile: profile
        )
    }
    // MARK: Tweak Container Signing Context
    
    private static func loadTweakSigningIdentity(
        password: String,
        hostBundleURL: URL,
        hostBundleIdentifier: String
    ) throws -> SecIdentity {
        
        guard !hostBundleIdentifier.isEmpty else {
            throw SigningEngineError.profileValidationFailed(
                "Host Bundle ID is unavailable."
            )
        }
        
        // 使用 Host URL，不讀取可能已被 Swizzle 的 Bundle.main。
        
        let profileURL = hostBundleURL
            .appendingPathComponent("embedded.mobileprovision")
        
        guard FileManager.default.fileExists(
            atPath: profileURL.path
        ) else {
            throw SigningEngineError.profileUnavailable(
                "Host embedded.mobileprovision was not found."
            )
        }
        
        let profile: ProvisioningProfile
        
        do {
            profile = try profileManager.load(
                from: profileURL
            )
        } catch {
            throw SigningEngineError.profileUnavailable(
                error.localizedDescription
            )
        }
        
        let identity = try importStoredIdentity(
            password: password
        )
        
        let signingCertificate = try certificate(
            from: identity
        )
        
        let certificateData = SecCertificateCopyData(
            signingCertificate
        ) as Data
        
        let validation: ProvisioningProfileValidation
        
        do {
            validation = try profileManager.validate(
                profile: profile,
                bundleIdentifier: hostBundleIdentifier,
                signingCertificate: certificateData,
                deviceUDID: nil
            )
        } catch {
            throw SigningEngineError.profileValidationFailed(
                error.localizedDescription
            )
        }
        
        guard validation.canSign else {
            throw SigningEngineError.profileValidationFailed(
                "The Host provisioning profile does not authorize this signing identity."
            )
        }
        
        return identity
    }
    // MARK: Guest Entitlements
    
    private static func containerEntitlements(
        from profile: ProvisioningProfile,
        containerBundleIdentifier: String
    ) throws -> Data {
        
        let profileEntitlements = profile.entitlements
        
        guard !profileEntitlements.isEmpty,
              PropertyListSerialization.propertyList(
                profileEntitlements,
                isValidFor: .xml
              ) else {
            
            throw SigningEngineError.invalidContainerEntitlements
        }
        
        do {
            return try GuestEntitlementBuilder.makeSigningEntitlements(
                profileEntitlements: profileEntitlements,
                containerBundleIdentifier: containerBundleIdentifier
            )
        } catch {
            throw SigningEngineError.entitlementBuildFailed(
                error.localizedDescription
            )
        }
    }
    
    // MARK: Public Signing API
    
    static func signApp(
        at appURL: URL,
        password: String,
        identifier: String? = nil,
        appleIntermediateDERData: Data? = nil,
        progress: Progress? = nil
    ) throws {
        
        var isDirectory: ObjCBool = false
        
        guard FileManager.default.fileExists(
            atPath: appURL.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {
            
            throw SigningEngineError.fileOperationFailed(
                "Guest application bundle does not exist."
            )
        }
        
        // Keep the existing API parameter for compatibility.
        // LiveContainer uses the container Bundle ID as signer identifier.
        _ = identifier
        
        // 1. Load and validate the container signing identity.
        
        let signingContext = try loadContainerSigningIdentity(
            password: password
        )
        
        let identity = signingContext.identity
        
        // 2. Resolve the container Bundle ID.
        
        guard let containerBundleIdentifier =
                Bundle.main.bundleIdentifier,
              !containerBundleIdentifier.isEmpty else {
            
            throw SigningEngineError.profileValidationFailed(
                "Container Bundle ID is unavailable."
            )
        }
        
        // 3. Resolve the Guest main executable.
        
        let executableURL = try mainExecutableURL(
            in: appURL
        )
        
        guard FileManager.default.fileExists(
            atPath: executableURL.path
        ) else {
            
            throw SigningEngineError.fileOperationFailed(
                "Guest main executable does not exist."
            )
        }
        
        // 4. Find all nested Mach-O files.
        // nestedMachOFiles already sorts deepest files first.
        
        let files = try nestedMachOFiles(
            in: appURL
        )
        
        guard !files.isEmpty else {
            throw SigningEngineError.noMachOFiles
        }
        
        // 5. Use one signer for every Mach-O file.
        // No Guest-specific entitlements are passed to the signer.
        
        let parameters = try makeSigningParameters(
            identity: identity,
            identifier: containerBundleIdentifier,
            entitlements: nil
        )
        
        // 6. Sign all Mach-O files.
        
        try signFiles(
            files,
            mainExecutableURL: executableURL,
            parameters: parameters,
            appleIntermediateDERData: appleIntermediateDERData,
            progress: progress
        )
    }
    
    // MARK: Sign Application Bundle
    
    private static func signBundle(
        at bundleURL: URL,
        identity: SecIdentity,
        identifier: String,
        entitlements: Data,
        appleIntermediateDERData: Data?
    ) throws {
        
        let spi = try SecurityCodeSigningSPI.load()
        
        let parameters = try makeSigningParameters(
            identity: identity,
            identifier: identifier,
            entitlements: entitlements
        )
        
        let signer: CFTypeRef
        
        do {
            signer = try spi.createSigner(
                parameters: parameters as CFDictionary
            )
        } catch {
            throw SigningEngineError.signingFailed(
                "Unable to create Guest Bundle signer: " +
                error.localizedDescription
            )
        }
        
        do {
            try applySignature(
                to: bundleURL,
                signer: signer,
                appleIntermediateDERData: appleIntermediateDERData,
                
            )
        } catch {
            throw SigningEngineError.signingFailed(
                "Unable to sign Guest application bundle: " +
                error.localizedDescription
            )
        }
    }
    
    // MARK: Public Sign Files
    
    static func signFiles(
        _ files: [URL],
        password: String,
        identifier: String,
        progress: Progress? = nil
    ) throws {
        
        let signingContext = try loadContainerSigningIdentity(
            password: password
        )
        
        let parameters = try makeSigningParameters(
            identity: signingContext.identity,
            identifier: identifier,
            entitlements: nil
        )
        
        let spi = try SecurityCodeSigningSPI.load()
        
        let signer = try spi.createSigner(
            parameters: parameters as CFDictionary
        )
        
        progress?.totalUnitCount = Int64(files.count)
        progress?.completedUnitCount = 0
        
        var failures: [String] = []
        
        for file in files {
            
            autoreleasepool {
                
                do {
                    try signSingleFile(
                        file,
                        signer: signer,
                        appleIntermediateDERData: nil
                    )
                } catch {
                    failures.append(
                        "\(file.path): \(error.localizedDescription)"
                    )
                }
                
                progress?.completedUnitCount += 1
            }
        }
        
        guard failures.isEmpty else {
            throw SigningEngineError.signingFailed(
                failures.joined(separator: "\n")
            )
        }
    }
    
    // MARK: Ad-Hoc Signing
    
    static func adHocSignMachO(
        at fileURL: URL,
        bundleIdentifier: String,
        entitlements: [String: Any] = [:]
    ) throws {
        
        let entitlementBlob = try makeEntitlementsBlob(
            entitlements
        )
        
        let spi = try SecurityCodeSigningSPI.load()
        
        var parameters: [String: Any] = [
            spi.identifierKey: bundleIdentifier,
            spi.identityKey: NSNull()
        ]
        
        parameters[spi.entitlementsKey] = entitlementBlob
        
        try signSingleFile(
            fileURL,
            parameters: parameters as CFDictionary,
            appleIntermediateDERData: nil
        )
    }
    
    // MARK: Signing Parameters
    
    private static func makeSigningParameters(
        identity: SecIdentity,
        identifier: String,
        entitlements: Data?
    ) throws -> [String: Any] {
        
        let spi = try SecurityCodeSigningSPI.load()
        
        var parameters: [String: Any] = [
            spi.identityKey: identity,
            spi.identifierKey: identifier
        ]
        
        if let entitlements {
            parameters[spi.entitlementsKey] = entitlements
        }
        
        return parameters
    }
    
    // MARK: Entitlements Blob
    
    private static func makeEntitlementsBlob(
        _ entitlements: [String: Any]
    ) throws -> Data {
        
        let entitlementData: Data
        
        do {
            entitlementData = try PropertyListSerialization.data(
                fromPropertyList: entitlements,
                format: .xml,
                options: 0
            )
        } catch {
            throw SigningEngineError.invalidContainerEntitlements
        }
        
        return try makeEntitlementsBlob(
            entitlementData: entitlementData
        )
    }
    
    private static func makeEntitlementsBlob(
        entitlementData: Data
    ) throws -> Data {
        
        guard !entitlementData.isEmpty,
              entitlementData.count <= Int(UInt32.max) - 8 else {
            throw SigningEngineError.invalidContainerEntitlements
        }
        
        guard let _ = try? PropertyListSerialization.propertyList(
            from: entitlementData,
            options: [],
            format: nil
        ) else {
            throw SigningEngineError.invalidContainerEntitlements
        }
        
        var magic = UInt32(0xFADE7171).bigEndian
        
        var length = UInt32(
            entitlementData.count + 8
        ).bigEndian
        
        var blob = Data()
        
        withUnsafeBytes(of: &magic) {
            blob.append(contentsOf: $0)
        }
        
        withUnsafeBytes(of: &length) {
            blob.append(contentsOf: $0)
        }
        
        blob.append(entitlementData)
        
        return blob
    }
    
    // MARK: Sign Multiple Files
    
    private static func signFiles(
        _ files: [URL],
        mainExecutableURL: URL,
        parameters: [String: Any],
        appleIntermediateDERData: Data?,
        progress: Progress?
    ) throws {
        
        guard !files.isEmpty else {
            throw SigningEngineError.noMachOFiles
        }
        
        let mainURL = mainExecutableURL.standardizedFileURL
        
        guard files.contains(where: {
            $0.standardizedFileURL == mainURL
        }) else {
            
            throw SigningEngineError.fileOperationFailed(
                "Main executable was not found in the Mach-O file list."
            )
        }
        
        let spi = try SecurityCodeSigningSPI.load()
        
        // One signer for every Mach-O file.
        
        let signer: CFTypeRef
        
        do {
            signer = try spi.createSigner(
                parameters: parameters as CFDictionary
            )
        } catch {
            throw SigningEngineError.signingFailed(
                "Unable to create Mach-O signer: " +
                error.localizedDescription
            )
        }
        
        progress?.totalUnitCount = Int64(files.count)
        progress?.completedUnitCount = 0
        
        var failures: [String] = []
        
        for file in files {
            
            autoreleasepool {
                
                do {
                    try signSingleFile(
                        file,
                        signer: signer,
                        appleIntermediateDERData: appleIntermediateDERData
                    )
                } catch {
                    
                    failures.append(
                        "\(file.path): \(error.localizedDescription)"
                    )
                }
                
                progress?.completedUnitCount += 1
            }
        }
        
        guard failures.isEmpty else {
            throw SigningEngineError.signingFailed(
                failures.joined(separator: "\n")
            )
        }
    }
    
    // MARK: Sign Single File
    
    private static func signSingleFile(
        _ fileURL: URL,
        parameters: CFDictionary,
        appleIntermediateDERData: Data?
    ) throws {
        
        let spi = try SecurityCodeSigningSPI.load()
        
        let signer = try spi.createSigner(
            parameters: parameters
        )
        
        try signSingleFile(
            fileURL,
            signer: signer,
            appleIntermediateDERData: appleIntermediateDERData
        )
    }
    
    private static func signSingleFile(
        _ fileURL: URL,
        signer: CFTypeRef,
        appleIntermediateDERData: Data?,
        verifyAfterSigning: Bool = false
    ) throws {
        
        let fileManager = FileManager.default
        
        let temporaryDirectory = fileURL
            .deletingLastPathComponent()
            .appendingPathComponent(
                ".lc-sign-\(UUID().uuidString)",
                isDirectory: true
            )
        
        try fileManager.createDirectory(
            at: temporaryDirectory,
            withIntermediateDirectories: false
        )
        
        defer {
            try? fileManager.removeItem(
                at: temporaryDirectory
            )
        }
        
        let temporaryFile = temporaryDirectory
            .appendingPathComponent(
                fileURL.lastPathComponent
            )
        
        try fileManager.copyItem(
            at: fileURL,
            to: temporaryFile
        )
        
        // Apply signature to the temporary copy.
        
        try applySignature(
            to: temporaryFile,
            signer: signer,
            appleIntermediateDERData: appleIntermediateDERData
        )
        if verifyAfterSigning {
            try verifySignature(
                at: temporaryFile,
                flags: SecurityCodeSigningSPI.load()
                    .allArchitecturesVerificationFlags
            )
        }
        // Replace the original file only after signing succeeds.
        
        let result = temporaryFile.withUnsafeFileSystemRepresentation {
            sourcePath in
            
            fileURL.withUnsafeFileSystemRepresentation {
                destinationPath in
                
                guard let sourcePath,
                      let destinationPath else {
                    return Int32(-1)
                }
                
                return Darwin.rename(
                    sourcePath,
                    destinationPath
                )
            }
        }
        
        guard result == 0 else {
            throw SigningEngineError.fileOperationFailed(
                "Unable to replace \(fileURL.lastPathComponent): errno \(errno)"
            )
        }
    }
    
    // MARK: Apply Signature and Retry
    
    private static func applySignature(
        to fileURL: URL,
        signer: CFTypeRef,
        appleIntermediateDERData: Data?
    ) throws {
        
        let spi = try SecurityCodeSigningSPI.load()
        
        do {
            
            try performSignature(
                at: fileURL,
                signer: signer,
                spi: spi
            )
            
        } catch let error as SecurityCodeSigningSPIError {
            
            guard error.status == errSecInternalComponent else {
                throw error
            }
            
            guard let intermediateData = appleIntermediateDERData,
                  !intermediateData.isEmpty else {
                
                throw SigningEngineError.intermediateDataRequired
            }
            
            try AppleIntermediateInstaller.shared.install(
                derData: intermediateData
            )
            
            // Retry exactly once.
            
            try performSignature(
                at: fileURL,
                signer: signer,
                spi: spi
            )
        }
    }
    
    // MARK: Verify Signature
    
    private static 
    func verifySignature(
        at url: URL,
        flags: UInt32 = 0
    ) throws {
        
        let spi = try SecurityCodeSigningSPI.load()
        
        let staticCode: CFTypeRef
        
        do {
            staticCode = try spi.createStaticCode(at: url)
        } catch {
            throw SigningEngineError.signingFailed(
                "Unable to create code reference for verification: " +
                error.localizedDescription
            )
        }
        
        // MARK: Signing Information Diagnostics
        
        var diagnosticsText = """
    Signing Diagnostics
    File: \(url.lastPathComponent)
    """
        
        do {
            
            let diagnostics =
            try spi.copySigningInformationDiagnostics(
                staticCode: staticCode
            )
            
            diagnosticsText += """
        
        
        \(diagnostics.description)
        """
            
        } catch {
            
            diagnosticsText += """
        
        
        Signing information unavailable:
        \(error.localizedDescription)
        """
        }
        
        print(diagnosticsText)
        
        // MARK: Signature Verification
        
        do {
            
            try spi.checkValidity(
                staticCode: staticCode,
                flags: flags
            )
            
        } catch {
            
            throw SigningEngineError.signingFailed(
            """
            Code signature verification failed.
            
            \(diagnosticsText)
            
            Verification Error:
            \(error.localizedDescription)
            """
            )
        }
    }

    
    // MARK: Perform Signature
    
    private static func performSignature(
        at fileURL: URL,
        signer: CFTypeRef,
        spi: SecurityCodeSigningSPI
    ) throws {
        
        let staticCode = try spi.createStaticCode(
            at: fileURL
        )
        
        try spi.addSignature(
            signer: signer,
            staticCode: staticCode
        )
    }
    
    // MARK: Mach-O Discovery
    
    private static func nestedMachOFiles(
        in bundleURL: URL
    ) throws -> [URL] {
        
        let fileManager = FileManager.default
        
        var enumerationError: Error?
        
        guard let enumerator = fileManager.enumerator(
            at: bundleURL,
            includingPropertiesForKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey
            ],
            options: [],
            errorHandler: { _, error in
                enumerationError = error
                return false
            }
        ) else {
            
            throw SigningEngineError.fileOperationFailed(
                "Unable to enumerate application bundle."
            )
        }
        
        var files: [URL] = []
        
        for case let url as URL in enumerator {
            
            let values = try url.resourceValues(
                forKeys: [
                    .isRegularFileKey,
                    .isSymbolicLinkKey
                ]
            )
            
            guard values.isRegularFile == true,
                  values.isSymbolicLink != true else {
                continue
            }
            
            if isMachOFile(url) {
                files.append(url)
            }
        }
        
        if let enumerationError {
            throw enumerationError
        }
        
        // Sign nested binaries before their parent directories.
        
        files.sort { left, right in
            
            let leftDepth = left.pathComponents.count
            let rightDepth = right.pathComponents.count
            
            if leftDepth != rightDepth {
                return leftDepth > rightDepth
            }
            
            return left.path < right.path
        }
        
        return files
    }
    
    // MARK: Mach-O Validation
    
    private static func isMachOFile(
        _ url: URL
    ) -> Bool {
        
        guard
            let data = try? Data(
                contentsOf: url,
                options: .mappedIfSafe
            ),
            data.count >= 8
        else {
            return false
        }
        
        let bytes = Array(data.prefix(8))
        
        // Fat Mach-O (32-bit / 64-bit).
        
        let fatMagics: [[UInt8]] = [
            [0xCA, 0xFE, 0xBA, 0xBE],
            [0xBE, 0xBA, 0xFE, 0xCA],
            [0xCA, 0xFE, 0xBA, 0xBF],
            [0xBF, 0xBA, 0xFE, 0xCA]
        ]
        
        if fatMagics.contains(Array(bytes.prefix(4))) {
            return true
        }
        
        // Thin Mach-O 64-bit, little-endian ARM64.
        
        if bytes[0...3].elementsEqual([
            0xCF, 0xFA, 0xED, 0xFE
        ]) {
            
            let cpuType =
            UInt32(bytes[4]) |
            (UInt32(bytes[5]) << 8) |
            (UInt32(bytes[6]) << 16) |
            (UInt32(bytes[7]) << 24)
            
            return cpuType == 0x0100000C
        }
        
        // Thin Mach-O 64-bit, big-endian ARM64.
        
        if bytes[0...3].elementsEqual([
            0xFE, 0xED, 0xFA, 0xCF
        ]) {
            
            let cpuType =
            (UInt32(bytes[4]) << 24) |
            (UInt32(bytes[5]) << 16) |
            (UInt32(bytes[6]) << 8) |
            UInt32(bytes[7])
            
            return cpuType == 0x0100000C
        }
        
        return false
    }
    
    // MARK: Bundle Metadata
    
    private static func readBundleIdentifier(
        at appURL: URL
    ) -> String? {
        
        let infoURL = appURL.appendingPathComponent(
            "Info.plist"
        )
        
        guard let data = try? Data(contentsOf: infoURL),
              let object = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
              ),
              let plist = object as? [String: Any] else {
            return nil
        }
        
        return plist["CFBundleIdentifier"] as? String
    }
}
extension SigningEngine {
    
    private static func loadAppleG3IntermediateDERData() -> Data? {
        if let url = Bundle.main.url(forResource: "AppleWWDRCAG3", withExtension: "cer")
            ?? Bundle.main.url(forResource: "AppleWWDRCAG3", withExtension: "der"),
           let data = try? Data(contentsOf: url),
           !data.isEmpty {
            return data
        }
        return nil
    }
    
    static func signApp(at appURL: URL) throws {
        let password: String
        do {
            password = try credentialManager.loadStoredPassword()
        } catch {
            throw SigningEngineError.signingFailed(
                "Unable to retrieve the saved P12 password from Keychain: " +
                error.localizedDescription
            )
        }
        
        try signApp(
            at: appURL,
            password: password,
            appleIntermediateDERData: AppleCertificates.wwdrG3DERData
        )
    }
}
