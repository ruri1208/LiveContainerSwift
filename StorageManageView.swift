//
// StorageManageView.swift
// App
//
// Sandbox storage overview for guest apps with drill-down breakdown per app.
//

import SwiftUI

private struct GuestStorageEntry: Identifiable {
    let id: UUID
    let app: InstalledApp
    let summary: SandboxStorageSummary
}

struct StorageManageView: View {
    
    @ObservedObject private var store = ContainerStore.shared
    @ObservedObject private var tweakStore = TweakStore.shared
    @State private var entries: [GuestStorageEntry] = []
    @State private var isLoading = false
    
    private let accentColor = Color.accentColor
    
    private var totalGuestBytes: Int64 {
        entries.reduce(0) { $0 + $1.summary.totalBytes }
    }
    private var totalTweakBytes: Int64 {
        tweakStore.tweaks.reduce(Int64(0)) { total, tweak in
            let fileURL = TweakStore.fileURL(for: tweak)
            
            guard
                let attributes = try? FileManager.default.attributesOfItem(
                    atPath: fileURL.path
                ),
                let fileSize = attributes[.size] as? NSNumber
            else {
                return total
            }
            
            return total + fileSize.int64Value
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                guestAppSummarySection
                tweakSummarySection
                guestAppsListSection
            }
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 36)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Sandbox Storage")
        .navigationBarTitleDisplayMode(.large)
        .tint(accentColor)
        .task(id: store.installedApps.map(\.id)) {
            await reloadStorageEntries()
        }
        .refreshable {
            await reloadStorageEntries()
        }
    }
    
    // MARK: - Overview Section
    
    private var guestAppSummarySection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Guest Apps Summary",
                subtitle: "Total sandbox footprint across installed guest apps",
                icon: "square.stack.3d.up"
            )
            
            HStack {
                summaryMetric(
                    title: "Guest Apps",
                    value: "\(store.installedApps.count)",
                    icon: "square.stack.3d.up.fill"
                )
                
                Divider()
                    .frame(height: 44)
                
                summaryMetric(
                    title: "Total Used",
                    value: isLoading
                    ? "Calculating..."
                    : LaunchDiagnosticsStore.formattedByteCount(totalGuestBytes),
                    icon: "externaldrive.fill"
                )
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    private var tweakSummarySection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Tweaks Summary",
                subtitle: "Total storage used by imported Tweaks",
                icon: "puzzlepiece.extension"
            )
            
            HStack {
                summaryMetric(
                    title: "Tweaks",
                    value: "\(tweakStore.tweaks.count)",
                    icon: "puzzlepiece.extension.fill"
                )
                
                Divider()
                    .frame(height: 44)
                
                summaryMetric(
                    title: "Total Used",
                    value: isLoading
                    ? "Calculating..."
                    : LaunchDiagnosticsStore.formattedByteCount(totalTweakBytes),
                    icon: "internaldrive.fill"
                )
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    private func summaryMetric(
        title: String,
        value: String,
        icon: String
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: 40, height: 40)
                .background(
                    accentColor.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
            
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                
                Text(value)
                    .font(.headline)
                    .monospacedDigit()
            }
            
            Spacer(minLength: 0)
        }
    }
    
    // MARK: - Guest Apps List Section
    
    private var guestAppsListSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Guest App Storage",
                subtitle: "Tap an app to inspect folder breakdown",
                icon: "folder.badge.gearshape"
            )
            
            if store.installedApps.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.system(size: 24))
                        .foregroundStyle(.secondary)
                    
                    Text("No Guest Apps Installed")
                        .font(.subheadline.weight(.semibold))
                    
                    Text("Install a guest IPA to inspect its sandbox storage usage.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .padding(.horizontal, 17)
                .background(cardBackground())
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        NavigationLink {
                            GuestSandboxDetailView(app: entry.app, initialSummary: entry.summary)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "app.dashed")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(accentColor)
                                    .frame(width: 38, height: 38)
                                    .background(
                                        accentColor.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.app.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    
                                    Text(entry.app.bundleIdentifier)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                
                                Spacer(minLength: 8)
                                
                                Text(LaunchDiagnosticsStore.formattedByteCount(entry.summary.totalBytes))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 17)
                            .padding(.vertical, 13)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        
                        if index < entries.count - 1 {
                            Divider()
                                .padding(.leading, 67)
                        }
                    }
                }
                .background(cardBackground())
            }
        }
    }
    
    // MARK: - Helpers
    
    private func reloadStorageEntries() async {
        isLoading = true
        let appsSnapshot = store.installedApps
        
        let computed: [GuestStorageEntry] = Task.detached(priority: .utility) {
            appsSnapshot.map { app in
                let summary = LaunchDiagnosticsStore.computeSandboxStorage(
                    bundleURL: app.bundleURL, dataURL: app.dataURL,
                    tmpURL: app.tmpURL
                )
                return GuestStorageEntry(id: app.id, app: app, summary: summary)
            }
        }.value
        
        entries = computed
        isLoading = false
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
                    .strokeBorder(
                        Color.primary.opacity(0.055),
                        lineWidth: 1
                    )
            }
    }
}

