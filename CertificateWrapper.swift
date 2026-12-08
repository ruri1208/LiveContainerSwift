
//
// CertificateWrapper.swift
//
// LiveContainer-style certificate wrapper.
// Uses private Security.framework certificate APIs through dlsym.
//

import Foundation
import Security
import CoreFoundation
import Darwin

// MARK: - Errors

enum CertificateWrapperError: LocalizedError {
    
    case invalidPKCS12
    case certificateUnavailable
    case intermediateCertificateUnavailable
    case securityFrameworkUnavailable
    case missingPrivateSymbol(String)
    case trustCreationFailed(OSStatus)
    case trustPolicyCreationFailed
    case trustConfigurationFailed(OSStatus)
    case certificateValidationFailed(String)
    
    var errorDescription: String? {
        switch self {
            
        case .invalidPKCS12:
            return "Unable to import the PKCS#12 identity."
            
        case .certificateUnavailable:
            return "Unable to obtain the identity certificate."
            
        case .intermediateCertificateUnavailable:
            return "Unable to create the Apple intermediate certificate."
            
        case .securityFrameworkUnavailable:
            return "Unable to load Security.framework."
            
        case .missingPrivateSymbol(let name):
            return "Missing Security.framework symbol: \(name)."
            
        case .trustCreationFailed(let status):
            return "SecTrustCreateWithCertificates failed: \(status)."
            
        case .trustPolicyCreationFailed:
            return "Unable to create the certificate revocation policy."
            
        case .trustConfigurationFailed(let status):
            return "Unable to configure certificate trust: \(status)."
            
        case .certificateValidationFailed(let message):
            return "Certificate validation failed: \(message)."
        }
    }
}

// MARK: - Private Certificate SPI

private final class CertificatePrivateSPI {
    
    typealias CopyOrganizationalUnitFunction =
    @convention(c) (
        SecCertificate
    ) -> Unmanaged<CFArray>?
    
    typealias NotValidAfterFunction =
    @convention(c) (
        SecCertificate
    ) -> CFAbsoluteTime
    
    static let shared: CertificatePrivateSPI? = {
        try? CertificatePrivateSPI()
    }()
    
    private let handle: UnsafeMutableRawPointer
    
    private let copyOrganizationalUnitFunction:
    CopyOrganizationalUnitFunction
    
    private let notValidAfterFunction:
    NotValidAfterFunction
    
    private init() throws {
        
        let path =
        "/System/Library/Frameworks/Security.framework/Security"
        
        guard let framework = dlopen(
            path,
            RTLD_NOW | RTLD_LOCAL
        ) else {
            throw CertificateWrapperError.securityFrameworkUnavailable
        }
        
        handle = framework
        
        guard let organizationalUnitSymbol = dlsym(
            framework,
            "SecCertificateCopyOrganizationalUnit"
        ) else {
            dlclose(framework)
            
            throw CertificateWrapperError.missingPrivateSymbol(
                "SecCertificateCopyOrganizationalUnit"
            )
        }
        
        guard let expirationSymbol = dlsym(
            framework,
            "SecCertificateNotValidAfter"
        ) else {
            dlclose(framework)
            
            throw CertificateWrapperError.missingPrivateSymbol(
                "SecCertificateNotValidAfter"
            )
        }
        
        copyOrganizationalUnitFunction = unsafeBitCast(
            organizationalUnitSymbol,
            to: CopyOrganizationalUnitFunction.self
        )
        
        notValidAfterFunction = unsafeBitCast(
            expirationSymbol,
            to: NotValidAfterFunction.self
        )
    }
    
    deinit {
        dlclose(handle)
    }
    
    func copyOrganizationalUnit(
        certificate: SecCertificate
    ) -> CFArray? {
        
        guard let unmanaged =
                copyOrganizationalUnitFunction(certificate) else {
            return nil
        }
        
        return unmanaged.takeRetainedValue()
    }
    
    func notValidAfter(
        certificate: SecCertificate
    ) -> CFAbsoluteTime {
        
        notValidAfterFunction(certificate)
    }
}

