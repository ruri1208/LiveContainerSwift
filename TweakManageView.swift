
//
// TweakManagerView.swift
// App
//
// External dylib manager.
//

import SwiftUI
import UniformTypeIdentifiers
import Foundation
import Combine

// MARK: - Model

struct TweakRecord: Identifiable, Codable, Equatable {
    let id: UUID
    var fileName: String
    var name: String
    var version: String
    var author: String
    var description: String
    var isEnabled: Bool
    let importedAt: Date
    
    var fileSize: Int64 {
        let url = TweakStore.fileURL(for: self)
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }
    
    var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }
}

// MARK: - Store

@MainActor
final class TweakStore: ObservableObject {
    
    static let shared = TweakStore()
    
    @Published private(set) var tweaks: [TweakRecord] = []
    
    private let fileManager = FileManager.default
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    
    private init() {
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        
        try? createDirectories()
        load()
    }
    
    // MARK: - Paths
    
    nonisolated static var managerDirectory: URL {
        
        if let savedHostDir = UserDefaults.standard.string(
            forKey: "com.ruri.livecontainer.hostTweaksDir"
        ),
           !savedHostDir.isEmpty {
            
            return URL(
                fileURLWithPath: savedHostDir,
                isDirectory: true
            ).standardizedFileURL
        }
        
        return ContainerPaths.shared.tweaksURL
            .standardizedFileURL
    }
    
    nonisolated static var tweaksDirectory: URL {
        managerDirectory
    }
    
    nonisolated static var metadataURL: URL {
        ContainerPaths.shared.installedTweaksMetadataURL
    }
    
    nonisolated static func fileURL(for record: TweakRecord) -> URL {
        tweaksDirectory
            .appendingPathComponent(
                record.id.uuidString,
                isDirectory: true
            )
            .appendingPathComponent(record.fileName)
    }
    
    private func createDirectories() throws {
        try fileManager.createDirectory(
            at: Self.managerDirectory,
            withIntermediateDirectories: true
        )
        
        try fileManager.createDirectory(
            at: Self.metadataURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }
    // MARK: - Import
    
    @discardableResult
    
    func importDylib(from sourceURL: URL) throws -> TweakRecord {
        
        // MARK: Validate file
        
        guard sourceURL.pathExtension.lowercased() == "dylib" else {
            throw TweakStoreError.invalidFileType
        }
        
        let hasAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if hasAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }
        
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw TweakStoreError.fileNotFound
        }
        
        // MARK: Prepare destination
        // MARK: Prepare Destination
        
        try createDirectories()
        
        let id = UUID()
        let fileName = sourceURL.lastPathComponent
        
        let destinationDirectory = Self.tweaksDirectory
            .appendingPathComponent(
                id.uuidString,
                isDirectory: true
            )
        
        let stagingDirectory = Self.tweaksDirectory
            .appendingPathComponent(
                ".import_\(id.uuidString)",
                isDirectory: true
            )
        
        let stagedFileURL = stagingDirectory
            .appendingPathComponent(fileName)
        
        let destinationURL = destinationDirectory
            .appendingPathComponent(fileName)
        
        // MARK: Stage Import
        
        do {
            try fileManager.createDirectory(
                at: stagingDirectory,
                withIntermediateDirectories: true
            )
            
            try fileManager.copyItem(
                at: sourceURL,
                to: stagedFileURL
            )
            
            try fileManager.moveItem(
                at: stagingDirectory,
                to: destinationDirectory
            )
            
        } catch {
            try? fileManager.removeItem(at: stagingDirectory)
            try? fileManager.removeItem(at: destinationDirectory)
            throw error
        }
        
        // MARK: Create record
        
        let defaultName = sourceURL
            .deletingPathExtension()
            .lastPathComponent
        
        let record = TweakRecord(
            id: id,
            fileName: fileName,
            name: defaultName,
            version: "",
            author: "",
            description: "",
            isEnabled: false,
            importedAt: Date()
        )
        
        tweaks.insert(record, at: 0)
        
        // MARK: Save metadata
        
        do {
            try save()
        } catch {
            tweaks.removeAll { $0.id == id }
            
            // Remove only the newly imported Tweak directory.
            try? fileManager.removeItem(at: destinationDirectory)
            
            throw error
        }
        
