
import SwiftUI
import UniformTypeIdentifiers
import UIKit
// MARK: - Navigation
// MARK: - Export Share Sheet

private struct ProjectExportItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ProjectExportShareSheet: UIViewControllerRepresentable {
    
    let url: URL
    
    func makeUIViewController(
        context: Context
    ) -> UIActivityViewController {
        UIActivityViewController(
            activityItems: [url],
            applicationActivities: nil
        )
    }
    
    func updateUIViewController(
        _ controller: UIActivityViewController,
        context: Context
    ) {}
}
private enum ProjectRoute: Hashable {
    case file(UUID)
    case infoPlist
}

// MARK: - UIKit Photo Picker

private struct UIKitPhotoPicker: UIViewControllerRepresentable {
    
    @Binding var isPresented: Bool
    
    let onImageSelected: (Data) -> Void
    
    func makeUIViewController(
        context: Context
    ) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .photoLibrary
        picker.delegate = context.coordinator
        picker.allowsEditing = false
        return picker
    }
    
    func updateUIViewController(
        _ controller: UIImagePickerController,
        context: Context
    ) {}
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    final class Coordinator: NSObject,
                             UINavigationControllerDelegate,
                             UIImagePickerControllerDelegate {
        
        private let parent: UIKitPhotoPicker
        
        init(_ parent: UIKitPhotoPicker) {
            self.parent = parent
        }
        
        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [
                UIImagePickerController.InfoKey: Any
            ]
        ) {
            if let image = info[.originalImage] as? UIImage,
               let data = image.pngData() {
                parent.onImageSelected(data)
            }
            
            parent.isPresented = false
        }
        
        func imagePickerControllerDidCancel(
            _ picker: UIImagePickerController
        ) {
            parent.isPresented = false
        }
    }
}

// MARK: - Root IDE View

public struct IDEView: View {
    
    @StateObject private var core = IDECore.shared
    @StateObject private var build = IDEBuild.shared
    @State private var showingProjectImporter = false
    @State private var projectImportError: String?
    @State private var exportedArchive: ProjectExportItem?
    @State private var exportError: String?
    @State private var showingNewProjectSheet = false
    @State private var showingSDKToolchainSheet = false
    @State private var newProjectName = ""
    