// MARK: - Per-App Sandbox Detail View

private struct GuestSandboxDetailView: View {
    
    let app: InstalledApp
    
    @State private var summary: SandboxStorageSummary
    @State private var isRefreshing = false
    
    private let accentColor = Color.accentColor
    
    init(app: InstalledApp, initialSummary: SandboxStorageSummary) {
        self.app = app
        _summary = State(initialValue: initialSummary)
    }
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                appIdentitySection
                directoriesBreakdownSection
            }
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 36)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .tint(accentColor)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await refreshBreakdown() }
                } label: {
                    if isRefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(isRefreshing)
            }
        }
    }
    
    private var appIdentitySection: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Image(systemName: "app.badge.checkmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(accentColor)
                
                VStack(alignment: .leading, spacing: 3) {
                    Text("Sandbox Overview")
                        .font(.headline)
                    
                    Text(app.bundleIdentifier)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                Spacer()
            }
            
            HStack {
                Text("Total Sandbox Size")
                    .font(.subheadline.weight(.medium))
                
                Spacer()
                
                Text(LaunchDiagnosticsStore.formattedByteCount(summary.totalBytes))
                    .font(.headline)
                    .foregroundStyle(accentColor)
                    .monospacedDigit()
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    private var directoriesBreakdownSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Image(systemName: "folder")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(accentColor)
                
                VStack(alignment: .leading, spacing: 3) {
                    Text("Directories")
                        .font(.headline)
                    
                    Text("Storage usage by sandbox folder")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                Spacer()
            }
            
            VStack(spacing: 0) {
                folderRow(name: "App Bundle (.app)", bytes: summary.appBundleBytes, icon: "app.fill")
                Divider().padding(.leading, 56)
                folderRow(name: "App Data", bytes: summary.dataFolderBytes, icon: "externaldrive.fill")
                Divider().padding(.leading, 56)
                folderRow(name: "Documents", bytes: summary.documentsBytes, icon: "doc.fill")
                Divider().padding(.leading, 56)
                folderRow(name: "Library", bytes: summary.libraryBytes, icon: "books.vertical.fill")
                Divider().padding(.leading, 56)
                folderRow(name: "Library/Caches", bytes: summary.cachesBytes, icon: "internaldrive.fill")
                Divider().padding(.leading, 56)
                folderRow(name: "tmp", bytes: summary.tmpBytes, icon: "clock.arrow.circlepath")
            }
            .background(cardBackground())
        }
    }
    
    private func folderRow(name: String, bytes: Int64, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: 28)
            
            Text(name)
                .font(.subheadline.weight(.medium))
            
            Spacer()
            
            Text(LaunchDiagnosticsStore.formattedByteCount(bytes))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 17)
        .padding(.vertical, 13)
    }
    
    private func refreshBreakdown() async {
        isRefreshing = true
        let targetDataURL = app.dataURL
        let targetBundleURL = app.bundleURL
        let targetTmpURL = app.tmpURL
        
        let updated = await Task.detached(priority: .utility) {
            await LaunchDiagnosticsStore.computeSandboxStorage(
                bundleURL: targetBundleURL, dataURL: targetDataURL,
                tmpURL: targetTmpURL
            )
        }.value
        
        summary = updated
        isRefreshing = false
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
}
