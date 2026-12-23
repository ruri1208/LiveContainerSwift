
//
// RootView.swift
// App
//
// Main navigation with a custom iOS-style bottom toolbar.
//

import SwiftUI

enum MainRootTab: String, CaseIterable, Identifiable {
    case ide
    case container
    case store
    
    var id: String { rawValue }
    
    var title: String {
        switch self {
        case .ide:
            return "IDE"
        case .container:
            return "Container"
        case .store:
            return "Store"
        }
    }
    
    var systemImage: String {
        switch self {
        case .ide:
            return "terminal"
        case .container:
            return "square.stack.3d.up.fill"
        case .store:
            return "storefront"
        }
    }
}

struct RootView: View {
    
    @State private var selectedTab: MainRootTab = .container
    
    private let accentColor = Color.accentColor
    
    var body: some View {
        VStack(spacing: 0) {
            
            Group {
                switch selectedTab {
                case .ide:
                    IDEView()
                    
                case .container:
                    ContainerHubView()
                    
                case .store:
                    StoreView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            
            // Reserve space for the custom bottom toolbar.
            Color.clear
                .frame(height: 76)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            mainToolbar
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .tint(accentColor)
    }
    
    // MARK: - Main Toolbar
    
    private var mainToolbar: some View {
        HStack(spacing: 0) {
            ForEach(MainRootTab.allCases) { tab in
                let isSelected = selectedTab == tab
                
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 21, weight: isSelected ? .semibold : .regular))
                            .symbolVariant(isSelected ? .fill : .none)
                        
                        Text(tab.title)
                            .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(
                        isSelected ? accentColor : Color.secondary
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background {
            Rectangle()
                .fill(.regularMaterial)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 0.5)
                }
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

enum ContainerTab: String, CaseIterable, Identifiable {
    case apps
    case sources
    case tweaks
    case storage
    case settings
    
    var id: String { rawValue }
    
    var title: String {
        switch self {
        case .apps:
            return "Apps"
        case .sources:
            return "Sources"
        case .tweaks:
            return "Tweaks"
        case .storage:
            return "Storages"
        case .settings:
            return "Settings"
        }
    }
    
    var systemImage: String {
        switch self {
        case .apps:
            return "square.stack.3d.up.fill"
        case .sources:
            return "globe"
        case .tweaks:
            return "puzzlepiece.extension"
        case .storage:
            return "internaldrive"
        case .settings:
            return "gear"
        }
    }
}

struct ContainerHubView: View {
    
    @State private var selectedTab: ContainerTab = .apps
    
    private let accentColor = Color.accentColor
    
    var body: some View {
        VStack(spacing: 0) {
            
            Group {
                switch selectedTab {
                case .apps:
                    NavigationStack{
                        ContentView()
                    }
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
                    
                case .settings:
                    NavigationStack {
                        SettingsView()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            
            // Reserve space for the custom bottom toolbar.
            Color.clear
                .frame(height: 76)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            containerToolbar
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .tint(accentColor)
    }
    
    // MARK: - Container Toolbar
    
    private var containerToolbar: some View {
        HStack(spacing: 0) {
            ForEach(ContainerTab.allCases) { tab in
                let isSelected = selectedTab == tab
                
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.systemImage)
                            .font(
                                .system(
                                    size: 20,
                                    weight: isSelected ? .semibold : .regular
                                )
                            )
                        
                        Text(tab.title)
                            .font(
                                .system(
                                    size: 10,
                                    weight: isSelected ? .semibold : .medium
                                )
                            )
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(
                        isSelected ? accentColor : Color.secondary
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background {
            Rectangle()
                .fill(.regularMaterial)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 0.5)
                }
                .ignoresSafeArea(edges: .bottom)
        }
    }
}
