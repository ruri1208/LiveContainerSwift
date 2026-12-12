
//
// StorageBrowserView.swift
// App
//
// Read-only application sandbox browser.
//

import SwiftUI

struct StorageBrowserView: View {
    
    @Environment(\.dismiss) private var dismiss
    
    private let manager = StorageBrowserManager.shared
    
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(manager.rootLocations) { location in
                        NavigationLink {
                            StorageDirectoryView(
                                directoryURL: location.url,
                                manager: manager,
                                onDone: {
                                    dismiss()
                                }
                            )
                        } label: {
                            StorageRootRow(location: location)
                        }
                    }
                } header: {
                    Text("Sandbox")
                } footer: {
                    Text("Browse the contents of this application's sandbox. Files are read-only.")
                }
            }
            .navigationTitle("Storage Browser")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

// MARK: - Root Row

private struct StorageRootRow: View {
    
    let location: StorageLocation
    
    var body: some View {
        HStack(spacing: 14) {
            
            Image(systemName: location.icon)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 30)
            
            VStack(alignment: .leading, spacing: 3) {
                Text(location.name)
                    .font(.body.weight(.medium))
                
                Text(location.url.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Directory View

private struct StorageDirectoryView: View {
    @Environment(\.dismiss) private var dismiss
    let directoryURL: URL
    let manager: StorageBrowserManager
    let onDone: () -> Void
    @State private var items: [StorageItem] = []
    @State private var loadError: String?
    @State private var isLoading = true
    
    private var displayPath: String {
        manager.relativePath(for: directoryURL)
    }
    
    var body: some View {
        List {
            
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                    
                    Text(displayPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            
            Section {
                if isLoading {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                } else if let loadError {
                    ContentUnavailableView(
                        "Unable to Access Folder",
                        systemImage: "folder.badge.questionmark",
                        description: Text(loadError)
                    )
                } else if items.isEmpty {
                    ContentUnavailableView(
                        "Empty Folder",
                        systemImage: "folder",
                        description: Text("This folder contains no items.")
                    )
                } else {
                    ForEach(items) { item in
                        StorageItemRow(
                            item: item,
                            onDone: onDone
                        )
                    }
                }
            } header: {
                HStack {
                    Text("Contents")
                    Spacer()
                    if !isLoading && loadError == nil {
                        Text("\(items.count) items")
                            .foregroundStyle(.secondary)
                            .textCase(nil)
                    }
                }
            }
        }
        .navigationTitle(directoryURL.lastPathComponent.isEmpty
                         ? "Sandbox"
                         : directoryURL.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") {
                    onDone()
                }
                .fontWeight(.semibold)
            }
        }
        .task {
            loadContents()
        }
    }
    
    private func loadContents() {
        
        guard manager.isInsideSandbox(directoryURL) else {
            loadError = "This location is outside the application sandbox."
            isLoading = false
            return
        }
        
        do {
            items = try manager.contents(of: directoryURL)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
        
        isLoading = false
    }
}

// MARK: - Item Row

private struct StorageItemRow: View {
    
    let item: StorageItem
    let onDone: () -> Void
    var body: some View {
        
        Group {
            if item.isDirectory && !item.isSymbolicLink {
                NavigationLink {
                    StorageDirectoryView(
                        directoryURL: item.url,
                        manager: StorageBrowserManager.shared,
                        onDone: onDone
                    )
                } label: {
                    rowContent
                }
            } else {
                rowContent
            }
        }
    }
    
    private var rowContent: some View {
        HStack(spacing: 12) {
            
            Image(systemName: item.icon)
                .font(.body)
                .foregroundStyle(
                    item.isDirectory ? Color.accentColor : Color.secondary
                )
                .frame(width: 26)
            
            VStack(alignment: .leading, spacing: 3) {
                
                Text(item.name)
                    .font(.body)
                    .lineLimit(2)
                    .textSelection(.enabled)
                
                Text(item.fileType)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Spacer(minLength: 8)
            
            if !item.isDirectory && !item.isSymbolicLink {
                Text(item.formattedSize)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            
            if item.isSymbolicLink {
                Image(systemName: "link")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}


