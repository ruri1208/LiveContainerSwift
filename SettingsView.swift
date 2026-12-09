//
// SettingsView.swift
// App
//
// Container settings, launch diagnostics, and storage maintenance.
//

import SwiftUI

struct SettingsView: View {
    
    @ObservedObject private var store = ContainerStore.shared
    
    @State private var isCleaning = false
    @State private var showCleanupConfirmation = false
    @State private var cleanupResult: CacheCleanupResult?
    
    private let accentColor = Color.accentColor
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                storageMaintenanceSection
                launchDiagnosticsSection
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
    
    // MARK: - Launch Diagnostics Section
    
    private var launchDiagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Launch Diagnostics",
                subtitle: "Latest guest launch and 9:16 simulator status",
                icon: "stethoscope"
            )
            
            VStack(alignment: .leading, spacing: 10) {
                if let record = LaunchDiagnosticsStore.shared.lastRecord {
                    diagnosticRow(
                        label: "Bundle ID",
                        value: record.bundleIdentifier ?? "Unknown"
                    )
                    Divider()
                    diagnosticRow(
                        label: "9:16 Simulator",
                        value: record.simulatorModeEnabled ? "Enabled" : "Disabled"
                    )
                    /*
                    if record.simulatorModeEnabled {
                        Divider()
                        diagnosticRow(
                            label: "Viewport Size",
                            value: "\(Int(record.simulatorSize.width)) × \(Int(record.simulatorSize.height))"
                        )
                    }
                     */
                    Divider()
                     
                    diagnosticRow(
                        label: "Outcome",
                        value: record.outcome
                    )
                } else {
                    VStack{
                        Text("No guest launch recorded yet.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    private func diagnosticRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            
            Spacer()
            
            Text(value)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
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
