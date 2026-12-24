import SwiftUI

struct TargetEditorView: View {
    
    @Environment(\.dismiss) private var dismiss
    
    @State private var target: IDEBuildTarget
    
    let files: [IDEFile]
    let onSave: (IDEBuildTarget) -> Void
    
    init(
        target: IDEBuildTarget,
        files: [IDEFile],
        onSave: @escaping (IDEBuildTarget) -> Void
    ) {
        self.files = files
        self.onSave = onSave
        
        let validIDs = Set(
            files
                .filter {
                    $0.name.lowercased().hasSuffix(".swift")
                }
                .map(\.id)
        )
        
        var normalizedTarget = target
        var seenIDs = Set<UUID>()
        
        normalizedTarget.sourceFileIDs = target.sourceFileIDs.filter {
            validIDs.contains($0) && seenIDs.insert($0).inserted
        }
        
        _target = State(initialValue: normalizedTarget)
    }
    
    private var isApplication: Bool {
        target.kind == .application
    }
    
    private var selectedFileCount: Int {
        target.sourceFileIDs.count
    }
    
    var body: some View {
        NavigationStack {
            Form {
                generalSection
                membershipSection
                infoPlistSection
            }
            .navigationTitle(
                target.name.isEmpty ? "Edit Target" : target.name
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        onSave(target)
                        dismiss()
                    }
                    .disabled(
                        target.name.trimmingCharacters(
                            in: .whitespacesAndNewlines
                        ).isEmpty ||
                        target.bundleIdentifier.trimmingCharacters(
                            in: .whitespacesAndNewlines
                        ).isEmpty
                    )
                }
            }
        }
    }
    
    // MARK: General
    
    private var generalSection: some View {
        Section("General") {
            TextField(
                "Target Name",
                text: $target.name
            )
            
            TextField(
                "Bundle Identifier",
                text: $target.bundleIdentifier
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            
            LabeledContent(
                "Target Type",
                value: isApplication ? "Application" : "Extension"
            )
            
            LabeledContent(
                "Source Files",
                value: "\(selectedFileCount) selected"
            )
        }
    }
    
    // MARK: Membership
    
    private var membershipSection: some View {
        Section {
            if swiftFiles.isEmpty {
                Text("No Swift source files available.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(swiftFiles) { file in
                    Toggle(
                        file.name,
                        isOn: sourceMembershipBinding(file.id)
                    )
                }
            }
        } header: {
            Text("Target Membership")
        } footer: {
            Text("Only selected Swift files are compiled for this target. Assign independent source files to each Extension.")
        }
    }
    
    private var swiftFiles: [IDEFile] {
        files.filter {
            $0.name.lowercased().hasSuffix(".swift")
        }
    }
    
    private func sourceMembershipBinding(
        _ fileID: UUID
    ) -> Binding<Bool> {
        Binding(
            get: {
                target.sourceFileIDs.contains(fileID)
            },
            set: { isSelected in
                if isSelected {
                    if !target.sourceFileIDs.contains(fileID) {
                        target.sourceFileIDs.append(fileID)
                    }
                } else {
                    target.sourceFileIDs.removeAll {
                        $0 == fileID
                    }
                }
            }
        )
    }
    
    // MARK: Info.plist
    
    private var infoPlistSection: some View {
        Section {
            NavigationLink {
                TargetInfoPlistEditorView(
                    content: $target.infoPlistContent
                )
            } label: {
                Label(
                    "Edit Info.plist",
                    systemImage: "doc.text"
                )
            }
        } header: {
            Text("Configuration")
        } footer: {
            Text("Configure the target's Info.plist, including extension point identifiers and extension-specific keys.")
        }
    }
}

struct TargetInfoPlistEditorView: View {
    
    @Binding var content: String
    
    @FocusState private var isEditorFocused: Bool
    
    var body: some View {
        Form {
            Section {
                TextEditor(text: $content)
                    .font(.system(.footnote, design: .monospaced))
                    .focused($isEditorFocused)
                    .frame(minHeight: 420)
                    .scrollContentBackground(.hidden)
            } header: {
                Text("Info.plist")
            } footer: {
                Text("Edit the XML property list configuration for this target.")
            }
        }
        .navigationTitle("Info.plist")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                
                Button("Done") {
                    isEditorFocused = false
                }
            }
        }
    }
}