    @State private var projectToRename: IDEProject?
    @State private var renameProjectText = ""
    @State private var projectToDelete: IDEProject?
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            projectList
                .navigationTitle("Projects")
                .navigationBarTitleDisplayMode(.large)
                .navigationDestination(for: UUID.self) { projectID in
                    ProjectDetailView(
                        projectID: projectID,
                        core: core,
                        build: build
                    )
                }
                .toolbar {
                    rootToolbar
                }
                .fullScreenCover(isPresented: $showingNewProjectSheet) {
                    newProjectSheet
                }
                .fullScreenCover(isPresented: $showingSDKToolchainSheet) {
                    SDKToolchainImportView(core: core)
                }
                .fullScreenCover(item: $exportedArchive) { item in
                    ProjectExportShareSheet(url: item.url)
                }
                .fileImporter(
                    isPresented: $showingProjectImporter,
                    allowedContentTypes: [.zip],
                    allowsMultipleSelection: false
                ) { result in
                    handleProjectImport(result)
                }
                .alert(
                    "Import Project Failed",
                    isPresented: Binding(
                        get: { projectImportError != nil },
                        set: {
                            if !$0 {
                                projectImportError = nil
                            }
                        }
                    )
                ) {
                    Button("OK", role: .cancel) {
                        projectImportError = nil
                    }
                } message: {
                    Text(projectImportError ?? "Unknown error.")
                }
                .alert(
                    "Export Failed",
                    isPresented: Binding(
                        get: { exportError != nil },
                        set: {
                            if !$0 {
                                exportError = nil
                            }
                        }
                    )
                ) {
                    Button("OK", role: .cancel) {
                        exportError = nil
                    }
                } message: {
                    Text(exportError ?? "Unknown error.")
                }
                .alert(
                    "Rename Project",
                    isPresented: renameAlertPresented
                ) {
                    renameProjectAlertActions
                }
                .alert(
                    "Delete Project?",
                    isPresented: deleteAlertPresented
                ) {
                    deleteProjectAlertActions
                } message: {
                    deleteProjectAlertMessage
                }
        }
    }
    
    // MARK: - Project List
    
    private var projectList: some View {
        List {
            if core.projects.isEmpty {
                emptyProjectsView
            } else {
                projectRows
            }
        }
    }
    
    private var emptyProjectsView: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 17))
                .foregroundStyle(.secondary)
            
            Text("No Projects Yet")
                .font(.system(size: 17))
                .foregroundStyle(.secondary)
            
            Button("Create Project") {
                newProjectName = ""
                showingNewProjectSheet = true
            }
            .font(.system(size: 17))
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 32)
        .listRowBackground(Color.clear)
    }
    
    private var projectRows: some View {
        ForEach(core.projects) { project in
            projectRow(project)
        }
    }
    
    private func projectRow(_ project: IDEProject) -> some View {
        NavigationLink(value: project.id) {
            HStack {
                Image(systemName: "folder")
                    .font(.system(size: 17))
                
                Text(project.name)
                    .font(.system(size: 17))
                
                Spacer()
                
                Text("\(project.files.count)")
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 17))
        .contextMenu {
            projectContextMenu(project)
        }
    }
    
    @ViewBuilder
    private func projectContextMenu(
        _ project: IDEProject
    ) -> some View {
        Button {
            projectToRename = project
            renameProjectText = project.name
        } label: {
            Label("Rename", systemImage: "pencil")
                .font(.system(size: 17))
        }
        
        Button {
            do {
                let url = try core.exportProject(project)
                exportedArchive = ProjectExportItem(url: url)
            } catch {
                exportError = error.localizedDescription
            }
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
                .font(.system(size: 17))
        }
        
        Button(role: .destructive) {
            projectToDelete = project
        } label: {
            Label("Delete", systemImage: "trash")
                .font(.system(size: 17))
        }
    }
    
    // MARK: - Root Toolbar
    
    @ToolbarContentBuilder
    private var rootToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                showingSDKToolchainSheet = true
            } label: {
                Image(systemName: "shippingbox")
                    .font(.system(size: 17))
            }
            .accessibilityLabel("Import SDK and Toolchain")
            
            Menu {
                Button {
                    newProjectName = ""
                    showingNewProjectSheet = true
                } label: {
                    Label("New Project", systemImage: "folder.badge.plus")
                        .font(.system(size: 17))
                }
                
                Button {
                    showingProjectImporter = true
                } label: {
                    Label("Import Project", systemImage: "square.and.arrow.down")
                        .font(.system(size: 17))
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17))
            }
            .accessibilityLabel("New or Import Project")
        }
    }
    
    // MARK: - New Project Sheet
    
    private var newProjectSheet: some View {
        NavigationStack {
            Form {
                TextField("Project Name", text: $newProjectName)
                    .font(.system(size: 17))
            }
            .navigationTitle("New Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        showingNewProjectSheet = false
                    }
                    .font(.system(size: 17))
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        _ = core.createProject(name: newProjectName)
                        showingNewProjectSheet = false
                    }
                    .font(.system(size: 17))
                    .disabled(
                        newProjectName.trimmingCharacters(
                            in: .whitespacesAndNewlines
                        ).isEmpty
                    )
                }
            }
        }
    }
    // MARK: - Project Import
    
    private func handleProjectImport(
        _ result: Result<[URL], Error>
    ) {
        guard case .success(let urls) = result,
              let url = urls.first else {
            return
        }
        
        do {
            _ = try core.importProject(from: url)
        } catch {
            projectImportError = error.localizedDescription
        }
    }
    // MARK: - Project Alerts
    
    private var renameAlertPresented: Binding<Bool> {
        Binding(
            get: { projectToRename != nil },
            set: {
                if !$0 {
                    projectToRename = nil
                }
            }
        )
    }
    
    private var deleteAlertPresented: Binding<Bool> {
        Binding(
            get: { projectToDelete != nil },
            set: {
                if !$0 {
                    projectToDelete = nil
                }
            }
        )
    }
    
    @ViewBuilder
    private var renameProjectAlertActions: some View {
        TextField("New Name", text: $renameProjectText)
        
        Button("Cancel", role: .cancel) {
            projectToRename = nil
        }
        
        Button("Save") {
            if let target = projectToRename {
                core.renameProject(
                    projectID: target.id,
                    newName: renameProjectText
                )
            }
            
            projectToRename = nil
        }
    }
    
    @ViewBuilder
    private var deleteProjectAlertActions: some View {
        Button("Cancel", role: .cancel) {
            projectToDelete = nil
        }
        
        Button("Delete", role: .destructive) {
            if let target = projectToDelete {
                core.deleteProject(projectID: target.id)
            }
            
            projectToDelete = nil
        }
    }
    
    @ViewBuilder
    private var deleteProjectAlertMessage: some View {
        if let target = projectToDelete {
            Text("Delete '\(target.name)' and all of its files?")
        }
    }
}

// MARK: - Project Detail View

private struct ProjectDetailView: View {
    
