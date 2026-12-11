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

private enum InstalledAppSortOption: String, CaseIterable, Identifiable {
    case recent = "Recently Installed"
    case nameAscending = "Name (A–Z)"
    case bundleIDAscending = "Bundle ID"
    
    var id: String { rawValue }
}

struct ContentView: View {
    
    @ObservedObject private var store = ContainerStore.shared
    @ObservedObject private var launcher = AppLauncher.shared
    
    @State private var isImportingIPA = false
    @State private var isWorking = false
    
    @State private var isSelecting = false
    @State private var selectedAppIDs: Set<InstalledApp.ID> = []
    @State private var showBatchDeleteConfirmation = false
    
    @State private var showSearchAlert = false
    @State private var searchDraft = ""
    @State private var searchText = ""
    @State private var sortOption: InstalledAppSortOption = .recent
    
    @State private var errorMessage = ""
    @State private var showError = false
    
    @State private var selectedApp: InstalledApp?
    
    @State private var showDeleteConfirmation = false
    @State private var showResetConfirmation = false
    
    @State private var shareItem: IPAShareItem?
    
    var onSelectTab: ((ContainerRootTab) -> Void)? = nil
    
    private let accentColor = Color.accentColor
    
    private var displayedApps: [InstalledApp] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [InstalledApp] = query.isEmpty
        ? store.installedApps
        : store.installedApps.filter {
            $0.name.localizedCaseInsensitiveContains(query) ||
            $0.bundleIdentifier.localizedCaseInsensitiveContains(query)
        }
        