struct TargetManagementView: View {
    
    let project: IDEProject
    
    @ObservedObject var core: IDECore
    
    @Environment(\.dismiss) private var dismiss
    
    @State private var targets: [IDEBuildTarget] = []
    @State private var editingTarget: IDEBuildTarget?
    @State private var targetToDelete: IDEBuildTarget?
    @State private var showingDeleteConfirmation = false
    @State private var errorMessage: String?
    private var hasExtensionTargets: Bool {
        targets.contains {
            $0.kind == .extensions
        }
    }
    private var targetsURL: URL {
        core.projectDirectory(for: project.id)
            .appendingPathComponent("Targets.json")
    }
    
    private var applicationTarget: IDEBuildTarget? {
        targets.first {
            $0.kind == .application
        }
    }
    
    private var validSwiftFileIDs: Set<UUID> {
        Set(
            project.files
                .filter {
                    $0.name.lowercased().hasSuffix(".swift")
                }
                .map(\.id)
        )
    }
    
    var body: some View {
        NavigationStack {
            List {
                targetsSection
                addTargetSection
            }
            .navigationTitle("Build Targets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .onAppear {
                loadTargets()
            }
            .fullScreenCover(item: $editingTarget) { target in
                TargetEditorView(
                    target: target,
                    files: project.files
                ) { updatedTarget in
                    updateTarget(updatedTarget)
                }
            }
            .confirmationDialog(
                "Delete Extension?",
                isPresented: $showingDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button(
                    "Delete",
                    role: .destructive
                ) {
                    deleteSelectedTarget()
                }
                
                Button(
                    "Cancel",
                    role: .cancel
                ) {
                    targetToDelete = nil
                }
            } message: {
                Text(
                    "This extension target and its configuration will be removed."
                )
            }
            .alert(
                "Target Error",
                isPresented: Binding(
                    get: {
                        errorMessage != nil
                    },
                    set: {
                        if !$0 {
                            errorMessage = nil
                        }
                    }
                )
            ) {
                Button("OK", role: .cancel) {
                    errorMessage = nil
                }
            } message: {
                Text(
                    errorMessage ?? "Unknown error."
                )
            }
        }
    }
    
    // MARK: Targets
    
    private var targetsSection: some View {
        Section {
            ForEach(targets) { target in
                Group {
                    if target.kind == .application && !hasExtensionTargets {
                        targetRow(target)
                            .contextMenu {
                                // Main App cannot be edited in Single-Target mode.
                            }
                    } else {
                        Button {
                            editingTarget = target
                        } label: {
                            targetRow(target)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if target.kind == .extensions {
                                Button(role: .destructive) {
                                    targetToDelete = target
                                    showingDeleteConfirmation = true
                                } label: {
                                    Label(
                                        "Delete Target",
                                        systemImage: "trash"
                                    )
                                }
                            }
                        }
                    }
                }
            }
        } header: {
            Text("Targets")
        } footer: {
            Text(
                hasExtensionTargets
                ? "Tap a target to edit its source membership and Info.plist. Long-press an Extension Target to delete it."
                : "The Main App Target is locked in Single-Target mode. Add an Extension Target to enable target editing."
            )
        }
    }
    
