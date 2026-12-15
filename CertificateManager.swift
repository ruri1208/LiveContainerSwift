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
    let expirationDate: Date?
    let teamID: String?
    
    var certificateID: String? {
        Self.extractAppleID(from: subjectName)
    }
    
    var certificateData: Data? {
        SecCertificateCopyData(certificate) as Data
    }
    
    static func extractAppleID(from text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        
        let emailPattern = #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#
        let sanitizedText: String
        if let emailRegex = try? NSRegularExpression(pattern: emailPattern, options: []) {
            let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
            sanitizedText = emailRegex.stringByReplacingMatches(in: text, options: [], range: fullRange, withTemplate: " ")
        } else {
            sanitizedText = text
        }
        
        guard !sanitizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        
        let patterns = [
            #"(?:iPhone|Apple)\s+(?:Developer|Distribution)[^:\n]*:\s*([A-Za-z0-9]{10})"#,
            #"\(([A-Za-z0-9]{10})\)"#,
            #"(?<![A-Za-z0-9@._%+-])([A-Za-z0-9]{10})(?![A-Za-z0-9@._%+-])"#
        ]
        
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                continue
            }
            let range = NSRange(sanitizedText.startIndex..<sanitizedText.endIndex, in: sanitizedText)
            if let match = regex.firstMatch(in: sanitizedText, range: range),
               match.numberOfRanges > 1,
               let r = Range(match.range(at: 1), in: sanitizedText) {
                return String(sanitizedText[r])
            }
        }
        return nil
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
        
        var certificate: SecCertificate?
        
        let certificateStatus = SecIdentityCopyCertificate(
            identity,
            &certificate
        )
        
        guard certificateStatus == errSecSuccess,
              let certificate else {
            throw CertificateManagerError.certificateNotFound
        }
        
        var privateKey: SecKey?
        
        let keyStatus = SecIdentityCopyPrivateKey(
            identity,
            &privateKey
        )
        
        guard keyStatus == errSecSuccess,
              let privateKey else {
            throw CertificateManagerError.identityNotFound
        }
        
        let certificateData = SecCertificateCopyData(
            certificate
        ) as Data
        
        guard !certificateData.isEmpty else {
            throw CertificateManagerError.invalidCertificate
        }
        
        let subjectName =
        SecCertificateCopySubjectSummary(certificate)
        as String? ?? "Unknown Certificate"
        
        let certWrapper = LCCertWrapper(certificate: certificate)
        let expirationDate = certWrapper.notValidAfter
        let teamID = certWrapper.organizationalUnit
        
        _ = privateKey
        
        return P12ImportResult(
            certificate: certificate,
            identity: identity,
            subjectName: subjectName,
            canSign: true,
            importWarning: warning,
            expirationDate: expirationDate,
            teamID: teamID
        )
    }
}
