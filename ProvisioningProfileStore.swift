
import Foundation

enum ProvisioningProfileStoreError: LocalizedError {

    case directoryUnavailable
    case invalidProfileLocation

    var errorDescription: String? {

        switch self {

        case .directoryUnavailable:
            return "Unable to access the provisioning profile directory."

        case .invalidProfileLocation:
            return "The provisioning profile is outside the managed directory."
        }
    }
}

final class ProvisioningProfileStore {

    static let shared = ProvisioningProfileStore()

    private let fileManager = FileManager.default
    private let profileManager = ProvisioningProfileManager.shared

    private let directoryURL: URL

    private init() {
        directoryURL = ContainerPaths.shared.certificatesURL
            .appendingPathComponent(
                "ProvisioningProfiles",
                isDirectory: true
            )
    }

    // MARK: - Directory

    private func prepareDirectory() throws {

        do {
            try fileManager.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true
            )
        } catch {
            throw ProvisioningProfileStoreError.directoryUnavailable
        }
    }

    // MARK: - Load All

    func loadAll() throws -> [StoredProvisioningProfile] {

        try prepareDirectory()

        let urls: [URL]

        do {
            urls = try fileManager.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: [
                    .isRegularFileKey,
                    .contentModificationDateKey
                ],
                options: [.skipsHiddenFiles]
            )
        } catch {
            throw ProvisioningProfileStoreError.directoryUnavailable
        }

        var profiles: [StoredProvisioningProfile] = []

        for url in urls {

            guard url.pathExtension.lowercased() == "mobileprovision" else {
                continue
            }

            let values = try? url.resourceValues(
                forKeys: [.isRegularFileKey]
            )

            guard values?.isRegularFile == true else {
                continue
            }

            do {

                let profile = try profileManager.load(
                    from: url
                )

                profiles.append(
                    StoredProvisioningProfile(
                        profile: profile,
                        fileURL: url
                    )
                )

            } catch {
                // Ignore invalid or unreadable profile files.
                continue
            }
        }

        return profiles.sorted {
            $0.profile.name.localizedCaseInsensitiveCompare(
                $1.profile.name
            ) == .orderedAscending
        }
    }

    // MARK: - Find

    func find(
        uuid: String
    ) throws -> StoredProvisioningProfile? {

        let profiles = try loadAll()

        return profiles.first {
            $0.profile.uuid.caseInsensitiveCompare(uuid) == .orderedSame
        }
    }

    // MARK: - Delete

    func delete(
        _ storedProfile: StoredProvisioningProfile
    ) throws {

        try delete(at: storedProfile.fileURL)
    }

    func delete(
        at url: URL
    ) throws {

        try prepareDirectory()

        let root = directoryURL.standardizedFileURL
        let target = url.standardizedFileURL

        guard target.path.hasPrefix(root.path + "/") else {
            throw ProvisioningProfileStoreError.invalidProfileLocation
        }

        guard target.pathExtension.lowercased() == "mobileprovision" else {
            throw ProvisioningProfileStoreError.invalidProfileLocation
        }

        guard fileManager.fileExists(atPath: target.path) else {
            return
        }

        try fileManager.removeItem(at: target)
    }

    // MARK: - Count

    func count() throws -> Int {
        try loadAll().count
    }
}