        switch sortOption {
        case .recent:
            return filtered.sorted { $0.installedAt > $1.installedAt }
        case .nameAscending:
            return filtered.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .bundleIDAscending:
            return filtered.sorted {
                $0.bundleIdentifier.localizedCaseInsensitiveCompare($1.bundleIdentifier) == .orderedAscending
            }
        }
    }
    
    var body: some View {
        NavigationStack {
            mainScrollView
                .background(Color(uiColor: .systemGroupedBackground))
                .navigationTitle("Container")
                .navigationBarTitleDisplayMode(.large)
                .toolbar { containerToolbarContent }
                .toolbarBackground(.visible, for: .navigationBar)
                .modifier(
                    ContainerPresentationModifier(
                        isImportingIPA: $isImportingIPA,
                        showDeleteConfirmation: $showDeleteConfirmation,
                        showBatchDeleteConfirmation: $showBatchDeleteConfirmation,
                        showResetConfirmation: $showResetConfirmation,
                        showSearchAlert: $showSearchAlert,
                        searchDraft: $searchDraft,
                        showError: $showError,
                        errorMessage: $errorMessage,
                        shareItem: $shareItem,
                        selectedCount: selectedAppIDs.count,
                        isWorking: isWorking,
                        accentColor: accentColor,
                        onIPAImport: handleIPAImport,
                        onDeleteConfirmed: deleteSelectedApp,
                        onBatchDeleteConfirmed: deleteBatchSelectedApps,
                        onResetConfirmed: resetSelectedAppData,
                        onSearchConfirmed: applySearchQuery
                    )
                )
        }
        .tint(accentColor)
    }
    
    // MARK: - Main Scroll View
    
    private var mainScrollView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                installedAppsSection
            }
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 36)
        }
    }
    
    // MARK: - Navigation Toolbar
    
    @ToolbarContentBuilder
    private var containerToolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarLeading) {
            multiSelectToolbarButton
            sortToolbarMenu
        }
        
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            searchToolbarButton
            if isSelecting {
                batchDeleteToolbarButton
            } else {
                importIPAToolbarButton
            }
        }
    }
    
    private var multiSelectToolbarButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                isSelecting.toggle()
                if !isSelecting {
                    selectedAppIDs.removeAll()
                }
            }
        } label: {
            Image(systemName: isSelecting ? "checkmark.circle" : "checklist")
                .foregroundStyle(isSelecting ? .green : .accentColor)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
        }
        .disabled(store.installedApps.isEmpty || isWorking)
        .accessibilityLabel(isSelecting ? "Done Selecting" : "Select Apps")
    }
    
    private var sortToolbarMenu: some View {
        Menu {
            Picker("Sort Apps", selection: $sortOption) {
                ForEach(InstalledAppSortOption.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
        }
        .accessibilityLabel("Sort Installed Apps")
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
        .accessibilityLabel("Search Installed Apps")
    }
    
    private var importIPAToolbarButton: some View {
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
    
    private var batchDeleteToolbarButton: some View {
        Button(role: .destructive) {
            showBatchDeleteConfirmation = true
        } label: {
            Image(systemName: "trash")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(selectedAppIDs.isEmpty ? Color.secondary : Color.red)
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
        }
        .disabled(selectedAppIDs.isEmpty || isWorking)
        .accessibilityLabel("Delete Selected Apps")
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
            
            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Clear Search") {
                    searchText = ""
                    searchDraft = ""
                }
                .font(.caption.weight(.semibold))
            }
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
    
    // MARK: - Installed Apps
    
    private var installedAppsSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Installed Apps",
                subtitle: installedAppsSubtitle,
                icon: "square.stack.3d.up.fill"
            )
            
            if store.installedApps.isEmpty {
                emptyInstalledAppsCard
            } else if displayedApps.isEmpty {
                noMatchingAppsCard
            } else {
                installedAppsListCard
            }
        }
    }
    
    private var installedAppsSubtitle: String {
        if isSelecting {
            return "\(selectedAppIDs.count) selected"
        }
        if displayedApps.count == store.installedApps.count {
            return "\(store.installedApps.count) apps in container"
        }
        return "Showing \(displayedApps.count) of \(store.installedApps.count) apps"
    }
    
    private var emptyInstalledAppsCard: some View {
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
    }
    
    private var noMatchingAppsCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
            
            Text("No Matching Apps")
                .font(.headline)
            
            Text("Try another app name or bundle identifier.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .background(cardBackground())
    }
    
    private var installedAppsListCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(displayedApps.enumerated()), id: \.element.id) { index, app in
                appRow(app)
                
                if index != displayedApps.count - 1 {
                    Divider()
                        .padding(.leading, isSelecting ? 104 : 70)
                }
            }
        }
        .background(cardBackground())
    }
    
    // MARK: - App Row
    
    private func appRow(_ app: InstalledApp) -> some View {
        appRowHeader(app)
            .padding(16)
            .contentShape(Rectangle())
            .onTapGesture {
                if isSelecting {
                    toggleAppSelection(app)
                }
            }
    }
    
    private func appRowHeader(_ app: InstalledApp) -> some View {
        HStack(alignment: .center, spacing: 13) {
            if isSelecting {
                Image(systemName: selectedAppIDs.contains(app.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(selectedAppIDs.contains(app.id) ? accentColor : .secondary)
            }
            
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
                    .foregroundStyle(.primary)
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
            
            if !isSelecting {
                VStack {
                    appRowMenu(app)
                    runAppButton(app)
                }
            }
        }
    }
    
    private func runAppButton(_ app: InstalledApp) -> some View {
        Button {
            requestGuestLoading(app)
        } label: {
            Image(systemName: "play")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .disabled(isWorking)
    }
    
    private func appRowMenu(_ app: InstalledApp) -> some View {
        Menu {
            NavigationLink {
                InstalledAppDetailView(app: app)
            } label: {
                Label(
                    "App Info",
                    systemImage: "info.circle"
                )
            }
            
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
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .disabled(isWorking)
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
    
    // MARK: - Selection & Search Helpers
    
    private func toggleAppSelection(_ app: InstalledApp) {
        if selectedAppIDs.contains(app.id) {
            selectedAppIDs.remove(app.id)
        } else {
            selectedAppIDs.insert(app.id)
        }
    }
    
    private func applySearchQuery() {
        searchText = searchDraft.trimmingCharacters(in: .whitespacesAndNewlines)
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
            selectedAppIDs.remove(app.id)
            selectedApp = nil
        } catch {
            presentError(error)
        }
    }
    
    func deleteBatchSelectedApps() {
        let targets = store.installedApps.filter { selectedAppIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        
        do {
            for app in targets {
                try store.deleteApp(app)
            }
            selectedAppIDs.removeAll()
            isSelecting = false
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

// MARK: - Presentation & Overlay Modifier

private struct ContainerPresentationModifier: ViewModifier {
    
    @Binding var isImportingIPA: Bool
    @Binding var showDeleteConfirmation: Bool
    @Binding var showBatchDeleteConfirmation: Bool
    @Binding var showResetConfirmation: Bool
    @Binding var showSearchAlert: Bool
    @Binding var searchDraft: String
    @Binding var showError: Bool
    @Binding var errorMessage: String
    @Binding var shareItem: IPAShareItem?
    
    let selectedCount: Int
    let isWorking: Bool
    let accentColor: Color
    let onIPAImport: (Result<[URL], Error>) -> Void
    let onDeleteConfirmed: () -> Void
    let onBatchDeleteConfirmed: () -> Void
    let onResetConfirmed: () -> Void
    let onSearchConfirmed: () -> Void
    
    func body(content: Content) -> some View {
        content
            .fileImporter(
                isPresented: $isImportingIPA,
                allowedContentTypes: [
                    UTType(filenameExtension: "ipa") ?? .data
                ],
                allowsMultipleSelection: false,
                onCompletion: onIPAImport
            )
            .confirmationDialog(
                "Delete App",
                isPresented: $showDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete App", role: .destructive) {
                    onDeleteConfirmed()
                }
                
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will remove the installed app from the container.")
            }
            .confirmationDialog(
                "Delete \(selectedCount) Apps",
                isPresented: $showBatchDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete Selected", role: .destructive) {
                    onBatchDeleteConfirmed()
                }
                
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will remove the selected apps from the container.")
            }
            .confirmationDialog(
                "Reset App Data",
                isPresented: $showResetConfirmation,
                titleVisibility: .visible
            ) {
                Button("Reset Data", role: .destructive) {
                    onResetConfirmed()
                }
                
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will erase the selected app's container data.")
            }
            .alert("Search Apps", isPresented: $showSearchAlert) {
                TextField("Name or bundle ID", text: $searchDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                
                Button("Search") {
                    onSearchConfirmed()
                }
                
                Button("Clear", role: .destructive) {
                    searchDraft = ""
                    onSearchConfirmed()
                }
                
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Enter an app name or bundle identifier to filter.")
            }
            .alert("Error", isPresented: $showError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
            .sheet(item: $shareItem) { item in
                exportSheetView(item: item)
            }
            .overlay {
                if isWorking {
                    workingOverlayView
                }
            }
    }
    
    private func exportSheetView(item: IPAShareItem) -> some View {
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
                    preview: SharePreview(item.url.lastPathComponent)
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
    
    private var workingOverlayView: some View {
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
