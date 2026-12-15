//
// CertificateManagementView.swift
// App
//
// Single container signing identity management.
//

import SwiftUI
import UniformTypeIdentifiers
import Foundation

// MARK: - Display Models

private struct CertificateDisplayInfo: Equatable {
    let summary: String
    let isValid: Bool
    let canSign: Bool
    let expirationDate: Date?
    let teamID: String?
    let certificateID: String?
}

private struct MobileProvisionDisplayInfo: Equatable {
    let name: String
    let isValid: Bool
    let expirationDate: Date?
    let teamID: String?
    let certificateID: String?
    let applicationIdentifier: String?
}

struct CertificateManagementView: View {
    
    // MARK: Dependencies
    @Environment(\.dismiss) private var dismiss
    private let credentialManager = SigningCredentialManager.shared
    private let profileManager = ProvisioningProfileManager.shared
    
    // MARK: Import & Password Alert State
    
    @State private var isShowingPasswordAlert = false
    @State private var pendingPassword = ""
    @State private var activePassword = ""
    @State private var isImportingP12 = false
    
    // MARK: Certificate & Profile State
    
    @State private var certificateInfo: CertificateDisplayInfo?
    @State private var profileInfo: MobileProvisionDisplayInfo?
    
    // MARK: Automatic Validation State
    
    @State private var validationMessage = "Waiting for certificate and provisioning profile."
    @State private var validationSucceeded = false
    
    // MARK: General State
    
    @State private var errorMessage: String?
    @State private var isBusy = false
    
    private let accentColor = Color.accentColor
    
