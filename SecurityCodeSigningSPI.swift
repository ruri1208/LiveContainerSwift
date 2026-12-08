
//
// SecurityCodeSigningSPI.swift
//
// Dynamically loaded Security.framework code-signing SPI.
// Includes signing information and certificate-chain diagnostics.
//

import Foundation
import CoreFoundation
import Security
import Darwin

// MARK: - Errors

enum SecurityCodeSigningSPIError: LocalizedError {
    
    case frameworkLoadFailed(String)
    case missingSymbol(String)
    case missingConstant(String)
    case operationFailed(String, OSStatus)
    case missingResult(String)
    case signingFailed(OSStatus, String?)
    
    var status: OSStatus? {
        switch self {
        case .signingFailed(let status, _):
            return status
            
        case .operationFailed(_, let status):
            return status
            
        default:
            return nil
        }
    }
    
    var errorDescription: String? {
        switch self {
            
        case .frameworkLoadFailed(let message):
            return "Unable to load Security.framework: \(message)"
            
        case .missingSymbol(let name):
            return "Missing Security.framework symbol: \(name)"
            
        case .missingConstant(let name):
            return "Missing Security.framework constant: \(name)"
            
        case .operationFailed(let operation, let status):
            return "\(operation) failed with OSStatus \(status)."
            
        case .missingResult(let operation):
            return "\(operation) returned no result."
            
        case .signingFailed(let status, let detail):
            return """
            Code signing failed with OSStatus \(status).
            \(detail ?? "No additional error information available.")
            """
        }
    }
}

// MARK: - Signing Information Diagnostics

struct CodeSigningInformationDiagnostics {
    
    let identifier: String?
    let teamIdentifier: String?
    
    let certificatesKeyAvailable: Bool
    let certificateCount: Int?
    let certificateSubjects: [String]
    
    var description: String {
        
        let identifierText =
        identifier ?? "<unavailable>"
        
        let teamText =
        teamIdentifier ?? "<unavailable>"
        
        let certificateCountText: String
        
        if let certificateCount {
            certificateCountText = "\(certificateCount)"
        } else {
            certificateCountText = "<unavailable>"
        }
        
        let certificateList: String
        
        if certificateSubjects.isEmpty {
            certificateList = "<no certificate subjects returned>"
        } else {
            certificateList = certificateSubjects
                .enumerated()
                .map { index, subject in
                    "[\(index)] \(subject)"
                }
                .joined(separator: "\n")
        }
        
        return """
        Code Signing Information
        
        Identifier: \(identifierText)
        Team Identifier: \(teamText)
        
        Certificates Key Available: \(certificatesKeyAvailable)
        Certificate Count: \(certificateCountText)
        
        Certificate Subjects:
        \(certificateList)
        """
    }
}

// MARK: - Security Code Signing SPI

final class SecurityCodeSigningSPI {
    
    // MARK: Function Types
    
    private typealias CopySigningInformationFunction =
    @convention(c) (
        CFTypeRef,
        UInt32,
        UnsafeMutablePointer<CFDictionary?>
    ) -> OSStatus
    
    private typealias CreateSignerFunction =
    @convention(c) (
        CFDictionary,
        UInt32,
        UnsafeMutablePointer<CFTypeRef?>
    ) -> OSStatus
    
    private typealias CreateStaticCodeFunction =
    @convention(c) (
        CFURL,
        UInt32,
        CFDictionary?,
        UnsafeMutablePointer<CFTypeRef?>
    ) -> OSStatus
    
    private typealias CheckValidityFunction =
    @convention(c) (
        CFTypeRef,
        UInt32,
        CFTypeRef?
    ) -> OSStatus
    
    typealias CheckValidityWithErrorsFunction =
    @convention(c) (
        CFTypeRef,
        UInt32,
        CFTypeRef?,
        UnsafeMutablePointer<Unmanaged<CFError>?>?
    ) -> OSStatus
    
    private typealias AddSignatureFunction =
    @convention(c) (
        CFTypeRef,
        CFTypeRef,
        UInt32,
        UnsafeMutablePointer<Unmanaged<CFError>?>?
    ) -> OSStatus
    
    // MARK: Verification Flag Values
    
    private enum VerificationFlags {
        
        static let checkAllArchitectures: UInt32 =
        1 << 0
        
        static let checkNestedCode: UInt32 =
        1 << 3
    }
    
    // MARK: Shared Instance
    
