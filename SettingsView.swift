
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
    
    @State private var isCleaning = false
    @State private var showCleanupConfirmation = false
    @State private var showStorageBrowser = false
    @State private var cleanupResult: CacheCleanupResult?
    
    private let accentColor = Color.accentColor
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                storageBrowserSection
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
        .fullScreenCover(isPresented: $showStorageBrowser) {
            StorageBrowserView()
        }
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
                        RoundedRectangle(cornerRadius: 18)
                    )
                    .shadow(radius: 15)
                }
            }
        }
    }
    
    // MARK: - File Picker Compatibility Section
    
    private var filePickerCompatibilitySection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Compatibility",
                subtitle: "Improve guest app compatibility",
                icon: "slider.horizontal.3"
            )
            
            VStack(alignment: .leading, spacing: 14) {
                Toggle(isOn: $fixFilePickerEnabled) {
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
                }
                .tint(.accentColor)
                
                Divider()
                
                Label {
                    Text("Changes take effect the next time a guest app is launched.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    // MARK: - Credits Section
    
    private var creditsSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Credits",
                subtitle: "Projects and technologies",
                icon: "heart.text.square"
            )
            
            VStack(spacing: 0) {
                creditLink(
                    title: "LiveContainer",
                    subtitle: "Guest App Runtime",
                    url: "https://github.com/LiveContainer/LiveContainer",
                    iconURL: "https://github.com/LiveContainer.png"
                )
                
                Divider()
                    .padding(.leading, 58)
                
                creditLink(
                    title: "SwiftASN1",
                    subtitle: "ASN.1 Parsing Library",
                    url: "https://github.com/apple/swift-asn1",
                    iconURL: "https://github.com/apple.png"
                )
                
                Divider()
                    .padding(.leading, 58)
                
                creditLink(
                    title: "Apple Developer",
                    subtitle: "Apple Frameworks and Technologies",
                    url: "https://developer.apple.com/",
                    iconURL: "https://developer.apple.com/favicon.ico"
                )
            }
            .padding(.horizontal, 15)
            .background(cardBackground())
        }
    }
    
    // MARK: - Developer Section
    
    private var developerSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Developer",
                subtitle: "Project maintainer",
                icon: "person.crop.circle"
            )
            
            VStack(alignment: .leading, spacing: 14) {
                Link(
                    destination: URL(
                        string: "https://github.com/ruri1208"
                    )!
                ) {
                    HStack(spacing: 14) {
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
                        .frame(width: 52, height: 52)
                        .clipShape(Circle())
                        
                        VStack(alignment: .leading, spacing: 4) {
                            Text("ruri1208")
                                .font(.headline)
                                .foregroundStyle(.primary)
                            
                            Text("LiveContainerSwift Developer")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                        
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                
                Divider()
                
                Link(
                    destination: URL(
                        string: "https://github.com/ruri1208/LiveContainerSwift"
                    )!
                ) {
                    HStack {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .frame(width: 38, height: 38)
                            .background(
                                accentColor.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 10)
                            )
                        
                        VStack(alignment: .leading, spacing: 3) {
                            Text("LiveContainerSwift")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            
                            Text("View project on GitHub")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                        
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(17)
            .background(cardBackground())
        }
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
                .clipShape(RoundedRectangle(cornerRadius: 9))
                
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                Spacer()
                
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - Storage Browser Section
    
    private var storageBrowserSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Storage Browser",
                subtitle: "Browse the application sandbox",
                icon: "folder.badge.gearshape"
            )
            
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 13) {
                    Image(systemName: "externaldrive")
                        .font(.system(size: 24))
                        .foregroundStyle(accentColor)
                        .frame(width: 50, height: 50)
                        .background(
                            accentColor.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 13)
                        )
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Container Storage")
                            .font(.headline)
                        
                        Text(
                            "Browse App Bundle, Documents, Library, and temporary files. Files and folders are read-only."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    
                    Spacer(minLength: 0)
                }
                
                Button {
                    showStorageBrowser = true
                } label: {
                    Label(
                        "Browse Storage",
                        systemImage: "folder.magnifyingglass"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    // MARK: - Storage Maintenance Section
    
    private var storageMaintenanceSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Storage & Cache",
                subtitle: "Host container and \(store.installedApps.count) installed apps",
                icon: "internaldrive"
            )
            
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 13) {
                    Image(systemName: "trash.slash")
                        .font(.system(size: 24))
                        .foregroundStyle(accentColor)
                        .frame(width: 50, height: 50)
                        .background(
                            accentColor.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 13)
                        )
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Caches & Temporary Files")
                            .font(.headline)
                        
                        Text(
                            "Clears contents inside Library/Caches and tmp for the host container and all guest apps without removing app data."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    
                    Spacer(minLength: 0)
                }
                
                Button {
                    showCleanupConfirmation = true
                } label: {
                    Label(
                        "Clear All Caches & tmp",
                        systemImage: "sparkles"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isCleaning)
                
                if let cleanupResult {
                    Divider()
                    
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.green)
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Cleanup Complete")
                                .font(.subheadline.weight(.semibold))
                            
                            Text(formattedSummary(for: cleanupResult))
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
    
    // MARK: - Cleanup Execution
    
    private func runCleanup() {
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