        return record
    }
    
    
    // MARK: - Update
    
    func update(
        id: UUID,
        name: String,
        version: String,
        author: String,
        description: String
    ) throws {
        
        guard let index = tweaks.firstIndex(where: { $0.id == id }) else {
            throw TweakStoreError.tweakNotFound
        }
        
        tweaks[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        tweaks[index].version = version.trimmingCharacters(in: .whitespacesAndNewlines)
        tweaks[index].author = author.trimmingCharacters(in: .whitespacesAndNewlines)
        tweaks[index].description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        
        try save()
    }
    
    func setEnabled(_ enabled: Bool, for id: UUID) throws {
        guard let index = tweaks.firstIndex(where: { $0.id == id }) else {
            throw TweakStoreError.tweakNotFound
        }
        
        tweaks[index].isEnabled = enabled
        try save()
    }
    
    // MARK: - Delete
    
    func removeTweak(id: UUID) throws {
        guard let record = tweaks.first(where: { $0.id == id }) else {
            throw TweakStoreError.tweakNotFound
        }
        
        let directory = Self.tweaksDirectory
            .appendingPathComponent(
                record.id.uuidString,
                isDirectory: true
            )
        
        if fileManager.fileExists(atPath: directory.path) {
            try fileManager.removeItem(at: directory)
        }
        
        let previousTweaks = tweaks
        tweaks.removeAll { $0.id == id }
        
        do {
            try save()
        } catch {
            tweaks = previousTweaks
            throw error
        }
    }
    
    func removeTweaks(ids: Set<UUID>) throws {
        let records = tweaks.filter { ids.contains($0.id) }
        let previousTweaks = tweaks
        
        var removedDirectories: [(original: URL, backup: URL)] = []
        
        do {
            for record in records {
                let directory = Self.tweaksDirectory
                    .appendingPathComponent(
                        record.id.uuidString,
                        isDirectory: true
                    )
                
                guard fileManager.fileExists(atPath: directory.path) else {
                    continue
                }
                
                let backup = Self.tweaksDirectory
                    .appendingPathComponent(
                        ".delete_\(record.id.uuidString)",
                        isDirectory: true
                    )
                
                try fileManager.moveItem(
                    at: directory,
                    to: backup
                )
                
                removedDirectories.append((directory, backup))
            }
            
            tweaks.removeAll { ids.contains($0.id) }
            try save()
            
            for item in removedDirectories {
                try? fileManager.removeItem(at: item.backup)
            }
            
        } catch {
            tweaks = previousTweaks
            
            for item in removedDirectories.reversed() {
                if fileManager.fileExists(atPath: item.backup.path) {
                    try? fileManager.moveItem(
                        at: item.backup,
                        to: item.original
                    )
                }
            }
            
            throw error
        }
    }
    
    // MARK: - Persistence
    
    private func load() {
        guard let data = try? Data(contentsOf: Self.metadataURL),
              let decoded = try? decoder.decode([TweakRecord].self, from: data) else {
            tweaks = []
            return
        }
        
        // Ignore records whose binary file no longer exists.
        tweaks = decoded.filter {
            fileManager.fileExists(atPath: Self.fileURL(for: $0).path)
        }
    }
    
    private func save() throws {
        try createDirectories()
        
        let data = try encoder.encode(tweaks)
        try data.write(to: Self.metadataURL, options: .atomic)
    }
}

// MARK: - Errors

enum TweakStoreError: LocalizedError {
    case invalidFileType
    case fileNotFound
    case tweakNotFound
    
    var errorDescription: String? {
        switch self {
        case .invalidFileType:
            return "Only .dylib files can be imported."
        case .fileNotFound:
            return "The selected file could not be found."
        case .tweakNotFound:
            return "The selected Tweak no longer exists."
        }
    }
}

private enum TweakSortOption: String, CaseIterable, Identifiable {
    case recent = "Recently Added"
    case nameAscending = "Name (A–Z)"
    case nameDescending = "Name (Z–A)"
    
    var id: String { rawValue }
}

struct TweakManagerView: View {
    
    @StateObject private var store = TweakStore.shared
    @State private var workingMessage: String?
    @State private var isSelecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var showDeleteConfirmation = false
    
    @State private var showImporter = false
    @State private var showSearchAlert = false
    @State private var searchDraft = ""
    @State private var searchText = ""
    @State private var sortOption: TweakSortOption = .recent
    
    @State private var errorMessage = ""
    @State private var showError = false
    
    private let accentColor = Color.accentColor
    
