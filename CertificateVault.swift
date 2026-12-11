
//
// CertificateVault.swift
// App
//
// Stores one container signing identity and its P12 password
// separately in the iOS Keychain.
//

import Foundation
import Security

enum CertificateVaultError: LocalizedError {
    
    case emptyData
    case itemNotFound
    case invalidPasswordData
    case keychainError(OSStatus)
    
    var errorDescription: String? {
        switch self {
        case .emptyData:
            return "The stored data is empty."
            
        case .itemNotFound:
            return "The requested Keychain item was not found."
            
        case .invalidPasswordData:
            return "The stored P12 password is invalid."
            
        case .keychainError(let status):
            return "Keychain operation failed. Status: \(status)"
        }
    }
}

final class CertificateVault {
    
    static let shared = CertificateVault()
    
    private static let hostBundleIdentifierKey = "com.ruri.livecontainer.hostBundleIdentifier"
    
    private let service: String
    
    private let identityAccount = "container-signing-identity"
    private let passwordAccount = "container-signing-password"
    
    private init() {
        let resolvedBundleID: String?
        if let savedHostID = UserDefaults.standard.string(forKey: Self.hostBundleIdentifierKey),
           !savedHostID.isEmpty {
            resolvedBundleID = savedHostID
        } else {
            resolvedBundleID = Bundle.main.bundleIdentifier
        }
        
        service = resolvedBundleID
            .map { "\($0).signing-identity" }
        ?? "IPAContainer.signing-identity"
    }
    
    // MARK: - Generic Keychain Storage
    
    private func saveData(
        _ data: Data,
        account: String
    ) throws {
        
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String:
                kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        
        let updateStatus = SecItemUpdate(
            query as CFDictionary,
            attributes as CFDictionary
        )
        
        if updateStatus == errSecSuccess {
            return
        }
        
        guard updateStatus == errSecItemNotFound else {
            throw CertificateVaultError.keychainError(updateStatus)
        }
        
        var addQuery = query
        
        for (key, value) in attributes {
            addQuery[key] = value
        }
        
        let addStatus = SecItemAdd(
            addQuery as CFDictionary,
            nil
        )
        
        guard addStatus == errSecSuccess else {
            throw CertificateVaultError.keychainError(addStatus)
        }
    }
    
    private func loadData(account: String) throws -> Data {
        
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        
        var result: CFTypeRef?
        
        let status = SecItemCopyMatching(
            query as CFDictionary,
            &result
        )
        
        if status == errSecItemNotFound {
            throw CertificateVaultError.itemNotFound
        }
        
        guard status == errSecSuccess else {
            throw CertificateVaultError.keychainError(status)
        }
        
        guard let data = result as? Data else {
            throw CertificateVaultError.emptyData
        }
        
        return data
    }
    
    private func deleteData(account: String) throws {
        
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        
        let status = SecItemDelete(query as CFDictionary)
        
        guard status == errSecSuccess ||
                status == errSecItemNotFound else {
            throw CertificateVaultError.keychainError(status)
        }
    }
    
    private func containsData(account: String) throws -> Bool {
        
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        
        let status = SecItemCopyMatching(
            query as CFDictionary,
            nil
        )
        
        if status == errSecSuccess {
            return true
        }
        
        if status == errSecItemNotFound {
            return false
        }
        
        throw CertificateVaultError.keychainError(status)
    }
    
    // MARK: - P12 Identity
    
    func save(p12Data: Data) throws {
        
        guard !p12Data.isEmpty else {
            throw CertificateVaultError.emptyData
        }
        
        try saveData(
            p12Data,
            account: identityAccount
        )
    }
    
    func load() throws -> Data {
        
        let data = try loadData(account: identityAccount)
        
        guard !data.isEmpty else {
            throw CertificateVaultError.emptyData
        }
        
        return data
    }
    
    func delete() throws {
        try deleteData(account: identityAccount)
    }
    
    func contains() throws -> Bool {
        try containsData(account: identityAccount)
    }
    
    // MARK: - P12 Password
    
    func savePassword(_ password: String) throws {
        
        let data = Data(password.utf8)
        
        try saveData(
            data,
            account: passwordAccount
        )
    }
    
    func loadPassword() throws -> String {
        
        let data = try loadData(account: passwordAccount)
        
        guard let password = String(
            data: data,
            encoding: .utf8
        ) else {
            throw CertificateVaultError.invalidPasswordData
        }
        
        return password
    }
    
    func deletePassword() throws {
        try deleteData(account: passwordAccount)
    }
    
    func containsPassword() throws -> Bool {
        try containsData(account: passwordAccount)
    }
    
    // MARK: - Delete All Signing Credentials
    
    func deleteAll() throws {
        try delete()
        try deletePassword()
    }
}
