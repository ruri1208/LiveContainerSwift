
import Foundation

// MARK: - Profile Source

enum ProvisioningProfileSource {
    case container
    case imported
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
    case importedProfilesUnavailable
    case profileNotFound

    var errorDescription: String? {

        switch self {

        case .containerProfileUnavailable:
            return "The container provisioning profile is unavailable."

        case .importedProfilesUnavailable:
            return "Unable to load imported provisioning profiles."

        case .profileNotFound:
            return "No readable provisioning profile was found."
        }
    }
}

// MARK: - Resolver

final class ProvisioningProfileResolver {

    static let shared = ProvisioningProfileResolver()

    private let profileManager =
        ProvisioningProfileManager.shared

    private let profileStore =
        ProvisioningProfileStore.shared

    private init() {}

    // MARK: Resolve

    /// Priority:
    /// 1. Container application's embedded.mobileprovision
    /// 2. Explicitly supplied imported profile
    /// 3. Profiles saved in the container

    func resolve(
        importedProfileURL: URL? = nil
    ) throws -> ResolvedProvisioningProfile {

        // First: Container's own embedded profile.

        let containerProfileURL = Bundle.main.bundleURL
            .appendingPathComponent(
                "embedded.mobileprovision"
            )

        if FileManager.default.fileExists(
            atPath: containerProfileURL.path
        ) {

            if let profile = try? profileManager.load(
                from: containerProfileURL
            ) {

                return ResolvedProvisioningProfile(
                    profile: profile,
                    fileURL: containerProfileURL,
                    source: .container
                )
            }
        }

        // Second: Explicitly supplied imported profile.

        if let importedProfileURL,
           let profile = try? profileManager.load(
                from: importedProfileURL
           ) {

            return ResolvedProvisioningProfile(
                profile: profile,
                fileURL: importedProfileURL,
                source: .imported
            )
        }

        // Third: Previously imported profiles.

        let storedProfiles: [StoredProvisioningProfile]

        do {
            storedProfiles = try profileStore.loadAll()
        } catch {
            throw ProvisioningProfileResolverError
                .importedProfilesUnavailable
        }

        guard let stored = storedProfiles.first else {
            throw ProvisioningProfileResolverError.profileNotFound
        }

        return ResolvedProvisioningProfile(
            profile: stored.profile,
            fileURL: stored.fileURL,
            source: .imported
        )
    }
}