    let projectID: UUID
    
    @ObservedObject var core: IDECore
    @ObservedObject var build: IDEBuild
   
    @State private var showingFileImporter = false
    @State private var showingNewFileSheet = false
    @State private var newFileName = ""
    
    @State private var fileToRename: IDEFile?
    @State private var renameFileText = ""
    @State private var fileToDelete: IDEFile?
    
    @State private var showingPhotoPicker = false
    @State private var showingBuildSheet = false
    @State private var showingTargetManager = false
    @State private var isMultiTargetProject = false
    private var project: IDEProject? {
        core.projects.first {
            $0.id == projectID
        }
    }
    
    var body: some View {
        Group {
            if let currentProject = project {
                projectContent(currentProject)
            } else {
                missingProjectView
            }
        }
        .fullScreenCover(isPresented: $showingNewFileSheet) {
            newFileSheet
        }
        .fullScreenCover(isPresented: $showingBuildSheet) {
            BuildConsoleSheet(build: build)
        }
        .fullScreenCover(
            isPresented: $showingTargetManager,
            onDismiss: {
                refreshTargetMode()
            }
        ) {
            if let currentProject = project {
                TargetManagementView(
                    project: currentProject,
                    core: core
                )
            }
        }
        .fullScreenCover(isPresented: $showingPhotoPicker) {
            UIKitPhotoPicker(
                isPresented: $showingPhotoPicker
            ) { imageData in
                core.setAppIcon(
                    for: projectID,
                    imageData: imageData
                )
            }
            .ignoresSafeArea()
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            handleFileImport(result)
        }
        .alert(
            "Rename File",
            isPresented: renameFileAlertPresented
        ) {
            renameFileAlertActions
        }
        .alert(
            "Delete File?",
            isPresented: deleteFileAlertPresented
        ) {
            deleteFileAlertActions
        } message: {
            deleteFileAlertMessage
        }
        
    }
    private func refreshTargetMode() {
        let targetsURL = core.projectDirectory(for: projectID)
            .appendingPathComponent("Targets.json")
        
        guard
            let data = try? Data(contentsOf: targetsURL),
            let targets = try? JSONDecoder().decode(
                [IDEBuildTarget].self,
                from: data
            )
        else {
            isMultiTargetProject = false
            return
        }
        
        isMultiTargetProject = targets.contains {
            $0.kind == .extensions
        }
    }
    // MARK: - Main Content
    
    private func projectContent(
        _ currentProject: IDEProject
    ) -> some View {
        List {
            appConfigurationSection(currentProject)
            filesSection(currentProject)
        }
        .navigationTitle(currentProject.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: ProjectRoute.self) { route in
            destinationView(for: route)
        }
        .toolbar {
            projectToolbar(currentProject)
        }
        .onAppear {
            refreshTargetMode()
        }
    }
    
    private var missingProjectView: some View {
        Text("Project not found.")
            .font(.system(size: 17))
    }
    
    // MARK: - App Configuration
    
    private func appConfigurationSection(
        _ currentProject: IDEProject
    ) -> some View {
        Section("App Configuration") {
            Button {
                showingTargetManager = true
            } label: {
                HStack {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 17))
                    
                    Text("Build Targets")
                        .font(.system(size: 17))
                }
            }
            .buttonStyle(.plain)
            appIconPickerRow(currentProject)
            
