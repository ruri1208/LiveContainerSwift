
//
// SettingsView.swift
// App
//
// Container settings and storage maintenance.
//

import SwiftUI

struct SettingsView: View {
    
    @AppStorage("com.ruri.livecontainer.fixFilePicker")
    private var fixFilePickerEnabled = false
    
    @ObservedObject private var store = ContainerStore.shared
    @State private var showBuildingAlert = false
    @State private var showGuestDefaultsConfirmation = false
    @State private var guestDefaultsCleanupCount: Int?
    
    @State private var isCleaning = false
    @State private var showCleanupConfirmation = false
    
    @State private var showStorageBrowser = false
    @State private var showKeychainBrowser = false
    @State private var showCertificateManagement = false
    
    @State private var cleanupResult: CacheCleanupResult?
    
    private let accentColor = Color.accentColor
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 25) {
                
                certificateManagementSection
                storageBrowserSection
                keychainBrowserSection
                guestUserDefaultsSection
                storageMaintenanceSection
                filePickerCompatibilitySection
                creditsSection
                developerSection
            }
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 36)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.large)
        .tint(accentColor)
        .disabled(isCleaning)
        
        // MARK: Navigation
        
        .fullScreenCover(isPresented: $showStorageBrowser) {
            StorageBrowserView()
        }
        .fullScreenCover(isPresented: $showKeychainBrowser) {
            KeychainBrowserView()
        }
        .fullScreenCover(isPresented: $showCertificateManagement) {
            CertificateManagementView()
        }
        
        // MARK: Cache Cleanup Confirmation
        
        .confirmationDialog(
            "Clear Caches & Temporary Files",
            isPresented: $showCleanupConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear Now", role: .destructive) {
                runCleanup()
            }
            
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This removes cached and temporary files for the container and all installed guest apps. Installed apps and user data are preserved."
            )
        }
        .alert("Building", isPresented: $showBuildingAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("/Library/Caches and /tmp cannot be cleared while Building is in progress. Please try again later.")
        }
        // MARK: Guest UserDefaults Confirmation
        
        .confirmationDialog(
            "Clear Guest UserDefaults",
            isPresented: $showGuestDefaultsConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear All Guest UserDefaults", role: .destructive) {
                guestDefaultsCleanupCount = store.clearAllGuestUserDefaults()
            }
            
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This removes saved preferences for all installed Guest Apps. Installed apps, documents, and other app data are preserved. The container's own preferences are not affected."
            )
        }
        
        // MARK: Cleanup Progress
        
        .overlay {
            if isCleaning {
                ZStack {
                    Color.black.opacity(0.12)
                        .ignoresSafeArea()
                    
                    VStack(spacing: 14) {
                        ProgressView()
                            .controlSize(.large)
                        
                        Text("Clearing caches...")
                            .font(.subheadline.weight(.medium))
                    }
                    .padding(.horizontal, 30)
                    .padding(.vertical, 24)
                    .background(.regularMaterial)
                    .clipShape(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
                    .shadow(radius: 15)
                }
            }
        }
    }
    
    // MARK: - Certificate Management
    
    private var certificateManagementSection: some View {
        settingsSection(
            "Signing Credentials",
            subtitle: "Manage the container signing identity",
            icon: "person.badge.key"
        ) {
            VStack(alignment: .leading, spacing: 16) {
                
                featureRow(
                    icon: "key.fill",
                    title: "Certificate Management",
                    description: "Import, replace, inspect and validate the container signing certificate."
                )
                
                primaryButton(
                    "Manage Certificate",
                    icon: "key.horizontal"
                ) {
                    showCertificateManagement = true
                }
            }
        }
    }
    
    // MARK: - Storage Browser
    
    private var storageBrowserSection: some View {
        settingsSection(
            "Storage Browser",
            subtitle: "Browse the application sandbox",
            icon: "folder.badge.gearshape"
        ) {
            VStack(alignment: .leading, spacing: 16) {
                
                featureRow(
                    icon: "externaldrive",
                    title: "Container Storage",
                    description: "Browse App Bundle, Documents, Library, and temporary files. Files and folders are read-only."
                )
                
                primaryButton(
                    "Browse Storage",
                    icon: "folder.badge.gearshape"
                ) {
                    showStorageBrowser = true
                }
            }
        }
    }
    
    // MARK: - Guest UserDefaults
    
    private var guestUserDefaultsSection: some View {
        settingsSection(
            "Guest Preferences",
            subtitle: "Manage saved Guest App settings",
            icon: "slider.horizontal.3"
        ) {
            VStack(alignment: .leading, spacing: 16) {
                
                featureRow(
                    icon: "folder.badge.person.crop",
                    title: "Guest UserDefaults",
                    description: "Remove saved preferences for all installed Guest Apps. This does not uninstall apps or delete their documents and other data."
                )
                
                destructiveButton(
                    "Clear All Guest UserDefaults",
                    icon: "trash"
                ) {
                    showGuestDefaultsConfirmation = true
                }
                
                if let count = guestDefaultsCleanupCount {
                    Divider()
                    
                    resultRow(
                        icon: "checkmark.circle.fill",
                        title: "Preferences Cleared",
                        description: "Cleared preferences for \(count) Guest Apps.",
                        color: .green
                    )
                }
            }
        }
    }
    
    // MARK: - Keychain Browser
    
    private var keychainBrowserSection: some View {
        settingsSection(
            "Keychain Browser",
            subtitle: "Browse and manage secure storage",
            icon: "key.horizontal"
        ) {
            VStack(alignment: .leading, spacing: 16) {
                
                featureRow(
                    icon: "key.fill",
                    title: "Application Keychain",
                    description: "View the container signing certificate, password, and other accessible Keychain items."
                )
                
                primaryButton(
                    "Browse Keychain",
                    icon: "key.horizontal"
                ) {
                    showKeychainBrowser = true
                }
            }
        }
    }
    
    // MARK: - Storage Maintenance
    
    private var storageMaintenanceSection: some View {
        settingsSection(
            "Storage & Cache",
            subtitle: "Host container and \(store.installedApps.count) installed apps",
            icon: "internaldrive"
        ) {
            VStack(alignment: .leading, spacing: 16) {
                
                featureRow(
                    icon: "trash.slash",
                    title: "Caches & Temporary Files",
                    description: "Clears contents inside Library/Caches and tmp for the host container and all guest apps without removing app data."
                )
                
                destructiveButton(
                    "Clear All Caches & tmp",
                    icon: "sparkles"
                ) {
                    showCleanupConfirmation = true
                }
                .disabled(isCleaning)
                
                if let cleanupResult {
                    Divider()
                    
                    resultRow(
                        icon: "checkmark.circle.fill",
                        title: "Cleanup Complete",
                        description: formattedSummary(for: cleanupResult),
                        color: .green
                    )
                }
            }
        }
    }
    
    // MARK: - Compatibility
    
    private var filePickerCompatibilitySection: some View {
        settingsSection(
            "Compatibility",
            subtitle: "Improve guest app compatibility",
            icon: "slider.horizontal.3"
        ) {
            VStack(alignment: .leading, spacing: 16) {
                
                HStack(alignment: .center, spacing: 13) {
                    
                    featureIcon("doc.badge.gearshape")
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Fix File Picker")
                            .font(.headline)
                        
                        Text(
                            "Apply compatibility fixes for guest apps that cannot select files using the system document picker."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    
                    Spacer(minLength: 0)
                    
                    Toggle("", isOn: $fixFilePickerEnabled)
                        .labelsHidden()
                        .tint(accentColor)
                }
                
                Divider()
                
                resultRow(
                    icon: "info.circle",
                    title: "Restart Required",
                    description: "Changes take effect the next time a guest app is launched.",
                    color: .secondary
                )
            }
        }
    }
    
    // MARK: - Credits
    
    private var creditsSection: some View {
        settingsSection(
            "Credits",
            subtitle: "Projects and technologies",
            icon: "heart.text.square"
        ) {
            VStack(spacing: 0) {
                
                creditLink(
                    title: "LiveContainer",
                    subtitle: "Guest App Runtime",
                    url: "https://github.com/LiveContainer/LiveContainer",
                    iconURL: "https://github.com/LiveContainer.png"
                )
                
                Divider()
                    .padding(.vertical, 13)
                
                creditLink(
                    title: "Appwright",
                    subtitle: "Swift Toolchain and IDE Technologies",
                    url: "https://github.com/blackpaw-studio/appwright",
                    iconURL: "https://github.com/blackpaw-studio.png"
                )
                
                Divider()
                    .padding(.vertical, 13)
                
                creditLink(
                    title: "Apple Developer",
                    subtitle: "Apple Frameworks and Technologies",
                    url: "https://developer.apple.com/",
                    iconURL: "https://developer.apple.com/favicon.ico"
                )
            }
        }
    }
    
    // MARK: - Developer
    
    private var developerSection: some View {
        settingsSection(
            "Developer",
            subtitle: "Project maintainer",
            icon: "person.crop.circle"
        ) {
            VStack(spacing: 16) {
                
                Link(
                    destination: URL(
                        string: "https://github.com/ruri1208"
                    )!
                ) {
                    HStack(spacing: 13) {
                        
                        AsyncImage(
                            url: URL(
                                string: "https://github.com/ruri1208.png"
                            )
                        ) { image in
                            image
                                .resizable()
                                .scaledToFill()
                        } placeholder: {
                            Image(systemName: "person.crop.circle.fill")
                                .font(.system(size: 36))
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 50, height: 50)
                        .clipShape(Circle())
                        
                        VStack(alignment: .leading, spacing: 4) {
                            Text("ruri1208")
                                .font(.headline)
                                .foregroundStyle(.primary)
                            
                            Text("LiveContainerStudio Developer")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                        
                        externalLinkIcon
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                
                Divider()
                
                Link(
                    destination: URL(
                        string: "https://github.com/ruri1208/LiveContainerStudio"
                    )!
                ) {
                    HStack(spacing: 13) {
                        
                        featureIcon("chevron.left.forwardslash.chevron.right")
                        
                        VStack(alignment: .leading, spacing: 4) {
                            Text("LiveContainerStudio")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            
                            Text("View project on GitHub")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                        
                        externalLinkIcon
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
    
    // MARK: - Reusable Section
    
    private func settingsSection<Content: View>(
        _ title: String,
        subtitle: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            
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
                
                Spacer(minLength: 0)
            }
            
            content()
                .padding(17)
                .background(cardBackground())
        }
    }
    
    // MARK: - Reusable Feature Row
    
    private func featureRow(
        icon: String,
        title: String,
        description: String
    ) -> some View {
        HStack(alignment: .top, spacing: 13) {
            
            featureIcon(icon)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            Spacer(minLength: 0)
        }
    }
    
    // MARK: - Feature Icon
    
    private func featureIcon(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 22, weight: .medium))
            .foregroundStyle(accentColor)
            .frame(width: 50, height: 50)
            .background(
                accentColor.opacity(0.12),
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
    }
    
    // MARK: - Primary Button
    
    private func primaryButton(
        _ title: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .padding(.vertical,8)
                .background(
                    Color.blue,
                    in: RoundedRectangle(
                        cornerRadius: 50,
                        style: .continuous
                    )
                )
        }
        .buttonStyle(.plain)
        .controlSize(.large)
    }
    
    // MARK: - Destructive Button
    
    private func destructiveButton(
        _ title: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: .destructive, action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .padding(.vertical, 8)
                .background(
                    Color.red,
                    in: RoundedRectangle(
                        cornerRadius: 50,
                        style: .continuous
                    )
                )
        }
        .buttonStyle(.plain)
        .controlSize(.large)
    }
    
    // MARK: - Result Row
    
    private func resultRow(
        icon: String,
        title: String,
        description: String,
        color: Color
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 22)
            
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            Spacer(minLength: 0)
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
    
    // MARK: - External Link Icon
    
    private var externalLinkIcon: some View {
        Image(systemName: "arrow.up.right")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.tertiary)
    }
    
    // MARK: - Credit Link
    
    private func creditLink(
        title: String,
        subtitle: String,
        url: String,
        iconURL: String
    ) -> some View {
        Link(destination: URL(string: url)!) {
            HStack(spacing: 13) {
                
                AsyncImage(url: URL(string: iconURL)) { image in
                    image
                        .resizable()
                        .scaledToFit()
                } placeholder: {
                    Image(systemName: "globe")
                        .font(.system(size: 21))
                        .foregroundStyle(.secondary)
                }
                .frame(width: 36, height: 36)
                .clipShape(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
                
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                Spacer()
                
                externalLinkIcon
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - Cleanup Execution
    
    private func runCleanup() {
        
        guard !IDEBuild.shared.isBuilding else {
            showBuildingAlert = true
            return
        }
        
        isCleaning = true
        
        let appsSnapshot = store.installedApps
        let pathsSnapshot = ContainerPaths.shared
        
        Task.detached(priority: .userInitiated) {
            let result = CacheCleaner.clearAllCachesAndTmp(
                paths: pathsSnapshot,
                installedApps: appsSnapshot
            )
            
            await MainActor.run {
                cleanupResult = result
                isCleaning = false
            }
        }
    }
    
    // MARK: - Cleanup Summary
    
    private func formattedSummary(
        for result: CacheCleanupResult
    ) -> String {
        let formattedSize = ByteCountFormatter.string(
            fromByteCount: result.freedBytes,
            countStyle: .file
        )
        
        let itemLabel = result.removedItemsCount == 1 ? "item" : "items"
        
        return "Removed \(result.removedItemsCount) \(itemLabel) (\(formattedSize) freed)."
    }
}
