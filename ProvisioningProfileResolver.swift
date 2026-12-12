import Foundation

// MARK: - Profile Source

enum ProvisioningProfileSource {
    case container
}

// MARK: - Resolved Profile

struct ResolvedProvisioningProfile {
    
    let profile: ProvisioningProfile
    let fileURL: URL
    let source: ProvisioningProfileSource
}

// MARK: - Resolver Error

enum ProvisioningProfileResolverError: LocalizedError {
    
    case containerProfileUnavailable
    
    var errorDescription: String? {
        switch self {
        case .containerProfileUnavailable:
            return "The container provisioning profile is unavailable."
        }
    }
}

// MARK: - Resolver

final class ProvisioningProfileResolver {
    
    static let shared = ProvisioningProfileResolver()
    
    private let profileManager =
    ProvisioningProfileManager.shared
    
    private init() {}
    
    // MARK: Resolve
    
    func resolve() throws -> ResolvedProvisioningProfile {
        
        let profileURL = Bundle.main.bundleURL
            .appendingPathComponent(
                "embedded.mobileprovision",
                isDirectory: false
            )
        
        guard FileManager.default.fileExists(
            atPath: profileURL.path
        ) else {
            throw ProvisioningProfileResolverError
                .containerProfileUnavailable
        }
        
        do {
            let profile = try profileManager.load(
                from: profileURL
            )
            
            return ResolvedProvisioningProfile(
                profile: profile,
                fileURL: profileURL,
                source: .container
            )
            
        } catch {
            throw ProvisioningProfileResolverError
                .containerProfileUnavailable
        }
    }
}
