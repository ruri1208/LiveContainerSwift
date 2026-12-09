//
// InstalledAppDetailView.swift
// App
//
// Read-only metadata and sandbox path inspection for an installed guest app.
//

import SwiftUI

struct InstalledAppDetailView: View {
    
    let app: InstalledApp
    
    private let accentColor = Color.accentColor
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                headerCard
                metadataSection
                pathsSection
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
    }
    
    private var headerCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "app.fill")
                .font(.system(size: 28))
                .foregroundStyle(accentColor)
                .frame(width: 58, height: 58)
                .background(
                    accentColor.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                )
            
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name)
                    .font(.headline)
                
                Text(app.bundleIdentifier)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                
                Text("Version \(app.version)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            
            Spacer(minLength: 0)
        }
        .padding(17)
        .background(cardBackground())
    }
    
    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Application Info",
                subtitle: "Bundle metadata and installation record",
                icon: "info.circle"
            )
            
            VStack(spacing: 0) {
                infoRow(label: "Bundle ID", value: app.bundleIdentifier)
                Divider().padding(.leading, 17)
                infoRow(label: "Version", value: app.version)
                Divider().padding(.leading, 17)
                infoRow(label: "Executable", value: app.executableName)
                Divider().padding(.leading, 17)
                infoRow(label: "Sandbox ID", value: app.sandboxFolderName)
                Divider().padding(.leading, 17)
                infoRow(
                    label: "Installed At",
                    value: app.installedAt.formatted(date: .abbreviated, time: .shortened)
                )
            }
            .background(cardBackground())
        }
    }
    
    private var pathsSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Container Directories",
                subtitle: "Resolved bundle and sandbox locations",
                icon: "folder"
            )
            
            VStack(alignment: .leading, spacing: 12) {
                pathItem(title: "App Bundle (.app)", path: app.appBundleURL?.path ?? app.bundleURL.path)
                Divider()
                pathItem(title: "Data Directory", path: app.dataURL.path)
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            
            Spacer(minLength: 12)
            
            Text(value)
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 17)
        .padding(.vertical, 13)
    }
    
    private func pathItem(title: String, path: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            
            Text(path)
                .font(.caption2.monospaced())
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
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
}