    private var displayedTweaks: [TweakRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        
        let filtered = query.isEmpty
        ? store.tweaks
        : store.tweaks.filter {
            $0.name.localizedCaseInsensitiveContains(query) ||
            $0.fileName.localizedCaseInsensitiveContains(query) ||
            $0.author.localizedCaseInsensitiveContains(query)
        }
        
        switch sortOption {
        case .recent:
            return filtered.sorted { $0.importedAt > $1.importedAt }
            
        case .nameAscending:
            return filtered.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            
        case .nameDescending:
            return filtered.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedDescending
            }
        }
    }
    
    var body: some View {
        mainContent
            .overlay {
                workingOverlay
            }
            .navigationTitle("Tweaks")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                toolbarContent
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .tint(accentColor)
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [
                    UTType(filenameExtension: "dylib") ?? .data
                ],
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    importFiles(urls)
                    
                case .failure(let error):
                    presentError(error)
                }
            }
            .confirmationDialog(
                "Delete \(selectedIDs.count) Tweaks",
                isPresented: $showDeleteConfirmation,
                titleVisibility: .visible
            ) {
                deleteConfirmationActions
            } message: {
                Text("The selected Tweak files and their metadata will be deleted.")
            }
            .alert("Search Tweaks", isPresented: $showSearchAlert) {
                searchAlertActions
            } message: {
                Text("Enter a keyword to filter your Tweaks.")
            }
            .alert("Error", isPresented: $showError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
    }
    private var mainContent: some View {
        ScrollView {
            mainContentStack
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }
    
    private var mainContentStack: some View {
        VStack(alignment: .leading, spacing: 26) {
            tweakSection
        }
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 36)
    }
    @ViewBuilder
    private var deleteConfirmationActions: some View {
        Button("Delete Selected", role: .destructive) {
            deleteSelected()
        }
        
        Button("Cancel", role: .cancel) {}
    }
    
    @ViewBuilder
    private var searchAlertActions: some View {
        TextField("Name, file name or author", text: $searchDraft)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        
        Button("Search") {
            searchText = searchDraft.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
        }
        
        Button("Clear", role: .destructive) {
            searchDraft = ""
            searchText = ""
        }
        
        Button("Cancel", role: .cancel) {}
    }
    @ViewBuilder
    private var workingOverlay: some View {
        if let message = workingMessage {
            ZStack {
                Color.black.opacity(0.25)
                    .ignoresSafeArea()
                
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.large)
                    
                    Text(message)
                        .font(.headline)
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .background(.regularMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .ignoresSafeArea()
            .zIndex(100)
        }
    }
    // MARK: - Toolbar
    
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarLeading) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isSelecting.toggle()
                    if !isSelecting {
                        selectedIDs.removeAll()
                    }
                }
            } label: {
                Image(systemName: isSelecting ? "checkmark.circle" : "checklist")
                    .foregroundStyle(isSelecting ? .green : accentColor)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(.thinMaterial, in: Circle())
            }
            .disabled(store.tweaks.isEmpty)
            .accessibilityLabel(isSelecting ? "Done Selecting" : "Select Tweaks")
            
            Menu {
                Picker("Sort Tweaks", selection: $sortOption) {
                    ForEach(TweakSortOption.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(.thinMaterial, in: Circle())
            }
            .accessibilityLabel("Sort Tweaks")
        }
        
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            Button {
                searchDraft = searchText
                showSearchAlert = true
            } label: {
                Image(systemName: searchText.isEmpty
                      ? "magnifyingglass"
                      : "line.3.horizontal.decrease.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
            }
            .accessibilityLabel("Search Tweaks")
            
            if isSelecting {
                Button(role: .destructive) {
                    showDeleteConfirmation = true
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(selectedIDs.isEmpty ? Color.secondary : .red)
                        .frame(width: 36, height: 36)
                        .background(.thinMaterial, in: Circle())
                }
                .disabled(selectedIDs.isEmpty)
                .accessibilityLabel("Delete Selected Tweaks")
            } else {
                Button {
                    showImporter = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .background(.thinMaterial, in: Circle())
                }
                .accessibilityLabel("Import Tweak")
            }
        }
    }
    
    // MARK: - List
    
    private var tweakSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(accentColor)
                
                VStack(alignment: .leading, spacing: 3) {
                    Text("Imported Tweaks")
                        .font(.headline)
                    
                    Text(sectionSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                Spacer()
                
                if !searchText.isEmpty {
                    Button("Clear Search") {
                        searchText = ""
                        searchDraft = ""
                    }
                    .font(.caption.weight(.semibold))
                }
            }
            
            if store.tweaks.isEmpty {
                emptyCard(
                    icon: "puzzlepiece.extension",
                    title: "No Tweaks",
                    message: "Tap + to import a .dylib file."
                )
            } else if displayedTweaks.isEmpty {
                emptyCard(
                    icon: "magnifyingglass",
                    title: "No Matching Tweaks",
                    message: "Try another search keyword."
                )
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(displayedTweaks.enumerated()), id: \.element.id) { index, tweak in
                        tweakRow(tweak)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 13)
                        
                        if index < displayedTweaks.count - 1 {
                            Divider()
                                .padding(.leading, isSelecting ? 102 : 66)
                        }
                    }
                }
                .background(cardBackground())
            }
        }
    }
    
    private var sectionSubtitle: String {
        if isSelecting {
            return "\(selectedIDs.count) selected"
        }
        
        if displayedTweaks.count == store.tweaks.count {
            return "\(store.tweaks.count) Tweaks saved"
        }
        
        return "Showing \(displayedTweaks.count) of \(store.tweaks.count) Tweaks"
    }
    
    @ViewBuilder
    private func tweakRow(_ tweak: TweakRecord) -> some View {
        if isSelecting {
            Button {
                toggleSelection(tweak)
            } label: {
                rowContent(tweak)
            }
            .buttonStyle(.plain)
        } else {
            rowContent(tweak)
        }
    }
    
    private func rowContent(_ tweak: TweakRecord) -> some View {
        HStack(spacing: 12) {
            if isSelecting {
                Image(systemName: selectedIDs.contains(tweak.id)
                      ? "checkmark.circle.fill"
                      : "circle")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(
                    selectedIDs.contains(tweak.id) ? accentColor : .secondary
                )
            }
            
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: 40, height: 40)
                .background(
                    accentColor.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
            
            VStack(alignment: .leading, spacing: 3) {
                Text(tweak.name.isEmpty ? tweak.fileName : tweak.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                
                Text(tweak.fileName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                
                HStack(spacing: 6) {
                    Text(tweak.formattedFileSize)
                    
                    if !tweak.version.isEmpty {
                        Text("·")
                        Text("v\(tweak.version)")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
            
            Spacer(minLength: 6)
            
            
            VStack(alignment: .trailing, spacing: 5) {
                if !isSelecting {
                    Menu {
                        NavigationLink(destination: TweakSettingsView(tweakID: tweak.id)) {
                            Label("Tweak Settings", systemImage: "gear")
                        }
                        
                        Button(role: .destructive) {
                            deleteTweak(tweak)
                        } label: {
                            Label("Delete Tweak", systemImage: "trash")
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
                
                
                Text(tweak.isEnabled ? "Enabled" : "Disabled")
                    .font(.caption2)
                    .foregroundStyle(tweak.isEnabled ? .green : .secondary)
            }
            
        }
        .contentShape(Rectangle())
    }
    
    private func emptyCard(
        icon: String,
        title: String,
        message: String
    ) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 26))
                .foregroundStyle(.secondary)
            
            Text(title)
                .font(.subheadline.weight(.semibold))
            
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 16)
        .background(cardBackground())
    }
    
    // MARK: - Working Overlay
    @MainActor
    private func performWorkingOperation(
        message: String,
        operation: () throws -> Void
    ) async {
        guard workingMessage == nil else { return }
        
        workingMessage = message
        
        await Task.yield()
        
        let startTime = Date()
        
        do {
            try operation()
        } catch {
            presentError(error)
        }
        
        let elapsed = Date().timeIntervalSince(startTime)
        let remaining = max(0, 0.2 - elapsed)
        
        if remaining > 0 {
            try? await Task.sleep(
                nanoseconds: UInt64(remaining * 1_000_000_000)
            )
        }
        
        workingMessage = nil
    }
    // MARK: - Actions
    
    private func toggleSelection(_ tweak: TweakRecord) {
        if selectedIDs.contains(tweak.id) {
            selectedIDs.remove(tweak.id)
        } else {
            selectedIDs.insert(tweak.id)
        }
    }
    private func deleteTweak(_ tweak: TweakRecord) {
        Task { @MainActor in
            await performWorkingOperation(
                message: "Deleting Tweak..."
            ) {
                try store.removeTweak(id: tweak.id)
            }
        }
    }
    private func deleteSelected() {
        let ids = selectedIDs
        
        guard !ids.isEmpty else { return }
        
        Task {
            await performWorkingOperation(message: "Deleting Tweaks...") {
                try store.removeTweaks(ids: ids)
                
                selectedIDs.removeAll()
                isSelecting = false
            }
        }
    }
    
    private func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else {
            return
        }
        
        Task { @MainActor in
            await performWorkingOperation(
                message: "Importing Tweak..."
            ) {
                var failures: [String] = []
                
                for url in urls {
                    do {
                        try store.importDylib(from: url)
                    } catch {
                        failures.append(
                            "\(url.lastPathComponent): \(error.localizedDescription)"
                        )
                    }
                }
                
                if !failures.isEmpty {
                    presentError(
                        NSError(
                            domain: "TweakImport",
                            code: 1,
                            userInfo: [
                                NSLocalizedDescriptionKey:
                                    failures.joined(separator: "\n")
                            ]
                        )
                    )
                }
            }
        }
    }
    
    private func presentError(_ error: Error) {
        errorMessage = error.localizedDescription
        showError = true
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
struct TweakSettingsView: View {
    
    @ObservedObject private var store = TweakStore.shared
    
    let tweakID: UUID
    
    @State private var name = ""
    @State private var version = ""
    @State private var author = ""
    @State private var description = ""
    @State private var isEnabled = false
    
    @State private var hasLoaded = false
    @State private var errorMessage = ""
    @State private var showError = false
    @State private var showSaved = false
    
    private let accentColor = Color.accentColor
    
    private var tweak: TweakRecord? {
        store.tweaks.first { $0.id == tweakID }
    }
    
    var body: some View {
        Group {
            if tweak != nil {
                settingsContent
            } else {
                ContentUnavailableView(
                    "Tweak Not Found",
                    systemImage: "puzzlepiece.extension",
                    description: Text("This Tweak may have been deleted.")
                )
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Tweak Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Save") {
                    saveMetadata()
                }
                .fontWeight(.semibold)
                .disabled(!hasLoaded)
            }
        }
        .onAppear {
            loadMetadata()
        }
        .alert("Error", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
        .alert("Saved", isPresented: $showSaved) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Tweak settings have been saved.")
        }
    }
    
    private var settingsContent: some View {
        Form {
            Section {
                Toggle("Inject Tweak", isOn: $isEnabled)
                    .tint(accentColor)
                    .onChange(of: isEnabled) { _, newValue in
                        updateEnabledState(newValue)
                    }
                
                Text("Changes take effect the next time a Guest app is launched.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Injection")
            }
            
            Section {
                metadataField("Name", text: $name)
                metadataField("Version", text: $version)
                metadataField("Author", text: $author)
                
                VStack(alignment: .leading, spacing: 8) {
                    Text("Description")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    
                    TextEditor(text: $description)
                        .frame(minHeight: 110)
                }
            } header: {
                Text("Metadata")
            }
            
            if let tweak {
                Section {
                    infoRow("File", value: tweak.fileName)
                    infoRow("File Size", value: tweak.formattedFileSize)
                    infoRow("Imported", value: tweak.importedAt.formatted(date: .abbreviated, time: .shortened))
                    infoRow("Identifier", value: tweak.id.uuidString)
                } header: {
                    Text("File Information")
                }
            }
        }
        .scrollContentBackground(.hidden)
    }
    
    private func metadataField(
        _ title: String,
        text: Binding<String>
    ) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            
            TextField(title, text: text)
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
        }
    }
    
    private func infoRow(_ title: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .foregroundStyle(.secondary)
            
            Spacer(minLength: 12)
            
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .font(.subheadline)
    }
    
    private func loadMetadata() {
        guard let tweak else { return }
        
        name = tweak.name
        version = tweak.version
        author = tweak.author
        description = tweak.description
        isEnabled = tweak.isEnabled
        hasLoaded = true
    }
    
    private func saveMetadata() {
        do {
            try store.update(
                id: tweakID,
                name: name,
                version: version,
                author: author,
                description: description
            )
            showSaved = true
        } catch {
            presentError(error)
        }
    }
    
    private func updateEnabledState(_ enabled: Bool) {
        guard hasLoaded else { return }
        
        do {
            try store.setEnabled(enabled, for: tweakID)
        } catch {
            isEnabled = !enabled
            presentError(error)
        }
    }
    
    private func presentError(_ error: Error) {
        errorMessage = error.localizedDescription
        showError = true
    }
}
