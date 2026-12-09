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
    
    private static let signedDataOID =
    "1.2.840.113549.1.7.2"
    
    static func extractContent(
        from data: Data
    ) -> Data? {
        
        let bytes = [UInt8](data)
        
        guard let root = ASN1Node.parse(
            bytes,
            offset: 0,
            limit: bytes.count
        ),
              root.tag == 0x30,
              root.end == bytes.count else {
            return nil
        }
        
        let rootChildren = root.children(in: bytes)
        
        guard rootChildren.count >= 2 else {
            return nil
        }
        
        guard rootChildren[0].objectIdentifier(
            in: bytes
        ) == signedDataOID else {
            return nil
        }
        
        let explicitSignedData = rootChildren[1]
        
        guard let signedData = explicitSignedData
            .children(in: bytes)
            .first,
              signedData.tag == 0x30 else {
            return nil
        }
        
        let signedDataChildren = signedData.children(
            in: bytes
        )
        
        guard signedDataChildren.count >= 3 else {
            return nil
        }
        
        let encapsulatedContentInfo = signedDataChildren[2]
        
        guard encapsulatedContentInfo.tag == 0x30 else {
            return nil
        }
        
        let encapsulatedChildren =
        encapsulatedContentInfo.children(in: bytes)
        
        guard encapsulatedChildren.count >= 2 else {
            return nil
        }
        
        let explicitContent = encapsulatedChildren[1]
        
        guard let contentNode = explicitContent
            .children(in: bytes)
            .first else {
            return nil
        }
        
        return extractOctetString(
            contentNode,
            bytes: bytes
        )
    }
    
    private static func extractOctetString(
        _ node: ASN1Node,
        bytes: [UInt8]
    ) -> Data? {
        
        if node.tag == 0x04 {
            return Data(bytes[node.contentRange])
        }
        
        guard node.tag == 0x24 else {
            return nil
        }
        
        let parts = node.children(in: bytes)
        
        guard !parts.isEmpty else {
            return nil
        }
        
        var result = Data()
        
        for part in parts {
            
            guard let content = extractOctetString(
                part,
                bytes: bytes
            ) else {
                return nil
            }
            
            result.append(content)
        }
        
        return result
    }
}

// MARK: - ASN.1 Node

private struct ASN1Node {
    
    let tag: UInt8
    let contentStart: Int
    let contentLength: Int
    let end: Int
    
    var contentRange: Range<Int> {
        contentStart..<end
    }
    
    static func parse(
        _ bytes: [UInt8],
        offset: Int,
        limit: Int
    ) -> ASN1Node? {
        
        guard offset >= 0,
              limit <= bytes.count,
              offset < limit else {
            return nil
        }
        
        let tag = bytes[offset]
        
        guard tag & 0x1F != 0x1F else {
            return nil
        }
        
        guard offset + 1 < limit else {
            return nil
        }
        
        let firstLength = bytes[offset + 1]
        
        var headerLength = 2
        var contentLength = 0
        
        if firstLength & 0x80 == 0 {
            
            contentLength = Int(firstLength)
            
        } else {
            
            let lengthBytes = Int(firstLength & 0x7F)
            
            guard lengthBytes > 0,
                  lengthBytes <= MemoryLayout<Int>.size,
                  offset + 2 + lengthBytes <= limit else {
                return nil
            }
            
            headerLength += lengthBytes
            
            for index in 0..<lengthBytes {
                
                let byte = Int(
                    bytes[offset + 2 + index]
                )
                
                guard contentLength <=
                        (Int.max - byte) / 256 else {
                    return nil
                }
                
                contentLength =
                contentLength * 256 + byte
            }
        }
        
        let contentStart = offset + headerLength
        
        guard contentLength >= 0,
              contentStart <= limit,
              contentLength <= limit - contentStart else {
            return nil
        }
        
        return ASN1Node(
            tag: tag,
            contentStart: contentStart,
            contentLength: contentLength,
            end: contentStart + contentLength
        )
    }
    
    func children(
        in bytes: [UInt8]
    ) -> [ASN1Node] {
        
        guard tag & 0x20 != 0 else {
            return []
        }
        
        var result: [ASN1Node] = []
        var cursor = contentStart
        
        while cursor < end {
            
            guard let child = ASN1Node.parse(
                bytes,
                offset: cursor,
                limit: end
            ) else {
                return []
            }
            
            result.append(child)
            cursor = child.end
        }
        
        guard cursor == end else {
            return []
        }
        
        return result
    }
    
    func objectIdentifier(
        in bytes: [UInt8]
    ) -> String? {
        
        guard tag == 0x06,
              contentLength > 0 else {
            return nil
        }
        
        let values = Array(bytes[contentRange])
        
        guard let first = values.first else {
            return nil
        }
        
        let firstArc = min(Int(first) / 40, 2)
        let secondArc = Int(first) - firstArc * 40
        
        var arcs = [
            firstArc,
            secondArc
        ]
        
        var value: UInt64 = 0
        var hasPendingValue = false
        
        for byte in values.dropFirst() {
            
            guard value <=
                    (UInt64.max - UInt64(byte & 0x7F)) / 128 else {
                return nil
            }
            
            value = value * 128
            + UInt64(byte & 0x7F)
            
            hasPendingValue = byte & 0x80 != 0
            
            if !hasPendingValue {
                guard value <= UInt64(Int.max) else {
                    return nil
                }
                
                arcs.append(Int(value))
                value = 0
            }
        }
        
        guard !hasPendingValue else {
            return nil
        }
        
        return arcs
            .map(String.init)
            .joined(separator: ".")
    }
}
