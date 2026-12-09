//
// IPARepoSourceView.swift
// App
//
// AltStore/SideStore-compatible JSON IPA source subscription and app installer.
//

import SwiftUI
import Combine

// MARK: - Models

struct IPARepoSourceRecord: Identifiable, Codable, Equatable {
    let id: UUID
    let urlString: String
    var title: String
    var addedAt: Date
}

struct IPARepoSourceManifest: Decodable {
    let name: String?
    let apps: [IPARepoSourceApp]
}

struct IPARepoSourceApp: Identifiable, Decodable {
    let name: String
    let bundleIdentifier: String
    let version: String?
    let downloadURL: String
    
    var id: String {
        "\(bundleIdentifier)_\(version ?? "latest")_\(downloadURL)"
    }
}

// MARK: - Store

@MainActor
final class IPARepoSourceStore: ObservableObject {
    
    static let shared = IPARepoSourceStore()
    
    @Published private(set) var sources: [IPARepoSourceRecord] = []
    
    private let storageKey = "com.ruri.livecontainer.ipaRepoSources.v1"
    
    private init() {
        load()
    }
    
    func addSource(urlString: String, title: String? = nil) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !sources.contains(where: { $0.urlString.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
            return
        }
        
        let fallbackTitle = URL(string: trimmed)?.host ?? trimmed
        let record = IPARepoSourceRecord(
            id: UUID(),
            urlString: trimmed,
            title: (title?.isEmpty == false) ? title! : fallbackTitle,
            addedAt: Date()
        )
        sources.insert(record, at: 0)
        save()
    }
    
    func updateTitle(id: UUID, newTitle: String) {
        guard let idx = sources.firstIndex(where: { $0.id == id }),
              !newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        sources[idx].title = newTitle
        save()
    }
    
    func removeSource(_ source: IPARepoSourceRecord) {
        sources.removeAll { $0.id == source.id }
        save()
    }
    
    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([IPARepoSourceRecord].self, from: data) else {
            return
        }
        sources = decoded
    }
    
    private func save() {
        guard let data = try? JSONEncoder().encode(sources) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}

// MARK: - Repo Source Management View

struct IPARepoSourceView: View {
    
    @ObservedObject private var repoStore = IPARepoSourceStore.shared
    
    @State private var newRepoURL = ""
    @State private var errorMessage = ""
    @State private var showError = false
    
    private let accentColor = Color.accentColor
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                addSourceSection
                subscribedSourcesSection
            }
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 36)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("IPA Sources")
        .navigationBarTitleDisplayMode(.large)
        .tint(accentColor)
        .alert("Error", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
    }
    
    // MARK: - Add Source Card
    
    private var addSourceSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Add Source",
                subtitle: "Subscribe to an AltStore / SideStore JSON source",
                icon: "plus.circle"
            )
            
            VStack(alignment: .leading, spacing: 12) {
                TextField("https://example.com/apps.json", text: $newRepoURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        Color(uiColor: .systemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                
                Button {
                    subscribeSource()
                } label: {
                    Label("Add Source", systemImage: "globe.badge.chevron.backward")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(newRepoURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    // MARK: - Subscribed Sources List
    
    private var subscribedSourcesSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Subscribed Sources",
                subtitle: "\(repoStore.sources.count) sources saved",
                icon: "globe"
            )
            
            if repoStore.sources.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.system(size: 26))
                        .foregroundStyle(.secondary)
                    
                    Text("No Sources")
                        .font(.subheadline.weight(.semibold))
                    
                    Text("Add a JSON source URL above to browse and install apps.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .padding(.horizontal, 17)
                .background(cardBackground())
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(repoStore.sources.enumerated()), id: \.element.id) { index, source in
                        HStack(spacing: 12) {
                            NavigationLink {
                                IPARepoSourceAppsView(source: source)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "globe")
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(accentColor)
                                        .frame(width: 38, height: 38)
                                        .background(
                                            accentColor.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        )
                                    
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(source.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        
                                        Text(source.urlString)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    
                                    Spacer(minLength: 8)
                                    
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            
                            Button(role: .destructive) {
                                repoStore.removeSource(source)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.red)
                                    .frame(width: 32, height: 32)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 17)
                        .padding(.vertical, 13)
                        
                        if index < repoStore.sources.count - 1 {
                            Divider()
                                .padding(.leading, 67)
                        }
                    }
                }
                .background(cardBackground())
            }
        }
    }
    
    private func subscribeSource() {
        let trimmed = newRepoURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            errorMessage = "Please enter a valid HTTP or HTTPS source URL."
            showError = true
            return
        }
        
        repoStore.addSource(urlString: trimmed)
        newRepoURL = ""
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

