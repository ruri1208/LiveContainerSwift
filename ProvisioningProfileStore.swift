
import Foundation

enum ProvisioningProfileStoreError: LocalizedError {
    
    case embeddedProfileNotFound
    
    var errorDescription: String? {
        switch self {
        case .embeddedProfileNotFound:
            return "The embedded provisioning profile could not be found."
        }
    }
}

final class ProvisioningProfileStore {
    
    static let shared = ProvisioningProfileStore()
    
    private let profileManager = ProvisioningProfileManager.shared
    
    private init() {}
    
    // MARK: - Embedded Profile
    
    var embeddedProfileURL: URL {
        Bundle.main.bundleURL
            .appendingPathComponent(
                "embedded.mobileprovision",
                isDirectory: false
            )
    }
    
    // MARK: - Load
    
    func load() throws -> ProvisioningProfile {
        
        let url = embeddedProfileURL
        
        guard FileManager.default.fileExists(
            atPath: url.path
        ) else {
            throw ProvisioningProfileStoreError.embeddedProfileNotFound
        }
        
        return try profileManager.load(from: url)
    }
    
    // MARK: - Reload
    
    func reload() throws -> ProvisioningProfile {
        try load()
    }
}
