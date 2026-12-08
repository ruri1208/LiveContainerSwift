
//
// IPAExporter.swift
// App
//
// IPA export and SwiftUI FileDocument support.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Errors

enum IPAExporterError: LocalizedError {

    case appBundleURLUnavailable
    case appBundleNotFound
    case infoPlistNotFound
    case executableNotFound
    case coordinationFailed(String)
    case exportFailed(String)
    case invalidExportFile
    case invalidTemporaryFile

    var errorDescription: String? {

        switch self {

        case .appBundleURLUnavailable:
            return "The application bundle URL is unavailable."

        case .appBundleNotFound:
            return "The application bundle could not be found."

        case .infoPlistNotFound:
            return "The application's Info.plist could not be found."

        case .executableNotFound:
            return "The application executable could not be found."

        case .coordinationFailed(let message):
            return "File coordination failed: \(message)"

        case .exportFailed(let message):
            return "IPA export failed: \(message)"

        case .invalidExportFile:
            return "The generated IPA file is invalid."

        case .invalidTemporaryFile:
            return "The specified file is not a valid temporary export."
        }
    }
}

// MARK: - Thread-safe Result Storage

private final class IPAExportResultBox: @unchecked Sendable {

    private let lock = NSLock()
    private var storedErrorMessage: String?

    func setError(_ message: String) {

        lock.lock()
        defer { lock.unlock() }

        storedErrorMessage = message
    }

    var errorMessage: String? {

        lock.lock()
        defer { lock.unlock() }

        return storedErrorMessage
    }
}

// MARK: - IPA Exporter

final class IPAExporter {

    static let shared = IPAExporter()

    private init() {}

    // MARK: Export

    func export(
        app: InstalledApp
    ) async throws -> URL {

        guard let bundleURL = app.appBundleURL else {
            throw IPAExporterError.appBundleURLUnavailable
        }

        let fileManager = FileManager.default

        var isDirectory: ObjCBool = false

        guard fileManager.fileExists(
            atPath: bundleURL.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {

            throw IPAExporterError.appBundleNotFound
        }

        let infoPlistURL = bundleURL.appendingPathComponent(
            "Info.plist",
            isDirectory: false
        )

        guard fileManager.fileExists(
            atPath: infoPlistURL.path
        ) else {

            throw IPAExporterError.infoPlistNotFound
        }

        let infoDictionary = NSDictionary(
            contentsOf: infoPlistURL
        )

        guard let executableName = infoDictionary?[
            "CFBundleExecutable"
        ] as? String,
        !executableName.isEmpty else {

            throw IPAExporterError.executableNotFound
        }

        let executableURL = bundleURL.appendingPathComponent(
            executableName,
            isDirectory: false
        )

        guard fileManager.fileExists(
            atPath: executableURL.path
        ) else {

            throw IPAExporterError.executableNotFound
        }

        let destinationURL = fileManager.temporaryDirectory
            .appendingPathComponent(
                "IPAExport-\(UUID().uuidString)",
                isDirectory: false
            )
            .appendingPathExtension("ipa")

        let resultBox = IPAExportResultBox()

        let coordinator = NSFileCoordinator(
            filePresenter: nil
        )

        var coordinationError: NSError?

        coordinator.coordinate(
            readingItemAt: bundleURL,
            options: .forUploading,
            error: &coordinationError
        ) { coordinatedURL in

            do {

                try FileManager.default.copyItem(
                    at: coordinatedURL,
                    to: destinationURL
                )

            } catch {

                resultBox.setError(
                    error.localizedDescription
                )
            }
        }

        if let coordinationError {

            try? fileManager.removeItem(
                at: destinationURL
            )

            throw IPAExporterError.coordinationFailed(
                coordinationError.localizedDescription
            )
        }

        if let copyError = resultBox.errorMessage {

            try? fileManager.removeItem(
                at: destinationURL
            )

            throw IPAExporterError.exportFailed(
                copyError
            )
        }

        guard fileManager.fileExists(
            atPath: destinationURL.path
        ) else {

            throw IPAExporterError.invalidExportFile
        }

        let attributes = try fileManager.attributesOfItem(
            atPath: destinationURL.path
        )

        guard let fileSize = attributes[.size] as? NSNumber,
              fileSize.int64Value > 0 else {

            try? fileManager.removeItem(
                at: destinationURL
            )

            throw IPAExporterError.invalidExportFile
        }

        return destinationURL
    }

    // MARK: Remove Temporary Export

    func removeTemporaryExport(
        at url: URL
    ) throws {

        let fileManager = FileManager.default

        let temporaryDirectory = fileManager.temporaryDirectory
            .standardizedFileURL

        let targetURL = url.standardizedFileURL

        guard targetURL.deletingLastPathComponent()
            == temporaryDirectory else {

            throw IPAExporterError.invalidTemporaryFile
        }

        guard targetURL.lastPathComponent.hasPrefix(
            "IPAExport-"
        ), targetURL.pathExtension.lowercased() == "ipa" else {

            throw IPAExporterError.invalidTemporaryFile
        }

        guard fileManager.fileExists(
            atPath: targetURL.path
        ) else {
            return
        }

        try fileManager.removeItem(
            at: targetURL
        )
    }
}

// MARK: - Uniform Type

extension UTType {

    static let ipaArchive = UTType(
        filenameExtension: "ipa",
        conformingTo: .zip
    ) ?? .zip
}

// MARK: - IPA Export Document

struct IPAExportDocument: FileDocument {

    static var readableContentTypes: [UTType] {
        [.ipaArchive]
    }

    static var writableContentTypes: [UTType] {
        [.ipaArchive]
    }

    // Data conforms to Sendable.
    // Do not store FileWrapper in this struct.

    private let data: Data

    // MARK: Create From URL

    init(url: URL) throws {

        self.data = try Data(
            contentsOf: url,
            options: [.mappedIfSafe]
        )

        guard !data.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    // MARK: Read Configuration

    init(
        configuration: ReadConfiguration
    ) throws {

        guard let contents = configuration.file.regularFileContents,
              !contents.isEmpty else {

            throw CocoaError(.fileReadCorruptFile)
        }

        self.data = contents
    }

    // MARK: Write Configuration

    func fileWrapper(
        configuration: WriteConfiguration
    ) throws -> FileWrapper {

        FileWrapper(
            regularFileWithContents: data
        )
    }
}