    private static let sharedResult:
    Result<SecurityCodeSigningSPI, Error> = Result {
        try SecurityCodeSigningSPI()
    }
    
    static func load() throws -> SecurityCodeSigningSPI {
        try sharedResult.get()
    }
    
    // MARK: Properties
    
    private let frameworkHandle: UnsafeMutableRawPointer
    
    private let copySigningInformationFunction:
    CopySigningInformationFunction?
    
    private let createSignerFunction:
    CreateSignerFunction
    
    private let createStaticCodeFunction:
    CreateStaticCodeFunction
    
    private let addSignatureFunction:
    AddSignatureFunction
    
    private let checkValidityFunction:
    CheckValidityFunction
    
    private let checkValidityWithErrorsFunction:
    CheckValidityWithErrorsFunction?
    
    let identityKey: String
    let identifierKey: String
    let entitlementsKey: String
    
    private let entitlementsDictionaryKey: String?
    
    private let codeInfoIdentifierKey: String?
    private let codeInfoTeamIdentifierKey: String?
    private let codeInfoCertificatesKey: String?
    
    private let signingInformationFlagValue: UInt32
    
    // MARK: Initialization
    
    private init() throws {
        
        let path =
        "/System/Library/Frameworks/Security.framework/Security"
        
        guard let handle = dlopen(
            path,
            RTLD_NOW | RTLD_LOCAL
        ) else {
            
            let message = dlerror().map {
                String(cString: $0)
            } ?? "Unknown loader error"
            
            throw SecurityCodeSigningSPIError.frameworkLoadFailed(
                message
            )
        }
        
        frameworkHandle = handle
        
        func resolveSymbol(
            _ name: String
        ) throws -> UnsafeMutableRawPointer {
            
            guard let symbol = dlsym(handle, name) else {
                throw SecurityCodeSigningSPIError.missingSymbol(name)
            }
            
            return symbol
        }
        
        func resolveOptionalSymbol(
            _ name: String
        ) -> UnsafeMutableRawPointer? {
            
            dlsym(handle, name)
        }
        
        func resolveConstant(
            _ name: String
        ) throws -> String {
            
            let address = try resolveSymbol(name)
            
            let pointer = address.assumingMemoryBound(
                to: CFString?.self
            )
            
            guard let value = pointer.pointee else {
                throw SecurityCodeSigningSPIError.missingConstant(name)
            }
            
            return value as String
        }
        
        func resolveOptionalConstant(
            _ name: String
        ) -> String? {
            
            guard let address = resolveOptionalSymbol(name) else {
                return nil
            }
            
            let pointer = address.assumingMemoryBound(
                to: CFString?.self
            )
            
            guard let value = pointer.pointee else {
                return nil
            }
            
            return value as String
        }
        
        do {
            
            // Required signing functions
            
            createSignerFunction = unsafeBitCast(
                try resolveSymbol(
                    "SecCodeSignerCreate"
                ),
                to: CreateSignerFunction.self
            )
            
            createStaticCodeFunction = unsafeBitCast(
                try resolveSymbol(
                    "SecStaticCodeCreateWithPathAndAttributes"
                ),
                to: CreateStaticCodeFunction.self
            )
            
            addSignatureFunction = unsafeBitCast(
                try resolveSymbol(
                    "SecCodeSignerAddSignatureWithErrors"
                ),
                to: AddSignatureFunction.self
            )
            
            checkValidityFunction = unsafeBitCast(
                try resolveSymbol(
                    "SecStaticCodeCheckValidity"
                ),
                to: CheckValidityFunction.self
            )
            
            // Optional detailed verification function
            
            if let symbol = resolveOptionalSymbol(
                "SecStaticCodeCheckValidityWithErrors"
            ) {
                
                checkValidityWithErrorsFunction =
                unsafeBitCast(
                    symbol,
                    to: CheckValidityWithErrorsFunction.self
                )
                
            } else {
                
                checkValidityWithErrorsFunction = nil
            }
            
            // Required signer dictionary keys
            
            identityKey = try resolveConstant(
                "kSecCodeSignerIdentity"
            )
            
            identifierKey = try resolveConstant(
                "kSecCodeSignerIdentifier"
            )
            
            entitlementsKey = try resolveConstant(
                "kSecCodeSignerEntitlements"
            )
            
            // Optional signing information API
            
            if let symbol = resolveOptionalSymbol(
                "SecCodeCopySigningInformation"
            ) {
                
                copySigningInformationFunction = unsafeBitCast(
                    symbol,
                    to: CopySigningInformationFunction.self
                )
                
            } else {
                
                copySigningInformationFunction = nil
            }
            
            // kSecCSSigningInformation = 1 << 1
            
            signingInformationFlagValue = 1 << 1
            
            // Optional signing information dictionary keys
            
            entitlementsDictionaryKey =
            resolveOptionalConstant(
                "kSecCodeInfoEntitlementsDict"
            )
            
            codeInfoIdentifierKey =
            resolveOptionalConstant(
                "kSecCodeInfoIdentifier"
            )
            
            codeInfoTeamIdentifierKey =
            resolveOptionalConstant(
                "kSecCodeInfoTeamIdentifier"
            )
            
            codeInfoCertificatesKey =
            resolveOptionalConstant(
                "kSecCodeInfoCertificates"
            )
            
        } catch {
            
            dlclose(handle)
            throw error
        }
    }
    
