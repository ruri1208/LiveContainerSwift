
//
// SigningCredentialManager.swift
// App
//
// Manages exactly one container signing identity.
// The P12 and its password are stored separately in Keychain.
//

import Foundation
import Security

// MARK: - Errors

enum SigningCredentialError: LocalizedError {
    
    case privateKeyUnavailable
    case containerBundleIdentifierUnavailable
    case embeddedProfileUnavailable
    case certificateMismatch(String)
    case validationFailed(String)
    
    var errorDescription: String? {
        switch self {
        case .privateKeyUnavailable:
            return "The imported P12 does not contain a usable signing identity."
            
        case .containerBundleIdentifierUnavailable:
            return "The container Bundle ID is unavailable."
            
        case .embeddedProfileUnavailable:
            return "The container embedded.mobileprovision is unavailable."
            
        case .certificateMismatch(let message):
            return "The P12 certificate cannot sign this container: \(message)"
            
        case .validationFailed(let message):
            return "Signing credential validation failed: \(message)"
        }
    }
}

// MARK: - Signing Credential Manager

final class SigningCredentialManager {
    
    static let shared = SigningCredentialManager()
    
    private let certificateManager = CertificateManager.shared
    private let certificateVault = CertificateVault.shared
    private let profileManager = ProvisioningProfileManager.shared
    
    private init() {}
    
    // MARK: Container Profile
    
    private func embeddedProfileURL() throws -> URL {
        
        let url = Bundle.main.bundleURL
            .appendingPathComponent("embedded.mobileprovision")
        
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw SigningCredentialError.embeddedProfileUnavailable
        }
        
        return url
    }
    
    private func loadContainerProfile() throws -> ProvisioningProfile {
        
        let url = try embeddedProfileURL()
        
        do {
            return try profileManager.load(from: url)
        } catch {
            throw SigningCredentialError.validationFailed(
                error.localizedDescription
            )
        }
    }
    
    private func containerBundleIdentifier() throws -> String {
        
        guard let identifier = Bundle.main.bundleIdentifier,
              !identifier.isEmpty else {
            throw SigningCredentialError.containerBundleIdentifierUnavailable
        }
        
        return identifier
    }
    
    // MARK: Identity Validation
    
    private func validateIdentity(
        _ identity: SecIdentity,
        profile: ProvisioningProfile
    ) throws -> ProvisioningProfileValidation {
        
        var privateKey: SecKey?
        
        let keyStatus = SecIdentityCopyPrivateKey(
            identity,
            &privateKey
        )
        
        guard keyStatus == errSecSuccess,
              privateKey != nil else {
            throw SigningCredentialError.privateKeyUnavailable
        }
        
        var certificate: SecCertificate?
        
        let certificateStatus = SecIdentityCopyCertificate(
            identity,
            &certificate
        )
        
        guard certificateStatus == errSecSuccess,
              let certificate else {
            throw SigningCredentialError.privateKeyUnavailable
        }
        
        let certificateData = SecCertificateCopyData(
            certificate
        ) as Data
        
        let bundleIdentifier = try containerBundleIdentifier()
        
        let validation: ProvisioningProfileValidation
        
        do {
            validation = try profileManager.validate(
                profile: profile,
                bundleIdentifier: bundleIdentifier,
                signingCertificate: certificateData,
                deviceUDID: nil
            )
        } catch {
            throw SigningCredentialError.certificateMismatch(
                error.localizedDescription
            )
        }
        
        guard validation.canSign else {
            throw SigningCredentialError.certificateMismatch(
                "The certificate is not authorized by the container provisioning profile."
            )
        }
        
        return validation
    }
    
    // MARK: Import P12
    
    /// Validates the P12 before saving its data and password.
    
    @discardableResult
    func importPKCS12(
        data: Data,
        password: String
    ) throws -> P12ImportResult {
        
        let result = try certificateManager.importPKCS12(
            data: data,
            password: password
        )
        
        guard result.canSign,
              result.identity != nil else {
            throw SigningCredentialError.privateKeyUnavailable
        }
        
        try certificateVault.save(p12Data: data)
        try certificateVault.savePassword(password)
        
        return result
    }
    
    // MARK: Load P12
    
    func loadPKCS12() throws -> Data {
        try certificateVault.load()
    }
    
    // MARK: Load Stored Password
    
    func loadStoredPassword() throws -> String {
        try certificateVault.loadPassword()
    }
    // MARK: Load Stored Certificate Result
    
    func loadStoredCertificateResult() throws -> P12ImportResult {
        let p12Data = try loadPKCS12()
        let password = try loadStoredPassword()
        return try certificateManager.importPKCS12(
            data: p12Data,
            password: password
        )
    }
    // MARK: Delete Identity and Password
    
    func deletePKCS12() throws {
        try certificateVault.deleteAll()
    }
    
    // MARK: Identity Availability
    
    func hasSigningIdentity() throws -> Bool {
        try certificateVault.contains()
    }
    
    func hasStoredPassword() throws -> Bool {
        try certificateVault.containsPassword()
    }
    
    // MARK: Validate Saved Identity
    
    /// Validates the saved P12 using its Keychain password.
    
    func validateStored() throws -> ProvisioningProfileValidation {
        
        let password = try loadStoredPassword()
        
        return try validate(
            password: password
        )
    }
    
    /// Re-imports the saved P12 using the supplied password,
    /// then validates it against the container embedded profile.
    
    func validate(
        password: String,
        profileURL: URL? = nil,
        bundleIdentifier: String? = nil,
        deviceUDID: String? = nil
    ) throws -> ProvisioningProfileValidation {
        
        let p12Data = try loadPKCS12()
        
        let imported = try certificateManager.importPKCS12(
            data: p12Data,
            password: password
        )
        
        guard imported.canSign,
              let identity = imported.identity else {
            throw SigningCredentialError.privateKeyUnavailable
        }
        
        let profile: ProvisioningProfile
        
        if let profileURL {
            do {
                profile = try profileManager.load(from: profileURL)
            } catch {
                throw SigningCredentialError.validationFailed(
                    error.localizedDescription
                )
            }
        } else {
            profile = try loadContainerProfile()
        }
        
        let actualBundleIdentifier = try containerBundleIdentifier()
        
        if let bundleIdentifier,
           bundleIdentifier != actualBundleIdentifier {
            throw SigningCredentialError.validationFailed(
                "The supplied Bundle ID does not match the container Bundle ID."
            )
        }
        
        return try validateIdentity(
            identity,
            profile: profile
        )
    }
}

// MARK: - Stored Profile

struct StoredProvisioningProfile {
    
    let profile: ProvisioningProfile
    let fileURL: URL
}
