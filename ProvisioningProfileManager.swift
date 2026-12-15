//
// ProvisioningProfileManager.swift
// App
//

import Foundation
import Security

// MARK: - Provisioning Profile

struct ProvisioningProfile {
    
    let uuid: String
    let name: String
    let teamIdentifiers: [String]
    let applicationIdentifierPrefixes: [String]
    
    let applicationIdentifier: String
    let entitlements: [String: Any]
    
    let creationDate: Date?
    let expirationDate: Date?
    
    let provisionedDevices: [String]
    let provisionsAllDevices: Bool
    
    let developerCertificates: [Data]
    
    let rawData: Data
    
    var isExpired: Bool {
        guard let expirationDate else {
            return true
        }
        
        return expirationDate <= Date()
    }
    
    var allowsAnyDevice: Bool {
        provisionsAllDevices
    }
    
    var primaryTeamID: String? {
        if let firstTeam = teamIdentifiers.first(where: { !$0.isEmpty }) {
            return firstTeam
        }
        if let firstPrefix = applicationIdentifierPrefixes.first(where: { !$0.isEmpty }) {
            return firstPrefix
        }
        if let dotIndex = applicationIdentifier.firstIndex(of: ".") {
            let prefix = String(applicationIdentifier[..<dotIndex])
            if !prefix.isEmpty {
                return prefix
            }
        }
        return nil
    }
    
    var primaryCertificateID: String? {
        for certData in developerCertificates {
            guard let cert = SecCertificateCreateWithData(nil, certData as CFData),
                  let summary = SecCertificateCopySubjectSummary(cert) as String?,
                  let id = P12ImportResult.extractAppleID(from: summary) else {
                continue
            }
            return id
        }
        return P12ImportResult.extractAppleID(from: name)
    }
}

// MARK: - Validation Result

struct ProvisioningProfileValidation {
    
    let bundleIdentifierMatches: Bool
    let certificateMatches: Bool
    let profileIsValid: Bool
    let deviceIsAllowed: Bool?
    
    var canSign: Bool {
        bundleIdentifierMatches &&
        certificateMatches &&
        profileIsValid &&
        deviceIsAllowed != false
    }
}

// MARK: - Errors

enum ProvisioningProfileError: LocalizedError {
    
    case unreadableFile
    case invalidCMSStructure
    case invalidPropertyList
    case missingRequiredField(String)
    case invalidProfile
    case expiredProfile
    case bundleIdentifierMismatch
    case certificateMismatch
    case deviceNotAllowed
    case unsupportedProfile
    
    var errorDescription: String? {
        
        switch self {
            
        case .unreadableFile:
            return "Unable to read the provisioning profile."
            
        case .invalidCMSStructure:
            return "Invalid CMS or PKCS#7 structure."
            
        case .invalidPropertyList:
            return "Unable to decode the provisioning profile property list."
            
        case .missingRequiredField(let field):
            return "Missing provisioning profile field: \(field)"
            
        case .invalidProfile:
            return "The provisioning profile is invalid."
            
        case .expiredProfile:
            return "The provisioning profile has expired."
            
        case .bundleIdentifierMismatch:
            return "The provisioning profile does not match this Bundle ID."
            
        case .certificateMismatch:
            return "The signing certificate is not included in this profile."
            
        case .deviceNotAllowed:
            return "This device is not authorized by the provisioning profile."
            
        case .unsupportedProfile:
            return "This provisioning profile type is not supported."
        }
    }
}

// MARK: - Manager

final class ProvisioningProfileManager {
    
    static let shared = ProvisioningProfileManager()
    
    private init() {}
    
    // MARK: Load URL
    
    func load(
        from url: URL
    ) throws -> ProvisioningProfile {
        
        let data: Data
        
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ProvisioningProfileError.unreadableFile
        }
        
