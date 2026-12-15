
//
// KeychainBrowserManager.swift
// App
//
// Keychain inventory and signing credential maintenance.
//

import Foundation
import Security

// MARK: - Keychain Snapshot

struct KeychainSnapshot {
    let signingCertificates: Int
    let signingPasswords: Int
    let other: Int
    
    static let empty = KeychainSnapshot(
        signingCertificates: 0,
        signingPasswords: 0,
        other: 0
    )
    
    var total: Int {
        signingCertificates + signingPasswords + other
    }
}

// MARK: - Keychain Manager

final class KeychainBrowserManager {
    
    static let shared = KeychainBrowserManager()
    
    private static let hostBundleIdentifierKey =
    "com.ruri.livecontainer.hostBundleIdentifier"
    
    private let identityAccount = "container-signing-identity"
    private let passwordAccount = "container-signing-password"
    
    private let service: String
    
    private init() {
        let savedHostID = UserDefaults.standard.string(
            forKey: Self.hostBundleIdentifierKey
        )
        
        let bundleID: String?
        
        if let savedHostID, !savedHostID.isEmpty {
            bundleID = savedHostID
        } else {
            bundleID = Bundle.main.bundleIdentifier
        }
        
        service = bundleID.map {
            "\($0).signing-identity"
        } ?? "IPAContainer.signing-identity"
    }
    
    // MARK: - Read
    
    func loadSnapshot() throws -> KeychainSnapshot {
        
        let signingCertificate = try countSigningItem(
            account: identityAccount
        )
        
        let signingPassword = try countSigningItem(
            account: passwordAccount
        )
        
        let genericPasswords = try count(
            itemClass: kSecClassGenericPassword
        )
        
        let internetPasswords = try count(
            itemClass: kSecClassInternetPassword
        )
        
        let certificates = try count(
            itemClass: kSecClassCertificate
        )
        
        let keys = try count(
            itemClass: kSecClassKey
        )
        
        // Signing entries are stored as Generic Password items.
        // Exclude them from Other to prevent duplicate counting.
        let other = max(
            0,
            genericPasswords
            - signingCertificate
            - signingPassword
        ) + internetPasswords
        + certificates
        + keys
        
        return KeychainSnapshot(
            signingCertificates: signingCertificate,
            signingPasswords: signingPassword,
            other: other
        )
    }
    
    // MARK: - Count by Class
    
    private func count(
        itemClass: CFString
    ) throws -> Int {
        
        let query: [String: Any] = [
            kSecClass as String: itemClass,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true
        ]
        
        return try executeCount(query)
    }
    
    // MARK: - Count Signing Items
    
    private func countSigningItem(
        account: String
    ) throws -> Int {
        
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true
        ]
        
        return try executeCount(query)
    }
    
    // MARK: - Execute Count
    
    private func executeCount(
        _ query: [String: Any]
    ) throws -> Int {
        
        var result: CFTypeRef?
        
        let status = SecItemCopyMatching(
            query as CFDictionary,
            &result
        )
        
        if status == errSecItemNotFound {
            return 0
        }
        
        guard status == errSecSuccess else {
            throw makeError(status)
        }
        
        guard let result else {
            return 0
        }
        
        if let array = result as? [Any] {
            return array.count
        }
        
        return 1
    }
    
    // MARK: - Cleanup
    
    /// Deletes all Keychain items accessible to this application.
    
    func clearAllAccessibleItems() throws {
        
        let classes: [CFString] = [
            kSecClassGenericPassword,
            kSecClassInternetPassword,
            kSecClassCertificate,
            kSecClassKey
        ]
        
        for itemClass in classes {
            
            let query: [String: Any] = [
                kSecClass as String: itemClass
            ]
            
            let status = SecItemDelete(
                query as CFDictionary
            )
            
            guard status == errSecSuccess ||
                    status == errSecItemNotFound else {
                throw makeError(status)
            }
        }
    }
    
    // MARK: - Error
    
    private func makeError(
        _ status: OSStatus
    ) -> NSError {
        
        let message = SecCopyErrorMessageString(
            status,
            nil
        ) as String? ?? "Unknown Keychain error."
        
        return NSError(
            domain: "KeychainBrowser",
            code: Int(status),
            userInfo: [
                NSLocalizedDescriptionKey: message
            ]
        )
    }
}