// MARK: - LCCertWrapper

final class LCCertWrapper {
    
    let certificate: SecCertificate
    
    init(certificate: SecCertificate) {
        self.certificate = certificate
    }
    
    // MARK: - Import PKCS#12
    
    static func certificateWithPKCS12Data(
        _ data: Data,
        password: String
    ) throws -> LCCertWrapper {
        
        guard !data.isEmpty else {
            throw CertificateWrapperError.invalidPKCS12
        }
        
        let identity = try PKCS12Parser.identity(
            with: data,
            password: password
        )
        
        var certificate: SecCertificate?
        
        let status = SecIdentityCopyCertificate(
            identity,
            &certificate
        )
        
        guard status == errSecSuccess,
              let certificate else {
            throw CertificateWrapperError.certificateUnavailable
        }
        
        return LCCertWrapper(
            certificate: certificate
        )
    }
    
    // MARK: - Organizational Unit
    
    /// Returns the first Subject Organizational Unit.
    ///
    /// For Apple Development certificates this is normally the Team ID.
    var organizationalUnit: String? {
        
        guard let spi = CertificatePrivateSPI.shared,
              let values = spi.copyOrganizationalUnit(
                certificate: certificate
              ),
              CFArrayGetCount(values) > 0,
              let value = CFArrayGetValueAtIndex(values, 0) else {
            return nil
        }
        
        let string = unsafeBitCast(
            value,
            to: CFString.self
        )
        
        return string as String
    }
    
    // MARK: - Expiration Date
    
    /// Returns the certificate expiration date.
    var notValidAfter: Date? {
        
        guard let spi = CertificatePrivateSPI.shared else {
            return nil
        }
        
        let absoluteTime = spi.notValidAfter(
            certificate: certificate
        )
        
        // SecCertificateNotValidAfter returns 0 when unavailable.
        guard absoluteTime != 0 else {
            return nil
        }
        
        return Date(
            timeIntervalSinceReferenceDate: absoluteTime
        )
    }
    
    // MARK: - Trust Validation
    
    /// Validates the leaf certificate using the supplied intermediate.
    ///
    /// The intermediate is included in the certificate chain.
    /// It is not automatically treated as a trusted root.
    func checkValidityWithError(
        intermediateDERData: Data
    ) throws {
        
        guard !intermediateDERData.isEmpty,
              let intermediate = SecCertificateCreateWithData(
                nil,
                intermediateDERData as CFData
              ) else {
            throw CertificateWrapperError.intermediateCertificateUnavailable
        }
        
        let certificates: [SecCertificate] = [
            certificate,
            intermediate
        ]
        
        let basicPolicy = SecPolicyCreateBasicX509()
        
        let revocationOptions =
        CFOptionFlags(kSecRevocationRequirePositiveResponse) |
        CFOptionFlags(1 << 5)
        
        guard let revocationPolicy = SecPolicyCreateRevocation(
            revocationOptions
        ) else {
            throw CertificateWrapperError.trustPolicyCreationFailed
        }
        
        let policies: [SecPolicy] = [
            basicPolicy,
            revocationPolicy
        ]
        
        var trust: SecTrust?
        
        let createStatus = SecTrustCreateWithCertificates(
            certificates as CFArray,
            policies as CFArray,
            &trust
        )
        
        guard createStatus == errSecSuccess,
              let trust else {
            throw CertificateWrapperError.trustCreationFailed(
                createStatus
            )
        }
        
        let fetchStatus = SecTrustSetNetworkFetchAllowed(
            trust,
            true
        )
        
        guard fetchStatus == errSecSuccess else {
            throw CertificateWrapperError.trustConfigurationFailed(
                fetchStatus
            )
        }
        
        var evaluationError: CFError?
        
        let valid = SecTrustEvaluateWithError(
            trust,
            &evaluationError
        )
        
        guard valid else {
            
            let message = evaluationError.map {
                CFErrorCopyDescription($0) as String
            } ?? "Unknown certificate trust error"
            
            throw CertificateWrapperError.certificateValidationFailed(
                message
            )
        }
    }
}