    deinit {
        dlclose(frameworkHandle)
    }
    
    // MARK: Create Signer
    
    func createSigner(
        parameters: CFDictionary,
        flags: UInt32 = 0
    ) throws -> CFTypeRef {
        
        var signer: CFTypeRef?
        
        let status = createSignerFunction(
            parameters,
            flags,
            &signer
        )
        
        guard status == errSecSuccess else {
            throw SecurityCodeSigningSPIError.operationFailed(
                "SecCodeSignerCreate",
                status
            )
        }
        
        guard let signer else {
            throw SecurityCodeSigningSPIError.missingResult(
                "SecCodeSignerCreate"
            )
        }
        
        return signer
    }
    
    // MARK: Create Static Code
    
    func createStaticCode(
        at url: URL,
        flags: UInt32 = 0
    ) throws -> CFTypeRef {
        
        var staticCode: CFTypeRef?
        
        let status = createStaticCodeFunction(
            url as CFURL,
            flags,
            [:] as CFDictionary,
            &staticCode
        )
        
        guard status == errSecSuccess else {
            throw SecurityCodeSigningSPIError.operationFailed(
                "SecStaticCodeCreateWithPathAndAttributes",
                status
            )
        }
        
        guard let staticCode else {
            throw SecurityCodeSigningSPIError.missingResult(
                "SecStaticCodeCreateWithPathAndAttributes"
            )
        }
        
        return staticCode
    }
    
    // MARK: Add Signature
    
    func addSignature(
        signer: CFTypeRef,
        staticCode: CFTypeRef,
        flags: UInt32 = 0
    ) throws {
        
        var signingError: Unmanaged<CFError>?
        
        let status = addSignatureFunction(
            signer,
            staticCode,
            flags,
            &signingError
        )
        
        let detail: String?
        
        if let signingError {
            let error = signingError.takeRetainedValue()
            detail = CFErrorCopyDescription(error) as String
        } else {
            detail = nil
        }
        
        guard status == errSecSuccess else {
            throw SecurityCodeSigningSPIError.signingFailed(
                status,
                detail
            )
        }
    }
    
    // MARK: Verification Flags
    
    var allArchitecturesVerificationFlags: UInt32 {
        VerificationFlags.checkAllArchitectures
    }
    
    var bundleVerificationFlags: UInt32 {
        VerificationFlags.checkAllArchitectures |
        VerificationFlags.checkNestedCode
    }
    
    // MARK: Error Details
    
    private func describeValidationError(
        _ error: CFError
    ) -> String {
        
        let domain = CFErrorGetDomain(error) as String
        let code = CFErrorGetCode(error)
        let description = CFErrorCopyDescription(error) as String
        
        let userInfo = CFErrorCopyUserInfo(error) as NSDictionary
        
        let entries = userInfo.map { key, value in
            "\(key): \(value)"
        }.sorted()
        
        return """
        CFError Domain: \(domain)
        CFError Code: \(code)
        Description: \(description)
        UserInfo:
        \(entries.joined(separator: "\n"))
        """
    }
    
    // MARK: Check Signature Validity With Details
    