            if !isMultiTargetProject {
                NavigationLink(value: ProjectRoute.infoPlist) {
                    HStack {
                        Image(systemName: "list.bullet.rectangle")
                            .font(.system(size: 17))
                        
                        Text("Info.plist")
                            .font(.system(size: 17))
                    }
                }
                .font(.system(size: 17))
            }
            
        }
    }
    
    private func appIconPickerRow(
        _ currentProject: IDEProject
    ) -> some View {
        Button {
            showingPhotoPicker = true
        } label: {
            HStack {
                if let icon = core.loadAppIconImage(for: currentProject.id) {
                    Image(uiImage: icon)
                        .resizable()
                        .frame(width: 28, height: 28)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    Image(systemName: "app.badge")
                        .font(.system(size: 17))
                }
                
                Text("App Icon")
                    .font(.system(size: 17))
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 17))
    }
    
    // MARK: - Files
    
    private func filesSection(
        _ currentProject: IDEProject
    ) -> some View {
        Section("Files") {
            ForEach(currentProject.files) { file in
                fileRow(file)
            }
        }
    }
    
    private func fileRow(_ file: IDEFile) -> some View {
        NavigationLink(value: ProjectRoute.file(file.id)) {
            HStack {
                Image(
                    systemName: file.name.hasSuffix(".swift")
                    ? "swift"
                    : "doc.text"
                )
                .font(.system(size: 17))
                
                Text(file.name)
                    .font(.system(size: 17))
            }
        }
        .font(.system(size: 17))
        .contextMenu {
            fileContextMenu(file)
        }
    }
    
    @ViewBuilder
    private func fileContextMenu(
        _ file: IDEFile
    ) -> some View {
        Button {
            fileToRename = file
            renameFileText = file.name
        } label: {
            Label("Rename", systemImage: "pencil")
                .font(.system(size: 17))
        }
        
        Button(role: .destructive) {
            fileToDelete = file
        } label: {
            Label("Delete", systemImage: "trash")
                .font(.system(size: 17))
        }
    }
    
    // MARK: - Navigation Destination
    
    @ViewBuilder
    private func destinationView(
        for route: ProjectRoute
    ) -> some View {
        switch route {
        case .file(let fileID):
            FileEditorView(
                projectID: projectID,
                fileID: fileID,
                core: core
            )
            
        case .infoPlist:
            InfoPlistEditorView(
                projectID: projectID,
                core: core
            )
        }
    }
    
    // MARK: - Toolbar
    
    @ToolbarContentBuilder
    private func projectToolbar(
        _ currentProject: IDEProject
    ) -> some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            buildMenu(currentProject)
            
            Menu {
                Button {
                    newFileName = ""
                    showingNewFileSheet = true
                } label: {
                    Label("New File", systemImage: "doc.badge.plus")
                        .font(.system(size: 17))
                }
                
                Button {
                    showingFileImporter = true
                } label: {
                    Label("Import File", systemImage: "square.and.arrow.down")
                        .font(.system(size: 17))
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17))
            }
            .accessibilityLabel("New or Import File")
        }
    }
    
    
    private func buildMenu(
        _ currentProject: IDEProject
    ) -> some View {
        Menu {
            Button {
                showingBuildSheet = true
                build.run(project: currentProject, mode: .build)
            } label: {
                Label("Build (Run)", systemImage: "play.fill")
                    .font(.system(size: 17))
            }
            
            Button {
                showingBuildSheet = true
                build.run(project: currentProject, mode: .archiveIPA)
            } label: {
                Label("Archive (IPA)", systemImage: "archivebox")
                    .font(.system(size: 17))
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 17))
        }
        .accessibilityLabel("Run and Archive Menu")
    }
    
    // MARK: - Import Files
    
    private func handleFileImport(
        _ result: Result<[URL], Error>
    ) {
        guard case .success(let urls) = result,
              !urls.isEmpty,
              let currentProject = project else {
            return
        }
        
        for url in urls {
            let hasAccess = url.startAccessingSecurityScopedResource()
            
            defer {
                if hasAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            
            guard let data = try? Data(contentsOf: url),
                  let content = String(data: data, encoding: .utf8) else {
                continue
            }
            
            let existingFileIDs = Set(
                core.projects
                    .first(where: { $0.id == projectID })?
                    .files
                    .map(\.id) ?? []
            )
            
            _ = core.createFile(
                in: currentProject.id,
                fileName: url.lastPathComponent
            )
            
            guard let importedFile = core.projects
                .first(where: { $0.id == projectID })?
                .files
                .first(where: { !existingFileIDs.contains($0.id) }) else {
                continue
            }
            
            core.writeFileContent(
                projectID: projectID,
                fileID: importedFile.id,
                content: content
            )
        }
    }
    // MARK: - New File Sheet
    
    private var newFileSheet: some View {
        NavigationStack {
            Form {
                TextField(
                    "File Name (e.g. ViewModel.swift)",
                    text: $newFileName
                )
                .font(.system(size: 17))
            }
            .navigationTitle("New File")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        showingNewFileSheet = false
                    }
                    .font(.system(size: 17))
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        _ = core.createFile(
                            in: projectID,
                            fileName: newFileName
                        )
                        
                        showingNewFileSheet = false
                    }
                    .font(.system(size: 17))
                    .disabled(
                        newFileName.trimmingCharacters(
                            in: .whitespacesAndNewlines
                        ).isEmpty
                    )
                }
            }
        }
    }
    
    // MARK: - File Alerts
    
    private var renameFileAlertPresented: Binding<Bool> {
        Binding(
            get: { fileToRename != nil },
            set: {
                if !$0 {
                    fileToRename = nil
                }
            }
        )
    }
    
    private var deleteFileAlertPresented: Binding<Bool> {
        Binding(
            get: { fileToDelete != nil },
            set: {
                if !$0 {
                    fileToDelete = nil
                }
            }
        )
    }
    
    @ViewBuilder
    private var renameFileAlertActions: some View {
        TextField("New File Name", text: $renameFileText)
        
        Button("Cancel", role: .cancel) {
            fileToRename = nil
        }
        
        Button("Save") {
            if let target = fileToRename {
                core.renameFile(
                    in: projectID,
                    fileID: target.id,
                    newName: renameFileText
                )
            }
            
            fileToRename = nil
        }
    }
    
    @ViewBuilder
    private var deleteFileAlertActions: some View {
        Button("Cancel", role: .cancel) {
            fileToDelete = nil
        }
        
        Button("Delete", role: .destructive) {
            if let target = fileToDelete {
                core.deleteFile(
                    in: projectID,
                    fileID: target.id
                )
            }
            
            fileToDelete = nil
        }
    }
    
    @ViewBuilder
    private var deleteFileAlertMessage: some View {
        if let target = fileToDelete {
            Text("Delete '\(target.name)'?")
        }
    }
}