    // MARK: Body
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    certificateSection
                    mobileProvisionSection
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
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .tint(accentColor)
            .disabled(isBusy)
            .overlay {
                if isBusy {
                    busyOverlay
                }
            }
            .alert("Enter P12 Password", isPresented: $isShowingPasswordAlert) {
                SecureField("P12 Password", text: $pendingPassword)
                Button("Cancel", role: .cancel) {
                    pendingPassword = ""
                }
                Button("Continue") {
                    activePassword = pendingPassword
                    pendingPassword = ""
                    errorMessage = nil
                    isImportingP12 = true
                }
            } message: {
                Text("Enter the password for your .p12 signing certificate before selecting the file.")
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
                reloadAll()
            }
            .onChange(of: certificateInfo) { _ in
                runAutomaticValidation()
            }
            .onChange(of: profileInfo) { _ in
                runAutomaticValidation()
            }
            .onChange(of: activePassword) { _ in
                runAutomaticValidation()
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
                "Certificate",
                subtitle: "P12 signing certificate & basic info",
                icon: "key.horizontal"
            )
            
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    pendingPassword = activePassword
                    isShowingPasswordAlert = true
                } label: {
                    Label(
                        certificateInfo != nil ? "Replace Certificate" : "Import Certificate",
                        systemImage: "arrow.down.doc"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                
                Divider()
                
                if let cert = certificateInfo {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: cert.isValid ? "key.fill" : "exclamationmark.key.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(cert.isValid ? .green : .orange)
                            .frame(width: 44, height: 44)
                            .background(
                                (cert.isValid ? Color.green : Color.orange).opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        
                        VStack(alignment: .leading, spacing: 3) {
                            Text(cert.summary)
                                .font(.subheadline.weight(.semibold))
                                .textSelection(.enabled)
                            
                            Text(cert.canSign ? "Private key ready" : "Private key unavailable")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer(minLength: 0)
                    }
                    
                    infoRow(
                        "Status",
                        value: cert.isValid ? "Valid" : "Invalid / Expired",
                        valueColor: cert.isValid ? .green : .red
                    )
                    
                    infoRow(
                        "Expiration Date",
                        value: cert.expirationDate?.formatted(date: .abbreviated, time: .shortened) ?? "Unknown"
                    )
                    
                    infoRow(
                        "Team ID",
                        value: cert.teamID ?? "Unavailable"
                    )
                    
                    infoRow(
                        "Certificate ID",
                        value: cert.certificateID ?? "Unavailable"
                    )
                    
                    Button(role: .destructive) {
                        deleteSigningIdentity()
                    } label: {
                        Label("Delete Certificate", systemImage: "trash")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                } else {
                    HStack(spacing: 12) {
                        Image(systemName: "key.slash")
                            .font(.system(size: 20))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .background(
                                Color.secondary.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No Certificate")
                                .font(.subheadline.weight(.semibold))
                            
                            Text("Tap Import Certificate to enter password and select a .p12 file.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                    }
                }
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    // MARK: MobileProvision Section
    
    private var mobileProvisionSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "MobileProvision",
                subtitle: "Embedded provisioning profile details",
                icon: "doc.text"
            )
            
            VStack(alignment: .leading, spacing: 13) {
                if let profile = profileInfo {
                    HStack(spacing: 12) {
                        Image(systemName: "doc.badge.gearshape")
                            .font(.system(size: 20))
                            .foregroundStyle(.blue)
                            .frame(width: 44, height: 44)
                            .background(
                                Color.blue.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile.name)
                                .font(.subheadline.weight(.semibold))
                            
                            Text("embedded.mobileprovision")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                    }
                    
                    Divider()
                    
                    infoRow(
                        "Status",
                        value: profile.isValid ? "Valid" : "Expired",
                        valueColor: profile.isValid ? .green : .red
                    )
                    
                    infoRow(
                        "Expiration Date",
                        value: profile.expirationDate?.formatted(date: .abbreviated, time: .shortened) ?? "Unknown"
                    )
                    
                    infoRow(
                        "Team ID",
                        value: profile.teamID ?? "Unavailable"
                    )
                    
                    infoRow(
                        "Certificate ID",
                        value: profile.certificateID ?? "Unavailable"
                    )
                    
                    if let appID = profile.applicationIdentifier {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Application ID")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            
                            Text(appID)
                                .font(.caption.weight(.medium))
                                .textSelection(.enabled)
                        }
                    }
                } else {
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.orange)
                            .frame(width: 38, height: 38)
                            .background(
                                Color.orange.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Unavailable")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.orange)
                            
                            Text("Unable to load embedded.mobileprovision.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                    }
                }
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    // MARK: Automatic Validation Section
    
    private var validationSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Validation",
                subtitle: "Automatic dynamic match check",
                icon: "checkmark.shield"
            )
            
            HStack(alignment: .top, spacing: 12) {
                Image(
                    systemName: validationSucceeded
                    ? "checkmark.circle.fill"
                    : "arrow.triangle.2.circlepath.circle.fill"
                )
                .font(.system(size: 20))
                .foregroundStyle(validationSucceeded ? .green : .orange)
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(validationSucceeded ? "Matched" : "Unmatched / Pending")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(validationSucceeded ? .green : .orange)
                    
                    Text(validationMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                Spacer(minLength: 0)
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
    
    // MARK: Info Row & Styling
    
    private func infoRow(
        _ title: String,
        value: String,
        valueColor: Color = .primary
    ) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            
            Spacer()
            
            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
    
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
                    .strokeBorder(Color.primary.opacity(0.055), lineWidth: 1)
            }
    }
    
    // MARK: Actions & Dynamic Validation
    
    private func reloadAll() {
        refreshCertificate()
        loadMobileProvision()
        runAutomaticValidation()
    }
    
    private func handleP12Import(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            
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
                    password: activePassword
                )
                
                certificateInfo = CertificateDisplayInfo(
                    summary: imported.subjectName,
                    isValid: imported.canSign,
                    canSign: imported.canSign,
                    expirationDate: imported.expirationDate,
                    teamID: imported.teamID,
                    certificateID: imported.certificateID
                )
                
                runAutomaticValidation()
                
            } catch {
                errorMessage = error.localizedDescription
                runAutomaticValidation()
            }
            
        case .failure(let error):
            errorMessage = error.localizedDescription
            runAutomaticValidation()
        }
    }
    
    private func refreshCertificate() {
        do {
            let exists = try credentialManager.hasSigningIdentity()
            if !exists {
                certificateInfo = nil
                return
            }
            
            if let imported = try? credentialManager.loadStoredCertificateResult() {
                certificateInfo = CertificateDisplayInfo(
                    summary: imported.subjectName,
                    isValid: imported.canSign,
                    canSign: imported.canSign,
                    expirationDate: imported.expirationDate,
                    teamID: imported.teamID,
                    certificateID: imported.certificateID
                )
            } else if certificateInfo == nil {
                certificateInfo = CertificateDisplayInfo(
                    summary: "Stored Signing Identity",
                    isValid: true,
                    canSign: true,
                    expirationDate: nil,
                    teamID: nil,
                    certificateID: nil
                )
            }
        } catch {
            errorMessage = error.localizedDescription
            certificateInfo = nil
        }
    }
    
    private func deleteSigningIdentity() {
        do {
            try credentialManager.deletePKCS12()
            try CertificateVault.shared.deleteAll()
            certificateInfo = nil
            activePassword = ""
            errorMessage = nil
            runAutomaticValidation()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    private func loadMobileProvision() {
        let profileURL = Bundle.main.bundleURL
            .appendingPathComponent("embedded.mobileprovision")
        
        guard FileManager.default.fileExists(atPath: profileURL.path) else {
            profileInfo = nil
            return
        }
        
        do {
            let profile = try profileManager.load(from: profileURL)
            let isNotExpired = !profile.isExpired
            let teamID = profile.primaryTeamID ?? extractTeamID(from: profile.applicationIdentifier, fallback: nil)
            let certID = profile.primaryCertificateID
            
            profileInfo = MobileProvisionDisplayInfo(
                name: profile.name,
                isValid: isNotExpired,
                expirationDate: profile.expirationDate,
                teamID: teamID,
                certificateID: certID,
                applicationIdentifier: profile.applicationIdentifier
            )
            
            if let currentCert = certificateInfo {
                certificateInfo = CertificateDisplayInfo(
                    summary: currentCert.summary,
                    isValid: currentCert.isValid,
                    canSign: currentCert.canSign,
                    expirationDate: currentCert.expirationDate ?? profile.expirationDate,
                    teamID: currentCert.teamID ?? teamID,
                    certificateID: currentCert.certificateID ?? certID
                )
            }
        } catch {
            profileInfo = nil
        }
    }
    
    private func runAutomaticValidation() {
        guard let cert = certificateInfo else {
            validationSucceeded = false
            validationMessage = "No certificate imported."
            return
        }
        
        guard let profile = profileInfo else {
            validationSucceeded = false
            validationMessage = "MobileProvision is unavailable."
            return
        }
        
        if let certTeam = cert.teamID,
           let profileTeam = profile.teamID,
           certTeam != profileTeam {
            validationSucceeded = false
            validationMessage = "Team ID mismatch: certificate (\(certTeam)) != profile (\(profileTeam))."
            return
        }
        
        if let certID = cert.certificateID,
           let profileCertID = profile.certificateID,
           certID != profileCertID {
            validationSucceeded = false
            validationMessage = "Certificate ID mismatch: certificate (\(certID)) != profile (\(profileCertID))."
            return
        }
        
        guard !activePassword.isEmpty else {
            validationSucceeded = cert.canSign && profile.isValid
            validationMessage = cert.canSign && profile.isValid
            ? "Certificate and MobileProvision match."
            : "Certificate or MobileProvision is invalid/expired."
            return
        }
        
        do {
            let result = try credentialManager.validate(password: activePassword)
            let matches = result.canSign && profile.isValid
            validationSucceeded = matches
            validationMessage = matches
            ? "Certificate and MobileProvision are valid and matched."
            : "Validation did not pass against the provisioning profile."
        } catch {
            validationSucceeded = false
            validationMessage = error.localizedDescription
        }
    }
    
    private func extractTeamID(from applicationIdentifier: String?, fallback: String?) -> String? {
        if let applicationIdentifier,
           let dotIndex = applicationIdentifier.firstIndex(of: ".") {
            let prefix = String(applicationIdentifier[..<dotIndex])
            if !prefix.isEmpty {
                return prefix
            }
        }
        return fallback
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