    func checkValidityWithDetails(
        staticCode: CFTypeRef,
        flags: UInt32 = 0
    ) throws {
        
        guard let checkValidityWithErrorsFunction else {
            
            let status = checkValidityFunction(
                staticCode,
                flags,
                nil
            )
            
            guard status == errSecSuccess else {
                throw SecurityCodeSigningSPIError.signingFailed(
                    status,
                    "SecStaticCodeCheckValidityWithErrors is unavailable."
                )
            }
            
            return
        }
        
        var errorPointer: Unmanaged<CFError>?
        
        let status = checkValidityWithErrorsFunction(
            staticCode,
            flags,
            nil,
            &errorPointer
        )
        
        guard status == errSecSuccess else {
            
            let detail: String
            
            if let errorPointer {
                let cfError = errorPointer.takeRetainedValue()
                detail = describeValidationError(cfError)
            } else {
                detail = """
                SecStaticCodeCheckValidityWithErrors returned no CFError.
                """
            }
            
            throw SecurityCodeSigningSPIError.signingFailed(
                status,
                detail
            )
        }
        
        if let errorPointer {
            errorPointer.release()
        }
    }

    // MARK: Copy Signing Information
    
    private func copySigningInformation(
        staticCode: CFTypeRef
    ) throws -> NSDictionary {
        
        guard let copySigningInformationFunction else {
            throw SecurityCodeSigningSPIError.missingSymbol(
                "SecCodeCopySigningInformation"
            )
        }
        
        var information: CFDictionary?
        
        let status = copySigningInformationFunction(
            staticCode,
            signingInformationFlagValue,
            &information
        )
        
        guard status == errSecSuccess else {
            throw SecurityCodeSigningSPIError.operationFailed(
                "SecCodeCopySigningInformation",
                status
            )
        }
        
        guard let information else {
            throw SecurityCodeSigningSPIError.missingResult(
                "SecCodeCopySigningInformation"
            )
        }
        
        return information as NSDictionary
    }
    
    // MARK: Copy Signing Diagnostics
    
    func copySigningInformationDiagnostics(
        staticCode: CFTypeRef
    ) throws -> CodeSigningInformationDiagnostics {
        
        let dictionary = try copySigningInformation(
            staticCode: staticCode
        )
        
        let identifier: String?
        
        if let key = codeInfoIdentifierKey {
            identifier = dictionary[key] as? String
        } else {
            identifier = nil
        }
        
        let teamIdentifier: String?
        
        if let key = codeInfoTeamIdentifierKey {
            teamIdentifier = dictionary[key] as? String
        } else {
            teamIdentifier = nil
        }
        
        var certificateCount: Int?
        var certificateSubjects: [String] = []
        
        if let certificatesKey = codeInfoCertificatesKey {
            
            if let certificates = dictionary[
                certificatesKey
            ] as? [SecCertificate] {
                
                certificateCount = certificates.count
                
                certificateSubjects = certificates.map {
                    certificate in
                    
                    SecCertificateCopySubjectSummary(
                        certificate
                    ) as String? ?? "<unknown certificate subject>"
                }
                
            } else if let certificates = dictionary[
                certificatesKey
            ] as? NSArray {
                
                let parsedCertificates = certificates.compactMap {
                    value -> SecCertificate? in
                    
                    guard CFGetTypeID(value as CFTypeRef) ==
                            SecCertificateGetTypeID() else {
                        return nil
                    }
                    
                    return (value as! SecCertificate)
                }
                
                certificateCount = parsedCertificates.count
                
                certificateSubjects = parsedCertificates.map {
                    certificate in
                    
                    SecCertificateCopySubjectSummary(
                        certificate
                    ) as String? ?? "<unknown certificate subject>"
                }
                
            } else {
                
                certificateCount = nil
            }
        }
        
        return CodeSigningInformationDiagnostics(
            identifier: identifier,
            teamIdentifier: teamIdentifier,
            certificatesKeyAvailable: codeInfoCertificatesKey != nil,
            certificateCount: certificateCount,
            certificateSubjects: certificateSubjects
        )
    }
    
    // MARK: Copy Signing Entitlements
    
    func copySigningEntitlements(
        staticCode: CFTypeRef
    ) throws -> [String: Any] {
        
        guard let entitlementsDictionaryKey else {
            
            throw SecurityCodeSigningSPIError.missingSymbol(
                "kSecCodeInfoEntitlementsDict"
            )
        }
        
        let dictionary = try copySigningInformation(
            staticCode: staticCode
        )
        
        guard let entitlements = dictionary[
            entitlementsDictionaryKey
        ] as? [String: Any] else {
            
            throw SecurityCodeSigningSPIError.missingResult(
                "Signed Entitlements Dictionary"
            )
        }
        
        return entitlements
    }
    func checkValidity(
        staticCode: CFTypeRef,
        flags: UInt32 = 0
    ) throws {
        
        try checkValidityWithDetails(
            staticCode: staticCode,
            flags: flags
        )
    }
}