// MARK: - File Editor

private struct FileEditorView: View {
    
    let projectID: UUID
    let fileID: UUID
    
    @ObservedObject var core: IDECore
    
    @State private var content = ""
    @State private var loaded = false
    @State private var isEditorFocused = false
    
    private var file: IDEFile? {
        core.projects
            .first(where: { $0.id == projectID })?
            .files
            .first(where: { $0.id == fileID })
    }
    
    var body: some View {
        Group {
            if let targetFile = file {
                editor(for: targetFile)
            } else {
                Text("File not found.")
                    .font(.system(size: 17))
            }
        }
    }
    
    private func editor(
        for targetFile: IDEFile
    ) -> some View {
        CodeEditorView(
            text: $content, isFocused: $isEditorFocused
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(targetFile.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Save") {
                    saveContent()
                }
                .font(.system(size: 17))
            }
            
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                
                Button("Done") {
                    isEditorFocused = false
                }
                .font(.system(size: 17, weight: .semibold))
            }
        }
        .onAppear {
            loadContentIfNeeded(targetFile)
        }
        .onDisappear {
            saveContent()
        }
    }
    
    private func loadContentIfNeeded(
        _ targetFile: IDEFile
    ) {
        guard !loaded else {
            return
        }
        
        content = core.readFileContent(
            projectID: projectID,
            file: targetFile
        )
        
        loaded = true
    }
    
    private func saveContent() {
        guard loaded else {
            return
        }
        
        core.writeFileContent(
            projectID: projectID,
            fileID: fileID,
            content: content
        )
    }
}

// MARK: - Info.plist Editor

private struct InfoPlistEditorView: View {
    
    let projectID: UUID
    
    @ObservedObject var core: IDECore
    
    @State private var plistText = ""
    @State private var initialized = false
    @State private var isEditorFocused = false
    var body: some View {
        CodeEditorView(
            text: $plistText, isFocused: $isEditorFocused
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Info.plist")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Save") {
                    savePlist()
                }
                .font(.system(size: 17))
            }
            
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                
                Button("Done") {
                    isEditorFocused = false
                }
                .font(.system(size: 17, weight: .semibold))
            }
        }
        .onAppear {
            loadPlistIfNeeded()
        }
        .onDisappear {
            savePlist()
        }
    }
    
    private func loadPlistIfNeeded() {
        guard !initialized else {
            return
        }
        
        if let project = core.projects.first(
            where: { $0.id == projectID }
        ) {
            plistText = project.infoPlistContent
        }
        
        initialized = true
    }
    
    private func savePlist() {
        guard initialized else {
            return
        }
        
        core.updateInfoPlist(
            for: projectID,
            content: plistText
        )
    }
}

// MARK: - Build Console

private struct BuildConsoleSheet: View {
    
    @ObservedObject var build: IDEBuild
    
    @Environment(\.dismiss) private var dismiss
    
