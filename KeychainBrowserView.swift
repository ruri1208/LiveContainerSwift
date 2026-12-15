
//
// KeychainBrowserView.swift
// App
//
// Keychain overview and maintenance.
//

import SwiftUI

struct KeychainBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot = KeychainSnapshot.empty
    @State private var isLoading = false
    @State private var showClearConfirmation = false
    @State private var showError = false
    @State private var errorMessage = ""
    @State private var lastUpdated: Date?
    
    private let accentColor = Color.accentColor
    
    var body: some View {
        NavigationStack{
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    
                    overviewSection
                    
                    categoriesSection
                    
                    cleanupSection
                    
                    informationSection
                }
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18)
                .padding(.top, 18)
                .padding(.bottom, 36)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Keychain Browser")
            .navigationBarTitleDisplayMode(.inline)
            .tint(accentColor)
            .onAppear {
                refresh()
            }
            .confirmationDialog(
                "Clear Keychain",
                isPresented: $showClearConfirmation,
                titleVisibility: .visible
            ) {
                Button("Clear All Accessible Items", role: .destructive) {
                    clearKeychain()
                }
                
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "This removes accessible passwords, certificates and keys. Your saved signing certificate and password may also be deleted. This action cannot be undone."
                )
            }
            .alert("Keychain Browser", isPresented: $showError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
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
    // MARK: - Overview
    
    private var overviewSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            
            sectionHeader(
                "Keychain Overview",
                subtitle: "Application-accessible secure storage",
                icon: "key.horizontal"
            )
            
            VStack(alignment: .leading, spacing: 15) {
                
                HStack(spacing: 13) {
                    
                    Image(systemName: "key.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(accentColor)
                        .frame(width: 50, height: 50)
                        .background(
                            accentColor.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 13)
                        )
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Stored Keychain Items")
                            .font(.headline)
                        
                        Text("Items accessible to this application.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    
                    Spacer(minLength: 0)
                    
                    Text("\(snapshot.total)")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                
                Divider()
                
                HStack {
                    Label(
                        lastUpdated.map {
                            "Updated \($0.formatted(date: .omitted, time: .shortened))"
                        } ?? "Not scanned yet",
                        systemImage: "clock"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    
                    Spacer()
                    
                    Button {
                        refresh()
                    } label: {
                        if isLoading {
                            ProgressView()
                        } else {
                            Label("Refresh", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                        }
                    }
                    .disabled(isLoading)
                }
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    private var signingCredentialsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            
            sectionHeader(
                "Signing Credentials",
                subtitle: "Container signing certificate",
                icon: "person.badge.key"
            )
            
            VStack(spacing: 0) {
                categoryRow(
                    title: "Signing Certificate",
                    subtitle: "Stored P12 identity",
                    count: snapshot.signingCertificates,
                    icon: "doc.text",
                    color: .accentColor
                )
                
                Divider().padding(.leading, 56)
                
                categoryRow(
                    title: "Signing Password",
                    subtitle: "Stored P12 password",
                    count: snapshot.signingPasswords,
                    icon: "key.fill",
                    color: .accentColor
                )
            }
            .padding(.horizontal, 16)
            .background(cardBackground())
        }
    }
    // MARK: - Categories
    
   
   
    private var categoriesSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            
            sectionHeader(
                "Keychain Items",
                subtitle: "Container signing credentials and other items",
                icon: "key.horizontal"
            )
            
            VStack(spacing: 0) {
                
                categoryRow(
                    title: "Signing Certificate",
                    subtitle: "Stored P12 identity",
                    count: snapshot.signingCertificates,
                    icon: "doc.text",
                    color: .accentColor
                )
                
                Divider().padding(.leading, 58)
                
                categoryRow(
                    title: "Signing Password",
                    subtitle: "Stored P12 password",
                    count: snapshot.signingPasswords,
                    icon: "lock.fill",
                    color: .accentColor
                )
                
                Divider().padding(.leading, 58)
                
                categoryRow(
                    title: "Other",
                    subtitle: "Other accessible Keychain items",
                    count: snapshot.other,
                    icon: "square.stack.3d.up",
                    color: .secondary
                )
            }
            .padding(.horizontal, 15)
            .background(cardBackground())
        }
    }

    // MARK: - Cleanup
    
    private var cleanupSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            
            sectionHeader(
                "Keychain Maintenance",
                subtitle: "Remove stored secure data",
                icon: "trash"
            )
            
            VStack(alignment: .leading, spacing: 16) {
                
                HStack(alignment: .top, spacing: 13) {
                    
                    Image(systemName: "key.slash")
                        .font(.system(size: 24))
                        .foregroundStyle(.red)
                        .frame(width: 50, height: 50)
                        .background(
                            Color.red.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 13)
                        )
                    
                    VStack(alignment: .leading, spacing: 4) {
                        
                        Text("Clear Keychain")
                            .font(.headline)
                        
                        Text(
                            "This removes all Keychain items accessible to the container, including the saved signing P12 data and its password."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    
                    Spacer(minLength: 0)
                }
                
                Button(role: .destructive) {
                    showClearConfirmation = true
                } label: {
                    Label(
                        "Clear All Keychain Data",
                        systemImage: "trash.fill"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .tint(.red)
                .disabled(isLoading || snapshot.total == 0)
            }
            .padding(17)
            .background(cardBackground())
        }
    }
    
    // MARK: - Information
    
    private var informationSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            
            sectionHeader(
                "Information",
                subtitle: "About Keychain storage",
                icon: "info.circle"
            )
            
            VStack(alignment: .leading, spacing: 10) {
                
                Label {
                    Text(
                        "Keychain is managed by iOS and stored separately from the application sandbox."
                    )
                } icon: {
                    Image(systemName: "lock.shield")
                        .foregroundStyle(accentColor)
                }
                
                Divider()
                
                Label {
                    Text(
                        "Only items accessible through this application's Keychain permissions can be inspected or removed."
                    )
                } icon: {
                    Image(systemName: "hand.raised")
                        .foregroundStyle(accentColor)
                }
                
                Divider()
                
                Label {
                    Text(
                        "Identity counts overlap with certificate and key counts."
                    )
                } icon: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(accentColor)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(17)
            .background(cardBackground())
        }
    }
    
    // MARK: - Category Row
    
    private func categoryRow(
        title: String,
        subtitle: String,
        count: Int,
        icon: String,
        color: Color
    ) -> some View {
        
        HStack(spacing: 13) {
            
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 38, height: 38)
                .background(
                    color.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 10)
                )
            
            VStack(alignment: .leading, spacing: 3) {
                
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Spacer()
            
            Text("\(count)")
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
        .padding(.vertical, 13)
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
    
    // MARK: - Refresh
    
    private func refresh() {
        
        guard !isLoading else {
            return
        }
        
        isLoading = true
        
        defer {
            isLoading = false
        }
        
        do {
            snapshot = try KeychainBrowserManager.shared.loadSnapshot()
            lastUpdated = .now
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }
    
    // MARK: - Cleanup
    
    private func clearKeychain() {
        
        guard !isLoading else {
            return
        }
        
        isLoading = true
        
        defer {
            isLoading = false
        }
        
        do {
            try KeychainBrowserManager.shared.clearAllAccessibleItems()
            
            snapshot = try KeychainBrowserManager.shared.loadSnapshot()
            lastUpdated = .now
            
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }
}
