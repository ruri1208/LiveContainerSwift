//
// RootView.swift
// App
//
// Root container tab switcher with a floating Liquid Glass bottom toolbar.
//

import SwiftUI

enum ContainerRootTab: String, CaseIterable, Identifiable {
    case container
    case sources
    case tweaks
    case storage
    case signing
    case settings
    
    var id: String { rawValue }
    
    var title: String {
        switch self {
        case .container:
            return "Container"
        case .sources:
            return "Sources"
        case .tweaks:
            return "Tweaks"
        case .storage:
            return "Storage"
        case .signing:
            return "Signing"
        case .settings:
            return "Settings"
        }
    }
    
    var systemImage: String {
        switch self {
        case .container:
            return "square.stack.3d.up.fill"
        case .sources:
            return "globe"
        case .tweaks:
            return "puzzlepiece.extension"
        case .storage:
            return "internaldrive"
        case .signing:
            return "key.horizontal"
        case .settings:
            return "gear"
        }
    }
}

struct RootView: View {
    
    @State private var selectedTab: ContainerRootTab = .container
    @Namespace private var tabAnimation
    
    private let accentColor = Color.accentColor
    
    var body: some View {
        ZStack(alignment: .bottom) {
            VStack{
                Group {
                    switch selectedTab {
                    case .container:
                        ContentView()
                        
                    case .sources:
                        NavigationStack {
                            IPARepoSourceView()
                        }
                    case .tweaks:
                        NavigationStack {
                            TweakManagerView()
                        }
                    case .storage:
                        NavigationStack {
                            StorageManageView()
                        }
                        
                    case .signing:
                        CertificateManagementView()
                        
                    case .settings:
                        NavigationStack {
                            SettingsView()
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Transparent bottom spacer so floating toolbar never overlaps scrollable content.
                ZStack{
                    
                    Color.clear
                        .frame(height: 84)
                        .allowsHitTesting(false)
                    
                    
                    liquidGlassBottomToolbar
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                }
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .tint(accentColor)
    }
    
    // MARK: - Liquid Glass Floating Bottom Toolbar
    
    private var liquidGlassBottomToolbar: some View {
        HStack(spacing: 4) {
            ForEach(ContainerRootTab.allCases) { tab in
                let isSelected = selectedTab == tab
                
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 15, weight: .semibold))
                        
                        if isSelected {
                            Text(tab.title)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(isSelected ? accentColor : .secondary)
                    .padding(.horizontal, isSelected ? 12 : 10)
                    .padding(.vertical, 10)
                    .background {
                        if isSelected {
                            Capsule(style: .continuous)
                                .fill(accentColor.opacity(0.14))
                                .matchedGeometryEffect(id: "ActiveTabPill", in: tabAnimation)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .modifier(LiquidGlassCapsuleModifier())
        .shadow(color: Color.black.opacity(0.12), radius: 16, x: 0, y: 6)
    }
}

// MARK: - iOS 26 Liquid Glass with Material Fallback

private struct LiquidGlassCapsuleModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
                }
        }
    }
}
