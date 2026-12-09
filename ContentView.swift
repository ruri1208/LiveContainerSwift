
//
// ContentView.swift
// App
//
// Main container interface.
// Guest signing automatically retrieves the P12 password from Keychain.
//

import SwiftUI
import UniformTypeIdentifiers

private struct IPAShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct ContentView: View {
    
    @ObservedObject private var store = ContainerStore.shared
    @ObservedObject private var launcher = AppLauncher.shared
    
    @State private var isImportingIPA = false
    @State private var isWorking = false
    
    @State private var errorMessage = ""
    @State private var showError = false
    
    @State private var selectedApp: InstalledApp?
    
    @State private var showDeleteConfirmation = false
    @State private var showResetConfirmation = false
    
    @State private var shareItem: IPAShareItem?
    @State private var fullScreenGuestApp: InstalledApp?
    
    private let accentColor = Color.accentColor
    
    var body: some View {
        
        NavigationStack {
            
            ScrollView {
                
                VStack(alignment: .leading, spacing: 26) {
                    
                    activeSessionSection
                    
                    installedAppsSection
                    
                }
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18)
                .padding(.top, 18)
                .padding(.bottom, 36)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Container")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    
                    NavigationLink {
                        CertificateManagementView()
                    } label: {
                        Image(systemName: "key.horizontal")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(.thinMaterial, in: Circle())
                    }
                    .accessibilityLabel("Signing Credentials")
                    
                    Button {
                        isImportingIPA = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(.thinMaterial, in: Circle())
                    }
                    .disabled(isWorking)
                    .accessibilityLabel("Import IPA")
                }
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Image(systemName: "gear")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(.thinMaterial, in: Circle())
                    }
                    .accessibilityLabel("Settings")
                    NavigationLink {
                        StorageManageView()
                    } label: {
                        Image(systemName: "internaldrive")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(.thinMaterial, in: Circle())
                    }
                    .accessibilityLabel("Sandbox Storage")
                    
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .fileImporter(
                isPresented: $isImportingIPA,
                allowedContentTypes: [
                    UTType(filenameExtension: "ipa") ?? .data
                ],
                allowsMultipleSelection: false,
                onCompletion: handleIPAImport
            )
            .confirmationDialog(
                "Delete App",
                isPresented: $showDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete App", role: .destructive) {
                    deleteSelectedApp()
                }
                
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "This will remove the installed app from the container."
                )
            }
            .confirmationDialog(
                "Reset App Data",
                isPresented: $showResetConfirmation,
                titleVisibility: .visible
            ) {
                Button("Reset Data", role: .destructive) {
                    resetSelectedAppData()
                }
                
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "This will erase the selected app's container data."
                )
            }
            .alert(
                "Error",
                isPresented: $showError
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
            .sheet(item: $shareItem) { item in
                
                NavigationStack {
                    
                    VStack(spacing: 22) {
                        
                        Image(systemName: "doc.zipper")
                            .font(.system(size: 52))
                            .foregroundStyle(accentColor)
                        
                        Text("IPA Export Ready")
                            .font(.title3.weight(.semibold))
                        
                        Text(item.url.lastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        
                        ShareLink(
                            item: item.url,
                            preview: SharePreview(
                                item.url.lastPathComponent
                            )
                        ) {
                            
                            Label(
                                "Share IPA",
                                systemImage: "square.and.arrow.up"
                            )
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                    .padding(28)
                    .frame(maxWidth: 420)
                    .navigationTitle("Export")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        
                        ToolbarItem(placement: .navigationBarTrailing) {
                            
                            Button("Done") {
                                shareItem = nil
                            }
                        }
                    }
                }
            }
            .overlay {
                
                if isWorking {
                    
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
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .shadow(radius: 15)
                    }
                }
            }
            .fullScreenCover(item: $fullScreenGuestApp) { targetApp in
                
                NavigationStack {
                    
                    GuestContainerView(app: targetApp)
                        .toolbar {
                            
                            ToolbarItem(placement: .topBarLeading) {
                                
                                Button("Close") {
                                    fullScreenGuestApp = nil
                                }
                            }
                        }
                }
            }
        }
        .tint(accentColor)
    }
    
    // MARK: - Section Header
    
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
    
    // MARK: - Card Background
    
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
    
    // MARK: - Active Session
    
    private var activeSessionSection: some View {
        
        VStack(alignment: .leading, spacing: 13) {
            
            sectionHeader(
                "Guest Runtime",
                subtitle: "Runtime environment",
                icon: "cpu"
            )
            
            VStack(alignment: .leading, spacing: 16) {
                
                if let session = launcher.currentSession {
                    
                    HStack(alignment: .top, spacing: 13) {
                        
                        Image(systemName: "app.fill")
                            .font(.system(size: 25))
                            .foregroundStyle(accentColor)
                            .frame(width: 50, height: 50)
                            .background(
                                accentColor.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 13)
                            )
                        
                        VStack(alignment: .leading, spacing: 5) {
                            
                            Text(session.app.name)
                                .font(.headline)
                            
                            Text(session.app.bundleIdentifier)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        
                        Spacer(minLength: 0)
                        
                        statusBadge(
                            launcherStatus,
                            color: sessionStatusColor
                        )
                    }
                    
                    Divider()
                    
                    if case .imageLoadedAwaitingEntryPoint = launcher.state {
                        
                        Button {
                            
                            do {
                                try launcher.executeLoadedGuestEntryPoint()
                            } catch {
                                presentError(error)
                            }
                            
                        } label: {
                            
                            Label(
                                "Execute Entry Point",
                                systemImage: "play.circle.fill"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(isWorking)
                    }
                    
                    Button(role: .destructive) {
                        
                        do {
                            try launcher.unloadCurrentImage()
                        } catch {
                            presentError(error)
                        }
                        
                    } label: {
                        
                        Label(
                            "Unload Guest Image",
                            systemImage: "stop.circle"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(isWorking)
                    
                } else {
                    
                    HStack(spacing: 14) {
                        
                        Image(systemName: "cpu")
                            .font(.system(size: 25))
                            .foregroundStyle(.secondary)
                            .frame(width: 50, height: 50)
                            .background(
                                Color.primary.opacity(0.055),
                                in: RoundedRectangle(cornerRadius: 13)
                            )
                        
                        VStack(alignment: .leading, spacing: 5) {
                            
                            Text("No Guest Loaded")
                                .font(.headline)
                            
                            Text("The runtime is currently idle.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                        
                        statusBadge(
                            launcherStatus,
                            color: .secondary
                        )
                    }
                }
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    // MARK: - Status Badge
    
    private func statusBadge(
        _ title: String,
        color: Color
    ) -> some View {
        
        HStack(spacing: 5) {
            
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(color)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            color.opacity(0.11),
            in: Capsule()
        )
    }
    
    // MARK: - Installed Apps
    
    private var installedAppsSection: some View {
        
        VStack(alignment: .leading, spacing: 13) {
            
            HStack {
                
                sectionHeader(
                    "Installed Apps",
                    subtitle: "\(store.installedApps.count) apps in container",
                    icon: "square.stack.3d.up.fill"
                )
            }
            
            if store.installedApps.isEmpty {
                
                VStack(spacing: 14) {
                    
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 38))
                        .foregroundStyle(.secondary)
                    
                    Text("No Installed Apps")
                        .font(.headline)
                    
                    Text("Import an IPA to get started.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    
                    Button {
                        
                        isImportingIPA = true
                        
                    } label: {
                        
                        Label(
                            "Import IPA",
                            systemImage: "plus"
                        )
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
                    .disabled(isWorking)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 38)
                .background(cardBackground())
                
            } else {
                
                VStack(spacing: 0) {
                    
                    ForEach(Array(store.installedApps.enumerated()), id: \.element.id) { index, app in
                        
                        appRow(app)
                        
                        if index != store.installedApps.count - 1 {
                            
                            Divider()
                                .padding(.leading, 70)
                        }
                    }
                }
                .background(cardBackground())
            }
        }
    }
    
    // MARK: - App Row
    
    private func appRow(
        _ app: InstalledApp
    ) -> some View {
        
        VStack(alignment: .leading, spacing: 14) {
            
            HStack(alignment: .center, spacing: 13) {
                
                Image(systemName: "app.fill")
                    .font(.system(size: 25))
                    .foregroundStyle(accentColor)
                    .frame(width: 52, height: 52)
                    .background(
                        accentColor.opacity(0.11),
                        in: RoundedRectangle(cornerRadius: 14)
                    )
                
                VStack(alignment: .leading, spacing: 4) {
                    
                    Text(app.name)
                        .font(.headline)
                        .lineLimit(1)
                    
                    Text(app.bundleIdentifier)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    
                    Text("Version \(app.version)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                
                Spacer(minLength: 4)
                
                Menu {
                    
                    Button {
                        
                        exportApp(app)
                        
                    } label: {
                        
                        Label(
                            "Export IPA",
                            systemImage: "square.and.arrow.up"
                        )
                    }
                    
                    Button(role: .destructive) {
                        
                        selectedApp = app
                        showResetConfirmation = true
                        
                    } label: {
                        
                        Label(
                            "Reset Data",
                            systemImage: "arrow.counterclockwise"
                        )
                    }
                    
                    Button(role: .destructive) {
                        
                        selectedApp = app
                        showDeleteConfirmation = true
                        
                    } label: {
                        
                        Label(
                            "Delete App",
                            systemImage: "trash"
                        )
                    }
                    
                } label: {
                    
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .disabled(isWorking)
            }
            
            HStack(spacing: 10) {
                
                Button {
                    
                    requestGuestLoading(app)
                    
                } label: {
                    
                    Label(
                        "Launch Guest",
                        systemImage: "play.fill"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isWorking || launcherIsBusy)
                
                Button {
                    
                    fullScreenGuestApp = app
                    
                } label: {
                    
                    Label(
                        "Direct dlopen",
                        systemImage: "arrow.up.forward.app"
                    )
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                }
                .buttonStyle(.bordered)
                .disabled(isWorking || launcherIsBusy)
            }
        }
        .padding(16)
    }
    
    // MARK: - Launcher Status
    
    private var launcherIsBusy: Bool {
        switch launcher.state {
        case .preparing,
                .loadingDependencies,
                .loadingExecutable,
                .running:
            return true
        default:
            return false
        }
    }
    
    private var sessionStatusColor: Color {
        switch launcher.state {
        case .running:
            return .green
        case .imageLoadedAwaitingEntryPoint:
            return .orange
        case .failed:
            return .red
        default:
            return .secondary
        }
    }
    
    private var launcherStatus: String {
        switch launcher.state {
        case .idle:
            return "Ready"
        case .preparing:
            return "Preparing Guest..."
        case .loadingDependencies:
            return "Loading Dependencies..."
        case .loadingExecutable:
            return "Loading Executable..."
        case .imageLoadedAwaitingEntryPoint:
            return "Image loaded; entry point not executed."
        case .failed(let message):
            return message
        case .running:
            return "Guest entry point executed."
        }
    }
    
    // MARK: - Request Guest Loading
    
    func requestGuestLoading(_ app: InstalledApp) {
        guard !isWorking, !launcherIsBusy else {
            return
        }
        beginGuestLoading(app)
    }
    
    // MARK: - Begin Guest Loading
    
    func beginGuestLoading(_ app: InstalledApp) {
        errorMessage = ""
        do {
            try launcher.scheduleGuestLaunchAndRelaunch(app) { bundleURL in
                try SigningEngine.signApp(at: bundleURL)
            }
        } catch {
            presentError(error)
        }
    }
    
    // MARK: - Import IPA
    
    func handleIPAImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else {
                return
            }
            
            isWorking = true
            
            Task {
                let didAccess = url.startAccessingSecurityScopedResource()
                defer {
                    if didAccess {
                        url.stopAccessingSecurityScopedResource()
                    }
                    isWorking = false
                }
                
                do {
                    _ = try await store.installIPA(from: url)
                } catch {
                    presentError(error)
                }
            }
            
        case .failure(let error):
            presentError(error)
        }
    }
    
    // MARK: - Export IPA
    
    func exportApp(_ app: InstalledApp) {
        isWorking = true
        Task {
            defer {
                isWorking = false
            }
            
            do {
                let url = try await IPAExporter.shared.export(app: app)
                shareItem = IPAShareItem(url: url)
            } catch {
                presentError(error)
            }
        }
    }
    
    // MARK: - Delete App
    
    func deleteSelectedApp() {
        guard let app = selectedApp else {
            return
        }
        
        do {
            try store.deleteApp(app)
            selectedApp = nil
        } catch {
            presentError(error)
        }
    }
    
    // MARK: - Reset App Data
    
    func resetSelectedAppData() {
        guard let app = selectedApp else {
            return
        }
        
        do {
            try store.resetAppData(app)
            selectedApp = nil
        } catch {
            presentError(error)
        }
    }
    
    // MARK: - Error
    
    func presentError(_ error: Error) {
        errorMessage = error.localizedDescription
        showError = true
    }
}