    private var errors: [String] {
        build.logs.filter {
            $0.contains("error:") ||
            $0.contains("fatal error:") ||
            $0.contains("[Error]")
        }
    }
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                buildProgress
                buildStatus
                buildLogs
                ipaResult
            }
            .navigationTitle("Operation Output")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                buildConsoleToolbar
            }
        }
    }
    
    private var buildProgress: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(build.isBuilding ? "Processing" : "Operation Progress")
                    .font(.system(size: 14, weight: .medium))
                
                Spacer()
                
                Text("\(Int(build.progress * 100))%")
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .contentTransition(.numericText())
            }
            
            ProgressView(value: build.progress)
                .animation(.linear(duration: 0.2), value: build.progress)
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }
    
    private var buildStatus: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(
                    build.isBuilding
                    ? Color.orange
                    : (build.progress >= 1 ? Color.green : Color.secondary)
                )
                .frame(width: 8, height: 8)
            
            Text(
                build.isBuilding
                ? "Operation in progress"
                : (build.progress >= 1 ? "Completed" : "Idle")
            )
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            
            Spacer()
            
            if !errors.isEmpty {
                Text("\(errors.count) errors")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal)
    }
    
    private var buildLogs: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if build.logs.isEmpty {
                    Text("Waiting for output...")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 14))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else {
                    ForEach(
                        Array(build.logs.enumerated()),
                        id: \.offset
                    ) { _, line in
                        logRow(line)
                    }
                }
            }
            .padding()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    private func logRow(_ line: String) -> some View {
        Text(line)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(
                line.contains("error:") ||
                line.contains("fatal error:") ||
                line.contains("[Error]")
                ? .red
                : .primary
            )
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    
    @ViewBuilder
    private var ipaResult: some View {
        if let ipaURL = build.lastIPAURL {
            VStack(alignment: .leading, spacing: 10) {
                
                Label(
                    "IPA Ready: \(ipaURL.lastPathComponent)",
                    systemImage: "checkmark.circle.fill"
                )
                .font(.system(size: 14))
                .foregroundStyle(.green)
                
                Button {
                    build.exportLastIPA()
                } label: {
                    Label(
                        "Export IPA",
                        systemImage: "square.and.arrow.up"
                    )
                    .font(.system(size: 16, weight: .medium))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(build.isBuilding)
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }
    
    @ToolbarContentBuilder
    private var buildConsoleToolbar: some ToolbarContent {
        
        ToolbarItem(placement: .topBarLeading) {
            if build.isBuilding {
                Button("Cancel") {
                    build.cancelBuild()
                }
            }
        }
        
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                UIPasteboard.general.string = build.logs.joined(separator: "\n")
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .disabled(build.logs.isEmpty)
            .accessibilityLabel("Copy Output")
            
            Button("Done") {
                dismiss()
            }
        }
    }
}


// MARK: - Resource Loading Overlay

struct ResourceLoadingOverlay: View {
    
    var message: String = "Please wait..."
    
    var body: some View {
        ZStack {
            Color.black.opacity(0.25)
                .ignoresSafeArea()
            
            VStack(spacing: 12) {
                ProgressView()
                
                Text(message)
                    .font(.body)
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .transition(.opacity)
        .zIndex(100)
    }
}


// MARK: - SDK, Toolchain & ResourceDir Import

struct SDKToolchainImportView: View {
    
    @ObservedObject var core: IDECore
    
    @Environment(\.dismiss) private var dismiss
    
    @State private var pickingToolchain = false
    @State private var pickingResourceDir = false
    @State private var pickingSDKFolder = false
    @State private var isImportingToolchain = false
    @State private var isImportingResourceDir = false
    @State private var isImportingSDK = false
    @State private var isExportingResourceDir = false
    
    private var isPerformingResourceOperation: Bool {
        isImportingToolchain ||
        isImportingResourceDir ||
        isImportingSDK ||
        isExportingResourceDir
    }
    private func performResourceOperation(
        _ operation: @escaping () async -> Void,
        completion: @escaping () -> Void
    ) {
        let startTime = Date()
        
        Task { @MainActor in
            // Allow SwiftUI to render the loading overlay.
            await Task.yield()
            
            await operation()
            
            // Ensure a minimum display duration of 0.2 seconds.
            let elapsed = Date().timeIntervalSince(startTime)
            let remaining = 0.2 - elapsed
            
            if remaining > 0 {
                try? await Task.sleep(
                    nanoseconds: UInt64(
                        remaining * 1_000_000_000
                    )
                )
            }
            
            completion()
        }
    }
    var body: some View {
        NavigationStack {
            importList
                .navigationTitle("Build Environment")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            dismiss()
                        }
                        .font(.system(size: 17))
                    }
                }
                .overlay {
                    if isPerformingResourceOperation {
                        ResourceLoadingOverlay()
                    }
                }
                .animation(
                    .easeInOut(duration: 0.15),
                    value: isPerformingResourceOperation
                )
                .fileImporter(
                    isPresented: $pickingToolchain,
                    allowedContentTypes: [.folder],
                    allowsMultipleSelection: false
                ) { result in
                    handleToolchainImport(result)
                }
                .fileImporter(
                    isPresented: $pickingResourceDir,
                    allowedContentTypes: [.folder],
                    allowsMultipleSelection: false
                ) { result in
                    handleResourceDirImport(result)
                }
                .fileImporter(
                    isPresented: $pickingSDKFolder,
                    allowedContentTypes: [.folder],
                    allowsMultipleSelection: false
                ) { result in
                    handleSDKImport(result)
                }
        }
    }
    
    // MARK: - Import List
    
    private var importList: some View {
        List {
            toolchainSection
            resourceDirSection
            sdkSection
        }
    }
    
    // MARK: - Toolchain
    
    private var toolchainSection: some View {
        Section {
            LabeledContent("Status") {
                Text(core.toolchainStatus)
                    .foregroundStyle(.secondary)
            }
            
            LabeledContent("Location") {
                Text(core.manifest.dylibPath ?? "Not Imported")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }
            
            Button {
                pickingToolchain = true
            } label: {
                Label(
                    "Import Toolchain Folder",
                    systemImage: "folder.badge.plus"
                )
                .font(.system(size: 17))
            }
            .disabled(isPerformingResourceOperation)
        } header: {
            Text("Toolchain")
        } footer: {
            Text(
                "Select any parent folder. All subfolders are scanned recursively for required Toolchain dylibs. Unrelated files are ignored."
            )
        }
    }
    
    // MARK: - ResourceDir
    
    private var resourceDirSection: some View {
        Section {
            LabeledContent("Status") {
                Text(
                    core.manifest.resourceDirPath == nil
                    ? "Not Imported"
                    : "Configured"
                )
                .foregroundStyle(
                    core.manifest.resourceDirPath == nil
                    ? .secondary
                    : .primary
                )
            }
            
            if let path = core.manifest.resourceDirPath {
                LabeledContent("Location") {
                    Text(path)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .multilineTextAlignment(.trailing)
                }
            }
            
            Button {
                pickingResourceDir = true
            } label: {
                Label(
                    "Import ResourceDir Folder",
                    systemImage: "folder.badge.plus"
                )
                .font(.system(size: 17))
            }
            .disabled(isPerformingResourceOperation)
        } header: {
            Text("ResourceDir")
        } footer: {
            Text(
                "Select any parent folder. All subfolders are scanned recursively for compiler headers and module maps. Required files are copied into the app workspace."
            )
        }
    }
    
    // MARK: - iOS SDK
    
    private var sdkSection: some View {
        Section {
            LabeledContent("Status") {
                Text(
                    core.manifest.sdkPath == nil
                    ? "Not Imported"
                    : "Configured"
                )
                .foregroundStyle(.secondary)
            }
            
            LabeledContent("Location") {
                Text(core.manifest.sdkPath ?? "Not Imported")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }
            
            if let version = core.manifest.sdkVersion {
                LabeledContent("SDK Version") {
                    Text(version)
                        .foregroundStyle(.secondary)
                }
            }
            
            Button {
                pickingSDKFolder = true
            } label: {
                Label(
                    "Import iOS SDK Folder",
                    systemImage: "folder.badge.plus"
                )
                .font(.system(size: 17))
            }
            .disabled(isPerformingResourceOperation)
        } header: {
            Text("iOS SDK")
        } footer: {
            Text(
                "Import your iPhoneOS.sdk folder. The SDK is copied into the app workspace."
            )
        }
    }
    
    // MARK: - Toolchain Import
    
    private func handleToolchainImport(
        _ result: Result<[URL], Error>
    ) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            
            isImportingToolchain = true
            
            performResourceOperation({
                _ = await core.importToolchainDirectory(from: url)
            }, completion: {
                isImportingToolchain = false
            })
            
        case .failure(let error):
            core.lastError = error.localizedDescription
        }
    }
    
    // MARK: - ResourceDir Import
    
    private func handleResourceDirImport(
        _ result: Result<[URL], Error>
    ) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            
            isImportingResourceDir = true
            
            performResourceOperation({
                await core.importResourceDirectory(from: url)
            }, completion: {
                isImportingResourceDir = false
            })
            
        case .failure(let error):
            core.lastError = error.localizedDescription
        }
    }
    
    // MARK: - SDK Import
    
    private func handleSDKImport(
        _ result: Result<[URL], Error>
    ) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            
            isImportingSDK = true
            
            performResourceOperation({
                await core.importSDKDirectory(from: url)
            }, completion: {
                isImportingSDK = false
            })
            
        case .failure(let error):
            core.lastError = error.localizedDescription
        }
    }
}