// MARK: - Source Apps List & Install View

private struct IPARepoSourceAppsView: View {
    
    let source: IPARepoSourceRecord
    
    @State private var manifest: IPARepoSourceManifest?
    @State private var isLoading = false
    @State private var installingAppID: String?
    @State private var statusMessage: String?
    @State private var errorMessage = ""
    @State private var showError = false
    
    private let accentColor = Color.accentColor
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let statusMessage {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        
                        Text(statusMessage)
                            .font(.caption.weight(.medium))
                        
                        Spacer()
                    }
                    .padding(14)
                    .background(
                        Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                }
                
                if isLoading {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Loading apps...")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                } else {
                    let apps = manifest?.apps ?? []
                    if apps.isEmpty {
                        Text("No apps found in this source.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(apps.enumerated()), id: \.element.id) { index, item in
                                appRow(item)
                                
                                if index < apps.count - 1 {
                                    Divider()
                                        .padding(.leading, 66)
                                }
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color(uiColor: .secondarySystemGroupedBackground))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.055), lineWidth: 1)
                                }
                        )
                    }
                }
            }
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 36)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(manifest?.name ?? source.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await fetchManifest() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading || installingAppID != nil)
            }
        }
        .task {
            await fetchManifest()
        }
        .alert("Error", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
    }
    
    private func appRow(_ item: IPARepoSourceApp) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "app.badge")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: 40, height: 40)
                .background(
                    accentColor.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                
                Text(item.bundleIdentifier)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                
                if let version = item.version {
                    Text("Version \(version)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            
            Spacer(minLength: 8)
            
            if installingAppID == item.id {
                ProgressView()
                    .frame(width: 72)
            } else {
                Button("Install") {
                    Task { await installApp(item) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(installingAppID != nil)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }
    
    private func fetchManifest() async {
        guard let url = URL(string: source.urlString) else { return }
        isLoading = true
        defer { isLoading = false }
        
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let decoded = try JSONDecoder().decode(IPARepoSourceManifest.self, from: data)
            manifest = decoded
            if let name = decoded.name, !name.isEmpty {
                IPARepoSourceStore.shared.updateTitle(id: source.id, newTitle: name)
            }
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }
    
    private func installApp(_ item: IPARepoSourceApp) async {
        guard let downloadURL = URL(string: item.downloadURL) else {
            errorMessage = "Invalid IPA download URL."
            showError = true
            return
        }
        
        installingAppID = item.id
        statusMessage = nil
        defer { installingAppID = nil }
        
        do {
            let (tempURL, _) = try await URLSession.shared.download(from: downloadURL)
            let stagedIPAURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(UUID().uuidString)_\(item.bundleIdentifier).ipa")
            
            try? FileManager.default.removeItem(at: stagedIPAURL)
            try FileManager.default.moveItem(at: tempURL, to: stagedIPAURL)
            defer { try? FileManager.default.removeItem(at: stagedIPAURL) }
            
            _ = try await ContainerStore.shared.installIPA(from: stagedIPAURL)
            statusMessage = "Installed \(item.name)."
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }
}