    private func targetRow(
        _ target: IDEBuildTarget
    ) -> some View {
        HStack(spacing: 12) {
            Image(
                systemName: target.kind == .application
                ? "app"
                : "puzzlepiece.extension"
            )
            .font(.title2)
            .foregroundStyle(.tint)
            .frame(width: 32)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(target.name)
                    .font(.headline)
                    .foregroundStyle(.primary)
                
                Text(target.bundleIdentifier)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                
                HStack(spacing: 8) {
                    Text(
                        target.kind == .application
                        ? "Application"
                        : "Extension"
                    )
                    
                    Text("·")
                    
                    Text(
                        "\(target.sourceFileIDs.count) source files"
                    )
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            
            Spacer()
            
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 4)
    }
    
    // MARK: Add Target
    
    private var addTargetSection: some View {
        Section {
            Menu {
                if applicationTarget == nil {
                    Button {
                        addApplicationTarget()
                    } label: {
                        Label(
                            "Application",
                            systemImage: "app"
                        )
                    }
                }
                
                Menu {
                    ForEach(
                        IDEExtensionTemplate.allCases
                    ) { template in
                        Button {
                            addExtensionTarget(template)
                        } label: {
                            Label(
                                template.name,
                                systemImage: template.icon
                            )
                        }
                    }
                } label: {
                    Label(
                        "Extension",
                        systemImage: "puzzlepiece.extension"
                    )
                }
            } label: {
                Label(
                    "Add Target",
                    systemImage: "plus"
                )
            }
        } footer: {
            Text(
                "Extension templates configure the extension point and starter Info.plist. Some extension types require additional source code and configuration."
            )
        }
    }
    
    // MARK: Source Membership Validation
    
    private func normalizedSourceFileIDs(
        _ sourceFileIDs: [UUID]
    ) -> [UUID] {
        let validIDs = validSwiftFileIDs
        
        var seenIDs = Set<UUID>()
        
        return sourceFileIDs.filter { fileID in
            validIDs.contains(fileID)
            && seenIDs.insert(fileID).inserted
        }
    }
    
    // MARK: Load
    
    private func loadTargets() {
        // MARK: - Create Default Target File
        
        guard FileManager.default.fileExists(
            atPath: targetsURL.path
        ) else {
            targets = [
                makeApplicationTarget()
            ]
            
            saveTargets()
            return
        }
        
        do {
            let data = try Data(contentsOf: targetsURL)
            
            var loadedTargets = try JSONDecoder().decode(
                [IDEBuildTarget].self,
                from: data
            )
            
            // MARK: - Repair Empty Target List
            
            if loadedTargets.isEmpty {
                loadedTargets = [
                    makeApplicationTarget()
                ]
            }
            
            // MARK: - Keep Exactly One Main App Target
            
            let applicationTargets = loadedTargets.filter {
                $0.kind == .application
            }
            
            if applicationTargets.isEmpty {
                loadedTargets.insert(
                    makeApplicationTarget(),
                    at: 0
                )
            } else if applicationTargets.count > 1 {
                errorMessage =
                "Multiple Application Targets were found. Only one Main App Target is supported."
                return
            }
            
            // MARK: - Validate Target IDs
            
            var seenTargetIDs = Set<UUID>()
            
            for target in loadedTargets {
                guard seenTargetIDs.insert(target.id).inserted else {
                    errorMessage =
                    "Duplicate Target IDs were found. Please repair Targets.json before building."
                    return
                }
            }
            
            // MARK: - Repair Source Memberships
            
            var repairedMembership = false
            
            for index in loadedTargets.indices {
                let normalizedIDs = normalizedSourceFileIDs(
                    loadedTargets[index].sourceFileIDs
                )
                
                if normalizedIDs != loadedTargets[index].sourceFileIDs {
                    loadedTargets[index].sourceFileIDs = normalizedIDs
                    repairedMembership = true
                }
            }
            
            // MARK: - Determine Build Mode
            
            let hasExtensionTargets = loadedTargets.contains {
                $0.kind == .extensions
            }
            
            if !hasExtensionTargets {
                // Single-Target:
                // Main App automatically includes every Swift source file.
                
                if let applicationIndex = loadedTargets.firstIndex(
                    where: { $0.kind == .application }
                ) {
                    let allSwiftFileIDs = project.files
                        .filter {
                            $0.name.lowercased().hasSuffix(".swift")
                        }
                        .map(\.id)
                    
                    if loadedTargets[applicationIndex].sourceFileIDs
                        != allSwiftFileIDs {
                        
                        loadedTargets[applicationIndex].sourceFileIDs =
                        allSwiftFileIDs
                        
                        repairedMembership = true
                    }
                }
            }
            
            // MARK: - Update In-Memory Targets
            
            targets = loadedTargets
            
            // MARK: - Persist Repaired Targets
            
            // Targets.json is always retained.
            // It must never be deleted when switching build modes.
            
            saveTargets()
            
            if repairedMembership {
                errorMessage =
                "Some Target Membership entries were repaired. Invalid entries were removed, and the Main App Target was synchronized with the project source files. Please review the source memberships before building."
            }
            
        } catch {
            errorMessage =
            "Unable to load Targets.json: \(error.localizedDescription)"
        }
    }
    
    // MARK: Application
    
    private func makeApplicationTarget() -> IDEBuildTarget {
        IDEBuildTarget(
            name: project.name,
            kind: .application,
            bundleIdentifier: project.bundleIdentifier,
            sourceFileIDs: project.files
                .filter {
                    $0.name.lowercased().hasSuffix(".swift")
                }
                .map(\.id),
            infoPlistContent: project.infoPlistContent
        )
    }
    
    private func addApplicationTarget() {
        guard applicationTarget == nil else {
            return
        }
        
        let target = makeApplicationTarget()
        
        targets.insert(
            target,
            at: 0
        )
        
        saveTargets()
        editingTarget = target
    }
    
    // MARK: Extension
    
    private func addExtensionTarget(
        _ template: IDEExtensionTemplate
    ) {
        let target = IDEBuildTarget(
            name: template.targetName,
            kind: .extensions,
            bundleIdentifier: project.bundleIdentifier
            + "."
            + template.bundleSuffix,
            sourceFileIDs: [],
            infoPlistContent: template.infoPlist
        )
        
        targets.append(target)
        
        if template == .liveActivity {
            enableLiveActivitiesForApplication()
        }
        
        saveTargets()
        editingTarget = target
    }
    
    // MARK: Live Activities
    
    private func enableLiveActivitiesForApplication() {
        guard let index = targets.firstIndex(
            where: {
                $0.kind == .application
            }
        ) else {
            errorMessage =
            "The Main App Target is missing."
            return
        }
        
        do {
            let data = Data(
                targets[index].infoPlistContent.utf8
            )
            
            var plist = try PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
            ) as? [String: Any] ?? [:]
            
            plist["NSSupportsLiveActivities"] = true
            
            let updatedData = try PropertyListSerialization.data(
                fromPropertyList: plist,
                format: .xml,
                options: 0
            )
            
            guard let updatedContent = String(
                data: updatedData,
                encoding: .utf8
            ) else {
                throw NSError(
                    domain: "TargetManagement",
                    code: 1,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Unable to encode the Main App Info.plist."
                    ]
                )
            }
            
            targets[index].infoPlistContent = updatedContent
            
        } catch {
            errorMessage =
            "Unable to enable Live Activities: \(error.localizedDescription)"
        }
    }
    
    // MARK: Update
    
    private func updateTarget(
        _ updatedTarget: IDEBuildTarget
    ) {
        guard let index = targets.firstIndex(
            where: {
                $0.id == updatedTarget.id
            }
        ) else {
            return
        }
        
        var normalizedTarget = updatedTarget
        
        normalizedTarget.sourceFileIDs = normalizedSourceFileIDs(
            updatedTarget.sourceFileIDs
        )
        
        targets[index] = normalizedTarget
        
        saveTargets()
    }
    // MARK: Single-Target Mode
    
    private func switchToSingleTargetMode() {
        guard let index = targets.firstIndex(
            where: { $0.kind == .application }
        ) else {
            errorMessage = "The Main App Target is missing."
            return
        }
        
        // Restore all Swift files to the Main App Target.
        targets[index].sourceFileIDs = project.files
            .filter {
                $0.name.lowercased().hasSuffix(".swift")
            }
            .map(\.id)
        
        // Keep Targets.json as a persistent internal configuration file.
        saveTargets()
    }
    // MARK: Delete
    
    private func deleteSelectedTarget() {
        guard let target = targetToDelete else {
            return
        }
        
        guard target.kind == .extensions else {
            errorMessage =
            "The Main App Target cannot be deleted."
            
            targetToDelete = nil
            return
        }
        
        targets.removeAll {
            $0.id == target.id
        }
        
        targetToDelete = nil
        
        if targets.contains(where: {
            $0.kind == .extensions
        }) {
            // Other extensions remain: continue Multi-Target mode.
            saveTargets()
        } else {
            // Last extension removed: restore Single-Target mode.
            switchToSingleTargetMode()
        }
    }
    
    // MARK: Save
    
    private func saveTargets() {
        do {
            // Normalize memberships before writing.
            for index in targets.indices {
                targets[index].sourceFileIDs = normalizedSourceFileIDs(
                    targets[index].sourceFileIDs
                )
            }
            
            try FileManager.default.createDirectory(
                at: targetsURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            
            let data = try JSONEncoder().encode(targets)
            
            try data.write(
                to: targetsURL,
                options: .atomic
            )
            
        } catch {
            errorMessage =
            "Unable to save Targets.json: \(error.localizedDescription)"
        }
    }
}