struct CodeEditorView: View {
    @Binding var text: String
    @Binding var isFocused: Bool
    
    private let editorWidth: CGFloat = 2000
    
    private let editorFont = Font.system(
        size: 17,
        weight: .regular,
        design: .monospaced
    )
    
    @FocusState private var editorFocused: Bool
    
    var body: some View {
        GeometryReader { geometry in
            ScrollView([.horizontal, .vertical]) {
                TextEditor(text: $text)
                    .font(editorFont)
                    .scrollContentBackground(.hidden)
                    .focused($editorFocused)
                    .frame(
                        width: editorWidth,
                        height: max(geometry.size.height, 600),
                        alignment: .topLeading
                    )
                    .background(Color.clear)
            }
            .scrollIndicators(.visible)
            .background(Color(uiColor: .systemBackground))
        }
        .onChange(of: editorFocused) { _, newValue in
            isFocused = newValue
        }
        .onChange(of: isFocused) { _, newValue in
            editorFocused = newValue
        }
    }
}

// MARK: - Target Management

 enum IDEExtensionTemplate: String, CaseIterable, Identifiable {
    
    case share
    case widget
    case liveActivity
    case keyboard
    case action
    case notificationService
    case notificationContent
    case photoEditing
    
    var id: String { rawValue }
    
    var name: String {
        switch self {
        case .share: return "Share Extension"
        case .widget: return "Widget Extension"
        case .liveActivity: return "Live Activity Widget"
        case .keyboard: return "Keyboard Extension"
        case .action: return "Action Extension"
        case .notificationService: return "Notification Service"
        case .notificationContent: return "Notification Content"
        case .photoEditing: return "Photo Editing Extension"
        }
    }
    
    var targetName: String {
        switch self {
        case .share: return "ShareExtension"
        case .widget: return "WidgetExtension"
        case .liveActivity: return "LiveActivityWidget"
        case .keyboard: return "KeyboardExtension"
        case .action: return "ActionExtension"
        case .notificationService: return "NotificationService"
        case .notificationContent: return "NotificationContent"
        case .photoEditing: return "PhotoEditingExtension"
        }
    }
    
    var bundleSuffix: String {
        switch self {
        case .share: return "share"
        case .widget: return "widget"
        case .liveActivity: return "liveactivity"
        case .keyboard: return "keyboard"
        case .action: return "action"
        case .notificationService: return "notificationservice"
        case .notificationContent: return "notificationcontent"
        case .photoEditing: return "photoediting"
        }
    }
    
    var icon: String {
        switch self {
        case .share: return "square.and.arrow.up"
        case .widget: return "square.grid.2x2"
        case .liveActivity: return "livephoto"
        case .keyboard: return "keyboard"
        case .action: return "bolt"
        case .notificationService: return "bell.badge"
        case .notificationContent: return "bell"
        case .photoEditing: return "photo"
        }
    }
    
    var extensionPointIdentifier: String {
        switch self {
        case .share:
            return "com.apple.share-services"
        case .widget, .liveActivity:
            return "com.apple.widgetkit-extension"
        case .keyboard:
            return "com.apple.keyboard-service"
        case .action:
            return "com.apple.ui-services"
        case .notificationService:
            return "com.apple.usernotifications.service"
        case .notificationContent:
            return "com.apple.usernotifications.content-extension"
        case .photoEditing:
            return "com.apple.photo-editing"
        }
    }
    
    var description: String {
        switch self {
        case .share:
            return "Share content from other apps."
        case .widget:
            return "Display app content through WidgetKit."
        case .liveActivity:
            return "Create a WidgetKit target configured for Live Activities."
        case .keyboard:
            return "Provide a custom system keyboard."
        case .action:
            return "Perform actions on content from other apps."
        case .notificationService:
            return "Modify remote notification content before delivery."
        case .notificationContent:
            return "Provide a custom notification interface."
        case .photoEditing:
            return "Edit photos inside the Photos app."
        }
    }
    
    var requiresAdditionalImplementation: Bool {
        switch self {
        case .notificationService,
                .notificationContent,
                .photoEditing:
            return true
        default:
            return false
        }
    }
    
    var infoPlist: String {
        let additionalKeys: String
        
        switch self {
        case .keyboard:
            additionalKeys = """
            
                <key>NSExtensionAttributes</key>
                <dict>
                    <key>RequestsOpenAccess</key>
                    <false/>
                </dict>
            """
            
        case .photoEditing:
            additionalKeys = """
            
                <key>NSExtensionAttributes</key>
                <dict>
                    <key>PHSupportedMediaTypes</key>
                    <array>
                        <string>Image</string>
                    </array>
                </dict>
            """
            
        default:
            additionalKeys = ""
        }
        
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>NSExtension</key>
            <dict>
                <key>NSExtensionPointIdentifier</key>
                <string>\(extensionPointIdentifier)</string>\(additionalKeys)
            </dict>
        </dict>
        </plist>
        """
    }
}