        return try load(data: data)
    }
    
    // MARK: Load Data
    
    func load(
        data: Data
    ) throws -> ProvisioningProfile {
        
        guard !data.isEmpty else {
            throw ProvisioningProfileError.invalidProfile
        }
        
        guard let plistData =
                CMSProfileReader.extractContent(from: data) else {
            throw ProvisioningProfileError.invalidCMSStructure
        }
        
        let propertyList: Any
        
        do {
            propertyList = try PropertyListSerialization.propertyList(
                from: plistData,
                options: [],
                format: nil
            )
        } catch {
            throw ProvisioningProfileError.invalidPropertyList
        }
        
        guard let dictionary = propertyList as? [String: Any] else {
            throw ProvisioningProfileError.invalidPropertyList
        }
        
        return try makeProfile(
            dictionary: dictionary,
            rawData: data
        )
    }
    
    // MARK: Validate
    
    func validate(
        profile: ProvisioningProfile,
        bundleIdentifier: String,
        signingCertificate: Data,
        deviceUDID: String? = nil
    ) throws -> ProvisioningProfileValidation {
        
        guard !profile.isExpired else {
            throw ProvisioningProfileError.expiredProfile
        }
        
        let bundleMatches = matchesApplicationIdentifier(
            profile.applicationIdentifier,
            bundleIdentifier: bundleIdentifier
        )
        
        guard bundleMatches else {
            throw ProvisioningProfileError.bundleIdentifierMismatch
        }
        
        let certificateMatches =
        profile.developerCertificates.contains {
            $0 == signingCertificate
        }
        
        guard certificateMatches else {
            throw ProvisioningProfileError.certificateMismatch
        }
        
        let deviceAllowed: Bool?
        
        if profile.provisionsAllDevices {
            deviceAllowed = true
            
        } else if !profile.provisionedDevices.isEmpty {
            
            if let deviceUDID {
                let allowed = profile.provisionedDevices.contains(
                    deviceUDID
                )
                
                guard allowed else {
                    throw ProvisioningProfileError.deviceNotAllowed
                }
                
                deviceAllowed = true
                
            } else {
                deviceAllowed = nil
            }
            
        } else {
            deviceAllowed = nil
        }
        
        return ProvisioningProfileValidation(
            bundleIdentifierMatches: bundleMatches,
            certificateMatches: certificateMatches,
            profileIsValid: true,
            deviceIsAllowed: deviceAllowed
        )
    }
    
    // MARK: Build Model
    
    private func makeProfile(
        dictionary: [String: Any],
        rawData: Data
    ) throws -> ProvisioningProfile {
        
        guard let uuid = dictionary["UUID"] as? String else {
            throw ProvisioningProfileError.missingRequiredField("UUID")
        }
        
        guard let name = dictionary["Name"] as? String else {
            throw ProvisioningProfileError.missingRequiredField("Name")
        }
        
        guard let entitlements =
                dictionary["Entitlements"] as? [String: Any] else {
            throw ProvisioningProfileError.missingRequiredField(
                "Entitlements"
            )
        }
        
        guard let applicationIdentifier =
                entitlements["application-identifier"] as? String else {
            throw ProvisioningProfileError.missingRequiredField(
                "application-identifier"
            )
        }
        
        guard let expirationDate =
                dictionary["ExpirationDate"] as? Date else {
            throw ProvisioningProfileError.missingRequiredField(
                "ExpirationDate"
            )
        }
        
        guard let certificates =
                dictionary["DeveloperCertificates"] as? [Data],
              !certificates.isEmpty else {
            throw ProvisioningProfileError.missingRequiredField(
                "DeveloperCertificates"
            )
        }
        
        let teamIdentifiers =
        dictionary["TeamIdentifier"] as? [String] ?? []
        
        let prefixes =
        dictionary["ApplicationIdentifierPrefix"] as? [String] ?? []
        
        let devices =
        dictionary["ProvisionedDevices"] as? [String] ?? []
        
        let allDevices =
        dictionary["ProvisionsAllDevices"] as? Bool ?? false
        
        let creationDate =
        dictionary["CreationDate"] as? Date
        
        return ProvisioningProfile(
            uuid: uuid,
            name: name,
            teamIdentifiers: teamIdentifiers,
            applicationIdentifierPrefixes: prefixes,
            applicationIdentifier: applicationIdentifier,
            entitlements: entitlements,
            creationDate: creationDate,
            expirationDate: expirationDate,
            provisionedDevices: devices,
            provisionsAllDevices: allDevices,
            developerCertificates: certificates,
            rawData: rawData
        )
    }
    
    // MARK: Application Identifier Matching
    
    private func matchesApplicationIdentifier(
        _ profileIdentifier: String,
        bundleIdentifier: String
    ) -> Bool {
        
        guard !profileIdentifier.isEmpty,
              !bundleIdentifier.isEmpty,
              !bundleIdentifier.contains("*"),
              let separator = profileIdentifier.firstIndex(of: ".")
        else {
            return false
        }
        
        let permittedPrefix = String(
            profileIdentifier[..<separator]
        )
        
        let permittedBundlePattern = String(
            profileIdentifier[profileIdentifier.index(
                after: separator
            )...]
        )
        
        guard !permittedPrefix.isEmpty,
              !permittedBundlePattern.isEmpty else {
            return false
        }
        
        if permittedBundlePattern == bundleIdentifier {
            return true
        }
        
        guard permittedBundlePattern.hasSuffix("*") else {
            return false
        }
        
        let fixedPrefix = String(
            permittedBundlePattern.dropLast()
        )
        
        guard bundleIdentifier.count > fixedPrefix.count else {
            return false
        }
        
        return bundleIdentifier.hasPrefix(fixedPrefix)
    }
}
 // MARK: - CMS Profile Reader

private enum CMSProfileReader {
    
    private static let signedDataOID = "1.2.840.113549.1.7.2"
    
    static func extractContent(
        from data: Data
    ) -> Data? {
        guard !data.isEmpty,
              let root = try? ASN1Parser.parseRootNode(from: data),
              root.identifier == .sequence else {
            return nil
        }
        
        guard let rootChildren = try? root.childNodes(),
              rootChildren.count >= 2,
              let contentTypeOID = try? DER.oid(rootChildren[0]),
              contentTypeOID.rawValue == signedDataOID else {
            return nil
        }
        
        let explicitSignedData = rootChildren[1]
        guard let signedData = try? explicitSignedData.childNodes().first,
              signedData.identifier == .sequence,
              let signedDataChildren = try? signedData.childNodes(),
              signedDataChildren.count >= 3 else {
            return nil
        }
        
        let encapsulatedContentInfo = signedDataChildren[2]
        guard encapsulatedContentInfo.identifier == .sequence,
              let encapsulatedChildren = try? encapsulatedContentInfo.childNodes(),
              encapsulatedChildren.count >= 2 else {
            return nil
        }
        
        let explicitContent = encapsulatedChildren[1]
        guard let contentNode = try? explicitContent.childNodes().first else {
            return nil
        }
        
        return extractOctetString(contentNode)
    }
    
    private static func extractOctetString(
        _ node: ASN1Node
    ) -> Data? {
        if node.identifier == .octetString {
            return Data(node.contentBytes)
        }
        
        guard node.isConstructed,
              let parts = try? node.childNodes(),
              !parts.isEmpty else {
            return nil
        }
        
        var result = Data()
        for part in parts {
            guard let content = extractOctetString(part) else {
                return nil
            }
            result.append(content)
        }
        
        return result
    }
}
