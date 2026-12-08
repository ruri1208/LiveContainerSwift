
//
// CertificateManager.swift
// App
//
// PKCS#12 certificate and identity import.
// Uses Apple's Security framework first,
// with the custom Swift PKCS#12 parser as fallback.
//

import Foundation
import Security
import CoreFoundation

// MARK: - Models

struct P12ImportResult {
    
    let certificate: SecCertificate
    let identity: SecIdentity?
    let subjectName: String
    let canSign: Bool
    let importWarning: String?
    
    var certificateData: Data? {
        SecCertificateCopyData(certificate) as Data
    }
}

// MARK: - Errors

enum CertificateManagerError: LocalizedError {
    
    case unreadableFile
    case invalidPasswordOrP12
    case invalidPKCS12Structure
    case certificateNotFound
    case invalidCertificate
    case identityNotFound
    case securityError(OSStatus)
    
    var errorDescription: String? {
        
        switch self {
            
        case .unreadableFile:
            return "Unable to read the P12 file."
            
        case .invalidPasswordOrP12:
            return "The password is incorrect or the P12 file is invalid."
            
        case .invalidPKCS12Structure:
            return "Invalid PKCS#12 ASN.1 structure."
            
        case .certificateNotFound:
            return "No readable X.509 certificate was found in the P12 file."
            
        case .invalidCertificate:
            return "The extracted X.509 certificate is invalid."
            
        case .identityNotFound:
            return "The certificate was found, but no signing identity is available."
            
        case .securityError(let status):
            return "Security framework error: \(status)"
        }
    }
}

// MARK: - Certificate Manager

final class CertificateManager {
    
    static let shared = CertificateManager()
    
    private init() {}
    
    // MARK: Import from URL
    
    func importPKCS12(
        from url: URL,
        password: String
    ) throws -> P12ImportResult {
        
        let data: Data
        
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw CertificateManagerError.unreadableFile
        }
        
        return try importPKCS12(
            data: data,
            password: password
        )
    }
    
    // MARK: Import from Data
    
    /// Imports a PKCS#12 file.
    ///
    /// Import order:
    /// 1. Apple's Security framework.
    /// 2. Custom pure Swift PKCS#12 parser.
    ///
    /// The password is never stored.
    
    func importPKCS12(
        data: Data,
        password: String
    ) throws -> P12ImportResult {
        
        guard !data.isEmpty else {
            throw CertificateManagerError.invalidPKCS12Structure
        }
        
        // 1. Native Security.framework import.
        
        if let nativeResult = tryImportUsingSecurity(
            data: data,
            password: password
        ) {
            return nativeResult
        }
        
        // 2. Custom Swift parser fallback.
        
        let identity = try PKCS12Parser.identity(
            with: data,
            password: password
        )
        
        return try makeImportResult(
            identity: identity,
            warning: "Imported using the built-in PKCS#12 parser."
        )
    }
    
    // MARK: Native Security Import
    
    private func tryImportUsingSecurity(
        data: Data,
        password: String
    ) -> P12ImportResult? {
        
        let options: [String: Any] = [
            kSecImportExportPassphrase as String: password
        ]
        
        var importedItems: CFArray?
        
        let status = SecPKCS12Import(
            data as CFData,
            options as CFDictionary,
            &importedItems
        )
        
        guard status == errSecSuccess,
              let importedItems else {
            return nil
        }
        
        guard let items = importedItems as? [[String: Any]],
              let firstItem = items.first,
              let identityValue = firstItem[
                kSecImportItemIdentity as String
              ] else {
            return nil
        }
        
        // Security.framework guarantees that this dictionary
        // entry contains a SecIdentity.
        //
        // Check its Core Foundation type before bridging.
        // This avoids the "conditional downcast always succeeds"
        // compiler warning.
        
        let identityObject = identityValue as CFTypeRef
        
        guard CFGetTypeID(identityObject) == SecIdentityGetTypeID() else {
            return nil
        }
        
        let identity = identityValue as! SecIdentity
        
        return try? makeImportResult(
            identity: identity,
            warning: nil
        )
    }
    
    // MARK: Build Import Result
    
    private func makeImportResult(
        identity: SecIdentity,
        warning: String?
    ) throws -> P12ImportResult {
        
        // Obtain the certificate associated with the identity.
        
        var certificate: SecCertificate?
        
        let certificateStatus = SecIdentityCopyCertificate(
            identity,
            &certificate
        )
        
        guard certificateStatus == errSecSuccess,
              let certificate else {
            throw CertificateManagerError.certificateNotFound
        }
        
        // Verify that the private key is accessible.
        
        var privateKey: SecKey?
        
        let keyStatus = SecIdentityCopyPrivateKey(
            identity,
            &privateKey
        )
        
        guard keyStatus == errSecSuccess,
              let privateKey else {
            throw CertificateManagerError.identityNotFound
        }
        
        // Verify that the certificate contains readable data.
        
        let certificateData = SecCertificateCopyData(
            certificate
        ) as Data
        
        guard !certificateData.isEmpty else {
            throw CertificateManagerError.invalidCertificate
        }
        
        // Obtain the certificate subject.
        
        let subjectName =
        SecCertificateCopySubjectSummary(certificate)
        as String? ?? "Unknown Certificate"
        
        // The identity and private key are both available.
        
        _ = privateKey
        
        return P12ImportResult(
            certificate: certificate,
            identity: identity,
            subjectName: subjectName,
            canSign: true,
            importWarning: warning
        )
    }
}
