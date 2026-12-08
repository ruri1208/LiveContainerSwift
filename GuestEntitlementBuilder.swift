import SwiftUI

//
// GuestEntitlementBuilder.swift
// App
//
// Builds signing entitlements from the container's provisioning profile.
//

import Foundation

enum GuestEntitlementBuilderError: LocalizedError {
    
    case missingApplicationIdentifier
    case invalidApplicationIdentifier
    case applicationIdentifierMismatch(
        expected: String,
        permitted: String
    )
    case invalidKeychainAccessGroups
    case serializationFailed(String)
    
    var errorDescription: String? {
        switch self {
            
        case .missingApplicationIdentifier:
            return "The provisioning profile has no application-identifier entitlement."
            
        case .invalidApplicationIdentifier:
            return "The provisioning profile contains an invalid application-identifier."
            
        case let .applicationIdentifierMismatch(expected, permitted):
            return """
            The container Bundle ID is not permitted by the provisioning profile.
            Expected: \(expected)
            Permitted: \(permitted)
            """
            
        case .invalidKeychainAccessGroups:
            return "The provisioning profile contains invalid keychain-access-groups."
            
        case let .serializationFailed(message):
            return "Failed to serialize signing entitlements: \(message)"
        }
    }
}

enum GuestEntitlementBuilder {
    
    static func makeSigningEntitlements(
        profileEntitlements: [String: Any],
        containerBundleIdentifier: String
    ) throws -> Data {
        
        guard !containerBundleIdentifier.isEmpty else {
            throw GuestEntitlementBuilderError.invalidApplicationIdentifier
        }
        
        guard let permittedIdentifier =
                profileEntitlements["application-identifier"] as? String,
              !permittedIdentifier.isEmpty else {
            throw GuestEntitlementBuilderError.missingApplicationIdentifier
        }
        
        let expectedIdentifier = resolveApplicationIdentifier(
            permitted: permittedIdentifier,
            bundleIdentifier: containerBundleIdentifier
        )
        
        guard let expectedIdentifier else {
            throw GuestEntitlementBuilderError.applicationIdentifierMismatch(
                expected: containerBundleIdentifier,
                permitted: permittedIdentifier
            )
        }
        
        var result = profileEntitlements
        
        // Resolve wildcard application identifiers to the actual
        // container application identifier.
        result["application-identifier"] = expectedIdentifier
        
        // Validate the type without inventing or adding access groups.
        if let groups = result["keychain-access-groups"] {
            guard let values = groups as? [String],
                  values.allSatisfy({ !$0.isEmpty }) else {
                throw GuestEntitlementBuilderError.invalidKeychainAccessGroups
            }
            
            result["keychain-access-groups"] = values
        }
        
        do {
            return try PropertyListSerialization.data(
                fromPropertyList: result,
                format: .xml,
                options: 0
            )
        } catch {
            throw GuestEntitlementBuilderError.serializationFailed(
                error.localizedDescription
            )
        }
    }
    
    private static func resolveApplicationIdentifier(
        permitted: String,
        bundleIdentifier: String
    ) -> String? {
        
        guard let separator = permitted.firstIndex(of: ".") else {
            return nil
        }
        
        let prefix = String(permitted[...separator])
        let expected = prefix + bundleIdentifier
        
        if permitted == expected {
            return expected
        }
        
        guard permitted.contains("*"),
              matchesWildcard(
                pattern: permitted,
                value: expected
              ) else {
            return nil
        }
        
        return expected
    }
    
    private static func matchesWildcard(
        pattern: String,
        value: String
    ) -> Bool {
        
        let components = pattern.split(
            separator: "*",
            omittingEmptySubsequences: false
        )
        
        guard components.count == 2 else {
            return false
        }
        
        let prefix = String(components[0])
        let suffix = String(components[1])
        
        guard value.count >= prefix.count + suffix.count else {
            return false
        }
        
        return value.hasPrefix(prefix) &&
        value.hasSuffix(suffix)
    }
}

