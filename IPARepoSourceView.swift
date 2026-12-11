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

private enum IPARepoSourceSortOption: String, CaseIterable, Identifiable {
    case recent = "Recently Added"
    case nameAscending = "Name (A–Z)"
    case urlAscending = "URL (A–Z)"
    
    var id: String { rawValue }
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
    
    func removeSources(ids: Set<UUID>) {
        sources.removeAll { ids.contains($0.id) }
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
    
    @State private var isSelecting = false
    @State private var selectedSourceIDs: Set<UUID> = []
    @State private var showBatchDeleteConfirmation = false
    
    @State private var showSearchAlert = false
    @State private var searchDraft = ""
    @State private var searchText = ""
    @State private var sortOption: IPARepoSourceSortOption = .recent
    
    @State private var showAddSourceAlert = false
    @State private var newRepoURL = ""
    
    @State private var errorMessage = ""
    @State private var showError = false
    
    private let accentColor = Color.accentColor
    
    private var displayedSources: [IPARepoSourceRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [IPARepoSourceRecord] = query.isEmpty
        ? repoStore.sources
        : repoStore.sources.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.urlString.localizedCaseInsensitiveContains(query)
        }
        
        switch sortOption {
        case .recent:
            return filtered.sorted { $0.addedAt > $1.addedAt }
        case .nameAscending:
            return filtered.sorted {
                $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .urlAscending:
            return filtered.sorted {
                $0.urlString.localizedCaseInsensitiveCompare($1.urlString) == .orderedAscending
            }
        }
    }
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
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
        .toolbar { sourceToolbarContent }
        .toolbarBackground(.visible, for: .navigationBar)
        .tint(accentColor)
        .confirmationDialog(
            "Delete \(selectedSourceIDs.count) Sources",
            isPresented: $showBatchDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete Selected", role: .destructive) {
                deleteSelectedSources()
            }
            
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will remove the selected sources from your list.")
        }
        .alert("Search Sources", isPresented: $showSearchAlert) {
            TextField("Source name or URL", text: $searchDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            
            Button("Search") {
                searchText = searchDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            
            Button("Clear", role: .destructive) {
                searchDraft = ""
                searchText = ""
            }
            
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter a source name or URL to filter.")
        }
        .alert("Add Source", isPresented: $showAddSourceAlert) {
            TextField("https://example.com/apps.json", text: $newRepoURL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            
            Button("Add") {
                subscribeSource()
            }
            
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Subscribe to an AltStore / SideStore JSON source.")
        }
        .alert("Error", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
    }
    
    // MARK: - Navigation Toolbar
    
    @ToolbarContentBuilder
    private var sourceToolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarLeading) {
            multiSelectToolbarButton
            sortToolbarMenu
        }
        
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            searchToolbarButton
            if isSelecting {
                batchDeleteToolbarButton
            } else {
                addSourceToolbarButton
            }
        }
    }
    
    private var multiSelectToolbarButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                isSelecting.toggle()
                if !isSelecting {
                    selectedSourceIDs.removeAll()
                }
            }
        } label: {
            Image(systemName: isSelecting ? "checkmark.circle" : "checklist")
                .foregroundStyle(isSelecting ? .green : .accentColor)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
        }
        .disabled(repoStore.sources.isEmpty)
        .accessibilityLabel(isSelecting ? "Done Selecting" : "Select Sources")
    }
    
    private var sortToolbarMenu: some View {
        Menu {
            Picker("Sort Sources", selection: $sortOption) {
                ForEach(IPARepoSourceSortOption.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
        }
        .accessibilityLabel("Sort Sources")
    }
    
    private var searchToolbarButton: some View {
        Button {
            searchDraft = searchText
            showSearchAlert = true
        } label: {
            Image(systemName: searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "magnifyingglass" : "line.3.horizontal.decrease.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
        }
        .accessibilityLabel("Search Sources")
    }
    
    private var addSourceToolbarButton: some View {
        Button {
            newRepoURL = ""
            showAddSourceAlert = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
        }
        .accessibilityLabel("Add Source")
    }
    
    private var batchDeleteToolbarButton: some View {
        Button(role: .destructive) {
            showBatchDeleteConfirmation = true
        } label: {
            Image(systemName: "trash")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(selectedSourceIDs.isEmpty ? Color.secondary : Color.red)
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
        }
        .disabled(selectedSourceIDs.isEmpty)
        .accessibilityLabel("Delete Selected Sources")
    }
    
    // MARK: - Subscribed Sources List
    
    private var subscribedSourcesSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Subscribed Sources",
                subtitle: subscribedSourcesSubtitle,
                icon: "globe"
            )
            
            if repoStore.sources.isEmpty {
                emptySourcesCard
            } else if displayedSources.isEmpty {
                noMatchingSourcesCard
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(displayedSources.enumerated()), id: \.element.id) { index, source in
                        subscribedSourceRow(source)
                            .padding(.leading, 17)
                            .padding(.trailing, 17)
                            .padding(.top, 13)
                            .padding(.bottom, 13)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if isSelecting {
                                    toggleSourceSelection(source)
                                }
                            }
                        
                        if index < displayedSources.count - 1 {
                            Divider()
                                .padding(.leading, isSelecting ? 101 : 67)
                        }
                    }
                }
                .background(cardBackground())
            }
        }
    }
    
    private var subscribedSourcesSubtitle: String {
        if isSelecting {
            return "\(selectedSourceIDs.count) selected"
        }
        if displayedSources.count == repoStore.sources.count {
            return "\(repoStore.sources.count) sources saved"
        }
        return "Showing \(displayedSources.count) of \(repoStore.sources.count) sources"
    }
    
    private var emptySourcesCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray")
                .font(.system(size: 26))
                .foregroundStyle(.secondary)
            
            Text("No Sources")
                .font(.subheadline.weight(.semibold))
            
            Text("Tap + in the top right to subscribe to a JSON source URL.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 28)
        .padding(.bottom, 28)
        .padding(.leading, 17)
        .padding(.trailing, 17)
        .background(cardBackground())
    }
    
    private var noMatchingSourcesCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 26))
                .foregroundStyle(.secondary)
            
            Text("No Matching Sources")
                .font(.subheadline.weight(.semibold))
            
            Text("Try another source name or URL.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 28)
        .padding(.bottom, 28)
        .padding(.leading, 17)
        .padding(.trailing, 17)
        .background(cardBackground())
    }
    
    private func subscribedSourceRow(_ source: IPARepoSourceRecord) -> some View {
        HStack(spacing: 12) {
            if isSelecting {
                Image(systemName: selectedSourceIDs.contains(source.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(selectedSourceIDs.contains(source.id) ? accentColor : .secondary)
            }
            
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
            
            if !isSelecting {
                Menu {
                    NavigationLink(destination: IPARepoSourceAppsView(source: source)) {
                        Label("View Source", systemImage: "arrow.up.right.square")
                    }
                    
                    Button(role: .destructive) {
                        repoStore.removeSource(source)
                    } label: {
                        Label("Delete Source", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
    
    // MARK: - Actions & Helpers
    
    private func toggleSourceSelection(_ source: IPARepoSourceRecord) {
        if selectedSourceIDs.contains(source.id) {
            selectedSourceIDs.remove(source.id)
        } else {
            selectedSourceIDs.insert(source.id)
        }
    }
    
    private func deleteSelectedSources() {
        repoStore.removeSources(ids: selectedSourceIDs)
        selectedSourceIDs.removeAll()
        isSelecting = false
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
            
            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Clear Search") {
                    searchText = ""
                    searchDraft = ""
                }
                .font(.caption.weight(.semibold))
            }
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
