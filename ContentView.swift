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
    
    @State private var isSearching = false
    @State private var searchText = ""
    @State private var sortOption: InstalledAppSortOption = .recent
    
    @State private var errorMessage = ""
    @State private var showError = false
    
    @State private var selectedApp: InstalledApp?
    
    @State private var showDeleteConfirmation = false
    @State private var showResetConfirmation = false
    
    @State private var shareItem: IPAShareItem?
    @State private var fullScreenGuestApp: InstalledApp?
    
    var onSelectTab: ((ContainerRootTab) -> Void)? = nil
    @State private var showImportSourceAlert = false
    @State private var quickSourceURL = ""
    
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
                        showResetConfirmation: $showResetConfirmation,
                        showImportSourceAlert: $showImportSourceAlert,
                        quickSourceURL: $quickSourceURL,
                        showError: $showError,
                        errorMessage: $errorMessage,
                        shareItem: $shareItem,
                        fullScreenGuestApp: $fullScreenGuestApp,
                        isWorking: isWorking,
                        accentColor: accentColor,
                        onSelectTab: onSelectTab,
                        onIPAImport: handleIPAImport,
                        onDeleteConfirmed: deleteSelectedApp,
                        onResetConfirmed: resetSelectedAppData
                    )
                )
        }
        .tint(accentColor)
    }
    
    // MARK: - Main Scroll View
    
    private var mainScrollView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if isSearching {
                    searchBarCard
                }
                
                activeSessionSection
                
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
            importSourceToolbarButton
            sortToolbarMenu
        }
        
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            searchToolbarButton
            importIPAToolbarButton
        }
    }
    
    private var importSourceToolbarButton: some View {
        Button {
            quickSourceURL = ""
            showImportSourceAlert = true
        } label: {
            Image(systemName: "link")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
        }
        .accessibilityLabel("Import Source")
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
            withAnimation(.easeInOut(duration: 0.2)) {
                isSearching.toggle()
                if !isSearching {
                    searchText = ""
                }
            }
        } label: {
            Image(systemName: isSearching ? "xmark" : "magnifyingglass")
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
    
    // MARK: - Search Bar Card
    
    private var searchBarCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.secondary)
            
            TextField("Search by name or bundle ID...", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(cardBackground())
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
    
    // MARK: - Active Session
    
    private var activeSessionSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionHeader(
                "Guest Runtime",
                subtitle: "Runtime environment",
                icon: "cpu"
            )
            
            VStack(alignment: .leading, spacing: 16) {
                if let session = launcher.currentSession {
                    activeSessionContent(app:session.app)
                } else {
                    idleSessionContent
                }
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    

    @ViewBuilder
    private func activeSessionContent(app: InstalledApp) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: "app.fill")
                .font(.system(size: 25))
                .foregroundStyle(accentColor)
                .frame(width: 50, height: 50)
                .background(
                    accentColor.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 13)
                )
            
            VStack(alignment: .leading, spacing: 5) {
                Text(app.name)
                    .font(.headline)
                
                Text(app.bundleIdentifier)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            
            Spacer(minLength: 0)
            
            statusBadge(
                launcherStatus,
                color: sessionStatusColor
            )
        }
        
        Divider()
        
        if case .imageLoadedAwaitingEntryPoint = launcher.state {
            Button {
                do {
                    try launcher.executeLoadedGuestEntryPoint()
                } catch {
                    presentError(error)
                }
            } label: {
                Label(
                    "Execute Entry Point",
                    systemImage: "play.circle.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(isWorking)
        }
        
        Button(role: .destructive) {
            do {
                try launcher.unloadCurrentImage()
            } catch {
                presentError(error)
            }
        } label: {
            Label(
                "Unload Guest Image",
                systemImage: "stop.circle"
            )
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(isWorking)
    }
    
    private var idleSessionContent: some View {
        HStack(spacing: 14) {
            Image(systemName: "cpu")
                .font(.system(size: 25))
                .foregroundStyle(.secondary)
                .frame(width: 50, height: 50)
                .background(
                    Color.primary.opacity(0.055),
                    in: RoundedRectangle(cornerRadius: 13)
                )
            
            VStack(alignment: .leading, spacing: 5) {
                Text("No Guest Loaded")
                    .font(.headline)
                
                Text("The runtime is currently idle.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Spacer()
            
            statusBadge(
                launcherStatus,
                color: .secondary
            )
        }
    }
    
    // MARK: - Status Badge
    
    private func statusBadge(
        _ title: String,
        color: Color
    ) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(color)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            color.opacity(0.11),
            in: Capsule()
        )
    }
    
    // MARK: - Installed Apps
    
    private var installedAppsSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                sectionHeader(
                    "Installed Apps",
                    subtitle: displayedApps.count == store.installedApps.count
                    ? "\(store.installedApps.count) apps in container"
                    : "Showing \(displayedApps.count) of \(store.installedApps.count) apps",
                    icon: "square.stack.3d.up.fill"
                )
            }
            
            if store.installedApps.isEmpty {
                emptyInstalledAppsCard
            } else if displayedApps.isEmpty {
                noMatchingAppsCard
            } else {
                installedAppsListCard
            }
        }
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
                        .padding(.leading, 70)
                }
            }
        }
        .background(cardBackground())
    }
    
    // MARK: - App Row
    
    private func appRow(
        _ app: InstalledApp
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            appRowHeader(app)
            appRowActions(app)
        }
        .padding(16)
    }
    
    private func appRowHeader(_ app: InstalledApp) -> some View {
        HStack(alignment: .center, spacing: 13) {
            NavigationLink {
                InstalledAppDetailView(app: app)
            } label: {
                HStack(alignment: .center, spacing: 13) {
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
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            
            appRowMenu(app)
        }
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
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .disabled(isWorking)
    }
    
    private func appRowActions(_ app: InstalledApp) -> some View {
        HStack(spacing: 10) {
            Button {
                requestGuestLoading(app)
            } label: {
                Label(
                    "Launch Guest",
                    systemImage: "play.fill"
                )
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 40)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isWorking || launcherIsBusy)
            
            Button {
                fullScreenGuestApp = app
            } label: {
                Label(
                    "Direct dlopen",
                    systemImage: "arrow.up.forward.app"
                )
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity)
                .frame(height: 40)
            }
            .buttonStyle(.bordered)
            .disabled(isWorking || launcherIsBusy)
        }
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
    
    private var sessionStatusColor: Color {
        switch launcher.state {
        case .running:
            return .green
        case .imageLoadedAwaitingEntryPoint:
            return .orange
        case .failed:
            return .red
        default:
            return .secondary
        }
    }
    
    private var launcherStatus: String {
        switch launcher.state {
        case .idle:
            return "Ready"
        case .preparing:
            return "Preparing Guest..."
        case .loadingDependencies:
            return "Loading Dependencies..."
        case .loadingExecutable:
            return "Loading Executable..."
        case .imageLoadedAwaitingEntryPoint:
            return "Image loaded; entry point not executed."
        case .failed(let message):
            return message
        case .running:
            return "Guest entry point executed."
        }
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
            selectedApp = nil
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
    @Binding var showResetConfirmation: Bool
    @Binding var showImportSourceAlert: Bool
    @Binding var quickSourceURL: String
    @Binding var showError: Bool
    @Binding var errorMessage: String
    @Binding var shareItem: IPAShareItem?
    @Binding var fullScreenGuestApp: InstalledApp?
    
    let isWorking: Bool
    let accentColor: Color
    let onSelectTab: ((ContainerRootTab) -> Void)?
    let onIPAImport: (Result<[URL], Error>) -> Void
    let onDeleteConfirmed: () -> Void
    let onResetConfirmed: () -> Void
    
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
            .alert("Import Source", isPresented: $showImportSourceAlert) {
                TextField("https://example.com/apps.json", text: $quickSourceURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack{
                    Button("Import") {
                        importQuickSource()
                    }
                    Button("Cancel", role: .cancel) {}
                }
            } message: {
                Text("Enter a JSON source URL to import, or open the Sources tab to manage saved sources.")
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
            .fullScreenCover(item: $fullScreenGuestApp) { targetApp in
                NavigationStack {
                    GuestContainerView(app: targetApp)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Close") {
                                    fullScreenGuestApp = nil
                                }
                            }
                        }
                }
            }
    }
    
    private func importQuickSource() {
        let trimmed = quickSourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            errorMessage = "Please enter a valid HTTP or HTTPS source URL."
            showError = true
            return
        }
        IPARepoSourceStore.shared.addSource(urlString: trimmed)
        onSelectTab?(.sources)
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
