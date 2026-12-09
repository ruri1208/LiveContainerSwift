//
// CertificateManagementView.swift
// App
//
// Single container signing identity management.
//

import SwiftUI
import UniformTypeIdentifiers
import Foundation

struct CertificateManagementView: View {
    
    // MARK: Dependencies
    
    private let credentialManager = SigningCredentialManager.shared
    private let profileManager = ProvisioningProfileManager.shared
    
    // MARK: Import State
    
    @State private var isImportingP12 = false
    @State private var certificatePassword = ""
    
    // MARK: Certificate State
    
    @State private var certificateSummary: String?
    @State private var certificateCanSign = false
    @State private var certificateAvailable = false
    
    // MARK: Container Profile State
    
    @State private var containerProfileName: String?
    @State private var containerProfileExpirationDate: Date?
    @State private var containerProfileApplicationIdentifier: String?
    @State private var containerProfileAvailable = false
    
    // MARK: Validation State
    
    @State private var validationMessage: String?
    @State private var validationSucceeded = false
    
    // MARK: General State
    
    @State private var errorMessage: String?
    @State private var isBusy = false
    
    private let accentColor = Color.accentColor
    
    // MARK: View
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    certificateSection
                    containerProfileSection
                    validationSection
                    
                    if let errorMessage {
                        errorSection(errorMessage)
                    }
                }
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18)
                .padding(.top, 18)
                .padding(.bottom, 36)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Signing Credentials")
            .navigationBarTitleDisplayMode(.large)
            .tint(accentColor)
            .disabled(isBusy)
            .overlay {
                if isBusy {
                    busyOverlay
                }
            }
            .fileImporter(
                isPresented: $isImportingP12,
                allowedContentTypes: [
                    UTType(filenameExtension: "p12") ?? .data
                ],
                allowsMultipleSelection: false
            ) { result in
                handleP12Import(result)
            }
            .onAppear {
                refreshCertificate()
                loadContainerProfile()
            }
        }
    }
    
    // MARK: Busy Overlay
    
    private var busyOverlay: some View {
        ZStack {
            Color.black.opacity(0.12)
                .ignoresSafeArea()
            
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                
                Text("Please wait...")
                    .font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 24)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(radius: 15)
        }
    }
    
    // MARK: Certificate Section
    
    private var certificateSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Container Signing Identity",
                subtitle: "Single P12 identity for container signing",
                icon: "key.horizontal"
            )
            
            VStack(alignment: .leading, spacing: 14) {
                SecureField("P12 Password", text: $certificatePassword)
                    .textContentType(.password)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        Color(uiColor: .systemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                
                Button {
                    errorMessage = nil
                    isImportingP12 = true
                } label: {
                    Label(
                        certificateAvailable
                        ? "Replace Signing Identity"
                        : "Import Signing Identity",
                        systemImage: "arrow.down.doc"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                
                if certificateAvailable {
                    Divider()
                    
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "key.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(.green)
                            .frame(width: 44, height: 44)
                            .background(
                                Color.green.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Signing Identity")
                                .font(.subheadline.weight(.semibold))
                            
                            Text(certificateSummary ?? "Container Signing Identity")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            
                            Label(
                                certificateCanSign
                                ? "Private key available"
                                : "Private key unavailable",
                                systemImage: certificateCanSign
                                ? "checkmark.circle.fill"
                                : "exclamationmark.triangle.fill"
                            )
                            .font(.caption.weight(.medium))
                            .foregroundStyle(certificateCanSign ? .green : .orange)
                            .padding(.top, 2)
                        }
                        
                        Spacer(minLength: 0)
                    }
                    
                    Button(role: .destructive) {
                        deleteSigningIdentity()
                    } label: {
                        Label("Remove Signing Identity", systemImage: "trash")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                
                Text(
                    "Only one signing identity is stored. " +
                    "The imported P12 must match the container's " +
                    "embedded provisioning profile. " +
                    "The password is never saved."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    // MARK: Container Profile Section
    
    private var containerProfileSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Container Provisioning Profile",
                subtitle: "Loaded automatically from embedded.mobileprovision",
                icon: "doc.text"
            )
            
            VStack(alignment: .leading, spacing: 13) {
                if containerProfileAvailable {
                    HStack(spacing: 12) {
                        Image(systemName: "doc.badge.gearshape")
                            .font(.system(size: 20))
                            .foregroundStyle(.blue)
                            .frame(width: 44, height: 44)
                            .background(
                                Color.blue.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        
                        VStack(alignment: .leading, spacing: 3) {
                            Text(containerProfileName ?? "Container Profile")
                                .font(.subheadline.weight(.semibold))
                            
                            Text("Embedded Provisioning Profile")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                        
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                    
                    Divider()
                    
                    if let expirationDate = containerProfileExpirationDate {
                        profileInfoRow(
                            "Expiration",
                            value: expirationDate.formatted(
                                date: .abbreviated,
                                time: .omitted
                            )
                        )
                    }
                    
                    if let applicationIdentifier = containerProfileApplicationIdentifier {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Application Identifier")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            
                            Text(applicationIdentifier)
                                .font(.caption.weight(.medium))
                                .textSelection(.enabled)
                        }
                    }
                    
                    Label(
                        "Using container embedded.mobileprovision",
                        systemImage: "checkmark.shield.fill"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.orange)
                            .frame(width: 36, height: 36)
                            .background(
                                Color.orange.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Provisioning Profile Unavailable")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.orange)
                            
                            Text(
                                "The container's embedded.mobileprovision " +
                                "could not be loaded."
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity)
                    }
                }
                
                Text(
                    "The profile is loaded automatically from the container app. " +
                    "A separate profile import is not required."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    // MARK: Profile Information Row
    
    private func profileInfoRow(
        _ title: String,
        value: String
    ) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            
            Spacer()
            
            Text(value)
                .font(.caption.weight(.medium))
        }
    }
    
    // MARK: Validation Section
    
    private var validationSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Validation",
                subtitle: "Verify identity against container profile",
                icon: "checkmark.shield"
            )
            
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    validateCredentials()
                } label: {
                    Label("Validate Signing Identity", systemImage: "checkmark.shield")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(
                    !containerProfileAvailable ||
                    !certificateAvailable ||
                    certificatePassword.isEmpty
                )
                
                if let validationMessage {
                    Divider()
                    
                    HStack(alignment: .top, spacing: 12) {
                        Image(
                            systemName: validationSucceeded
                            ? "checkmark.circle.fill"
                            : "xmark.circle.fill"
                        )
                        .font(.system(size: 22))
                        .foregroundStyle(validationSucceeded ? .green : .red)
                        
                        VStack(alignment: .leading, spacing: 4) {
                            Text(
                                validationSucceeded
                                ? "Validation Successful"
                                : "Validation Failed"
                            )
                            .font(.subheadline.weight(.semibold))
                            
                            Text(validationMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        
                        Spacer(minLength: 0)
                    }
                }
                
                Text(
                    "Checks whether the saved P12 identity and private key " +
                    "are authorized by the container provisioning profile."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    // MARK: Error Section
    
    private func errorSection(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Error",
                subtitle: "Latest credential operation error",
                icon: "exclamationmark.triangle"
            )
            
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.red)
                
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                
                Spacer(minLength: 0)
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    // MARK: Section Header & Card Styling
    
    private func sectionHeader(
        _ title: String,
        subtitle: String,
        icon: String
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(accentColor)
            
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Spacer()
        }
    }
    
    private func cardBackground() -> some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Color(uiColor: .secondarySystemGroupedBackground))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        Color.primary.opacity(0.055),
                        lineWidth: 1
                    )
            }
    }
    
    // MARK: P12 Import
    
    private func handleP12Import(
        _ result: Result<[URL], Error>
    ) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else {
                return
            }
            
            isBusy = true
            errorMessage = nil
            
            let didAccess = url.startAccessingSecurityScopedResource()
            
            defer {
                if didAccess {
                    url.stopAccessingSecurityScopedResource()
                }
                isBusy = false
            }
            
            do {
                guard url.pathExtension.lowercased() == "p12" else {
                    throw CertificateImportError.invalidFileType
                }
                
                let data = try Data(contentsOf: url)
                
                guard !data.isEmpty else {
                    throw CertificateImportError.emptyFile
                }
                
                let imported = try credentialManager.importPKCS12(
                    data: data,
                    password: certificatePassword
                )
                
                certificateSummary = imported.subjectName
                certificateCanSign = imported.canSign
                certificateAvailable = true
                
                validationMessage = "P12 identity matches the container profile."
                validationSucceeded = true
                
                refreshCertificate()
            } catch {
                errorMessage = error.localizedDescription
                validationMessage = nil
                validationSucceeded = false
            }
            
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }
    
    // MARK: Load Container Profile
    
    private func loadContainerProfile() {
        let profileURL = Bundle.main.bundleURL
            .appendingPathComponent("embedded.mobileprovision")
        
        guard FileManager.default.fileExists(
            atPath: profileURL.path
        ) else {
            containerProfileAvailable = false
            containerProfileName = nil
            containerProfileExpirationDate = nil
            containerProfileApplicationIdentifier = nil
            return
        }
        
        do {
            let profile = try profileManager.load(
                from: profileURL
            )
            
            containerProfileName = profile.name
            containerProfileExpirationDate = profile.expirationDate
            containerProfileApplicationIdentifier = profile.applicationIdentifier
            containerProfileAvailable = true
        } catch {
            containerProfileAvailable = false
            errorMessage = error.localizedDescription
        }
    }
    
    // MARK: Refresh Certificate
    
    private func refreshCertificate() {
        do {
            certificateAvailable = try credentialManager.hasSigningIdentity()
            
            if !certificateAvailable {
                certificateSummary = nil
                certificateCanSign = false
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    // MARK: Delete Signing Identity
    
    private func deleteSigningIdentity() {
        do {
            try credentialManager.deletePKCS12()
            
            certificateAvailable = false
            certificateSummary = nil
            certificateCanSign = false
            
            certificatePassword = ""
            
            validationMessage = nil
            validationSucceeded = false
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    // MARK: Validate
    
    private func validateCredentials() {
        guard containerProfileAvailable,
              certificateAvailable else {
            return
        }
        
        isBusy = true
        errorMessage = nil
        validationMessage = nil
        
        defer {
            isBusy = false
        }
        
        do {
            let result = try credentialManager.validate(
                password: certificatePassword
            )
            
            validationSucceeded = result.canSign
            
            if result.canSign {
                validationMessage = "Signing identity matches the container profile."
            } else {
                validationMessage = "Signing identity is not authorized by the container profile."
            }
        } catch {
            validationSucceeded = false
            validationMessage = error.localizedDescription
        }
    }
}

// MARK: Import Errors

private enum CertificateImportError: LocalizedError {
    
    case invalidFileType
    case emptyFile
    
    var errorDescription: String? {
        switch self {
        case .invalidFileType:
            return "Please select a valid .p12 file."
        case .emptyFile:
            return "The selected P12 file is empty."
        }
    }
}
